import AppKit
import ImageIO

struct Track: Equatable {
    var id: String
    var title: String
    var artist: String
    var duration: Double
    var position: Double
    var isPlaying: Bool
    var artworkURL: URL?
    var sampledAt = Date()

    /// Position moved forward from the last reading, so the bar glides between readings.
    func position(at date: Date) -> Double {
        let live = isPlaying ? position + date.timeIntervalSince(sampledAt) : position
        return min(max(live, 0), duration)
    }
}

enum PlayerState: Equatable {
    case checking, notInstalled, closed, needsPermission, denied, idle
    case failed(String)
    case track(Track)
}

/// Talks to the Spotify desktop app. Everything runs on one background queue, so a
/// slow reply or an unanswered permission prompt never freezes the island.
final class SpotifyScript: @unchecked Sendable {
    enum Command: String {
        case playPause = "playpause", next = "next track", previous = "previous track"
    }

    static let bundleID = "com.spotify.client"
    private let queue = DispatchQueue(label: "local.lintel.spotify")
    private var compiled: [String: NSAppleScript] = [:]

    // The "is running" test means a script can never launch Spotify by itself.
    static func source(_ body: String) -> String {
        """
        if application id "\(bundleID)" is not running then return {"closed"}
        with timeout of 4 seconds
            tell application id "\(bundleID)"
                \(body)
            end tell
        end timeout
        """
    }

    static let readBody = """
        if player state is stopped then return {"idle"}
        try
            set t to current track
            set art to ""
            try
                set art to artwork url of t
            end try
            if art is missing value then set art to ""
            return {"track", id of t, name of t, artist of t, album of t, duration of t, player position, player state is playing, art}
        on error number n
            if n is -1743 or n is -1712 then error number n
            return {"idle"}
        end try
        """

    func read() async -> PlayerState {
        await onQueue {
            if let blocked = self.permission(ask: false) { return blocked }
            return self.run(Self.source(Self.readBody))
        }
    }

    func send(_ command: Command) async {
        await onQueue {
            guard self.permission(ask: false) == nil else { return }
            _ = self.run(Self.source(command.rawValue))
        }
    }

    /// Shows the macOS prompt. Called only when the user clicks Connect.
    func requestPermission() async {
        await onQueue { _ = self.permission(ask: true) }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    /// nil when allowed; otherwise the state to show.
    private func permission(ask: Bool) -> PlayerState? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty else {
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) == nil ? .notInstalled : .closed
        }
        let target = NSAppleEventDescriptor(bundleIdentifier: Self.bundleID)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
        switch Int(status) {
        case 0: return nil
        case -1744: return .needsPermission
        case -1743: return .denied
        case -600: return .closed
        default: return .failed("Spotify isn't responding (\(status)).")
        }
    }

    private func run(_ source: String) -> PlayerState {
        let script = compiled[source] ?? NSAppleScript(source: source)
        guard let script else { return .failed("Couldn't talk to Spotify.") }
        compiled[source] = script
        var error: NSDictionary?
        let reply = script.executeAndReturnError(&error)
        if let error {
            switch error[NSAppleScript.errorNumber] as? Int {
            case -1743: return .denied
            case -600: return .closed
            default: return .failed("Spotify isn't responding.")
            }
        }
        return Self.parse(reply)
    }

    static func parse(_ reply: NSAppleEventDescriptor) -> PlayerState {
        func text(_ i: Int) -> String { reply.atIndex(i)?.stringValue ?? "" }
        switch text(1) {
        case "closed": return .closed
        case "track":
            let artist = text(4).isEmpty ? text(5) : text(4)
            // Numbers are read as numbers, so a comma-decimal locale can't break them.
            return .track(Track(id: text(2), title: text(3), artist: artist,
                                duration: (reply.atIndex(6)?.doubleValue ?? 0) / 1000,
                                position: reply.atIndex(7)?.doubleValue ?? 0,
                                isPlaying: reply.atIndex(8)?.booleanValue ?? false,
                                artworkURL: Artwork.allowed(text(9))))
        default: return .idle
        }
    }
}

/// The app's only network access: album covers from Spotify's image servers.
final class Artwork: NSObject, URLSessionTaskDelegate {
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    static func allowed(_ string: String) -> URL? { URL(string: string).flatMap { isAllowed($0) ? $0 : nil } }

    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com")
    }

    func load(_ url: URL) async -> NSImage? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        // Decode at display size here, in the background, so drawing it never stalls an animation.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 276]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    // Refuse redirects that leave Spotify's image servers.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url.map(Self.isAllowed) == true ? request : nil
    }
}
