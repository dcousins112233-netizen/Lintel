import AppKit
import Combine
import QuickLookThumbnailing
import UniformTypeIdentifiers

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

    @Published private(set) var isZipping = false
    /// A short message in place of the hint, such as why zipping failed.
    @Published private(set) var note: String?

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
            files.append(HeldFile(id: UUID(), url: url))
        }
        save()
        refresh()
    }

    func remove(_ id: UUID) {
        files.removeAll { $0.id == id }
        thumbnails[id] = nil
        save()
    }

    /// Zips everything held into one new file, and holds that too.
    func zip() {
        let urls = files.filter { !$0.isMissing }.map(\.url)
        guard !isZipping, !urls.isEmpty else { return }
        isZipping = true
        Task {
            do {
                hold([try await Archive.zip(urls)])
                say("Zipped, and held here")
            } catch { say("Couldn't zip them") }
            isZipping = false
        }
    }

    func copy(_ item: NSPasteboardWriting) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
        say("Copied")
    }

    private func say(_ text: String) {
        note = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.note == text { self?.note = nil } }
    }

    func clear() {
        files = []
        thumbnails = [:]
        save()
    }

    /// Follows files that moved, marks ones that are gone, and fills in thumbnails. The disk is
    /// checked in the background, so a slow network drive can't freeze the island.
    func refresh(then done: @escaping @MainActor () -> Void = {}) {
        let before = files
        Task {
            let checked = await withCheckedContinuation { answer in
                DispatchQueue.global(qos: .userInitiated).async { answer.resume(returning: before.map(Self.check)) }
            }
            var updated = files
            for file in checked {
                // Skip files that were let go of, or changed by a newer check, in the meantime.
                guard let index = updated.firstIndex(where: { $0.id == file.id }), before.contains(updated[index]) else { continue }
                updated[index] = file
                if file.isMissing { thumbnails[file.id] = nil }
            }
            if updated != files { files = updated; save() }
            for file in checked where !file.isMissing && thumbnails[file.id] == nil && files.contains(file) { loadThumbnail(file) }
            done()
        }
    }

    private nonisolated static func check(_ file: HeldFile) -> HeldFile {
        var file = file
        var found = FileManager.default.fileExists(atPath: file.url.path)
        if found {
            if file.bookmark == nil { file.bookmark = try? file.url.bookmarkData() }
        } else if let bookmark = file.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                file.url = url.standardizedFileURL
                file.bookmark = (try? url.bookmarkData()) ?? bookmark
                found = true
            }
        }
        // A file in the Trash is as good as gone.
        file.isMissing = !found || file.url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
        return file
    }

    private func loadThumbnail(_ file: HeldFile) {
        // A plain icon for its kind, which needs no disk, until the real picture is ready.
        thumbnails[file.id] = NSWorkspace.shared.icon(for: UTType(filenameExtension: file.url.pathExtension) ?? .data)
        let request = QLThumbnailGenerator.Request(fileAt: file.url, size: CGSize(width: 56, height: 44), scale: 2, representationTypes: .all)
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
@MainActor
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
