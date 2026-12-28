import AppKit
import SwiftUI

/// A symbol, a heading, a line of explanation and sometimes a button.
struct EmptyPage: View {
    let symbol: String
    let title: String
    let detail: String
    let ink: Color
    let still: Bool
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 25, weight: .semibold)).frame(width: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12, weight: .medium)).opacity(0.85).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let button { PillButton(title: button, ink: ink, still: still, wide: false, action: action).fixedSize() }
        }
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity)
    }
}

enum PrivacySettings {
    static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
}

// MARK: Calendar

struct CalendarView: View {
    @ObservedObject var feed: CalendarFeed
    @ObservedObject var composer: EventComposer
    let ink: Color
    let still: Bool

    var body: some View {
        Group {
            switch feed.state {
            case .notConnected:
                EmptyPage(symbol: "calendar", title: "See what's next", detail: "Shows your Calendar events, and adds new ones you type and confirm.",
                          ink: ink, still: still, button: "Connect", action: feed.connect)
            case .denied:
                EmptyPage(symbol: "calendar", title: "Calendar access is off", detail: "Turn on full access for Lintel to see your events.",
                          ink: ink, still: still, button: "Open Settings") { PrivacySettings.open("Privacy_Calendars") }
            case .ready: ready
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var ready: some View {
        VStack(spacing: 7) {
            entry
            ZStack {
                if composer.isWriting { preview.transition(.opacity) }
                else if let event = composer.added { confirmation(event).transition(.opacity) }
                else if feed.events.isEmpty {
                    Text("Nothing in the next 7 days").font(.system(size: 12, weight: .medium)).opacity(0.85).transition(.opacity)
                } else { list.transition(.opacity) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding([.horizontal, .top], 10)
        .animation(still ? .easeOut(duration: 0.12) : .smooth(duration: 0.25), value: composer.isWriting)
        .animation(still ? .easeOut(duration: 0.12) : .smooth(duration: 0.25), value: composer.added)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 5) { ForEach(feed.events) { row($0) } }
                .padding(.bottom, 10)
                .animation(still ? nil : .smooth(duration: 0.3), value: feed.events)
        }
        .scrollIndicators(.never)
    }

    // MARK: Adding by typing

    private var entry: some View {
        HStack(spacing: 7) {
            Image(systemName: "plus").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
            TextField("", text: $composer.text, prompt: Text("Add an event: gym monday 7am").foregroundStyle(ink.opacity(0.85)))
                .textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
                .onExitCommand { composer.clear() }
                .accessibilityLabel("New event")
            if composer.isWriting {
                Button { composer.clear() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).frame(width: 20, height: 20).contentShape(.rect) }
                    .buttonStyle(PressStyle(still: still)).accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 11).padding(.trailing, 6).frame(height: 30)
        .background(ink.opacity(0.1), in: .capsule)
    }

    /// What Lintel understood. Nothing is saved until Add is clicked.
    @ViewBuilder private var preview: some View {
        if let draft = composer.draft {
            card("calendar.badge.plus", draft.title, draft.when,
                 composer.problem ?? [draft.location, feed.destination.map { "In your \($0) calendar" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                 "Add", composer.add)
        } else {
            Text("Add a day or time, like \u{201C}tomorrow at 3pm\u{201D}").font(.system(size: 12, weight: .medium)).opacity(0.85)
        }
    }

    private func confirmation(_ event: EventDraft) -> some View {
        card("checkmark.circle.fill", "Added \(event.title)", event.when, composer.problem ?? "", "Undo", composer.undo)
    }

    private func card(_ symbol: String, _ title: String, _ when: String, _ note: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold)).contentTransition(still ? .identity : .opacity)
                Text(when).font(.system(size: 12, weight: .medium).monospacedDigit()).contentTransition(still ? .identity : .numericText())
                if !note.isEmpty { Text(note).font(.system(size: 11, weight: .medium)).opacity(0.92) }
            }
            .lineLimit(1)
            .animation(still ? nil : .smooth(duration: 0.25), value: title + when)
            Spacer(minLength: 4)
            PillButton(title: button, ink: ink, still: still, wide: false, action: action).fixedSize()
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ink.opacity(0.06), in: .rect(cornerRadius: 13, style: .continuous))
        .padding(.bottom, 10)
    }

    private func row(_ event: CalendarEvent) -> some View {
        HStack(spacing: 9) {
            Capsule().fill(Color(nsColor: event.color)).frame(width: 4, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: 12.5, weight: .semibold))
                Text(event.when(feed.now)).font(.system(size: 11, weight: .medium).monospacedDigit()).opacity(0.92)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if let url = event.join { JoinButton(url: url, ink: ink, still: still) }
        }
        .padding(.horizontal, 9).frame(height: 38)
        .background(ink.opacity(0.06), in: .rect(cornerRadius: 11, style: .continuous))
    }
}

struct JoinButton: View {
    let url: URL
    let ink: Color
    let still: Bool

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Label("Join", systemImage: "video.fill").font(.system(size: 11.5, weight: .semibold)).labelStyle(.titleAndIcon)
                .padding(.horizontal, 10).frame(height: 24)
                .background(ink.opacity(0.12), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(PressStyle(still: still))
        .help(url.host() ?? "")
    }
}

// MARK: Timer

struct TimerView: View {
    @ObservedObject var countdown: Countdown
    let ink: Color
    let still: Bool

