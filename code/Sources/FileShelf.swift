import AppKit
import Combine
import QuickLookThumbnailing

struct HeldFile: Identifiable, Equatable {
    let id: UUID
    var url: URL
    /// Lets macOS find the file again if it's moved or renamed.
    var bookmark: Data?
    var isMissing = false
    var name: String { url.lastPathComponent }
}

/// Files parked in the island. Only their locations are kept: nothing is copied, moved or
/// deleted, so clearing the shelf never affects the real files.
@MainActor
final class FileShelf: ObservableObject {
    @Published private(set) var files: [HeldFile] = []
    @Published private(set) var thumbnails: [UUID: NSImage] = [:]

    private let store: UserDefaults
    private static let key = "heldFiles"

    init(store: UserDefaults = .standard) {
        self.store = store
        // Only reads the saved list. The files themselves aren't touched until they're shown.
        files = (store.array(forKey: Self.key) as? [[String: Any]] ?? []).compactMap { entry in
            guard let path = entry["path"] as? String else { return nil }
            return HeldFile(id: UUID(), url: URL(fileURLWithPath: path), bookmark: entry["bookmark"] as? Data)
        }
    }

    func hold(_ urls: [URL]) {
        for url in urls.map(\.standardizedFileURL) where !files.contains(where: { $0.url.path == url.path }) {
            files.append(HeldFile(id: UUID(), url: url, bookmark: try? url.bookmarkData()))
        }
        save()
        refresh()
    }

    func remove(_ id: UUID) {
        files.removeAll { $0.id == id }
        thumbnails[id] = nil
        save()
    }

    func clear() {
        files = []
        thumbnails = [:]
        save()
    }

    /// Follows files that moved, marks ones that are gone, and fills in thumbnails.
    func refresh() {
        var updated = files
        for index in updated.indices {
            var found = FileManager.default.fileExists(atPath: updated[index].url.path)
            if !found, let bookmark = updated[index].bookmark {
                var stale = false
                if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
                   FileManager.default.fileExists(atPath: url.path) {
                    updated[index].url = url.standardizedFileURL
                    updated[index].bookmark = (try? url.bookmarkData()) ?? bookmark
                    found = true
                }
            }
            // A file in the Trash is as good as gone.
            let trashed = updated[index].url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
            updated[index].isMissing = !found || trashed
            if trashed { thumbnails[updated[index].id] = nil }
        }
        if updated != files { files = updated; save() }
        for file in files where !file.isMissing && thumbnails[file.id] == nil { loadThumbnail(file) }
    }

    private func loadThumbnail(_ file: HeldFile) {
        thumbnails[file.id] = NSWorkspace.shared.icon(forFile: file.url.path)
        let request = QLThumbnailGenerator.Request(fileAt: file.url, size: CGSize(width: 56, height: 44), scale: 2, representationTypes: .thumbnail)
        Task {
            guard let best = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                  files.contains(where: { $0.id == file.id }) else { return }
            thumbnails[file.id] = best.nsImage
        }
    }

    private func save() {
        store.set(files.map { file in
            var entry: [String: Any] = ["path": file.url.path]
            entry["bookmark"] = file.bookmark
            return entry
        }, forKey: Self.key)
    }
}

/// Lets a held file be dragged into Finder, Mail or any other app. Offers "copy" only, so the
/// original can't be moved or put in the Trash by a stray drop.
final class DragOutSource: NSObject, NSDraggingSource {
    /// Outlives the view, because the island closes while the drag is still going.
    static let shared = DragOutSource()
    /// Kept until the drag ends, for the same reason.
    var view: NSView?

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { view = nil }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}
