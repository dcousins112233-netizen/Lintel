import AppKit
import Combine

/// What the island shows about Spotify. Reads once a second, only while an island is open.
@MainActor
class SpotifyPlayer: ObservableObject {
    @Published var state: PlayerState = .checking
    @Published var artwork: NSImage?
    /// Where the progress bar is being dragged to, from 0 to 1.
    @Published var dragging: Double?

    private let script = SpotifyScript()
    private let loader = Artwork()
    private var viewers = 0
    private var timer: Timer?
    private var reading = false
    private var artworkURL: URL?
    /// Readings started before this are out of date, because something was just changed here.
    private var changedAt = Date.distantPast
    private var nextVolume: Double?
    private var isSettingVolume = false

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    func send(_ command: SpotifyScript.Command) {
        Task {
            await script.send(command)
            refresh()
            // Spotify needs a moment to switch tracks.
            try? await Task.sleep(for: .milliseconds(300))
            refresh()
        }
    }

    /// Shows a change at once instead of waiting for the next reading.
    private func update(_ change: (inout Track) -> Void) {
        guard case .track(var track) = state else { return }
        track.position = track.position(at: Date())
        track.sampledAt = Date()
        change(&track)
        state = .track(track)
        changedAt = Date()
    }

    func seek(to seconds: Double) {
        dragging = nil
        update { $0.position = seconds }
        Task { await script.set(.position(seconds)) }
    }

    func toggleShuffle() {
        guard case .track(let track) = state else { return }
        update { $0.shuffles.toggle() }
        Task { await script.set(.shuffles(!track.shuffles)) }
    }

    func toggleRepeat() {
        guard case .track(let track) = state else { return }
        update { $0.repeats.toggle() }
        Task { await script.set(.repeats(!track.repeats)) }
    }

    /// Dragging makes many changes a second, so only the newest one is sent.
    func setVolume(_ level: Double) {
        update { $0.volume = level }
        nextVolume = level
        guard !isSettingVolume else { return }
        isSettingVolume = true
        Task {
            while let level = nextVolume {
                nextVolume = nil
                await script.set(.volume(level))
            }
            isSettingVolume = false
        }
    }

    func connect() {
        Task { await script.requestPermission(); refresh() }
    }

    func openSpotify() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SpotifyScript.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }

    private func refresh() {
        guard !reading else { return }
        reading = true
        let asked = Date()
        Task {
            let new = await script.read()
            reading = false
            // Spotify takes a moment to report a change that was just made here.
            guard asked > changedAt.addingTimeInterval(0.6) || !isTrack(new) else { return }
            if new != state { state = new }
            if case .track(let track) = new { loadArtwork(track.artworkURL) }
        }
    }

    private func isTrack(_ state: PlayerState) -> Bool { if case .track = state { true } else { false } }

    private func loadArtwork(_ url: URL?) {
        guard url != artworkURL else { return }
        artworkURL = url
        guard let url else { artwork = nil; return }
        Task {
            let image = await loader.load(url)
            guard artworkURL == url else { return }  // The track changed while loading.
            artwork = image
            if image == nil { artworkURL = nil }     // Try again on the next reading.
        }
    }
}
