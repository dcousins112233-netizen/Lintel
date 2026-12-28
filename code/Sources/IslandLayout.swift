import AppKit

/// Where the island sits on one display, and how big it is in each state.
struct IslandLayout: Equatable {
    /// True when wrapped around a notch; false for the floating pill.
    let isNotch: Bool
    let screenFrame: NSRect
    let centerX: CGFloat
    /// Gap between the top of the screen and the island.
    let topOffset: CGFloat
    let collapsed: CGSize
    let expanded: CGSize
    /// Height of the strip at the top of the expanded island: the menu, either side of the notch.
    let contentInset: CGFloat

    /// Room around the expanded island for its shadow.
    static let margin: CGFloat = 28

    init(screen: NSScreen) {
        screenFrame = screen.frame
        let body: CGFloat = 156
        if !LaunchOptions.pillPreview, screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            isNotch = true
            centerX = (left.maxX + right.minX) / 2
            topOffset = 0
            contentInset = screen.safeAreaInsets.top
            collapsed = CGSize(width: right.minX - left.maxX, height: contentInset)
            // Leave room for the menu on each side, whatever the display scaling.
            expanded = CGSize(width: max(480, collapsed.width + 2 * 147), height: contentInset + body)
        } else {
            isNotch = false
            centerX = screen.frame.midX
            // On a notched screen (preview only) sit below the notch so the pill is visible.
            topOffset = screen.safeAreaInsets.top + 4
            contentInset = 32
            collapsed = CGSize(width: 120, height: 20)
            expanded = CGSize(width: 480, height: contentInset + body)
        }
    }

    /// The closed island, with `wing` extra points of black each side when it has something to show.
    func closedSize(wing: CGFloat) -> CGSize {
        let wing = max(0, wing)
        if isNotch { return CGSize(width: collapsed.width + 2 * wing, height: collapsed.height) }
        // The pill has no notch to avoid, so it only grows as much as it needs.
        return CGSize(width: max(collapsed.width, 2 * wing + 12), height: collapsed.height + 6 * min(wing / 50, 1))
    }

    /// Island rectangle in screen coordinates.
    func islandFrame(open: Bool, wing: CGFloat = 0) -> NSRect {
        let size = open ? expanded : closedSize(wing: wing)
        return NSRect(x: centerX - size.width / 2, y: screenFrame.maxY - topOffset - size.height,
                      width: size.width, height: size.height)
    }

    /// How far inside the closed island's edge the pointer must be, in points. The edge setting
    /// has a little slack; the deepest leaves a strip along the top that's still easy to hit.
    static func openInset(height: CGFloat, depth: Double) -> CGFloat {
        -4 + min(max(depth, 0), 1) * (height - 2)
    }

    /// Where the pointer opens the closed island. The top is never inset, so pushing the
    /// pointer against the top of the screen always works.
    func openZone(wing: CGFloat = 0, depth: Double) -> NSRect {
        let island = islandFrame(open: false, wing: wing), inset = Self.openInset(height: island.height, depth: depth)
        return NSRect(x: island.minX + inset, y: island.minY + inset,
                      width: island.width - 2 * inset, height: island.height - inset + 4)
    }

    /// The window is exactly the island when closed, so it never blocks nearby clicks.
    func windowFrame(open: Bool, wing: CGFloat = 0) -> NSRect {
        let island = islandFrame(open: open, wing: wing)
        guard open else { return island }
        return NSRect(x: island.minX - Self.margin, y: island.minY - Self.margin,
                      width: island.width + 2 * Self.margin, height: island.height + Self.margin)
    }
}
