import AppKit
import Combine
import SwiftUI

/// Brightness on the left edge of the screen, volume on the right.
@MainActor
final class EdgeSliders {
    let brightness: EdgeSlider
    let volume: EdgeSlider
    private var monitor: Any?
    private var observer: AnyCancellable?

    init(settings: AppSettings, brightness: Level? = nil, volume: Level? = nil) {
        self.brightness = EdgeSlider(level: brightness ?? BrightnessLevel(), kind: .brightness, settings: settings)
        self.volume = EdgeSlider(level: volume ?? VolumeLevel(), kind: .volume, settings: settings)
        observer = settings.$edgeSliders.sink { [weak self] in self?.listen($0) }
    }

    private func listen(_ on: Bool) {
        brightness.isOn = on
        volume.isOn = on
        if on, monitor == nil {
            // Mouse movement needs no permission, and costs nothing while the mouse is still.
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
        } else if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    func pointerMoved() {
        brightness.pointerMoved()
        volume.pointerMoved()
    }
}

@MainActor
final class EdgeSliderModel: ObservableObject {
    @Published var isShown = false
    @Published var isDragging = false
}

/// One slider that slides in from its edge. Its window exists on screen only while it shows.
@MainActor
final class EdgeSlider {
    enum Kind { case brightness, volume }

    static let size = CGSize(width: 52, height: 220)
    static let inset: CGFloat = 10
    static let slideTime = 0.35

    let level: Level
    let model = EdgeSliderModel()
    let panel: NSPanel
    private let kind: Kind
    private var watcher: Timer?
    private var visibleUntil = Date.distantPast
    private var isWaiting = false
    var isOn = true
    private var themeObserver: AnyCancellable?

    init(level: Level, kind: Kind, settings: AppSettings) {
        self.level = level
        self.kind = kind
        panel = EdgePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = FirstClickHost(rootView: EdgeSliderView(model: model, level: level, settings: settings, kind: kind))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        themeObserver = settings.$theme.sink { [weak panel] in panel?.appearance = $0.appearance }
        level.onChange = { [weak self] in self?.show(for: 1.3) }
    }

    /// The built-in screen when there is one.
    private var screen: NSScreen? { NSScreen.screens.first(where: \.isBuiltIn) ?? NSScreen.screens.first }

    private func windowFrame(on screen: NSScreen) -> NSRect {
        let width = Self.inset + Self.size.width + 24, height = Self.size.height + 48
        return NSRect(x: kind == .brightness ? screen.frame.minX : screen.frame.maxX - width,
                      y: (screen.frame.midY - height / 2).rounded(), width: width, height: height)
    }

    func show(for seconds: TimeInterval) {
        guard isOn, level.isAvailable, let screen else { return }
        visibleUntil = max(visibleUntil, Date().addingTimeInterval(seconds))
        guard watcher == nil || !model.isShown else { return }
        if watcher == nil {
            panel.setFrame(windowFrame(on: screen), display: true)
            panel.orderFrontRegardless()
            let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            watcher = timer
            // Let the window draw once off to the side, so the slide starts smoothly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 40) { [weak self] in self?.model.isShown = true }
        } else {
            model.isShown = true  // Caught on its way out: it just turns round.
        }
    }

    private func tick() {
        if NSEvent.pressedMouseButtons == 0, model.isDragging { model.isDragging = false }
        if model.isDragging || isPointerOver { visibleUntil = max(visibleUntil, Date().addingTimeInterval(0.25)) }
        let overdue = Date().timeIntervalSince(visibleUntil)
        if overdue > 0, model.isShown { model.isShown = false }
        if overdue > Self.slideTime + 0.1 {
            watcher?.invalidate()
            watcher = nil
            panel.orderOut(nil)
        }
    }

    private var isPointerOver: Bool {
        // Reaches the screen edge itself, where the pointer came in.
        let reach = panel.frame.insetBy(dx: -2, dy: 16)
        return model.isShown && reach.contains(NSEvent.mouseLocation)
    }

    // MARK: Resting on the edge

    private var isPointerAtEdge: Bool {
        guard NSEvent.pressedMouseButtons == 0, let frame = screen?.frame else { return false }
        let point = NSEvent.mouseLocation
        guard abs(point.y - frame.midY) < Self.size.height / 2 else { return false }
        return kind == .brightness ? abs(point.x - frame.minX) < 1.5 : abs(point.x - frame.maxX) < 1.5
    }

    /// Opens after a short rest, so simply brushing past the edge does nothing.
    func pointerMoved() {
        guard isOn, !isWaiting, !model.isShown, isPointerAtEdge else { return }
        isWaiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.isWaiting = false
            guard self.isPointerAtEdge else { return }
            self.level.refresh(announce: false)
            self.show(for: 0.6)
        }
    }
}

