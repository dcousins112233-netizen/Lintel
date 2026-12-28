import Combine
import CoreAudio
import AudioToolbox
import Foundation

struct AudioDevice: Identifiable, Equatable, Sendable {
    let id: AudioObjectID
    let name: String
    let symbol: String
}

/// The microphones and speakers macOS can use, and which are in use. Reads once a second, only
/// while Home or the Sound page is showing. Never listens to the microphone, so it needs no permission.
@MainActor
final class AudioDevices: ObservableObject {
    enum Side: Sendable { case input, output }
    struct Reading: Equatable, Sendable {
        var devices: [AudioDevice] = []
        var current = AudioObjectID(kAudioObjectUnknown)
        /// nil when the device has no volume, or no mute switch, of its own.
        var volume: Double?
        var muted: Bool?
    }

    @Published private(set) var input = Reading()
    @Published private(set) var output = Reading()

    private let queue = DispatchQueue(label: "local.lintel.sound", qos: .userInitiated)
    private var viewers = 0
    private var timer: Timer?
    /// Goes up with every change made here, so an older reading can't undo it on screen.
    private var changes = 0

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil }
    }

    func reading(_ side: Side) -> Reading { side == .input ? input : output }

    func use(_ device: AudioDevice, for side: Side) {
        change(side) { $0.current = device.id } on: { Self.setDefault(device.id, side) }
    }

    func setVolume(_ value: Double, for side: Side) {
        let device = reading(side).current, wasMuted = reading(side).muted == true
        change(side) { $0.volume = value; if wasMuted { $0.muted = false } } on: {
            Self.set(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, side, Float32(value))
            if wasMuted { Self.set(device, kAudioDevicePropertyMute, side, UInt32(0)) }
        }
    }

    func toggleMute(_ side: Side) {
        guard let muted = reading(side).muted else { return }
        setMuted(!muted, reading(side).current, side)
    }

    func setMuted(_ muted: Bool, _ device: AudioObjectID, _ side: Side) {
        change(side) { $0.muted = muted } on: { Self.set(device, kAudioDevicePropertyMute, side, UInt32(muted ? 1 : 0)) }
    }

    /// Shows a change at once, makes it in the background, then checks what really happened.
    private func change(_ side: Side, _ show: (inout Reading) -> Void, on work: @escaping @Sendable () -> Void) {
        changes += 1
        if side == .input { show(&input) } else { show(&output) }
        queue.async(execute: work)
        let mine = changes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if self?.changes == mine { self?.refresh() } }
    }

    func refresh() {
        let mine = changes
        queue.async {
            let input = Self.read(.input), output = Self.read(.output)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.changes == mine else { return }
                    if self.input != input { self.input = input }
                    if self.output != output { self.output = output }
                }
            }
        }
    }

    // MARK: Core Audio

    private nonisolated static let system = AudioObjectID(kAudioObjectSystemObject)

    private nonisolated static func address(_ selector: AudioObjectPropertySelector, _ side: Side? = nil) -> AudioObjectPropertyAddress {
        let scope = side.map { $0 == .input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput } ?? kAudioObjectPropertyScopeGlobal
        return AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private nonisolated static func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ side: Side? = nil, _ initial: T) -> T? {
        var value = initial, size = UInt32(MemoryLayout<T>.size), address = address(selector, side)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private nonisolated static func canSet(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ side: Side) -> Bool {
        var address = address(selector, side), settable = DarwinBoolean(false)
        return AudioObjectHasProperty(object, &address) && AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
    }

    private nonisolated static func set<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ side: Side?, _ value: T) {
        var value = value, address = address(selector, side)
        AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }

    nonisolated static func setDefault(_ device: AudioObjectID, _ side: Side) {
        set(system, side == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, nil, device)
    }

    nonisolated static func read(_ side: Side) -> Reading {
        var list = address(kAudioHardwarePropertyDevices), size = UInt32(0)
        AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size)
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard !ids.isEmpty, AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return Reading() }
        var reading = Reading()
        reading.devices = ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).compactMap { id in
            guard get(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, side, UInt32(0)) == 1,
                  get(id, kAudioDevicePropertyIsHidden, nil, UInt32(0)) != 1, let name = HeadphoneMonitor.name(id) else { return nil }
            return AudioDevice(id: id, name: name, symbol: symbol(name, get(id, kAudioDevicePropertyTransportType, nil, UInt32(0)) ?? 0, side))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        reading.current = get(system, side == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, nil, AudioObjectID(0)) ?? 0
        if canSet(reading.current, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, side) {
            reading.volume = get(reading.current, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, side, Float32(0)).map(Double.init)
        }
        if canSet(reading.current, kAudioDevicePropertyMute, side) {
            reading.muted = get(reading.current, kAudioDevicePropertyMute, side, UInt32(0)).map { $0 != 0 }
        }
        return reading
    }

    private nonisolated static func symbol(_ name: String, _ transport: UInt32, _ side: Side) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpods.max" }
        if lower.contains("airpods pro") { return "airpods.pro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("iphone") { return "iphone" }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        default: return side == .input ? "mic.fill" : "hifispeaker.fill"
        }
    }
}
