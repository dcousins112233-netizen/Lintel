import Combine
import Foundation
import SwiftUI

struct LyricLine: Equatable, Identifiable, Sendable {
    let id: Int
    /// Seconds into the song. nil when the lyrics aren't timed.
    let time: Double?
    let text: String
}

/// Lyrics from LRCLIB, a free public service. Off until it's turned on, because it sends the
/// song's name, artist, album and length there. Spotify doesn't share its own lyrics.
@MainActor
final class Lyrics: ObservableObject {
    enum State: Equatable, Sendable { case loading, lines([LyricLine]), instrumental, missing, failed }
    @Published private(set) var state = State.loading
    @Published var isOn: Bool { didSet { store.set(isOn, forKey: "lyrics"); if !isOn { found = [:]; isShown = false } } }
    /// Whether the Music page is showing lyrics instead of the player.
    @Published var isShown = false

    private let store: UserDefaults
    private let fetch: @Sendable (URL) async throws -> (Data, Int)
    private var found: [String: State] = [:]
    private var waitUntil = Date.distantPast

    init(store: UserDefaults = .standard, fetch: @escaping @Sendable (URL) async throws -> (Data, Int) = LyricsSource.fetch) {
        self.store = store
        self.fetch = fetch
        isOn = store.bool(forKey: "lyrics")
    }

    func load(_ track: Track) async {
        guard isOn else { return }
        if let known = found[track.id] { state = known; return }
        state = .loading
        guard Date() > waitUntil else { state = .failed; return }
        // Skipping through songs shouldn't ask about every one.
        try? await Task.sleep(for: .seconds(0.4))
        guard !Task.isCancelled, isOn else { return }
        do {
            let answer = try await LyricsSource.find(track, fetch)
            if found.count >= 60 { found = [:] }
            found[track.id] = answer
            if !Task.isCancelled { state = answer }
        } catch LyricsSource.Failure.busy {
            waitUntil = Date().addingTimeInterval(60)
            if !Task.isCancelled { state = .failed }
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }

    /// The line being sung at `position`, or nil before the first.
    nonisolated static func current(_ lines: [LyricLine], at position: Double) -> Int? {
        lines.last { ($0.time ?? .infinity) <= position + 0.25 }?.id
    }
}

enum LyricsSource {
    enum Failure: Error { case busy, unavailable }
    struct Record: Decodable {
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    /// An exact match first, then a search for the same song with a slightly different album.
    static func find(_ track: Track, _ fetch: @Sendable (URL) async throws -> (Data, Int)) async throws -> Lyrics.State {
        guard (1...3600).contains(track.duration), !track.title.isEmpty, !track.artist.isEmpty else { return .missing }
        let exact = address("get", ["track_name": track.title, "artist_name": track.artist, "album_name": track.album, "duration": String(Int(track.duration.rounded()))])
        if let data = try await answer(exact, fetch), let state = state(try JSONDecoder().decode(Record.self, from: data)) { return state }
        guard let data = try await answer(address("search", ["track_name": track.title, "artist_name": track.artist]), fetch) else { return .missing }
        let near = try JSONDecoder().decode([Record].self, from: data).filter { abs(($0.duration ?? 0) - track.duration) <= 4 }
        return (near.first { $0.syncedLyrics?.isEmpty == false } ?? near.first).flatMap(state) ?? .missing
    }

    private static func answer(_ url: URL, _ fetch: @Sendable (URL) async throws -> (Data, Int)) async throws -> Data? {
        let (data, status) = try await fetch(url)
        switch status {
        case 200: return data
        case 404: return nil
        case 429, 503: throw Failure.busy
        default: throw Failure.unavailable
        }
    }

