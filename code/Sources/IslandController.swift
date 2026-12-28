import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum DropZone { case hold, convert }

@MainActor
final class IslandModel: ObservableObject {
    @Published var isOpen = false
    /// True just before opening until just after closing, so the contents are ready before anything moves.
    @Published var isMounted = false
    /// Set while files are being dragged over the island.
    @Published var dropZone: DropZone?
    @Published var page = Page.home
    /// Extra black either side of the notch while closed, for the timer and alerts.
    @Published var wing: CGFloat = 0
}

private final class IslandPanel: NSPanel {
    /// Only while there's something to type into, so the island never steals the keyboard otherwise.
    var acceptsTyping: () -> Bool = { false }
    override var canBecomeKey: Bool { acceptsTyping() }
    override var canBecomeMain: Bool { false }
    // AppKit would otherwise push the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class IslandHostingView: NSHostingView<IslandView> {
    var onEnter: () -> Void = {}
    var onMove: () -> Void = {}
    private var hoverArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onEnter()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMove()
    }
}

/// Receives file drags. Only ever offers "copy", so Finder never moves the originals.
private final class DropView: NSView {
    /// Height of the menu strip, which counts as "hold".
    var stripHeight: CGFloat = 0
    var canConvert: () -> Bool = { false }
    var onDrag: (DropZone?) -> Void = { _ in }
    var onDrop: ([URL], DropZone) -> Void = { _, _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    /// Right half converts. Anywhere else holds, including a quick drop on the closed notch.
    private func zone(_ info: NSDraggingInfo) -> DropZone {
        let point = info.draggingLocation
        return bounds.height - point.y > stripHeight && point.x > bounds.midX ? .convert : .hold
    }

    private func update(_ info: NSDraggingInfo) -> NSDragOperation {
        // Ignore Lintel's own held files passing over on their way out.
        guard !(info.draggingSource is DragOutSource), info.draggingSourceOperationMask.contains(.copy) else { return [] }
        let zone = zone(info)
        onDrag(zone)
        return zone == .hold || canConvert() ? .copy : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { onDrag(nil) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onDrag(nil) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let zone = zone(sender)
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        defer { onDrag(nil) }
        guard !urls.isEmpty, zone == .hold || canConvert() else { return false }
        onDrop(urls, zone)
        return true
    }
}

/// Knows when a menu is open, because the pointer leaves the island to use it.
@MainActor
final class MenuWatch {
    static let shared = MenuWatch()
    private(set) var isOpen = false
    private init() {
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in MainActor.assumeIsolated { self?.isOpen = open } }
        }
    }
}

/// One display's island: its window, hover behaviour and open/close state.
@MainActor
final class IslandController {
    let layout: IslandLayout
    private let settings: AppSettings
    private let model = IslandModel()
    private let player: SpotifyPlayer
    private let stats: SystemStats
    private let converter: Converter
    private let shelf: FileShelf
    private let extras: Extras
    private var wing: CGFloat = 0
    private var activityObserver: AnyCancellable?
    /// Stay open until then, or until the pointer arrives.
    private var holdUntil: Date?
    private let panel: IslandPanel
    private var isOpen = false
    private var pinned = LaunchOptions.holdOpen
    private var watcher: Timer?
    private var outsideSince: Date?
    private var shrink: DispatchWorkItem?
    private var themeObserver: AnyCancellable?

    init(layout: IslandLayout, settings: AppSettings, player: SpotifyPlayer, converter: Converter, stats: SystemStats, shelf: FileShelf, extras: Extras, openSettings: @escaping () -> Void) {
        self.layout = layout
        self.settings = settings
        self.player = player
        self.stats = stats
        self.shelf = shelf
        self.extras = extras
        self.converter = converter
        panel = IslandPanel(contentRect: layout.windowFrame(open: false),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        // Clicking a button doesn't take the keyboard. Clicking the text box does.
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsTyping = { [weak self] in
            guard let self else { return false }
            guard self.isOpen else { return false }
            return switch self.model.page {
            case .calendar: self.extras.calendar.state == .ready
            case .clipboard: self.extras.clipboard.state == .on
            case .notes: true
            default: false
            }
        }

        let host = IslandHostingView(rootView: IslandView(model: model, settings: settings, player: player, converter: converter, stats: stats, shelf: shelf, extras: extras, layout: layout, openSettings: openSettings,
                                                          chooseFiles: { [weak self] in self?.chooseFiles() }))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.onEnter = { [weak self] in self?.pointerEntered() }
        // The pointer may enter at the edge and only then go deep enough.
        host.onMove = { [weak self] in
            guard let self, !self.isOpen else { return }
            self.pointerEntered()
        }
        let drop = DropView(frame: NSRect(origin: .zero, size: panel.frame.size))
        host.frame = drop.bounds
        host.autoresizingMask = [.width, .height]
        drop.addSubview(host)
        drop.stripHeight = layout.contentInset
        drop.canConvert = { [weak converter] in converter?.isConverting == false }
        drop.onDrag = { [weak self] zone in
            guard let self else { return }
            if self.model.dropZone != zone { self.model.dropZone = zone }
            if zone != nil { self.open() }
        }
        drop.onDrop = { [weak self] urls, zone in
            guard let self else { return }
            switch zone {
            case .hold: self.shelf.hold(urls); self.model.page = .files
            case .convert: self.converter.add(urls); self.model.page = .convert
            }
        }
        panel.contentView = drop

        themeObserver = settings.$theme.sink { [weak panel] in panel?.appearance = $0.appearance }
        panel.setFrame(layout.windowFrame(open: false), display: true)
        panel.orderFrontRegardless()
        activityObserver = extras.activity.$current.map { $0?.wing ?? 0 }.removeDuplicates()
            .sink { [weak self] in self?.setWing($0) }
        _ = MenuWatch.shared
        if pinned { open() }
    }

    /// Grows or shrinks the black either side of the notch.
    private func setWing(_ value: CGFloat) {
        let growing = value > wing
        wing = value
        // While open the window already has room, and the new width is used on closing.
        guard !model.isMounted else { model.wing = value; return }
        if growing {
            panel.setFrame(layout.windowFrame(open: false, wing: value), display: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 40) { [weak self] in
                if let self { self.model.wing = self.wing }
            }
        } else {
            model.wing = value
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.model.isMounted, self.wing == value else { return }
                self.panel.setFrame(self.layout.windowFrame(open: false, wing: value), display: true)
            }
        }
    }

