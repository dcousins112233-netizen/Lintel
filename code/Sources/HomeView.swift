import SwiftUI

enum Page: Int, CaseIterable, Identifiable {
    case home, calendar, timer, clipboard, files, convert, music, system
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .calendar: "Calendar"
        case .timer: "Timer"
        case .clipboard: "Clipboard"
        case .files: "Files"
        case .music: "Music"
        case .convert: "Convert"
        case .system: "System"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .calendar: "calendar"
        case .timer: "stopwatch.fill"
        case .clipboard: "doc.on.clipboard"
        case .files: "tray.fill"
        case .music: "music.note"
        case .convert: "arrow.triangle.2.circlepath"
        case .system: "cpu"
        }
    }
}

/// The strip either side of the notch: pages on both sides, Settings at the far right.
struct MenuStrip: View {
    @ObservedObject var model: IslandModel
    let ink: Color
    /// Backing that keeps the icons readable over any wallpaper.
    let plate: Color
    let still: Bool
    let openSettings: () -> Void

    private static let slot: CGFloat = 26

    private static let left: [Page] = [.home, .calendar, .timer, .clipboard, .files]
    private static let right: [Page] = [.convert, .music, .system]

    var body: some View {
        HStack(spacing: 5) {
            group(Self.left)
            Spacer(minLength: 0)
            group(Self.right)
            Button(action: openSettings) { icon("gearshape.fill") }
                .buttonStyle(PressStyle(still: still))
                .background(plate, in: .capsule)
                .accessibilityLabel("Settings")
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 10)
    }

    private func group(_ pages: [Page]) -> some View {
        // The highlight slides within a group, and fades when it crosses the notch.
        let place = pages.firstIndex(of: model.page)
        let resting = pages.first == .home ? pages.count - 1 : 0
        return HStack(spacing: 0) {
            ForEach(pages) { page in
                Button { model.page = page } label: { icon(page.symbol) }
                    .buttonStyle(PressStyle(still: still))
                    .help(page.title)
                    .accessibilityLabel(page.title)
                    .accessibilityAddTraits(model.page == page ? .isSelected : [])
            }
        }
        .background(alignment: .leading) {
            Capsule().fill(ink.opacity(0.22)).frame(width: Self.slot, height: 20)
                .offset(x: CGFloat(place ?? resting) * Self.slot)
                .opacity(place == nil ? 0 : 1)
                .animation(still ? nil : .spring(duration: 0.35, bounce: 0.2), value: model.page)
        }
        .padding(.horizontal, 1)
        .background(plate, in: .capsule)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
            .frame(width: Self.slot, height: 22).contentShape(.rect)
    }
}

