import AppKit
import Combine
import CoreAudio
import IOKit.ps
import SwiftUI

/// What the closed island shows either side of the notch.
struct Activity: Equatable {
    let symbol: String
    let text: String
    let color: Color
    /// Width of the black wing on each side.
    let wing: CGFloat
    /// The symbol's own color, when it differs from the text's.
    var tint: Color?
}

/// Picks what the closed island shows: a passing alert first, otherwise the running timer or stopwatch.
@MainActor
final class LiveActivity: ObservableObject {
    @Published private(set) var current: Activity?
    private let countdown: Countdown
    private let stopwatch: Stopwatch
    private var alert: Activity?
    private var alertEnd: DispatchWorkItem?

    init(countdown: Countdown, stopwatch: Stopwatch) {
        self.countdown = countdown
        self.stopwatch = stopwatch
        stopwatch.onChange = { [weak self] in self?.update() }
        countdown.onChange = { [weak self] in self?.update() }
        countdown.onFinish = { [weak self] in self?.timeIsUp() }
    }

    func show(_ activity: Activity, for seconds: TimeInterval) {
        alertEnd?.cancel()
        alert = activity
        update()
        let end = DispatchWorkItem { [weak self] in self?.alert = nil; self?.update() }
        alertEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: end)
    }

    func headphones(_ name: String) {
        let lower = name.lowercased()
        let symbol = lower.contains("airpods max") ? "airpods.max" : lower.contains("airpods pro") ? "airpods.pro"
            : lower.contains("airpods") ? "airpods" : lower.contains("beats") ? "beats.headphones" : "headphones"
        let width = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)]).width
        show(Activity(symbol: symbol, text: name, color: .white, wing: min(max(width + 22, 64), 130)), for: 3.5)
    }

    func lowBattery(_ percent: Int) {
        show(Activity(symbol: "battery.25percent", text: "\(percent)% left", color: Color(red: 1, green: 0.42, blue: 0.36), wing: 76), for: 6)
    }

    private func timeIsUp() {
        show(Activity(symbol: "bell.fill", text: countdown.finishedTitle, color: Color(red: 1, green: 0.72, blue: 0.3), wing: countdown.focus == nil ? 80 : 92), for: 10)
        for beat in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(beat) * 1.1) { [countdown] in
                // Silent as soon as it's dismissed.
                if countdown.state == .finished { NSSound(named: "Glass")?.play() }
            }
        }
    }

    private func update() {
        var next = alert
        if alert?.symbol == "bell.fill", countdown.state != .finished { alert = nil; next = nil }
        if next == nil, countdown.isActive {
            let paused = if case .paused = countdown.state { true } else { false }
            next = Activity(symbol: paused ? "pause.fill" : "stopwatch.fill", text: countdown.text, color: .white, wing: countdown.left >= 3600 ? 72 : 58)
        }
        if next == nil, stopwatch.isRunning {
            next = Activity(symbol: "stopwatch", text: Stopwatch.short(stopwatch.elapsed()), color: .white, wing: stopwatch.elapsed() >= 3600 ? 72 : 58)
        }
        if next != current { current = next }
    }
}

/// Reports wireless headphones as they become the sound output. Needs no permission.
@MainActor
final class HeadphoneMonitor {
    private let onConnect: (String) -> Void
    private var device = AudioObjectID(kAudioObjectUnknown)

    init(onConnect: @escaping (String) -> Void) {
        self.onConnect = onConnect
        device = Self.output()
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &address, { _, _, _, context in
            let address = UInt(bitPattern: context)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let context = UnsafeRawPointer(bitPattern: address) else { return }
                    Unmanaged<HeadphoneMonitor>.fromOpaque(context).takeUnretainedValue().changed()
                }
            }
            return noErr
        }, Unmanaged.passUnretained(self).toOpaque())  // Lives as long as the app.
    }

    private func changed() {
        let now = Self.output()
        guard now != device else { return }
        device = now
        if Self.isWireless(now), let name = Self.name(now) { onConnect(name) }
    }

    private nonisolated static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func output() -> AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(4), address = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    private static func isWireless(_ id: AudioObjectID) -> Bool {
        var type = UInt32(0), size = UInt32(4), address = address(kAudioDevicePropertyTransportType)
        AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type)
        return type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE
    }

    nonisolated static func name(_ id: AudioObjectID) -> String? {
        var name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), address = address(kAudioObjectPropertyName)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}

/// Warns once at 20% and once at 10%, only while running on battery.
@MainActor
final class BatteryMonitor {
    typealias Reading = (percent: Int, onBattery: Bool)
    private let read: () -> Reading?
    private let onLow: (Int) -> Void
    private var lastWarning = 101

    init(read: @escaping () -> Reading? = BatteryMonitor.system, onLow: @escaping (Int) -> Void) {
        self.read = read
        self.onLow = onLow
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue().check() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {  // Lives as long as the app.
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        check()
    }

    func check() {
        guard let now = read() else { return }
        guard now.onBattery else { lastWarning = 101; return }
        guard let level = [10, 20].first(where: { now.percent <= $0 }), level < lastWarning else { return }
        lastWarning = level
        onLow(now.percent)
    }

    nonisolated static func system() -> Reading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let percent = details[kIOPSCurrentCapacityKey] as? Int else { continue }
            return (percent, details[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return nil
    }
}

/// Everything beyond the original sections, passed around together.
@MainActor
final class Extras {
    let calendar: CalendarFeed
    let composer: EventComposer
    let countdown: Countdown
    let clipboard: ClipboardHistory
    let activity: LiveActivity
    let stopwatch = Stopwatch()
    let sound = AudioDevices()
    let lyrics: Lyrics
    let mac = MacInfo()
    let mirror = Mirror()
    let notes: Notes

    init(calendar: CalendarFeed? = nil, clipboard: ClipboardHistory? = nil, lyrics: Lyrics? = nil, notes: Notes? = nil) {
        let feed = calendar ?? CalendarFeed()
        self.calendar = feed
        composer = EventComposer(feed: feed)
        self.clipboard = clipboard ?? ClipboardHistory()
        self.notes = notes ?? Notes()
        countdown = Countdown()
        self.lyrics = lyrics ?? Lyrics()
        activity = LiveActivity(countdown: countdown, stopwatch: stopwatch)
    }
}
