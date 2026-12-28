import AppKit
import Combine

/// The drop, choose, convert, result flow shared by every island.
@MainActor
final class Converter: ObservableObject {
    struct Batch: Equatable { let kind: FileKind; var files: [URL] }
    struct Failure: Equatable, Identifiable { let id = UUID(); let name: String; let reason: String }
    struct Progress: Equatable { var number: Int; let total: Int; var name: String; var fraction: Double }
    struct Result: Equatable { var saved: [URL] = []; var failures: [Failure] = [] }

    enum Phase: Equatable {
        case empty
        /// Asks about one kind of file at a time when a drop mixes kinds.
        case choosing(Batch)
        case converting(Progress)
        case finished(Result)
    }

    @Published private(set) var phase: Phase = .empty
    @Published private(set) var skipped: [Failure] = []

    private let root: URL
    private var waiting: [Batch] = []
    private var chosen: [(URL, Format, FileKind)] = []
    private var current: Conversion?
    private var stopped = false

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Converted", isDirectory: true)) {
        self.root = root
    }

    var isConverting: Bool { if case .converting = phase { true } else { false } }

    func add(_ urls: [URL]) {
        guard !isConverting, !urls.isEmpty else { return }
        var batches = waiting
        if case .choosing(let batch) = phase { batches.insert(batch, at: 0) } else { reset(); batches = [] }
        for url in urls {
            guard let kind = FileKind(url) else {
                skipped.append(Failure(name: url.lastPathComponent, reason: Self.unsupported(url)))
                continue
            }
            if let index = batches.firstIndex(where: { $0.kind == kind }) {
                if !batches[index].files.contains(url) { batches[index].files.append(url) }
            } else {
                batches.append(Batch(kind: kind, files: [url]))
            }
        }
        waiting = batches
        askNext()
    }

    /// Formats worth offering: not the one every file already has.
    func formats(for batch: Batch) -> [Format] {
        batch.kind.formats.filter { format in !batch.files.allSatisfy(format.matches) }
    }

    func choose(_ format: Format) {
        guard case .choosing(let batch) = phase else { return }
        for url in batch.files {
            if format.matches(url) {
                skipped.append(Failure(name: url.lastPathComponent, reason: "Already \(format.title)."))
            } else {
                chosen.append((url, format, batch.kind))
            }
        }
        askNext()
    }

    /// The close button: cancels, or clears the screen.
    func dismiss() {
        if isConverting { stop() } else { reset() }
    }

    func stop() {
        stopped = true
        current?.cancel()
    }

    func showInFinder() {
        guard case .finished(let result) = phase else { return }
        let existing = result.saved.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.isEmpty { NSWorkspace.shared.open(root) } else { NSWorkspace.shared.activateFileViewerSelecting(existing) }
    }

    func folderName(_ kind: FileKind) -> String { "\(root.lastPathComponent)/\(kind.folder)" }

    private func reset() {
        phase = .empty
        skipped = []
        waiting = []
        chosen = []
    }

    private func askNext() {
        if !waiting.isEmpty {
            phase = .choosing(waiting.removeFirst())
        } else if chosen.isEmpty {
            phase = .finished(Result(failures: skipped))
        } else {
            start()
        }
    }

    private func start() {
        let jobs = chosen
        chosen = []
        stopped = false
        var result = Result(failures: skipped)
        phase = .converting(Progress(number: 1, total: jobs.count, name: jobs[0].0.lastPathComponent, fraction: 0))
        Task {
            for (index, (url, format, kind)) in jobs.enumerated() {
                if stopped { break }
                let base = Double(index)
                phase = .converting(Progress(number: index + 1, total: jobs.count, name: url.lastPathComponent, fraction: base / Double(jobs.count)))
                let conversion = Conversion()
                current = conversion
                let folder = root.appendingPathComponent(kind.folder, isDirectory: true)
                do {
                    let saved = try await Self.perform(conversion, url, format, folder) { part in
                        Task { @MainActor in self.advance(file: index, to: (base + part) / Double(jobs.count)) }
                    }
                    result.saved.append(saved)
                } catch is CancellationError {
                    break
                } catch {
                    result.failures.append(Failure(name: url.lastPathComponent, reason: error.localizedDescription))
                }
            }
            current = nil
            if stopped {
                result.failures.append(Failure(name: "Stopped", reason: "Your originals are untouched."))
            }
            phase = .finished(result)
        }
    }

    private func advance(file index: Int, to fraction: Double) {
        guard case .converting(var progress) = phase, progress.number == index + 1, fraction > progress.fraction else { return }
        progress.fraction = fraction
        phase = .converting(progress)
    }

    private nonisolated static func perform(_ conversion: Conversion, _ url: URL, _ format: Format, _ folder: URL,
                                            _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(with: Swift.Result { try conversion.run(url, to: format, in: folder, progress: progress) })
            }
        }
    }

    private static func unsupported(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey])
        if values?.isDirectory == true { return "Drop files, not folders." }
        if values?.contentType?.conforms(to: .movie) == true { return "Only MOV, MP4 and M4V videos can be converted." }
        return "This type isn't supported."
    }
}
