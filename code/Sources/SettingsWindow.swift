import AppKit
import Combine
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let loginItem: LoginItem
    private let onVisibilityChange: (Bool) -> Void
    private var window: NSWindow?
    private var themeObserver: AnyCancellable?

    init(settings: AppSettings, loginItem: LoginItem, onVisibilityChange: @escaping (Bool) -> Void) {
        self.settings = settings
        self.loginItem = loginItem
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
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, loginItem: loginItem)))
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
                if let note = loginItem.problem ?? (loginItem.needsApproval ? "Allow Lintel in System Settings > General > Login Items to finish." : nil) {
                    Text(note).font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("Red close button") {
                Toggle("Quit the app when I click it", isOn: $settings.redButtonQuits)
                Toggle("Even if the app has other windows open", isOn: $settings.redButtonAlways)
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

                Slider(value: $settings.opacity, in: 0...1) {
                    Text("Opacity")
                } minimumValueLabel: {
                    Text("Clear")
                } maximumValueLabel: {
                    Text("Solid")
                }
                .disabled(reduceTransparency)

                Text(reduceTransparency
                     ? "Reduce Transparency is on in System Settings, so the island uses a solid background."
                     : "The island stays open while this window is open, so you can see changes live.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 470)
    }
}
