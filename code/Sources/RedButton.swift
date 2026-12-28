import AppKit
import Combine
import os

/// Quits an app when its red close button is clicked, instead of leaving it running unseen.
///
/// Needs no permission: it notices a click in a window's top-left corner, then watches whether
/// that window really closes. Minimizing never counts. Apps are asked to quit the normal way,
/// never forced, so they can still offer to save.
@MainActor
final class RedButton {
    private static let log = Logger(subsystem: "local.lintel.island", category: "red-button")
    private let settings: AppSettings
    private var monitor: Any?
    private var observer: AnyCancellable?
    private var watching: Set<CGWindowID> = []

    init(settings: AppSettings) {
        self.settings = settings
        observer = settings.$redButtonQuits.sink { [weak self] in self?.listen($0) }
    }

    private func listen(_ on: Bool) {
        if on, monitor == nil, WindowList.isSupported {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let point = CGEvent(source: nil)?.location { self?.clicked(at: point) }
                }
            }
        } else if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    /// `point` is measured from the top left of the main screen.
    func clicked(at point: CGPoint) {
        guard settings.redButtonQuits, let window = WindowList.window(at: point) else { return }
        // Where the red button sits, in both plain and tall title bars.
        let corner = CGRect(x: window.frame.minX + 3, y: window.frame.minY + 3, width: 40, height: 44)
        guard corner.contains(point), !watching.contains(window.id),
              let app = NSRunningApplication(processIdentifier: window.pid), Self.mayQuit(app),
              !settings.redButtonExceptions.contains(app.bundleIdentifier ?? "") else { return }
        watching.insert(window.id)
        let before = Set(WindowList.windows(of: window.pid).filter { $0.state == .shown }.map(\.id))
        Task {
            if await closes(window, before: before) { quit(app) }
            watching.remove(window.id)
        }
    }

    static func mayQuit(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && app.bundleIdentifier != "com.apple.finder" && app != .current
    }

    /// Waits to see whether the window closes, allowing time to answer "Save changes?".
    private func closes(_ window: WindowList.Window, before: Set<CGWindowID>) async -> Bool {
        var deadline = Date().addingTimeInterval(2.5), goneSince: Date?
        let limit = Date().addingTimeInterval(180)
        while Date() < min(deadline, limit) {
            try? await Task.sleep(for: .seconds(0.1))
            let now = WindowList.windows(of: window.pid)
            switch now.first(where: { $0.id == window.id })?.state ?? .gone {
            case .minimized: return false
            case .shown:
                goneSince = nil
                // A question has appeared: keep waiting until shortly after it's answered.
                if now.contains(where: { $0.state == .shown && !before.contains($0.id) }) { deadline = Date().addingTimeInterval(1.5) }
            case .gone:
                // Closing for good, not halfway through an animation.
                if let since = goneSince { if Date().timeIntervalSince(since) > 0.35 { return true } } else { goneSince = Date() }
                deadline = max(deadline, Date().addingTimeInterval(0.6))
            }
        }
        return false
    }

    private func quit(_ app: NSRunningApplication) {
        guard settings.redButtonQuits, !app.isTerminated else { return }
        let others = WindowList.windows(of: app.processIdentifier).filter { $0.state != .gone && $0.isSubstantial }
        guard settings.redButtonAlways || others.isEmpty else { return }
        app.terminate()
        Self.log.notice("asked an app to quit")
        // Some apps miss the first request while they're still closing the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard !app.isTerminated, !WindowList.windows(of: app.processIdentifier).contains(where: { $0.state == .shown && $0.isSubstantial }) else { return }
            app.terminate()
        }
    }
}

/// Where windows are and whether they're shown, minimized or closed. Never reads titles or contents.
enum WindowList {
    enum State { case shown, minimized, gone }
    struct Window {
        let id: CGWindowID
        let pid: pid_t
        let frame: CGRect
        let alpha: Double
        var state: State
        /// Leaves out the tiny or invisible helper windows many apps keep.
        var isSubstantial: Bool { frame.width >= 100 && frame.height >= 60 && alpha > 0.05 }
    }

    // macOS has no public way to tell a minimized window from a closed one without Accessibility
    // access. These are looked up at run time: if they ever disappear, the feature turns itself off.
    private nonisolated(unsafe) static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func function<T>(_ name: String, _ type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }
    private static let connection = function("SLSMainConnectionID", (@convention(c) () -> Int32).self)
    private static let query = function("SLSWindowQueryWindows", (@convention(c) (Int32, CFArray, UInt32) -> Unmanaged<CFTypeRef>?).self)
    private static let results = function("SLSWindowQueryResultCopyWindows", (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?).self)
    private static let advance = function("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self)
    private static let tags = function("SLSWindowIteratorGetTags", (@convention(c) (CFTypeRef) -> UInt64).self)
    private static let attributes = function("SLSWindowIteratorGetAttributes", (@convention(c) (CFTypeRef) -> UInt64).self)
    private static let number = function("SLSWindowIteratorGetWindowID", (@convention(c) (CFTypeRef) -> UInt32).self)

    static var isSupported: Bool {
        connection != nil && query != nil && results != nil && advance != nil && tags != nil && attributes != nil && number != nil
    }

    /// The frontmost ordinary window under a point.
    static func window(at point: CGPoint) -> Window? {
        list([.optionOnScreenOnly, .excludeDesktopElements]).first { $0.frame.contains(point) && $0.isSubstantial }
    }

    static func windows(of pid: pid_t) -> [Window] {
        var found = list(.optionAll).filter { $0.pid == pid }
        let states = states(found.map(\.id))
        for index in found.indices { found[index].state = states[found[index].id] ?? .gone }
        return found
    }

    private static func list(_ options: CGWindowListOption) -> [Window] {
        (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { entry in
            guard entry[kCGWindowLayer as String] as? Int == 0, let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Window(id: id, pid: pid, frame: frame, alpha: entry[kCGWindowAlpha as String] as? Double ?? 1, state: .shown)
        }
    }

    private static func states(_ ids: [CGWindowID]) -> [CGWindowID: State] {
        guard !ids.isEmpty, let connection, let query, let results, let advance, let tags, let attributes, let number,
              let answer = query(connection(), ids.map { NSNumber(value: $0) } as CFArray, UInt32(ids.count))?.takeRetainedValue(),
              let rows = results(answer)?.takeRetainedValue() else { return [:] }
        var states: [CGWindowID: State] = [:]
        while advance(rows) {
            // Shown counts on every desktop, not only the current one.
            states[number(rows)] = attributes(rows) & 2 != 0 ? .shown : tags(rows) & (1 << 60) != 0 ? .minimized : .gone
        }
        return states
    }
}
