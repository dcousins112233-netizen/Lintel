import AppKit

/// Keeps one island per display and rebuilds them when displays change.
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
        islands.forEach { $0.close() }
        islands = NSScreen.screens.map {
            IslandController(layout: IslandLayout(screen: $0), settings: settings, player: player, converter: converter, stats: stats, shelf: shelf, extras: extras, openSettings: openSettings)
        }
        if pinned { setPinned(true) }
    }
}
