import AppKit
import IOKit
import IOKit.ps
import os

/// Calls back when any charger is connected, MagSafe or USB-C. Needs no permission.
///
/// Listens to two sources, because either can be late or silent: macOS's power summary, and
/// the battery hardware itself, which reports a charger whichever port it's in.
@MainActor
final class PowerMonitor {
    private static let log = Logger(subsystem: "local.lintel.island", category: "power")

    private let onPlugIn: () -> Void
    private let read: () -> Bool
    private var wasPluggedIn: Bool
    private var port: IONotificationPortRef?
    private var interest: io_object_t = 0
    private(set) var hardwareSignals = 0

    init(read: @escaping () -> Bool = PowerMonitor.chargerIsConnected, onPlugIn: @escaping () -> Void) {
        self.read = read
        self.onPlugIn = onPlugIn
        wasPluggedIn = read()
        let context = Unmanaged.passUnretained(self).toOpaque()  // Lives as long as the app.
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue().check("system") }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        watchHardware(context)
        Self.log.notice("watching, charger connected: \(self.wasPluggedIn, privacy: .public), hardware: \(self.interest != 0, privacy: .public)")
    }

    private func watchHardware(_ context: UnsafeMutableRawPointer) {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        defer { IOObjectRelease(battery) }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        IOServiceAddInterestNotification(port, battery, kIOGeneralInterest, { context, _, _, _ in
            guard let context else { return }
            MainActor.assumeIsolated {
                let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
                monitor.hardwareSignals += 1
                monitor.check("hardware")
            }
        }, context, &interest)
    }

    /// True if any source sees a charger, including one too weak to power the Mac by itself.
    nonisolated static func chargerIsConnected() -> Bool {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if battery != 0 {
            defer { IOObjectRelease(battery) }
            for key in ["ExternalConnected", "AppleRawExternalConnected"] {
                if IORegistryEntryCreateCFProperty(battery, key as CFString, nil, 0)?.takeRetainedValue() as? Bool == true { return true }
            }
        }
        if IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() != nil { return true }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return type as String == kIOPSACPowerValue
    }

    func check(_ source: String) {
        let now = read()
        guard now != wasPluggedIn else { return }
        wasPluggedIn = now
        Self.log.notice("charger \(now ? "connected" : "disconnected", privacy: .public), noticed by \(source, privacy: .public)")
        if now { onPlugIn() }
    }
}

/// A lightning streak from the bottom-left corner, up the side, to the island.
/// Drawn by Core Animation in a click-through window that exists only while it plays.
@MainActor
final class ChargeEffect {
    static let travel: CFTimeInterval = 0.95
    static let total: CFTimeInterval = 1.9
    private var panel: NSPanel?

    func play() {
        guard panel == nil, let screen = NSScreen.screens.first(where: \.isBuiltIn) ?? NSScreen.screens.first else { return }
        let island = IslandLayout(screen: screen).islandFrame(open: false)
        let frame = NSRect(x: screen.frame.minX, y: screen.frame.minY,
                           width: island.maxX + 40 - screen.frame.minX, height: screen.frame.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        panel.contentView = view
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel

        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || LaunchOptions.reduceMotion
        Self.addLayers(to: view.layer!, island: island.offsetBy(dx: -frame.minX, dy: -frame.minY), still: still)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.total) { [weak self] in
            self?.panel?.close()
            self?.panel = nil
        }
    }

    // MARK: Drawing

    private static let amber = NSColor(srgbRed: 1, green: 0.66, blue: 0.24, alpha: 1).cgColor
    private static let pale = NSColor(srgbRed: 1, green: 0.95, blue: 0.80, alpha: 1).cgColor

