import AppKit
import Combine

/// One countdown timer. Based on the clock, so it stays right even if the Mac sleeps.
@MainActor
final class Countdown: ObservableObject {
    enum State: Equatable { case idle, running(until: Date), paused(left: TimeInterval), finished }
    @Published private(set) var state = State.idle
    @Published private(set) var left: TimeInterval = 0
    /// What the − and + buttons set, in minutes.
    @Published var minutes = 10
    enum Mode: Hashable { case timer, focus, stopwatch }
    @Published var mode = Mode.timer
    /// Focus sessions: 25 minutes of work, then 5 of rest, with a longer rest after every fourth.
    enum Focus: Equatable { case work(Int), rest(Int) }
    @Published private(set) var focus: Focus?
    private(set) var length: TimeInterval = 0
    var onChange: () -> Void = {}
    var onFinish: () -> Void = {}
    private var timer: Timer?

    var isActive: Bool { switch state { case .running, .paused: true; default: false } }
    var fraction: Double { length > 0 ? min(max(left / length, 0), 1) : 0 }

    func start(_ seconds: TimeInterval) {
        focus = nil
        begin(seconds)
    }

    func startFocus(_ next: Focus = .work(1)) {
        focus = next
        begin(Self.length(of: next))
    }

    static func length(of focus: Focus) -> TimeInterval {
        switch focus {
        case .work: 25 * 60
        case .rest(let number): number % 4 == 0 ? 15 * 60 : 5 * 60
        }
    }

    /// What follows the session that just ended.
    var nextFocus: Focus? {
        switch focus {
        case .work(let number): .rest(number)
        case .rest(let number): .work(number + 1)
        case nil: nil
        }
    }

    var finishedTitle: String {
        switch focus {
        case .work: "Take a break"
        case .rest: "Break's over"
        case nil: "Time's up"
        }
    }

    private func begin(_ seconds: TimeInterval) {
        length = seconds
        left = seconds
        state = .running(until: Date().addingTimeInterval(seconds))
        schedule()
        onChange()
    }

    func toggle() {
        switch state {
        case .running(let end):
            left = max(0, end.timeIntervalSinceNow)
            timer?.invalidate()
            state = .paused(left: left)
        case .paused(let left):
            state = .running(until: Date().addingTimeInterval(left))
            schedule()
        default: return
        }
        onChange()
    }

    func add(_ seconds: TimeInterval) {
        switch state {
        case .running(let end): state = .running(until: end.addingTimeInterval(seconds)); left = end.timeIntervalSinceNow + seconds; schedule()
        case .paused(let now): left = now + seconds; state = .paused(left: left)
        default: return
        }
        length = max(length, left)
        onChange()
    }

    func cancel() {
        timer?.invalidate()
        state = .idle
        focus = nil
        left = 0
        onChange()
    }

    /// Wakes exactly when the displayed second changes, rather than checking constantly.
    private func schedule() {
        timer?.invalidate()
        guard case .running(let end) = state else { return }
        let remaining = max(0, end.timeIntervalSinceNow)
        let step = remaining - (remaining.rounded(.up) - 1)
        let timer = Timer(timeInterval: max(step, 0.01) + 0.002, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard case .running(let end) = state else { return }
        left = max(0, end.timeIntervalSinceNow)
        if left > 0 {
            schedule()
            onChange()
        } else {
            state = .finished
            onChange()
            onFinish()
        }
    }

    var text: String { Self.text(left) }

    static func text(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
                             : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Counts up, with laps. Based on the clock, so it stays right even if the Mac sleeps.
@MainActor
final class Stopwatch: ObservableObject {
    @Published private(set) var laps: [TimeInterval] = []
    /// Changes once a second while running, for anything that shows whole seconds.
    @Published private(set) var ticks = 0
    @Published private(set) var startedAt: Date?
    private var before: TimeInterval = 0
    private var timer: Timer?
    var onChange: () -> Void = {}

    var isRunning: Bool { startedAt != nil }
    var isEmpty: Bool { !isRunning && before == 0 }
    func elapsed(at now: Date = Date()) -> TimeInterval { before + (startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0) }

    func toggle() {
        if isRunning {
            before = elapsed()
            startedAt = nil
            timer?.invalidate()
        } else {
            startedAt = Date()
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.ticks += 1; self?.onChange() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        onChange()
    }

    /// Records the time since the last lap.
    func lap() { if isRunning { laps.append(elapsed() - laps.reduce(0, +)) } }

    func reset() {
        timer?.invalidate()
        startedAt = nil
        before = 0
        laps = []
        onChange()
    }

    static func short(_ seconds: TimeInterval) -> String { Countdown.text(seconds.rounded(.down)) }
    static func precise(_ seconds: TimeInterval) -> String {
        let hundredths = Int(seconds * 100)
        return short(Double(hundredths / 100)) + String(format: ".%02d", hundredths % 100)
    }
}