/// The first thing the island shows: every section at a glance, each with a live summary.
struct HomeView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: SpotifyPlayer
    @ObservedObject var converter: Converter
    @ObservedObject var stats: SystemStats
    @ObservedObject var shelf: FileShelf
    @ObservedObject var calendar: CalendarFeed
    @ObservedObject var countdown: Countdown
    @ObservedObject var clipboard: ClipboardHistory
    let ink: Color
    let still: Bool

    init(model: IslandModel, player: SpotifyPlayer, converter: Converter, stats: SystemStats, shelf: FileShelf, extras: Extras, ink: Color, still: Bool) {
        self.model = model
        self.player = player
        self.converter = converter
        self.stats = stats
        self.shelf = shelf
        calendar = extras.calendar
        countdown = extras.countdown
        clipboard = extras.clipboard
        self.ink = ink
        self.still = still
    }

    private static let gap: CGFloat = 7

    var body: some View {
        GeometryReader { space in
            let column = (space.size.width - 3 * Self.gap) / 4
            VStack(spacing: Self.gap) {
                HStack(spacing: Self.gap) {
                    nextEvent.frame(width: 2 * column + Self.gap)
                    tile(.timer, timerSummary) { symbol(.timer) }
                    tile(.clipboard, clipboardSummary) { symbol(.clipboard) }
                }
                HStack(spacing: Self.gap) {
                    tile(.files, shelf.files.isEmpty ? "None held" : "\(shelf.files.count) held") { symbol(.files) }
                    tile(.convert, convertSummary) { symbol(.convert) }
                    tile(.music, musicSummary) {
                        if let art = player.artwork, track != nil {
                            Image(nsImage: art).resizable().scaledToFill().frame(width: 17, height: 17)
                                .clipShape(.rect(cornerRadius: 4, style: .continuous))
                        } else {
                            symbol(.music)
                        }
                    }
                    .overlay(alignment: .topTrailing) { playButton }
                    tile(.system, "\(stats.cpuText) · \(stats.memoryUsedText) GB") { symbol(.system) }
                }
            }
        }
        .foregroundStyle(ink)
        .padding(9)
    }

    private func tile(_ page: Page, title: String? = nil, trailing: CGFloat = 10, _ summary: String, @ViewBuilder icon: () -> some View) -> some View {
        Button { model.page = page } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    icon()
                    Text(title ?? page.title).font(.system(size: 12, weight: .semibold))
                }
                Text(summary).font(.system(size: 11, weight: .medium).monospacedDigit()).opacity(0.92)
                    .contentTransition(still ? .identity : .opacity)
                    .animation(still ? nil : .smooth(duration: 0.3), value: summary)
            }
            .lineLimit(1)
            .padding(.leading, 10).padding(.trailing, trailing)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(ink.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(still: still, depth: 0.96))
        .accessibilityLabel("\(title ?? page.title), \(summary)")
    }

    private func symbol(_ page: Page) -> some View {
        Image(systemName: page.symbol).font(.system(size: 13, weight: .semibold)).frame(width: 17, height: 17)
    }

    /// The next event, with its Join button when there's a call.
    private var nextEvent: some View {
        let event = calendar.state == .ready ? calendar.events.first : nil
        let summary = switch calendar.state {
        case .notConnected: "Connect to see what's next"
        case .denied: "Access is off"
        case .ready: event?.when(calendar.now) ?? "Nothing coming up"
        }
        return HStack(spacing: 0) {
            tile(.calendar, title: event?.title, trailing: event?.join == nil ? 10 : 80, summary) { symbol(.calendar) }
        }
        .overlay(alignment: .trailing) {
            if let url = event?.join { JoinButton(url: url, ink: ink, still: still).padding(.trailing, 9) }
        }
    }

    private var timerSummary: String {
        switch countdown.state {
        case .idle: "Not running"
        case .running: countdown.text
        case .paused: "\(countdown.text) paused"
        case .finished: "Time's up"
        }
    }

    private var clipboardSummary: String {
        switch clipboard.state {
        case .off: "Off"
        case .needsPermission: "Needs access"
        case .on: clipboard.clips.isEmpty ? "Empty" : "\(clipboard.clips.count) saved"
        }
    }

    /// Pause without leaving Home.
    @ViewBuilder private var playButton: some View {
        if let track {
            Button { player.send(.playPause) } label: {
                Image(systemName: track.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 10, weight: .semibold))
                    .contentTransition(still ? .identity : .symbolEffect(.replace))
                    .frame(width: 24, height: 24).background(ink.opacity(0.16), in: .circle).contentShape(.circle)
            }
            .buttonStyle(PressStyle(still: still))
            .padding(4)
            .accessibilityLabel(track.isPlaying ? "Pause" : "Play")
        }
    }

    private var track: Track? { if case .track(let track) = player.state { track } else { nil } }

    private var musicSummary: String {
        switch player.state {
        case .track(let track): track.title
        case .needsPermission: "Connect"
        case .denied: "Access is off"
        case .closed: "Spotify closed"
        case .notInstalled: "Not installed"
        case .idle: "Nothing playing"
        case .failed: "Not responding"
        case .checking: "Spotify"
        }
    }

    private var convertSummary: String {
        switch converter.phase {
        case .empty: "Drop files"
        case .choosing: "Pick a format"
        case .converting(let progress): "\(progress.number) of \(progress.total) · \(Int((progress.fraction * 100).rounded()))%"
        case .finished(let result): result.saved.isEmpty ? "Needs a look" : "\(result.saved.count) converted"
        }
    }
}
