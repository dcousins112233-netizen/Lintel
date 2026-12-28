import AppKit
import QuickLookUI

/// Zips held files into one new file. The originals are only read.
enum Archive {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Converted/Archives", isDirectory: true)

    static func zip(_ urls: [URL], into folder: URL = folder) async throws -> URL {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try make(urls, folder) }) }
        }
    }

    private static func make(_ urls: [URL], _ folder: URL) throws -> URL {
        let files = FileManager.default
        guard let first = urls.first else { throw ConversionError("There's nothing to zip.") }
        let work = files.temporaryDirectory.appendingPathComponent("Lintel-\(UUID().uuidString)", isDirectory: true)
        let title = urls.count == 1 ? first.deletingPathExtension().lastPathComponent : "\(urls.count) files"
        let inside = work.appendingPathComponent("contents", isDirectory: true)
        try files.createDirectory(at: inside, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }  // Only this archive's own temporary folder.
        // Gathered first, so files with the same name from different folders all fit in.
        for url in urls { try files.copyItem(at: url, to: free(url.deletingPathExtension().lastPathComponent, url.pathExtension, in: inside)) }
        let output = work.appendingPathComponent("output.zip"), process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", inside.path, output.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ConversionError("The files couldn't be zipped.") }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = free(title, "zip", in: folder)
        try files.moveItem(at: output, to: target)  // Fails rather than overwrites.
        return target
    }

    /// A name that isn't taken: "photo.png", then "photo 2.png", and so on.
    static func free(_ name: String, _ type: String, in folder: URL) -> URL {
        var number = 1
        while true {
            let target = folder.appendingPathComponent((number == 1 ? name : "\(name) \(number)") + (type.isEmpty ? "" : ".\(type)"))
            if (try? FileManager.default.attributesOfItem(atPath: target.path)) == nil { return target }
            number += 1
        }
    }
}

/// Shows files in the same preview window Finder uses.
@MainActor
final class QuickLook: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = QuickLook()
    private var urls: [URL] = []

    func show(_ urls: [URL]) {
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        self.urls = urls
        NSApp.activate()
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { urls.indices.contains(index) ? urls[index] as NSURL : nil }
}
