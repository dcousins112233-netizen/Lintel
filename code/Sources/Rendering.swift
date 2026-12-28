import AppKit
import AVFoundation
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// The conversions macOS has no ready-made tool for. Everything happens on this Mac.
enum Rendering {
    private static let unreadable = ConversionError("The file is damaged or isn't a supported type.")

    // MARK: Words

    static func words(inPicture source: URL, to output: URL) throws {
        try save(try read(VNImageRequestHandler(url: source)), to: output)
    }

    static func words(inPDF source: URL, to output: URL, _ progress: (Double) -> Void, _ isStopped: () -> Bool) throws {
        let document = try open(source)
        var pages: [String] = []
        for index in 0..<document.pageCount {
            if isStopped() { return }
            try autoreleasepool {
                guard let page = document.page(at: index) else { return }
                var text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                // A scanned page has no text of its own, so read the picture.
                if text.isEmpty, let image = draw(page, scale: 2) { text = try read(VNImageRequestHandler(cgImage: image)) }
                if !text.isEmpty { pages.append(text) }
            }
            progress(Double(index + 1) / Double(document.pageCount))
        }
        try save(pages.joined(separator: "\n\n"), to: output)
    }

    private static func read(_ handler: VNImageRequestHandler) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        do { try handler.perform([request]) } catch { throw unreadable }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func save(_ text: String, to output: URL) throws {
        guard !text.isEmpty else { throw ConversionError("No words were found in it.") }
        try Data(text.utf8).write(to: output)
    }

    // MARK: PDF

    private static func open(_ source: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: source), document.pageCount > 0 || document.isLocked else { throw unreadable }
        if document.isLocked { throw ConversionError("It's locked with a password.") }
        return document
    }

    static func pages(of source: URL, as format: Format, named name: String, in folder: URL, _ progress: (Double) -> Void, _ isStopped: () -> Bool) throws -> [URL] {
        let document = try open(source)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var made: [URL] = []
        for index in 0..<document.pageCount {
            if isStopped() { return made }
            try autoreleasepool {
                let target = folder.appendingPathComponent("\(name) page \(index + 1).\(format.ending)")
                guard let page = document.page(at: index), let image = draw(page, scale: 2),
                      let file = CGImageDestinationCreateWithURL(target as CFURL, format.type.identifier as CFString, 1, nil) else { throw unreadable }
                CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
                guard CGImageDestinationFinalize(file) else { throw ConversionError("The page couldn't be saved.") }
                made.append(target)
            }
            progress(Double(index + 1) / Double(document.pageCount))
        }
        return made
    }

    private static func draw(_ page: PDFPage, scale wanted: CGFloat) -> CGImage? {
        let box = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0 else { return nil }
        // Posters stay within a sensible number of pixels.
        let scale = min(wanted, 6000 / max(size.width, size.height))
        guard let context = CGContext(data: nil, width: max(1, Int(size.width * scale)), height: max(1, Int(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }

    /// Lays text out on A4 or US Letter pages, whichever this Mac's region uses.
    static func pdf(fromRichText source: URL, to output: URL) throws {
        guard let text = try? NSAttributedString(url: source, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil), text.length > 0 else {
            throw ConversionError("There's no text in it.")
        }
        let isLetter = ["US", "CA", "MX"].contains(Locale.current.region?.identifier)
        var paper = CGRect(origin: .zero, size: isLetter ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842))
        guard let context = CGContext(output as CFURL, mediaBox: &paper, nil) else { throw ConversionError("The file couldn't be saved.") }
        let setter = CTFramesetterCreateWithAttributedString(text), path = CGPath(rect: paper.insetBy(dx: 64, dy: 64), transform: nil)
        var start = 0
        while start < text.length {
            context.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), path, nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
            let fitted = CTFrameGetVisibleStringRange(frame).length
            guard fitted > 0 else { break }
            start += fitted
        }
        context.closePDF()
        // Never hand back a document with its end missing.
        if start < text.length { throw ConversionError("Part of it doesn't fit on a page.") }
    }

    // MARK: GIF

    /// The first 30 seconds, 12 pictures a second and up to 480 points wide, so the file stays shareable.
    static func gif(from source: URL, to output: URL, _ progress: @escaping (Double) -> Void, _ isStopped: () -> Bool) throws {
        let asset = AVURLAsset(url: source), rate = 12.0
        guard let length = wait({ try? await asset.load(.duration).seconds }), length.isFinite, length > 0 else { throw unreadable }
        let count = max(1, Int(min(length, 30) * rate))
        guard let file = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw ConversionError("The file couldn't be saved.") }
        CGImageDestinationSetProperties(file, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 24)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 24)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 1 / rate]] as CFDictionary
        var last: CGImage?
        for index in 0..<count {
            if isStopped() { return }
            let time = CMTime(seconds: Double(index) / rate, preferredTimescale: 600)
            if let image = wait({ try? await generator.image(at: time).image }) { last = image }
            // A picture missing near the end repeats the one before, so the timing stays right.
            guard let last else { throw unreadable }
            CGImageDestinationAddImage(file, last, frame)
            progress(Double(index + 1) / Double(count))
        }
        guard CGImageDestinationFinalize(file) else { throw ConversionError("The GIF couldn't be saved.") }
    }

    /// Conversions run on their own background thread, which can simply wait.
    private static func wait<T>(_ work: @escaping () async -> T?) -> T? {
        nonisolated(unsafe) var answer: T?
        nonisolated(unsafe) let work = work
        let done = DispatchSemaphore(value: 0)
        Task.detached { answer = await work(); done.signal() }
        done.wait()
        return answer
    }
}