    var body: some View {
        ZStack {
            switch countdown.state {
            case .idle: setup.transition(.opacity)
            case .running, .paused: running.transition(.opacity)
            case .finished: finished.transition(.opacity)
            }
        }
        .foregroundStyle(ink)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(still ? .easeOut(duration: 0.15) : .smooth(duration: 0.3), value: countdown.isActive)
    }

    private var setup: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                round("minus", "One minute less") { countdown.minutes = max(1, countdown.minutes - 1) }
                Text("\(countdown.minutes) min").font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .contentTransition(still ? .identity : .numericText(value: Double(countdown.minutes)))
                    .animation(still ? nil : .spring(duration: 0.3), value: countdown.minutes)
                    .frame(width: 120)
                round("plus", "One minute more") { countdown.minutes = min(600, countdown.minutes + 1) }
                Spacer(minLength: 0)
                PillButton(title: "Start", ink: ink, still: still, wide: false, height: 34) { countdown.start(Double(countdown.minutes) * 60) }
            }
            HStack(spacing: 6) {
                ForEach([1, 5, 15, 25, 45, 60], id: \.self) { minutes in
                    PillButton(title: "\(minutes)m", ink: ink, still: still, wide: true, height: 28) { countdown.start(Double(minutes) * 60) }
                        .accessibilityLabel("Start \(minutes) minute timer")
                }
            }
        }
    }

    private var isPaused: Bool { if case .paused = countdown.state { true } else { false } }

    private var running: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(ink.opacity(0.2), lineWidth: 7)
                Circle().trim(from: 0, to: countdown.fraction)
                    .stroke(ink, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(still ? nil : .linear(duration: 1), value: countdown.fraction)
                Image(systemName: isPaused ? "pause.fill" : "stopwatch.fill").font(.system(size: 20, weight: .semibold))
                    .contentTransition(still ? .identity : .symbolEffect(.replace))
            }
            .frame(width: 78, height: 78)
            VStack(alignment: .leading, spacing: 8) {
                Text(countdown.text).font(.system(size: 30, weight: .semibold).monospacedDigit())
                    .contentTransition(still ? .identity : .numericText(countsDown: true))
                    .animation(still ? nil : .smooth(duration: 0.3), value: countdown.text)
                HStack(spacing: 6) {
                    PillButton(title: isPaused ? "Resume" : "Pause", ink: ink, still: still, wide: false, action: countdown.toggle)
                    PillButton(title: "+1 min", ink: ink, still: still, wide: false) { countdown.add(60) }
                    PillButton(title: "Cancel", ink: ink, still: still, wide: false, action: countdown.cancel)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
    }

    private var finished: some View {
        HStack(spacing: 14) {
            Image(systemName: "bell.fill").font(.system(size: 26, weight: .semibold))
            Text("Time's up").font(.system(size: 20, weight: .semibold))
            Spacer(minLength: 0)
            PillButton(title: "Again", ink: ink, still: still, wide: false) { countdown.start(countdown.length) }
            PillButton(title: "Done", ink: ink, still: still, wide: false, action: countdown.cancel)
        }
        .padding(.horizontal, 8)
    }

    private func round(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .bold))
                .frame(width: 34, height: 34).background(ink.opacity(0.12), in: .circle).contentShape(.circle)
        }
        .buttonStyle(PressStyle(still: still))
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }
}

