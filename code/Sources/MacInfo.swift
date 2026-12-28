import Combine
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Battery, disk, network and running time. Reads every 2 seconds, only while the System page shows them.
@MainActor
final class MacInfo: ObservableObject {
    struct Battery: Equatable, Sendable { var percent: Int; var charging: Bool; var plugged: Bool; var minutes: Int?; var health: Int?; var cycles: Int? }
    struct Reading: Equatable, Sendable {
        var battery: Battery?
        var diskFree: Int64 = 0, diskTotal: Int64 = 0
        var started = Date()
        var received: UInt64 = 0, sent: UInt64 = 0
    }
    @Published private(set) var reading = Reading()
    /// Bytes a second. nil until there are two readings to compare.
    @Published private(set) var speed: (down: Double, up: Double)?
    /// Stops the Mac and its screen from sleeping. Ends when Lintel quits.
    @Published private(set) var isKeptAwake = false
    /// Which half of the System page's list is showing.
    @Published var isShown = false

    private var assertion = IOPMAssertionID(0)
    private var viewers = 0
    private var timer: Timer?
    private var last: (Date, Reading)?

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        last = nil
        speed = nil
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    func toggleAwake() {
        if isKeptAwake {
            IOPMAssertionRelease(assertion)
            isKeptAwake = false
        } else {
            isKeptAwake = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                      "Keep Awake is on in Lintel" as CFString, &assertion) == kIOReturnSuccess
        }
    }

    private func refresh() {
        Task {
            let new = await Task.detached(priority: .utility) { Self.read() }.value, now = Date()
            if let (then, old) = last, case let gap = now.timeIntervalSince(then), gap > 0.5 {
                // A connection that went away takes its count with it.
                func rate(_ a: UInt64, _ b: UInt64) -> Double { b >= a ? Double(b - a) / gap : 0 }
                speed = (rate(old.received, new.received), rate(old.sent, new.sent))
            }
            last = (now, new)
            reading = new
        }
    }

    // MARK: Reading

    nonisolated static func read() -> Reading {
        var reading = Reading()
        reading.battery = battery()
        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            reading.diskFree = values.volumeAvailableCapacityForImportantUsage ?? 0
            reading.diskTotal = Int64(values.volumeTotalCapacity ?? 0)
        }
        var boot = timeval(), size = MemoryLayout<timeval>.stride
        if sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 { reading.started = Date(timeIntervalSince1970: Double(boot.tv_sec)) }
        (reading.received, reading.sent) = traffic()
        return reading
    }

    private nonisolated static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              let details = sources.lazy.compactMap({ IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] })
                .first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }),
              let percent = details[kIOPSCurrentCapacityKey] as? Int else { return nil }
        let charging = details[kIOPSIsChargingKey] as? Bool ?? false
        let minutes = details[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
        var battery = Battery(percent: percent, charging: charging, plugged: details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                              minutes: minutes.flatMap { $0 > 0 ? $0 : nil })
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return battery }
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() }
        // Newer Macs keep some of these one level down.
        let inner = value("BatteryData") as? [String: Any]
        func number(_ key: String) -> Int? { value(key) as? Int ?? inner?[key] as? Int }
        battery.cycles = number("CycleCount")
        if let design = number("DesignCapacity"), design > 0, let full = number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity") {
            battery.health = min(100, Int((Double(full) / Double(design) * 100).rounded()))
        }
        return battery
    }

    /// Bytes in and out of the Mac's real network connections since it started.
    private nonisolated static func traffic() -> (UInt64, UInt64) {
        var request: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], length = 0
        guard sysctl(&request, 6, nil, &length, nil, 0) == 0, length > 0 else { return (0, 0) }
        length += 4096  // Room for a connection that appears in between.
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&request, 6, &buffer, &length, nil, 0) == 0 else { return (0, 0) }
        var received: UInt64 = 0, sent: UInt64 = 0, offset = 0
        buffer.withUnsafeBytes { bytes in
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    // Wi-Fi and Ethernet only: a VPN's traffic also passes through these, and would count twice.
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil, strncmp(name, "en", 2) == 0 {
                        received += message.ifm_data.ifi_ibytes
                        sent += message.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (received, sent)
    }
}
