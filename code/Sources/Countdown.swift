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
    private(set) var length: TimeInterval = 0
    var onChange: () -> Void = {}
    var onFinish: () -> Void = {}
    private var timer: Timer?

    var isActive: Bool { switch state { case .running, .paused: true; default: false } }
    var fraction: Double { length > 0 ? min(max(left / length, 0), 1) : 0 }

    func start(_ seconds: TimeInterval) {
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