    static func address(_ path: String, _ query: [String: String]) -> URL {
        var parts = URLComponents(string: "https://lrclib.net/api/\(path)")!
        parts.queryItems = query.sorted { $0.key < $1.key }.filter { !$0.value.isEmpty }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A bare + would be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    private static func state(_ record: Record) -> Lyrics.State? {
        if let synced = record.syncedLyrics, case let lines = lines(synced), !lines.isEmpty { return .lines(lines) }
        if let plain = record.plainLyrics, !plain.isEmpty {
            return .lines(plain.split(separator: "\n", omittingEmptySubsequences: true).prefix(500).enumerated().map { LyricLine(id: $0.offset, time: nil, text: String($0.element.prefix(300))) })
        }
        return record.instrumental == true ? .instrumental : nil
    }

    /// Reads lines like "[01:23.45] words", which can carry several times.
    static func lines(_ text: String) -> [LyricLine] {
        var found: [(Double, String)] = []
        for line in text.split(whereSeparator: \.isNewline).prefix(1000) {
            var rest = line.trimmingPrefix(while: \.isWhitespace), times: [Double] = []
            while let match = rest.prefixMatch(of: #/\[([0-9]{1,3}):([0-9]{1,2}(?:[.:][0-9]{1,3})?)\]\s*/#) {
                if let minutes = Double(match.1), let seconds = Double(match.2.replacingOccurrences(of: ":", with: ".")) { times.append(minutes * 60 + seconds) }
                rest = rest[match.range.upperBound...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for time in times { found.append((time, words.isEmpty ? "♪" : String(words.prefix(300)))) }
        }
        return found.sorted { $0.0 < $1.0 }.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    // MARK: Network

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        // LRCLIB asks apps to say what they are. This says nothing about the person using it.
        config.httpAdditionalHeaders = ["User-Agent": "MacNotchLyrics/1.0"]
        return URLSession(configuration: config, delegate: StayPut(), delegateQueue: nil)
    }()

    @Sendable static func fetch(_ url: URL) async throws -> (Data, Int) {
        let (data, response) = try await session.data(from: url)
        guard data.count < 2_000_000, let status = (response as? HTTPURLResponse)?.statusCode else { throw Failure.unavailable }
        return (data, status)
    }

    /// Refuses redirects to anywhere else.
    private final class StayPut: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            request.url?.scheme == "https" && request.url?.host() == "lrclib.net" ? request : nil
        }
    }
}

/// The words, following the song. Click a line to jump there.
struct LyricsPane: View {
    @ObservedObject var lyrics: Lyrics
    let track: Track
    let ink: Color
    let still: Bool
    let seek: (Double) -> Void

    var body: some View {
        Group {
            if !lyrics.isOn { offer } else {
                switch lyrics.state {
                case .loading: note("Looking for lyrics…")
                case .missing: note("No lyrics found for this song")
                case .instrumental: note("This one's instrumental")
                case .failed: note("Couldn't reach the lyrics service")
                case .lines(let lines): scroller(lines)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .task(id: "\(track.id) \(lyrics.isOn)") { await lyrics.load(track) }
    }

    private var offer: some View {
        HStack(spacing: 10) {
            Text("Lyrics come from LRCLIB, a free service. Lintel sends it the song, artist, album and length.")
                .font(.system(size: 11.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PillButton(title: "Turn On", ink: ink, still: still, wide: false) { lyrics.isOn = true }.fixedSize()
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 12.5, weight: .medium)).opacity(0.85) }

    private func scroller(_ lines: [LyricLine]) -> some View {
        Ticking(isOn: track.isPlaying) {
            let now = track.position(at: track.isPlaying ? max(Date(), track.sampledAt) : track.sampledAt)
            LyricsScroller(lines: lines, current: Lyrics.current(lines, at: now), still: still, seek: seek)
        }
    }
}

private struct LyricsScroller: View {
    let lines: [LyricLine]
    let current: Int?
    let still: Bool
    let seek: (Double) -> Void

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(lines) { line in
                        let active = line.id == current || line.time == nil
                        Button { if let time = line.time { seek(time) } } label: {
                            Text(line.text).font(.system(size: 13, weight: active ? .semibold : .medium)).opacity(active ? 1 : 0.6)
                                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(line.time == nil)
                        .id(line.id)
                    }
                }
                .padding(.vertical, 26)
                .animation(still ? nil : .smooth(duration: 0.3), value: current)
            }
            .scrollIndicators(.never)
            .onAppear { if let current { reader.scrollTo(current, anchor: .center) } }
            .onChange(of: current) { _, line in
                guard let line else { return }
                withAnimation(still ? nil : .smooth(duration: 0.4)) { reader.scrollTo(line, anchor: .center) }
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}
