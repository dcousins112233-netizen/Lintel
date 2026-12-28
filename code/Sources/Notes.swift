import AppKit
import SwiftUI

/// One page of quick notes, kept in a plain text file on this Mac.
@MainActor
final class Notes: ObservableObject {
    nonisolated static let place = URL.applicationSupportDirectory.appending(path: "Lintel/notes.txt")

    @Published var text = "" { didSet { if text != oldValue { edited() } } }
    /// What Clear removed, until something new is typed.
    @Published private(set) var cleared: String?
    @Published private(set) var problem: String?
    private(set) var editedAt = Date.distantPast

    private let file: URL
    /// False if a note exists but couldn't be read, so it's never written over.
    private var maySave = true
    private var loading = false
    private var saving: DispatchWorkItem?

    init(file: URL = Notes.place) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        loading = true
        do { text = try String(contentsOf: file, encoding: .utf8) } catch {
            maySave = false
            problem = "Your saved note couldn't be opened, so changes here won't be saved."
        }
        loading = false
    }

    private func edited() {
        guard !loading else { return }
        editedAt = Date()
        if !text.isEmpty { cleared = nil }
        saving?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Writes at once. Also called when Lintel quits.
    func save() {
        guard let saving, maySave else { return }
        saving.cancel()
        self.saving = nil
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(text.utf8).write(to: file, options: .atomic)
            // Only this Mac user can read it.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            problem = nil
        } catch { problem = "Couldn't save: \(error.localizedDescription)" }
    }

    func clear() {
        let old = text
        text = ""
        cleared = old
    }

    func undoClear() { if let old = cleared { text = old; cleared = nil } }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct NotesView: View {
    @ObservedObject var notes: Notes
    let ink: Color
    let still: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("Notes").font(.system(size: 13, weight: .semibold))
                Text(notes.problem ?? "Saved on this Mac").font(.system(size: 11.5, weight: .medium)).opacity(0.85).lineLimit(1).help(notes.problem ?? "")
                Spacer(minLength: 0)
                if notes.cleared != nil {
                    PillButton(title: "Undo", ink: ink, still: still, wide: false, height: 24, action: notes.undoClear)
                } else if !notes.text.isEmpty {
                    PillButton(title: "Copy", ink: ink, still: still, wide: false, height: 24, action: notes.copy)
                    PillButton(title: "Clear", ink: ink, still: still, wide: false, height: 24, action: notes.clear)
                }
            }
            .frame(height: 24)
            TextEditor(text: $notes.text)
                .font(.system(size: 12.5, weight: .medium)).scrollContentBackground(.hidden).scrollIndicators(.never)
                .accessibilityLabel("Notes")
                .overlay(alignment: .topLeading) {
                    if notes.text.isEmpty {
                        Text("Type anything you want to remember").font(.system(size: 12.5, weight: .medium)).opacity(0.7).padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 5).padding(.vertical, 8)
                .background(ink.opacity(0.06), in: .rect(cornerRadius: 11, style: .continuous))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .onDisappear { notes.save() }
    }
}

/// macOS's own magnifier for picking a color anywhere on screen. It needs no permission,
/// because Lintel only ever receives the one color that was clicked.
@MainActor
enum ColorPicker {
    private static var sampler: NSColorSampler?

    static func pick(_ show: @escaping (Activity) -> Void) {
        guard sampler == nil else { return }
        let new = NSColorSampler()
        sampler = new
        new.show { color in
            MainActor.assumeIsolated {
                sampler = nil
                guard let color, let code = code(color) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                show(Activity(symbol: "circle.fill", text: "\(code) copied", color: .white, wing: 112, tint: Color(nsColor: color)))
            }
        }
    }

    static func code(_ color: NSColor) -> String? {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}