    static func addLayers(to root: CALayer, island: CGRect, still: Bool) {
        let start = root.convertTime(CACurrentMediaTime(), from: nil) + 0.05
        let arrival = still ? 0 : travel * 0.86

        if !still {
            let path = streak(to: CGPoint(x: island.minX, y: island.isEmpty ? root.bounds.maxY : min(island.midY, root.bounds.maxY - 7)), top: root.bounds.maxY)
            for (width, color, glow, lag) in [(9.0, amber.copy(alpha: 0.35)!, 16.0, 0.42), (4.5, amber, 9.0, 0.34), (1.8, pale, 3.0, 0.26)] {
                let line = stroke(path, width: width, color: color, glow: glow)
                line.strokeEnd = 0
                line.add(animate("strokeEnd", 0, 1, at: start, for: travel), forKey: "head")
                line.add(animate("strokeStart", 0, 1, at: start + lag, for: travel), forKey: "tail")
                root.addSublayer(line)
            }
            let bolt = CAShapeLayer()
            bolt.path = boltPath(height: 30)
            bolt.fillColor = pale
            bolt.shadowColor = amber; bolt.shadowRadius = 10; bolt.shadowOpacity = 1; bolt.shadowOffset = .zero
            bolt.opacity = 0
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = path
            move.calculationMode = .paced
            configure(move, at: start, for: travel)
            bolt.add(move, forKey: "move")
            bolt.add(fade([0, 1, 1, 0], [0, 0.08, 0.86, 1], at: start, for: travel), forKey: "fade")
            root.addSublayer(bolt)
        }

        // The island's edge lights up as the bolt lands. With Reduce Motion this fade is all there is.
        let edge = outline(island, top: root.bounds.maxY)
        for (width, color, glow) in [(7.0, amber.copy(alpha: 0.45)!, 18.0), (2.5, pale, 6.0)] {
            let line = stroke(edge, width: width, color: color, glow: glow)
            line.opacity = 0
            line.add(fade([0, 1, 0.75, 0], [0, 0.22, 0.5, 1], at: start + arrival, for: total - 0.1 - arrival), forKey: "flare")
            if !still { line.add(animate("strokeEnd", 0, 1, at: start + arrival, for: 0.3), forKey: "sweep") }
            root.addSublayer(line)
        }
    }

    /// Up the left side, round the corner and along the top, with small random zigzags.
    private static func streak(to end: CGPoint, top: CGFloat) -> CGPath {
        let inset: CGFloat = 8, radius: CGFloat = 16
        let side = top - radius - inset
        let y = end.y
        var points: [(CGPoint, CGVector)] = []
        stride(from: 0, to: side, by: 24).forEach { points.append((CGPoint(x: inset, y: $0), CGVector(dx: 1, dy: 0))) }
        for step in 0...3 {
            let a = CGFloat(step) / 3 * .pi / 2
            points.append((CGPoint(x: inset + radius * (1 - cos(a)), y: side + (y - side) * sin(a)), CGVector(dx: 0, dy: 0)))
        }
        stride(from: inset + radius + 24, to: end.x - 12, by: 24).forEach { points.append((CGPoint(x: $0, y: y), CGVector(dx: 0, dy: 1))) }
        points.append((end, .zero))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: inset, y: -10))
        for (index, item) in points.enumerated() {
            let kick = CGFloat.random(in: 1.5...5.5) * (index.isMultiple(of: 2) ? 1 : -1)
            path.addLine(to: CGPoint(x: item.0.x + item.1.dx * kick, y: item.0.y + item.1.dy * kick))
        }
        return path
    }

    private static func outline(_ r: CGRect, top: CGFloat) -> CGPath {
        guard r.maxY >= top - 0.5 else { return CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil) }
        let path = CGMutablePath(), c: CGFloat = 10
        path.move(to: CGPoint(x: r.minX, y: r.maxY))
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: c)
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: c)
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        return path
    }

    private static func boltPath(height h: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let shape: [(CGFloat, CGFloat)] = [(0.10, 0.5), (-0.30, -0.06), (-0.03, -0.06), (-0.12, -0.5), (0.30, 0.10), (0.04, 0.10)]
        path.addLines(between: shape.map { CGPoint(x: $0.0 * h, y: $0.1 * h) })
        path.closeSubpath()
        return path
    }

    private static func stroke(_ path: CGPath, width: CGFloat, color: CGColor, glow: CGFloat) -> CAShapeLayer {
        let line = CAShapeLayer()
        line.path = path
        line.fillColor = nil
        line.strokeColor = color
        line.lineWidth = width
        line.lineJoin = .round
        line.lineCap = .round
        line.shadowColor = amber; line.shadowRadius = glow; line.shadowOpacity = 0.9; line.shadowOffset = .zero
        return line
    }

    private static func animate(_ key: String, _ from: CGFloat, _ to: CGFloat, at begin: CFTimeInterval, for duration: CFTimeInterval) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        configure(animation, at: begin, for: duration)
        return animation
    }

    private static func fade(_ values: [CGFloat], _ times: [NSNumber], at begin: CFTimeInterval, for duration: CFTimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values
        animation.keyTimes = times
        configure(animation, at: begin, for: duration)
        animation.timingFunction = nil
        return animation
    }

    private static func configure(_ animation: CAAnimation, at begin: CFTimeInterval, for duration: CFTimeInterval) {
        animation.beginTime = begin
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.25, 1)
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
    }
}
