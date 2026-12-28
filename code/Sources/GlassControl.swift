import SwiftUI

/// Apple's Liquid Glass for things you press. Used for controls only, and never on top of another
/// glass control, as Apple advises. With Reduce Transparency it's a plain fill instead.
private struct GlassControl<S: Shape>: ViewModifier {
    let ink: Color
    let strength: Double
    let still: Bool
    let shape: S
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency || LaunchOptions.reduceTransparency {
            content.background(ink.opacity(strength + 0.06), in: shape).contentShape(shape)
        } else {
            // Lighter than the panel in both themes, with the bright edge glass has, so controls look raised.
            content
                .glassEffect(.clear.tint(.white.opacity(colorScheme == .dark ? strength * 1.5 : 0.2 + strength * 2)).interactive(!still), in: shape)
                .overlay { shape.stroke(.white.opacity(colorScheme == .dark ? 0.22 : 0.75), lineWidth: 1).allowsHitTesting(false) }
                .contentShape(shape)
        }
    }
}

extension View {
    func glassControl(_ ink: Color, _ strength: Double = 0.06, still: Bool, in shape: some Shape = .capsule) -> some View {
        modifier(GlassControl(ink: ink, strength: strength, still: still, shape: shape))
    }
}