private final class EdgePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets the first press start a drag even though another app is in front.
private final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct EdgeSliderView: View {
    @ObservedObject var model: EdgeSliderModel
    @ObservedObject var level: Level
    @ObservedObject var settings: AppSettings
    let kind: EdgeSlider.Kind

    static let trackTop: CGFloat = 38
    static let trackHeight: CGFloat = 138

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var solid: Bool { systemReduceTransparency || LaunchOptions.reduceTransparency }
    private var still: Bool { systemReduceMotion || LaunchOptions.reduceMotion }
    private var ink: Color { colorScheme == .dark ? .white : .black }
    private var tint: Color { colorScheme == .dark ? .black : .white }
    private var edge: Alignment { kind == .brightness ? .leading : .trailing }
    private var shown: Double { level.isMuted ? 0 : level.value }

    var body: some View {
        // Reduce Motion: it fades in place instead of sliding.
        let hidden = (EdgeSlider.size.width + EdgeSlider.inset + 8) * (kind == .brightness ? -1 : 1)
        slider
            .scaleEffect(still || model.isShown ? 1 : 0.86, anchor: kind == .brightness ? .leading : .trailing)
            .offset(x: still || model.isShown ? 0 : hidden)
            .opacity(still && !model.isShown ? 0 : 1)
            .animation(motion, value: model.isShown)
            .padding(kind == .brightness ? .leading : .trailing, EdgeSlider.inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge)
    }

    private var motion: Animation {
        if still { return .easeOut(duration: 0.15) }
        return model.isShown ? .spring(duration: 0.45, bounce: 0.25) : .smooth(duration: EdgeSlider.slideTime)
    }

    private var slider: some View {
        let shape = RoundedRectangle(cornerRadius: EdgeSlider.size.width / 2, style: .continuous)
        return VStack(spacing: 0) {
            Text(level.isMuted ? "Muted" : "\(Int((level.value * 100).rounded()))%")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .contentTransition(still || model.isDragging ? .identity : .numericText(value: level.value))
                .lineLimit(1).fixedSize()
                .frame(height: Self.trackTop - 6, alignment: .bottom)
                .padding(.bottom, 6)
                .halo(halo)
            track.frame(height: Self.trackHeight)
            icon.frame(maxHeight: .infinity)
                .padding(.bottom, 4)
                .halo(halo)
        }
        .foregroundStyle(ink)
        .frame(width: EdgeSlider.size.width, height: EdgeSlider.size.height)
        .background { background(shape) }
        .contentShape(shape)
        .gesture(drag)
        // A drag follows the finger exactly; key presses glide to the new level.
        .animation(model.isDragging ? nil : still ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.12), value: shown)
        .animation(still ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.3), value: model.isDragging)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind == .brightness ? "Brightness" : "Volume")
        .accessibilityValue(level.isMuted ? "Muted" : "\(Int((level.value * 100).rounded()))%")
        .accessibilityAdjustableAction { level.set(level.value + ($0 == .increment ? 0.0625 : -0.0625)) }
    }

    private var track: some View {
        Capsule().fill(ink.opacity(0.2))
            .overlay(alignment: .bottom) {
                Rectangle().fill(ink).frame(height: Self.trackHeight * shown)
            }
            .clipShape(.capsule)
            .frame(width: 8)
            .halo(halo)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) { knob }
    }

    /// Solid at rest. While dragged it swells into a clear lens, like the system's own sliders.
    private var knob: some View {
        let lens = model.isDragging && !solid
        let size = lens ? CGSize(width: 40, height: 26) : CGSize(width: 28, height: 18)
        let centre = min(max(Self.trackHeight * (1 - shown), 9), Self.trackHeight - 9)
        return ZStack {
            if !solid { Color.clear.glassEffect(.clear.interactive(), in: .capsule) }
            Capsule().fill(.white).opacity(lens ? 0.35 : 1)
            Capsule().strokeBorder(.white.opacity(lens ? 0.8 : 0), lineWidth: 1)
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        .offset(y: centre - size.height / 2)
    }

    private var halo: Color {
        solid ? .clear : tint.opacity(Legibility.halo(opacity: settings.opacity, highContrast: contrast == .increased))
    }

    @ViewBuilder private var icon: some View {
        switch kind {
        case .brightness:
            Image(systemName: "sun.max.fill").font(.system(size: 16, weight: .semibold))
                .scaleEffect(still ? 1 : 0.78 + 0.32 * level.value)
                .rotationEffect(.degrees(still ? 0 : level.value * 90))
        case .volume:
            Image(systemName: level.isMuted || level.value == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: level.value)
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(still ? .opacity : .symbolEffect(.replace))
        }
    }

    @ViewBuilder private func background(_ shape: RoundedRectangle) -> some View {
        if solid {
            shape.fill(colorScheme == .dark ? Color(white: 0.11) : Color(white: 0.96))
        } else {
            // Text sits right on the glass here, so the whole slider gets the backing.
            ZStack {
                Color.clear.glassEffect(.clear.interactive(), in: shape)
                shape.fill(tint.opacity(Legibility.coverage(opacity: settings.opacity, highContrast: contrast == .increased)))
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { touch in
                if !model.isDragging { model.isDragging = true }
                level.set(1 - (touch.location.y - Self.trackTop) / Self.trackHeight)
            }
            .onEnded { _ in model.isDragging = false }
    }
}
