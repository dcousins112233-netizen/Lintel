import AppKit
import ImageIO

struct Track: Equatable {
    var id: String
    var title: String
    var artist: String
    var album = ""
    var shuffles = false
    var repeats = false
    var volume = 1.0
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

/// Talks to the Spotify desktop app with Apple events. Everything runs on one background queue,
/// so a slow reply or an unanswered permission prompt never freezes the island.
final class SpotifyScript: Sendable {
    /// Spotify's own codes, from its scripting dictionary.
    enum Command: String {
        case playPause = "PlPs", next = "Next", previous = "Prev"
    }

    enum Setting: Sendable, Equatable {
        case position(Double), volume(Double), shuffles(Bool), repeats(Bool)
    }

    static let bundleID = "com.spotify.client"
    private let queue = DispatchQueue(label: "local.lintel.spotify")

    func read() async -> PlayerState {
        await onQueue {
            if let blocked = self.permission(ask: false) { return blocked }
            return Self.link()?.read() ?? .closed
        }
    }

    func send(_ command: Command) async {
        await onQueue {
            guard self.permission(ask: false) == nil else { return }
            try? Self.link()?.send(command)
        }
    }

    func set(_ setting: Setting) async {
        await onQueue {
            guard self.permission(ask: false) == nil else { return }
            try? Self.link()?.set(setting)
        }
    }

    /// Shows the macOS prompt. Called only when the user clicks Connect.
    func requestPermission() async {
        await onQueue { _ = self.permission(ask: true) }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    /// Aimed at the running copy, so it can never launch Spotify by itself.
    private static func link() -> SpotifyLink? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first.map { SpotifyLink(pid: $0.processIdentifier) }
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
}

/// Sends single Apple events to one running app and reads the replies. Unlike AppleScript,
/// which Apple only supports on the main thread, this can be used in the background.
struct SpotifyLink {
    struct Failure: Error { let code: Int }
    let pid: pid_t

    func read() -> PlayerState {
        do {
            if try property("pPlS")?.enumCodeValue == Self.code("kPSS") { return .idle }
            do {
                let track = Self.specifier("pTrk")
                func text(_ name: String) throws -> String {
                    // "Missing value" arrives as a type, not as text.
                    guard let value = try property(name, of: track), value.descriptorType != typeType else { return "" }
                    return value.stringValue ?? ""
                }
                let id = try text("ID  "), title = try text("pnam"), artist = try text("pArt")
                let album = try text("pAlb")
                return .track(Track(id: id, title: title, artist: artist.isEmpty ? album : artist, album: album,
                                    shuffles: (try? property("pShu"))??.booleanValue ?? false,
                                    repeats: (try? property("pRep"))??.booleanValue ?? false,
                                    volume: Double((try? property("pVol"))??.int32Value ?? 100) / 100,
                                    duration: (try property("pDur", of: track)?.doubleValue ?? 0) / 1000,
                                    position: try property("pPos")?.doubleValue ?? 0,
                                    isPlaying: try property("pPlS")?.enumCodeValue == Self.code("kPSP"),
                                    artworkURL: Artwork.allowed((try? text("aUrl")) ?? "")))
            } catch let failure as Failure where ![-1743, -1712, -600].contains(failure.code) {
                return .idle  // Nothing is loaded in the player.
            }
        } catch let failure as Failure where failure.code == -1743 {
            return .denied
        } catch let failure as Failure where failure.code == -600 {
            return .closed
        } catch {
            return .failed("Spotify isn't responding.")
        }
    }

    func send(_ command: SpotifyScript.Command) throws { _ = try reply(to: event("spfy", command.rawValue)) }

    func set(_ setting: SpotifyScript.Setting) throws {
        let (name, value): (String, NSAppleEventDescriptor) = switch setting {
        case .position(let seconds): ("pPos", NSAppleEventDescriptor(double: seconds))
        case .volume(let level): ("pVol", NSAppleEventDescriptor(int32: Int32((min(max(level, 0), 1) * 100).rounded())))
        case .shuffles(let on): ("pShu", NSAppleEventDescriptor(boolean: on))
        case .repeats(let on): ("pRep", NSAppleEventDescriptor(boolean: on))
        }
        let request = event("core", "setd")
        request.setParam(Self.specifier(name), forKeyword: keyDirectObject)
        request.setParam(value, forKeyword: AEKeyword(keyAEData))
        _ = try reply(to: request)
    }

    private func property(_ name: String, of container: NSAppleEventDescriptor = .null()) throws -> NSAppleEventDescriptor? {
        let request = event("core", "getd")
        request.setParam(Self.specifier(name, of: container), forKeyword: keyDirectObject)
        return try reply(to: request).paramDescriptor(forKeyword: keyDirectObject)
    }

    private func event(_ suite: String, _ id: String) -> NSAppleEventDescriptor {
        .appleEvent(withEventClass: Self.code(suite), eventID: Self.code(id), targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                    returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    private func reply(to event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let reply: NSAppleEventDescriptor
        do { reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 4) } catch { throw Failure(code: (error as NSError).code) }
        if let code = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, code != 0 { throw Failure(code: Int(code)) }
        return reply
    }

    /// "The `name` of `container`", where null means the app itself.
    private static func specifier(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? record
    }

    static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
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