    func close() {
        if isOpen { player.end(); stats.end(); extras.calendar.end() }
        watcher?.invalidate()
        shrink?.cancel()
        panel.close()
    }

    /// Puts the window back in place, in case macOS moved it while displays were changing.
    func refit() {
        panel.setFrame(layout.windowFrame(open: model.isMounted, wing: wing), display: true)
        panel.orderFrontRegardless()
    }

    func setPinned(_ value: Bool) {
        pinned = value || LaunchOptions.holdOpen
        if pinned { open() }
    }

    private func chooseFiles() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.allowedContentTypes = [.image, .audio, .quickTimeMovie, .mpeg4Movie, .appleProtectedMPEG4Video, .pdf, .plainText, .rtf, .html, Format.docx.type, Format.odt.type]
        picker.prompt = "Choose"
        picker.message = "Choose files to convert. The originals won't be changed."
        NSApp.activate()
        picker.begin { [weak self] response in
            guard let self, response == .OK else { return }
            self.converter.add(picker.urls)
            self.holdUntil = Date().addingTimeInterval(8)
            self.open()
            self.model.page = .convert
        }
    }

    private func pointerEntered() {
        // Ignore the shadow margin while the closing animation finishes.
        if isOpen || pointerIsInside(open: false) { open() }
    }

    private func pointerIsInside(open: Bool) -> Bool {
        // The slack also covers the very top pixel row, which NSRect excludes.
        let area = open ? layout.islandFrame(open: true).insetBy(dx: -4, dy: -4)
            : layout.openZone(wing: wing, depth: settings.openDepth)
        return area.contains(NSEvent.mouseLocation)
    }

    private func open() {
        shrink?.cancel()
        outsideSince = nil
        guard !isOpen else { return }
        isOpen = true
        // Resize the window and build the contents first, hidden behind the black, then animate.
        // Doing it all at once made the island jump sideways and stutter as it started.
        player.begin()
        stats.begin()
        extras.calendar.begin()
        // Start on Home, unless something is waiting for an answer.
        if !model.isMounted {
            model.page = extras.countdown.state == .finished ? .timer : extras.composer.isWriting ? .calendar : converter.phase == .empty ? .home : .convert
        }
        model.isMounted = true
        panel.setFrame(layout.windowFrame(open: true), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 40) { [weak self] in
            guard let self, self.isOpen else { return }
            self.model.isOpen = true
        }
        // Only runs while open; needs no Accessibility or Input Monitoring permission.
        guard watcher == nil else { return }  // Still running if we reopened mid-close.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watcher = timer
    }

    private func checkPointer() {
        guard isOpen else {
            // Closing: turn around at once if the pointer comes back to the notch.
            if pointerIsInside(open: false) { open() }
            return
        }
        // Someone typing an event has usually moved the pointer aside.
        let inside = pointerIsInside(open: true) || (panel.isKeyWindow && (extras.composer.isWriting || !extras.clipboard.query.isEmpty || isTakingNotes)) || MenuWatch.shared.isOpen
        if inside { holdUntil = nil }
        if pinned || inside || holdUntil.map({ Date() < $0 }) == true {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) >= 0.05 { collapse() }
        } else {
            outsideSince = Date()
        }
    }

    /// Stays open through short pauses while typing a note, even if the pointer has moved off.
    private var isTakingNotes: Bool { model.page == .notes && Date().timeIntervalSince(extras.notes.editedAt) < 5 }

    private func collapse() {
        outsideSince = nil
        isOpen = false
        model.isOpen = false
        extras.clipboard.query = ""
        panel.makeFirstResponder(nil)
        player.end()
        stats.end()
        extras.calendar.end()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isOpen else { return }
            self.watcher?.invalidate()
            self.watcher = nil
            self.model.isMounted = false
            // Hand the keyboard back to the app in front.
            if self.panel.isKeyWindow { self.panel.orderOut(nil); self.panel.orderFrontRegardless() }
            self.panel.setFrame(self.layout.windowFrame(open: false, wing: self.wing), display: true)
            // Reopen if the pointer came back during the animation.
            if self.pointerIsInside(open: false) { self.open() }
        }
        shrink = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}