// MARK: Clipboard

struct ClipboardView: View {
    @ObservedObject var history: ClipboardHistory
    let ink: Color
    let still: Bool

    var body: some View {
        Group {
            switch history.state {
            case .off:
                EmptyPage(symbol: "doc.on.clipboard", title: "Keep your last \(ClipboardHistory.limit) copies",
                          detail: "They stay on this Mac and clear after an hour, when it locks, or when Lintel quits. Copies marked private by password managers are skipped.",
                          ink: ink, still: still, button: "Turn On", action: history.turnOn)
            case .needsPermission:
                EmptyPage(symbol: "doc.on.clipboard", title: "macOS is asking every time",
                          detail: "In Privacy & Security, let Lintel always paste from other apps, then try again.",
                          ink: ink, still: still, button: "Open Settings") { PrivacySettings.open("Privacy_Pasteboard") }
            case .on where history.clips.isEmpty:
                EmptyPage(symbol: "doc.on.clipboard", title: "Nothing copied yet", detail: "Copy something and it'll appear here.", ink: ink, still: still)
            case .on: list
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Picks up a permission that was changed in System Settings.
        .onAppear { if history.state == .needsPermission { history.watch() } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Copied").font(.system(size: 13, weight: .semibold))
                Text("Click one to copy it again").font(.system(size: 11.5, weight: .medium)).opacity(0.85)
                Spacer(minLength: 0)
                PillButton(title: "Clear All", ink: ink, still: still, wide: false, height: 24, action: history.clear)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(history.clips) { clip in
                        cell(clip).transition(still ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
                    }
                }
                .animation(still ? .easeOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.15), value: history.clips.map(\.id))
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func cell(_ clip: Clip) -> some View {
        let done = history.justCopied == clip.id
        return Button { history.copy(clip) } label: {
            Group {
                if done {
                    Label("Copied", systemImage: "checkmark").font(.system(size: 12, weight: .semibold))
                } else {
                    switch clip.preview {
                    case .text(let text):
                        Text(text).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.leading)
                            .padding(.trailing, 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    case .image(let image):
                        Image(nsImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 5)).padding(.trailing, 12)
                    case .files(let urls):
                        VStack(spacing: 3) {
                            Image(systemName: urls.count == 1 ? "doc.fill" : "doc.on.doc.fill").font(.system(size: 20))
                            Text(clip.label).font(.system(size: 10.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }
            .padding(8)
            .frame(width: 122).frame(maxHeight: .infinity)
            .background(ink.opacity(0.06), in: .rect(cornerRadius: 11, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(still: still, depth: 0.95))
        .accessibilityLabel("Copy \(clip.label.prefix(80))")
        .overlay(alignment: .topTrailing) {
            Button { history.remove(clip.id) } label: {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .heavy))
                    .frame(width: 18, height: 18).background(ink.opacity(0.14), in: .circle).contentShape(.circle)
            }
            .buttonStyle(PressStyle(still: still))
            .padding(4)
            .accessibilityLabel("Forget this copy")
        }
    }
}

// MARK: Closed island

/// The symbol and text either side of the notch while the island is closed.
struct WingView: View {
    @ObservedObject var activity: LiveActivity
    let wing: CGFloat
    let still: Bool

    var body: some View {
        HStack(spacing: 0) {
            if let current = activity.current {
                Image(systemName: current.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(current.color)
                    .contentTransition(still ? .identity : .symbolEffect(.replace))
                    .frame(width: wing)
                Spacer(minLength: 0)
                Text(current.text).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(current.color)
                    .contentTransition(still ? .identity : .numericText(countsDown: true))
                    .animation(still ? nil : .smooth(duration: 0.25), value: current.text)
                    .lineLimit(1).padding(.trailing, 6)
                    .frame(width: wing)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
