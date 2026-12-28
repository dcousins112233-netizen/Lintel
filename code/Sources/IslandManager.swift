import AppKit

/// Keeps one island per display, and replaces those whose display changes.
@MainActor
final class IslandManager {
    private let settings: AppSettings
    private let player: SpotifyPlayer
    private let converter: Converter
    private let stats: SystemStats
    private let shelf: FileShelf
    private let extras: Extras
    private let openSettings: () -> Void
    private var islands: [IslandController] = []
    private var pinned = false
    private var observer: NSObjectProtocol?

    init(settings: AppSettings, player: SpotifyPlayer, converter: Converter, stats: SystemStats, shelf: FileShelf, extras: Extras, openSettings: @escaping () -> Void) {
        self.settings = settings
        self.player = player
        self.converter = converter
        self.stats = stats
        self.shelf = shelf
        self.extras = extras
        self.openSettings = openSettings
        rebuild()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
    }

    func setPinned(_ value: Bool) {
        pinned = value
        islands.forEach { $0.setPinned(value) }
    }

    private func rebuild() {
        // An island whose display hasn't changed is kept, so an open one stays open.
        var old = islands
        let layouts = NSScreen.screens.map { IslandLayout(screen: $0) }
        let kept = layouts.map { layout in old.firstIndex { $0.layout == layout }.map { old.remove(at: $0) } }
        old.forEach { $0.close() }
        kept.forEach { $0?.refit() }
        islands = zip(layouts, kept).map { layout, island in
            island ?? IslandController(layout: layout, settings: settings, player: player, converter: converter, stats: stats, shelf: shelf, extras: extras, openSettings: openSettings)
        }
        if pinned { setPinned(true) }
    }
}
