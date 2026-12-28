import AppKit

/// Speakers, microphones and mute in the menu bar icon's menu. Read fresh each time it opens.
@MainActor
final class SoundMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "Sound")
    private let sound: AudioDevices

    init(sound: AudioDevices) {
        self.sound = sound
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add("Speakers", .output, AudioDevices.read(.output))
        menu.addItem(.separator())
        add("Microphones", .input, AudioDevices.read(.input))
    }

    private func add(_ title: String, _ side: AudioDevices.Side, _ reading: AudioDevices.Reading) {
        menu.addItem(.sectionHeader(title: title))
        for device in reading.devices {
            let item = Choice(device.name, on: device.id == reading.current) { [sound] in sound.use(device, for: side) }
            item.image = NSImage(systemSymbolName: device.symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        if let muted = reading.muted {
            menu.addItem(Choice(side == .output ? "Mute Speakers" : "Mute Microphone", on: muted) { [sound] in sound.setMuted(!muted, reading.current, side) })
        }
    }

    private final class Choice: NSMenuItem {
        private let run: () -> Void
        init(_ title: String, on: Bool, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(chosen), keyEquivalent: "")
            target = self
            state = on ? .on : .off
        }
        required init(coder: NSCoder) { fatalError("Not used") }
        @objc private func chosen() { run() }
    }
}
