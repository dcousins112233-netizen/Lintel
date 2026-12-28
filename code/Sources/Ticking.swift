import SwiftUI

/// Redraws its content a few times a second while on, and nothing around it. TimelineView kept the
/// whole island laying itself out without a pause, however slow the schedule.
struct Ticking<Content: View>: View {
    let isOn: Bool
    @ObservedObject private var beat: Beat
    private let content: () -> Content

    init(isOn: Bool, every seconds: Double = 0.25, @ViewBuilder content: @escaping () -> Content) {
        self.isOn = isOn
        beat = seconds < 0.25 ? .fast : .steady
        self.content = content
    }

    var body: some View {
        content()
            .onAppear { if isOn { beat.begin() } }
            .onChange(of: isOn) { _, on in if on { beat.begin() } else { beat.end() } }
            .onDisappear { if isOn { beat.end() } }
    }
}

/// Shared timers that run only while something needs them.
@MainActor
final class Beat: ObservableObject {
    static let steady = Beat(0.25), fast = Beat(0.1)
    private let interval: Double
    @Published private var count = 0
    private var users = 0
    private var timer: Timer?

    init(_ interval: Double) { self.interval = interval }

    func begin() {
        users += 1
        guard timer == nil else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.count += 1 } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        users = max(0, users - 1)
        if users == 0 { timer?.invalidate(); timer = nil }
    }
}
