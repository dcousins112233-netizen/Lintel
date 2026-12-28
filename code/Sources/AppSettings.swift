import AppKit
import Combine
import SwiftUI

enum Theme: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .system: "Follow System"
        }
    }

    /// nil means "inherit", which tracks the system setting live.
    var appearance: NSAppearance? {
        switch self {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .system: nil
        }
    }
}

/// User preferences, saved as they change. Launch arguments such as
/// `-theme dark -opacity 0.2` override them for one run without being saved.
@MainActor
final class AppSettings: ObservableObject {
    private let store = UserDefaults.standard

    @Published var theme: Theme { didSet { store.set(theme.rawValue, forKey: "theme") } }
    /// 0 = clear, 1 = nearly solid.
    @Published var opacity: Double { didSet { store.set(opacity, forKey: "opacity") } }
    /// How far into the notch the pointer goes before the island opens. 0 = its edge, 1 = nearly the top.
    @Published var openDepth: Double { didSet { store.set(openDepth, forKey: "openDepth") } }
    /// Clicking an app's red button quits it.
    @Published var redButtonQuits: Bool { didSet { store.set(redButtonQuits, forKey: "redButtonQuits") } }
    /// Even if the app has other windows open.
    @Published var redButtonAlways: Bool { didSet { store.set(redButtonAlways, forKey: "redButtonAlways") } }

    /// Bundle identifiers of apps the red button never quits.
    @Published var redButtonExceptions: [String] { didSet { store.set(redButtonExceptions, forKey: "redButtonExceptions") } }
    /// Volume and brightness sliders at the screen edges.
    @Published var edgeSliders: Bool { didSet { store.set(edgeSliders, forKey: "edgeSliders") } }

    init() {
        theme = Theme(rawValue: store.string(forKey: "theme") ?? "") ?? .system
        let saved = store.object(forKey: "opacity") == nil ? 0.35 : store.double(forKey: "opacity")
        opacity = min(max(saved, 0), 1)
        openDepth = min(max(store.double(forKey: "openDepth"), 0), 1)
        redButtonQuits = store.object(forKey: "redButtonQuits") == nil || store.bool(forKey: "redButtonQuits")
        redButtonAlways = store.bool(forKey: "redButtonAlways")
        redButtonExceptions = store.stringArray(forKey: "redButtonExceptions") ?? []
        edgeSliders = store.object(forKey: "edgeSliders") == nil || store.bool(forKey: "edgeSliders")
    }
}

/// How strongly the glass is tinted, and how much extra backing text gets.
enum Legibility {
    /// Tint coverage behind text that keeps even secondary text above a 4.5:1
    /// contrast ratio when the wallpaper is the worst case (white on dark, black on light).
    static let minimumCoverage = 0.62
    static let maximumTint = 0.94
    /// From this setting up, text always has `minimumCoverage`. Below it the backing
    /// fades away, so the clear end is bare glass and text relies on `halo`.
    static let fullBackingFrom = 0.35

    static func tint(opacity: Double) -> Double { opacity * maximumTint }

    /// How much of the background is covered behind text. Increase Contrast keeps the full backing.
    static func coverage(opacity: Double, highContrast: Bool) -> Double {
        let backing = highContrast ? 1 : min(opacity / fullBackingFrom, 1)
        return max(tint(opacity: opacity), minimumCoverage * backing)
    }

    /// Alpha for the plate behind text: tops up the tint to `coverage`.
    static func plate(opacity: Double, highContrast: Bool) -> Double {
        max(0, 1 - (1 - coverage(opacity: opacity, highContrast: highContrast)) / (1 - tint(opacity: opacity)))
    }

    /// Strength of the soft shadow that keeps text readable as the backing fades.
    static func halo(opacity: Double, highContrast: Bool) -> Double {
        0.75 * (1 - coverage(opacity: opacity, highContrast: highContrast) / minimumCoverage).clamped
    }
}

extension View {
    /// A tight edge plus a soft glow behind text and symbols on clear glass.
    func halo(_ color: Color) -> some View { shadow(color: color, radius: 0.8).shadow(color: color, radius: 4) }
}

private extension Double {
    var clamped: Double { min(max(self, 0), 1) }
}

/// One-run switches used for testing. They never change system settings.
enum LaunchOptions {
    static let pillPreview = UserDefaults.standard.bool(forKey: "pillPreview")
    static let chargePreview = UserDefaults.standard.bool(forKey: "chargePreview")
    /// Turns on opening at login, once. Settings has the switch.
    static let openAtLogin = UserDefaults.standard.bool(forKey: "openAtLogin")
    static let holdOpen = UserDefaults.standard.bool(forKey: "holdOpen")
    static let reduceTransparency = UserDefaults.standard.bool(forKey: "forceReduceTransparency")
    static let reduceMotion = UserDefaults.standard.bool(forKey: "forceReduceMotion")
}
