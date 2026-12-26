import AppKit
import AudioToolbox
import Combine
import CoreAudio

/// A 0–1 system level that can be read, changed and watched.
@MainActor
class Level: ObservableObject {
    @Published private(set) var value = 0.0
    @Published private(set) var isMuted = false
    private(set) var isAvailable = false
    /// Called when something other than Lintel changes the level quickly, such as a key press.
    var onChange: () -> Void = {}

    /// How far the level must move within half a second to count as deliberate.
    var threshold: Double { 0.004 }
    var minimum: Double { 0 }
    func read() -> (value: Double, muted: Bool)? { nil }
    func write(_ value: Double) {}

    private var anchor = 0.0
    private var anchorTime = Date.distantPast
    private var ownChange = Date.distantPast

    func set(_ new: Double) {
        guard isAvailable else { return }
        value = min(max(new, minimum), 1)
        isMuted = false
        ownChange = Date()
        write(value)
        // Settle on what the system really accepted once the echoes have passed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh(announce: false) }
    }

    func refresh(announce: Bool) {
        // Notifications about our own change arrive late and would make a drag jitter.
        guard Date().timeIntervalSince(ownChange) > 0.3 else { return }
        guard let now = read() else { isAvailable = false; return }
        let first = !isAvailable
        isAvailable = true
        if Date().timeIntervalSince(anchorTime) > 0.5 || first || !announce {
            anchor = first || !announce ? now.value : value
            anchorTime = Date()
        }
        let changed = abs(now.value - anchor) >= threshold || now.muted != isMuted
        if now.value != value { value = now.value }
        if now.muted != isMuted { isMuted = now.muted }
        if announce, changed, !first { onChange() }
    }
}

/// Volume of whichever speakers or headphones are in use.
@MainActor
final class VolumeLevel: Level {
    private var device = AudioObjectID(kAudioObjectUnknown)
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let output = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    private static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    private static let mute = address(kAudioDevicePropertyMute)

    /// Arrives on an audio thread. The level lives as long as the app.
    private static let listener: AudioObjectPropertyListenerProc = { object, _, _, context in
        guard let context else { return noErr }
        let address = UInt(bitPattern: context)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let context = UnsafeRawPointer(bitPattern: address) else { return }
                let level = Unmanaged<VolumeLevel>.fromOpaque(context).takeUnretainedValue()
                if object == VolumeLevel.system { level.followOutput() } else { level.refresh(announce: true) }
            }
        }
        return noErr
    }

    override init() {
        super.init()
        var output = Self.output
        AudioObjectAddPropertyListener(Self.system, &output, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        followOutput()
    }

    /// Switches to the current output, for example when headphones connect.
    private func followOutput() {
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size), output = Self.output
        AudioObjectGetPropertyData(Self.system, &output, 0, nil, &size, &id)
        if id != device {
            let context = Unmanaged.passUnretained(self).toOpaque()
            for var address in [Self.volume, Self.mute] {
                if device != kAudioObjectUnknown { AudioObjectRemovePropertyListener(device, &address, Self.listener, context) }
                if id != kAudioObjectUnknown { AudioObjectAddPropertyListener(id, &address, Self.listener, context) }
            }
            device = id
        }
        refresh(announce: false)
    }

    override func read() -> (value: Double, muted: Bool)? {
        var address = Self.volume, settable = DarwinBoolean(false), level = Float32(0), size = UInt32(4)
        // Some outputs, such as HDMI displays, have no volume of their own.
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue,
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &level) == noErr else { return nil }
        var muted = UInt32(0)
        size = 4
        address = Self.mute
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) != noErr { muted = 0 }
        return (Double(level), muted != 0)
    }

    override func write(_ value: Double) {
        var address = Self.volume, level = Float32(value)
        AudioObjectSetPropertyData(device, &address, 0, nil, 4, &level)
        var muted = UInt32(0)
        address = Self.mute
        if AudioObjectHasProperty(device, &address) { AudioObjectSetPropertyData(device, &address, 0, nil, 4, &muted) }
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}

/// Brightness of the built-in screen. Apple has no public way to do this, so the system's own
/// functions are looked up at run time: if they ever disappear, the slider just doesn't show.
@MainActor
final class BrightnessLevel: Level {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private typealias Watch = @convention(c) (UInt32, UnsafeRawPointer?, CFNotificationCallback) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static func function<T>(_ name: String, _ type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }
    private let get = function("DisplayServicesGetBrightness", Get.self)
    private let put = function("DisplayServicesSetBrightness", Set.self)
    private let watch = function("DisplayServicesRegisterForBrightnessChangeNotifications", Watch.self)
    private var display: UInt32?
    private var awakeSince = Date.distantPast

    /// Room-light adjustments drift slowly; one key press moves about 0.06 at once.
    override var threshold: Double { 0.03 }
    /// Zero switches the backlight off, which would hide the slider needed to undo it.
    override var minimum: Double { 0.02 }

    override init() {
        super.init()
        followDisplay()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followDisplay() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.awakeSince = Date() }
        }
    }

    private func followDisplay() {
        let id = NSScreen.screens.first(where: \.isBuiltIn)?.displayID
        if id != display {
            display = id
            if let id, let watch {
                _ = watch(id, Unmanaged.passUnretained(self).toOpaque(), { _, context, _, _, _ in
                    let address = UInt(bitPattern: context)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let context = UnsafeRawPointer(bitPattern: address) else { return }
                            Unmanaged<BrightnessLevel>.fromOpaque(context).takeUnretainedValue().changed()
                        }
                    }
                })
            }
        }
        refresh(announce: false)
    }

    /// The screen fades up on waking, which isn't someone changing the brightness.
    private func changed() { refresh(announce: Date().timeIntervalSince(awakeSince) > 2) }

    override func read() -> (value: Double, muted: Bool)? {
        var level = Float(0)
        guard let display, let get, put != nil, get(display, &level) == 0 else { return nil }
        return (Double(level), false)
    }

    override func write(_ value: Double) {
        if let display, let put { _ = put(display, Float(value)) }
    }
}

extension NSScreen {
    var displayID: UInt32? { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
    var isBuiltIn: Bool { displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }
}
