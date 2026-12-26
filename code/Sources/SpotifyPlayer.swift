import AppKit
import Combine

/// What the island shows about Spotify. Reads once a second, only while an island is open.
@MainActor
class SpotifyPlayer: ObservableObject {
    @Published var state: PlayerState = .checking
    @Published var artwork: NSImage?

    private let script = SpotifyScript()
    private let loader = Artwork()
    private var viewers = 0
    private var timer: Timer?
    private var reading = false
    private var artworkURL: URL?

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
        Task {
            let new = await script.read()
            reading = false
            if new != state { state = new }
            if case .track(let track) = new { loadArtwork(track.artworkURL) }
        }
    }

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
