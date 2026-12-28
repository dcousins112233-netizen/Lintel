import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum FileKind: String, CaseIterable {
    case image, audio, video, document, pdf

    var folder: String {
        switch self {
        case .image: "Images"
        case .audio: "Audio"
        case .video: "Video"
        case .document, .pdf: "Documents"
        }
    }

    var symbol: String {
        switch self {
        case .image: "photo"
        case .audio: "waveform"
        case .video: "film"
        case .document: "doc.text"
        case .pdf: "doc.richtext"
        }
    }

    func label(_ count: Int) -> String {
        switch self {
        case .image: count == 1 ? "1 image" : "\(count) images"
        case .audio: count == 1 ? "1 audio file" : "\(count) audio files"
        case .video: count == 1 ? "1 video" : "\(count) videos"
        case .document: count == 1 ? "1 document" : "\(count) documents"
        case .pdf: count == 1 ? "1 PDF" : "\(count) PDFs"
        }
    }

    var formats: [Format] {
        switch self {
        case .image: [.jpg, .png, .heic, .pdf, .tiff, .gif, .avif, .icns, .words]
        case .audio: [.m4a, .wav, .flac, .aiff]
        case .video: [.mp4, .hd, .small, .m4a, .gif]
        case .document: [.pdf, .docx, .txt, .rtf, .html, .odt]
        case .pdf: [.words, .png, .jpg]
        }
    }

    /// nil when Lintel can't convert the file.
    init?(_ url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey]),
              values.isRegularFile == true, let type = values.contentType else { return nil }
        if type.conforms(to: .image), !type.conforms(to: .svg) { self = .image }
        else if type.conforms(to: .audio) { self = .audio }
        else if [.quickTimeMovie, .mpeg4Movie, .appleProtectedMPEG4Video].contains(where: type.conforms) { self = .video }
        else if type.conforms(to: .pdf) { self = .pdf }
        else if [.plainText, .rtf, .html, Format.docx.type, Format.odt.type].contains(where: type.conforms) { self = .document }
        else { return nil }
    }
}

enum Format: String {
    case heic, png, jpg, pdf, tiff, gif, avif, icns, m4a, wav, flac, aiff, mp4, txt, rtf, docx, html, odt
    /// Smaller videos, and the words found in a picture or PDF.
    case hd, small, words

    var title: String {
        switch self {
        case .hd: "1080p"
        case .small: "540p"
        case .words: "Text"
        default: rawValue.uppercased()
        }
    }

    /// The end of the new file's name.
    var ending: String {
        switch self {
        case .hd, .small: "mp4"
        case .words: "txt"
        default: rawValue
        }
    }

    var type: UTType {
        switch self {
        case .heic: .heic
        case .tiff: .tiff
        case .gif: .gif
        case .avif: UTType("public.avif")!
        case .icns: .icns
        case .flac: UTType("org.xiph.flac")!
        case .aiff: .aiff
        case .odt: UTType("org.oasis-open.opendocument.text")!
        case .png: .png
        case .jpg: .jpeg
        case .pdf: .pdf
        case .m4a: .mpeg4Audio
        case .wav: .wav
        case .mp4, .hd, .small: .mpeg4Movie
        case .txt, .words: .plainText
        case .rtf: .rtf
        case .docx: UTType("org.openxmlformats.wordprocessingml.document")!
        case .html: .html
        }
    }

    func matches(_ url: URL) -> Bool {
        // A video that's already MP4 can still be made smaller.
        if self == .hd || self == .small || self == .words { return false }
        return (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: type) == true
    }
}

