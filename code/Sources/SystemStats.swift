import Combine
import Darwin
import Foundation

/// CPU and memory use, read every 2 seconds and only while an island is open.
@MainActor
class SystemStats: ObservableObject {
    /// 0...1 across all cores; nil until there are two readings to compare.
    @Published var cpu: Double?
    @Published var memoryUsed: UInt64 = 0
    /// The three parts that make up `memoryUsed`.
    private(set) var memoryApps: UInt64 = 0
    private(set) var memoryWired: UInt64 = 0
    private(set) var memoryCompressed: UInt64 = 0
    let apps = AppMemory()
    let memoryTotal = ProcessInfo.processInfo.physicalMemory

    private struct Ticks { let busy: UInt32, idle: UInt32 }
    private let host = mach_host_self()
    private var previous: Ticks?
    private var viewers = 0
    private var timer: Timer?

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        cpu = nil
        previous = nil
        sample()
        // CPU use needs a short first interval; after that it's every 2 seconds.
        let timer = Timer(fire: Date().addingTimeInterval(0.5), interval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    private func sample() {
        if let memory = readMemory() {
            (memoryApps, memoryWired, memoryCompressed) = memory
            memoryUsed = memory.apps + memory.wired + memory.compressed
        }
        guard let now = readTicks() else { return }
        if let previous {
            // Wrapping subtraction: the kernel's counters are 32-bit and roll over.
            let busy = Double(now.busy &- previous.busy), idle = Double(now.idle &- previous.idle)
            if busy + idle > 0 { cpu = busy / (busy + idle) }
        }
        previous = now
    }

    private func readTicks() -> Ticks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks  // user, system, idle, nice
        return Ticks(busy: ticks.0 &+ ticks.1 &+ ticks.3, idle: ticks.2)
    }

    /// The same sum as Activity Monitor's "Memory Used": app memory + wired + compressed.
    private func readMemory() -> (apps: UInt64, wired: UInt64, compressed: UInt64)? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let app = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        let size = UInt64(pageSize)
        return (app * size, UInt64(info.wire_count) * size, UInt64(info.compressor_page_count) * size)
    }
}
