import AppKit
import Combine
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let loginItem: LoginItem
    private let clipboard: ClipboardHistory
    private let lyrics: Lyrics
    private let onVisibilityChange: (Bool) -> Void
    private var window: NSWindow?
    private var themeObserver: AnyCancellable?

    init(settings: AppSettings, loginItem: LoginItem, clipboard: ClipboardHistory, lyrics: Lyrics, onVisibilityChange: @escaping (Bool) -> Void) {
        self.settings = settings
        self.loginItem = loginItem
        self.clipboard = clipboard
        self.lyrics = lyrics
        self.onVisibilityChange = onVisibilityChange
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        loginItem.refresh()
        onVisibilityChange(true)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { onVisibilityChange(false) }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, loginItem: loginItem, clipboard: clipboard, lyrics: lyrics)))
        window.title = "Lintel Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        themeObserver = settings.$theme.sink { [weak window] in window?.appearance = $0.appearance }
        return window
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var loginItem: LoginItem
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var lyrics: Lyrics
    var tipAddress = Tips.address
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
                if let note = loginItem.problem ?? (loginItem.needsApproval ? "Allow Lintel in System Settings > General > Login Items to finish." : nil) {
                    Text(note).font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Keep clipboard history", isOn: Binding(get: { clipboard.state != .off }, set: { $0 ? clipboard.turnOn() : clipboard.turnOff() }))
                Toggle("Volume and brightness sliders at the screen edges", isOn: $settings.edgeSliders)
                Toggle(isOn: $lyrics.isOn) {
                    Text("Song lyrics")
                    Text("Sends the song, artist, album and length to LRCLIB, a free lyrics service.")
                }
            }
            Section("Opening") {
                Slider(value: $settings.openDepth, in: 0...1) {
                    Text("Activation distance")
                } minimumValueLabel: {
                    Text("Edge")
                } maximumValueLabel: {
                    Text("Deep")
                }
                NotchPreview(depth: settings.openDepth)
                Text("Lintel opens when your cursor reaches the colored area. Close this window to try it on the real notch.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Red close button") {
                Toggle("Quit the app when I click it", isOn: $settings.redButtonQuits)
                Toggle("Even if the app has other windows open", isOn: $settings.redButtonAlways)
                    .disabled(!settings.redButtonQuits)
                LabeledContent("Never quit") {
                    Menu(settings.redButtonExceptions.isEmpty ? "No apps" : settings.redButtonExceptions.map(Self.name).joined(separator: ", ")) {
                        ForEach(exceptionChoices, id: \.self) { id in
                            Toggle(Self.name(id), isOn: Binding(get: { settings.redButtonExceptions.contains(id) }, set: { on in
                                settings.redButtonExceptions.removeAll { $0 == id }
                                if on { settings.redButtonExceptions.append(id) }
                            }))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 220, alignment: .trailing)
                }
                .disabled(!settings.redButtonQuits)
                Text(WindowList.isSupported
                     ? "Apps can still ask you to save first. Finder always stays open."
                     : "This version of macOS doesn't support this.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .disabled(!WindowList.isSupported)
            Section("Appearance") {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(Theme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Slider(value: Binding(get: { 1 - settings.opacity }, set: { settings.opacity = 1 - $0 }), in: 0...1) {
                    Text("Transparency")
                } minimumValueLabel: {
                    Text("Solid")
                } maximumValueLabel: {
                    Text("Clear")
                }
                .disabled(reduceTransparency)

                Text(reduceTransparency
                     ? "Reduce Transparency is on in System Settings, so the island uses a solid background."
                     : "The island stays open while this window is open, so you can see changes live.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !tipAddress.isEmpty { TipSection(address: tipAddress) }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: height)
    }

    /// Apps that are open now, plus any already on the list.
    private var exceptionChoices: [String] {
        let open = NSWorkspace.shared.runningApplications.filter(RedButton.mayQuit).compactMap(\.bundleIdentifier)
        return Set(open + settings.redButtonExceptions).sorted { Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending }
    }

    private static func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id
    }

    /// Everything at once where it fits. Smaller screens scroll.
    private var height: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        return min(tipAddress.isEmpty ? 890 : 1100, screen - 60)
    }
}

/// The notch, enlarged, with the area that opens the island colored in.
private struct NotchPreview: View {
    let depth: Double
    private static let scale: CGFloat = 1.7

    var body: some View {
        let layout = (NSScreen.screens.first(where: \.isBuiltIn) ?? NSScreen.main).map { IslandLayout(screen: $0) }
        let size = layout?.collapsed ?? CGSize(width: 185, height: 32), top: CGFloat = layout?.isNotch == false ? 10 : 0
        let inset = max(0, IslandLayout.openInset(height: size.height, depth: depth))
        ZStack(alignment: .top) {
            Rectangle().fill(.quaternary)
            outline(size, radius: 10, top: top).fill(.black).padding(.top, top)
            outline(CGSize(width: size.width - 2 * inset, height: size.height - inset), radius: max(3, 10 - inset), top: top)
                .fill(Color.accentColor).padding(.top, top)
        }
        .frame(maxWidth: .infinity)
        .frame(height: size.height * Self.scale + 26)
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }

    private func outline(_ size: CGSize, radius: CGFloat, top: CGFloat) -> some Shape {
        let radius = radius * Self.scale, upper = top > 0 ? radius : 0
        return UnevenRoundedRectangle(topLeadingRadius: upper, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: upper, style: .continuous)
            .size(width: size.width * Self.scale, height: size.height * Self.scale, anchor: .top)
    }
}

enum Tips {
    /// The public address for USDC tips on Solana. If it's empty, Settings leaves tips out.
    static let address = "HoXKpPQ8nPbR6kUKEFbBh8nqJRy9zAG7wkveviehrwwg"
}

/// Shows where to send a tip. Lintel only copies the address and never handles money.
private struct TipSection: View {
    let address: String

    var body: some View {
        Section("Leave a tip") {
            Text("Lintel is free. If you like it, you can send a tip in USDC on the Solana network.")
            LabeledContent {
                Button("Copy Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(address, forType: .string)
                }
            } label: {
                Text(address).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
            }
            Text("Only send USDC on Solana. Tips can't be refunded.").font(.callout).foregroundStyle(.secondary)
        }
    }
}