struct ConversionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// One file at a time, using only what comes with macOS. The original is only ever read. Output is made in
/// a private temporary folder, then moved into place under a name that isn't taken.
final class Conversion: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func cancel() {
        lock.withLock { cancelled = true; process?.terminate() }
    }

    func run(_ source: URL, to format: Format, in folder: URL, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        let files = FileManager.default
        guard files.isReadableFile(atPath: source.path) else { throw ConversionError("The file can't be read.") }
        let work = files.temporaryDirectory.appendingPathComponent("Lintel-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }  // Only this conversion's own temporary folder.

        let output = work.appendingPathComponent("output.\(format.ending)")
        let kind = FileKind(source), name = source.deletingPathExtension().lastPathComponent
        var message = ""
        func isStopped() -> Bool { lock.withLock { cancelled } }
        switch (kind, format) {
        case (.image, .words): try Rendering.words(inPicture: source, to: output)
        case (.pdf, .words): try Rendering.words(inPDF: source, to: output, progress, isStopped)
        case (.pdf, _):
            let pages = work.appendingPathComponent("pages", isDirectory: true)
            let made = try Rendering.pages(of: source, as: format, named: name, in: pages, progress, isStopped)
            if isStopped() { throw CancellationError() }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            return made.count == 1 ? try Self.place(made[0], named: name, format.ending, in: folder) : try Self.place(pages, named: name, "", in: folder)
        case (.video, .gif): try Rendering.gif(from: source, to: output, progress, isStopped)
        case (.document, .pdf):
            // Rich text first, so every kind of document is laid out the same way.
            let rich = work.appendingPathComponent("rich.rtf")
            let (tool, arguments) = Self.command(source, rich, .rtf)
            message = try launch(tool, arguments, progress)
            guard files.fileExists(atPath: rich.path) else { throw ConversionError(Self.explain(message)) }
            try Rendering.pdf(fromRichText: rich, to: output)
        case (.video, .m4a):
            message = try launch("/usr/bin/avconvert", ["--source", source.path, "--output", output.path, "--preset", "PresetAppleM4A", "--progress"], progress)
        default:
            let (tool, arguments) = Self.command(source, output, format)
            message = try launch(tool, arguments, progress)
        }
        if isStopped() { throw CancellationError() }

        // textutil reports success even when it fails, so check for a real file.
        let size = (try? files.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
        guard size > 0 else { throw ConversionError(Self.explain(message)) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        return try Self.place(output, named: name, format.ending, in: folder)
    }

    static func command(_ source: URL, _ output: URL, _ format: Format) -> (String, [String]) {
        let from = source.path, to = output.path
        switch format {
        case .heic: return ("/usr/bin/sips", ["-s", "format", "heic", "-s", "formatOptions", "90", from, "--out", to])
        case .jpg: return ("/usr/bin/sips", ["-s", "format", "jpeg", "-s", "formatOptions", "90", from, "--out", to])
        case .icns:
            // Icons have to be square and one of a few sizes.
            return ("/usr/bin/sips", ["-s", "format", "icns", "-z", "512", "512", from, "--out", to])
        case .flac: return ("/usr/bin/afconvert", [from, to, "-f", "flac", "-d", "flac"])
        case .aiff:
            let bits = (try? AVAudioFile(forReading: source))?.fileFormat.streamDescription.pointee.mBitsPerChannel ?? 16
            return ("/usr/bin/afconvert", [from, to, "-f", "AIFF", "-d", bits > 16 ? "BEI24" : "BEI16"])
        case .hd, .small: return ("/usr/bin/avconvert", ["--source", from, "--output", to, "--preset", format == .hd ? "Preset1920x1080" : "Preset960x540", "--progress"])
        case .png, .pdf, .tiff, .gif, .avif: return ("/usr/bin/sips", ["-s", "format", format.rawValue, from, "--out", to])
        case .m4a: return ("/usr/bin/afconvert", [from, to, "-f", "m4af", "-d", "aac", "-s", "3", "-u", "vbrq", "110"])
        case .wav:
            // Keep 24-bit recordings at 24 bits.
            let bits = (try? AVAudioFile(forReading: source))?.fileFormat.streamDescription.pointee.mBitsPerChannel ?? 16
            return ("/usr/bin/afconvert", [from, to, "-f", "WAVE", "-d", bits > 16 ? "LEI24" : "LEI16"])
        case .mp4: return ("/usr/bin/avconvert", ["--source", from, "--output", to, "--preset", "PresetHighestQuality", "--progress"])
        case .txt, .words, .rtf, .docx, .html, .odt:
            // -noload stops web pages from fetching anything from the internet.
            var arguments = ["-noload", "-convert", format.ending, "-encoding", "UTF-8", "-output", to]
            let isText = Format.txt.matches(source) || Format.html.matches(source)
            if isText, let data = try? Data(contentsOf: source, options: .mappedIfSafe), String(data: data, encoding: .utf8) != nil {
                arguments += ["-inputencoding", "UTF-8"]
            }
            return ("/usr/bin/textutil", arguments + [from])
        }
    }

    /// Moves without ever replacing: `photo.png`, then `photo 2.png`, and so on.
    private static func place(_ file: URL, named name: String, _ ending: String, in folder: URL) throws -> URL {
        for number in 1...9999 {
            let target = folder.appendingPathComponent((number == 1 ? name : "\(name) \(number)") + (ending.isEmpty ? "" : ".\(ending)"))
            if (try? FileManager.default.attributesOfItem(atPath: target.path)) != nil { continue }
            do {
                try FileManager.default.moveItem(at: file, to: target)  // Fails rather than overwrites.
                return target
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw ConversionError("Too many files share this name.")
    }

    private func launch(_ tool: String, _ arguments: [String], _ progress: @escaping @Sendable (Double) -> Void) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try process.run()
            self.process = process
        }
        var text = ""
        while case let data = pipe.fileHandleForReading.availableData, !data.isEmpty {
            text = String((text + String(decoding: data, as: UTF8.self)).suffix(4000))
            if let match = text.matches(of: #/([0-9.]+)% complete/#).last, let percent = Double(match.1) {
                progress(min(percent / 100, 1))
            }
        }
        process.waitUntilExit()
        let stopped = lock.withLock { self.process = nil; return cancelled }
        if stopped { throw CancellationError() }
        guard process.terminationStatus == 0 else { throw ConversionError(Self.explain(text)) }
        return text
    }

    /// Turns tool output into something worth reading.
    static func explain(_ output: String) -> String {
        let text = output.lowercased()
        if text.contains("no space") { return "The disk is full." }
        if text.contains("permission") || text.contains("not permitted") { return "macOS blocked access to this file." }
        if ["cannot extract", "couldn't open", "unable to read", "error reading", "not a valid"].contains(where: text.contains) {
            return "The file is damaged or isn't a supported type."
        }
        return "The file couldn't be converted."
    }
}
