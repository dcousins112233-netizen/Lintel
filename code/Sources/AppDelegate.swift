import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let player = SpotifyPlayer()
    private let converter = Converter()
    private let stats = SystemStats()
    private let shelf = FileShelf()
    private let loginItem = LoginItem()
    private let extras = Extras()
    private var headphones: HeadphoneMonitor?
    private var battery: BatteryMonitor?
    private let chargeEffect = ChargeEffect()
    private var power: PowerMonitor?
    private var edgeSliders: EdgeSliders?
    private var redButton: RedButton?
    private var statusItem: NSStatusItem?
    private lazy var soundMenu = SoundMenu(sound: extras.sound)
    private var islands: IslandManager?
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let islands = IslandManager(settings: settings, player: player, converter: converter, stats: stats, shelf: shelf, extras: extras) { [weak self] in self?.showSettings() }
        self.islands = islands
        settingsWindow = SettingsWindowController(settings: settings, loginItem: loginItem, clipboard: extras.clipboard, lyrics: extras.lyrics) { [weak islands] visible in
            // Keep the island open while Settings is showing, so changes are visible live.
            islands?.setPinned(visible)
        }
        installStatusItem()
        installEditMenu()
        edgeSliders = EdgeSliders(settings: settings)
        redButton = RedButton(settings: settings)
        power = PowerMonitor { [chargeEffect] in chargeEffect.play() }
        headphones = HeadphoneMonitor { [extras] in extras.activity.headphones($0) }
        battery = BatteryMonitor { [extras] in extras.activity.lowBattery($0) }
        if LaunchOptions.openAtLogin { loginItem.set(true) }
        if LaunchOptions.chargePreview {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [chargeEffect] in chargeEffect.play() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        converter.stop()
        extras.notes.save()
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Glyph.menuBarImage()
        item.button?.toolTip = "Lintel"

        let menu = NSMenu()
        let sound = NSMenuItem(title: "Sound", action: nil, keyEquivalent: "")
        sound.submenu = soundMenu.menu
        menu.addItem(sound)
        menu.addItem(.separator())
        let open = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Lintel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    /// Never visible, but it's what makes Copy, Paste, Undo and Select All keys work in the text box.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(NSMenuItem(title: title, action: Selector(action), keyEquivalent: key))
        }
        let main = NSMenu(), item = NSMenuItem()
        main.addItem(item)
        item.submenu = edit
        NSApp.mainMenu = main
    }

    @objc private func showSettings() { settingsWindow?.show() }
}
