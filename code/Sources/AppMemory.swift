import AppKit
import Combine
import Darwin

struct AppUsage: Identifiable, Equatable {
    /// The app's path, or a name for grouped background processes.
    let id: String
    let name: String
    /// What it holds in RAM now.
    var ram: UInt64
    /// Everything it has asked for, including memory macOS has compressed or moved to disk.
    var full: UInt64
    var processes: Int
}

/// Which apps are using memory. Reads every 2 seconds, only while the System page is showing.
@MainActor
class AppMemory: ObservableObject {
    @Published var apps: [AppUsage] = []
    /// Lists each app's full amount instead of only what's in RAM.
    @Published var showsFull = false
    private(set) var icons: [String: NSImage] = [:]

    private let queue = DispatchQueue(label: "local.lintel.memory", qos: .utility)
    private var viewers = 0
    private var timer: Timer?
    private var reading = false

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    func icon(for app: AppUsage) -> NSImage? {
        guard app.id.hasSuffix(".app") else { return nil }
        if let icon = icons[app.id] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: app.id)
        icons[app.id] = icon
        return icon
    }

    private func refresh() {
        guard !reading else { return }
        reading = true
        queue.async {
            let apps = Self.read()
            DispatchQueue.main.async {
                self.reading = false
                self.apps = apps
            }
        }
    }

    // MARK: Reading

    /// Biggest first, by whichever figure is showing.
    var ranked: [AppUsage] { showsFull ? apps.sorted { $0.full > $1.full } : apps }
    func bytes(_ app: AppUsage) -> UInt64 { showsFull ? app.full : app.ram }

    nonisolated static func read() -> [AppUsage] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var groups: [String: AppUsage] = [:]
        for pid in pids.prefix(Int(max(count, 0))) where pid > 0 {
            // macOS only lets an app measure processes run by the same user.
            guard let (ram, full) = usage(pid) else { continue }
            let (id, name) = owner(of: pid)
            groups[id, default: AppUsage(id: id, name: name, ram: 0, full: 0, processes: 0)].ram += ram
            groups[id]?.full += full
            groups[id]?.processes += 1
        }
        return groups.values.sorted { $0.ram > $1.ram }
    }

    /// `full` is Activity Monitor's Memory column, which includes compressed memory and memory on disk.
    /// The resident size leaves those out but adds files and code shared with other apps.
    /// What an app really holds in RAM can't be more than either, so `ram` is the smaller.
    private nonisolated static func usage(_ pid: pid_t) -> (ram: UInt64, full: UInt64)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? (min(info.ri_resident_size, info.ri_phys_footprint), info.ri_phys_footprint) : nil
    }

    /// Helpers count towards their app: Safari's web pages belong to Safari.
    private nonisolated static func owner(of pid: pid_t) -> (id: String, name: String) {
        let parent = responsible?(pid) ?? pid
        for candidate in [parent > 0 ? parent : pid, pid] {
            guard let path = path(candidate) else { continue }
            if let range = path.range(of: ".app/") {
                let app = String(path[..<range.lowerBound]) + ".app"
                return (app, URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent)
            }
        }
        guard let path = path(pid) else { return ("macOS", "macOS services") }
        if ["/System/", "/usr/", "/Library/Apple/", "/bin/", "/sbin/"].contains(where: path.hasPrefix) { return ("macOS", "macOS services") }
        let name = URL(fileURLWithPath: path).lastPathComponent
        return (name, name)
    }

    private nonisolated static func path(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    /// How macOS itself links helpers to apps. Undocumented, so looked up at run time: if it
    /// ever disappears, helpers are simply listed on their own.
    private nonisolated static let responsible: (@convention(c) (pid_t) -> pid_t)? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
    }()
}
