import AppKit
import Combine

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
    /// Clicking an app's red button quits it.
    @Published var redButtonQuits: Bool { didSet { store.set(redButtonQuits, forKey: "redButtonQuits") } }
    /// Even if the app has other windows open.
    @Published var redButtonAlways: Bool { didSet { store.set(redButtonAlways, forKey: "redButtonAlways") } }

    init() {
        theme = Theme(rawValue: store.string(forKey: "theme") ?? "") ?? .system
        let saved = store.object(forKey: "opacity") == nil ? 0.35 : store.double(forKey: "opacity")
        opacity = min(max(saved, 0), 1)
        redButtonQuits = store.object(forKey: "redButtonQuits") == nil || store.bool(forKey: "redButtonQuits")
        redButtonAlways = store.bool(forKey: "redButtonAlways")
    }
}

/// How strongly the glass is tinted, and how much extra backing text needs.
enum Legibility {
    /// Tint coverage behind text that keeps even secondary text above a 4.5:1
    /// contrast ratio when the wallpaper is the worst case (white on dark, black on light).
    static let minimumCoverage = 0.62
    static let maximumTint = 0.94

    static func tint(opacity: Double) -> Double { opacity * maximumTint }

    /// Alpha for the plate behind text: tops up the tint to `minimumCoverage`.
    static func plate(opacity: Double) -> Double {
        max(0, 1 - (1 - minimumCoverage) / (1 - tint(opacity: opacity)))
    }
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
