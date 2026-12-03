import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: LocalizedStringKey { LocalizedStringKey(localizationKey) }
    var localizationKey: String {
        switch self {
        case .system: "settings.appearance.system"
        case .light: "settings.appearance.light"
        case .dark: "settings.appearance.dark"
        }
    }
    var preferredScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

/// Accent identity is deliberately separate from a persisted TagColor.
enum AppAccent: String, CaseIterable, Identifiable {
    case blue, purple, teal, green, orange, pink, graphite
    var id: String { rawValue }
    var label: LocalizedStringKey { LocalizedStringKey(localizationKey) }
    var localizationKey: String {
        switch self {
        case .blue: "color.blue"
        case .purple: "color.purple"
        case .teal: "color.teal"
        case .green: "color.green"
        case .orange: "color.orange"
        case .pink: "color.pink"
        case .graphite: "color.graphite"
        }
    }
    /// Stable persisted identities; only the visual palette changes.
    var palette: AccentPalette {
        switch self {
        case .blue:     AccentPalette(swatch: 0x8FAFD9, lightAction: 0x395E98, darkAction: 0xA9C7F0)
        case .purple:   AccentPalette(swatch: 0xB29BD9, lightAction: 0x6C4AA1, darkAction: 0xC9B2F0)
        case .teal:     AccentPalette(swatch: 0x83BEB9, lightAction: 0x236B68, darkAction: 0x9AD6D0)
        case .green:    AccentPalette(swatch: 0x99BEA2, lightAction: 0x346A4B, darkAction: 0xB0D5B7)
        case .orange:   AccentPalette(swatch: 0xDDB08A, lightAction: 0x915321, darkAction: 0xF0C198)
        case .pink:     AccentPalette(swatch: 0xD7A3BA, lightAction: 0x984666, darkAction: 0xEDB4CC)
        case .graphite: AccentPalette(swatch: 0xA6ABB6, lightAction: 0x505968, darkAction: 0xC3CBD7)
        }
    }
    /// Action text/icons need stronger contrast than the pastel swatch.
    var color: Color { palette.adaptive(\.action) }
    var swatchColor: Color { palette.adaptive(\.swatch) }
}

struct ThemeRGB: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    init(_ hex: UInt32) {
        red = Double((hex >> 16) & 255) / 255
        green = Double((hex >> 8) & 255) / 255
        blue = Double(hex & 255) / 255
    }
    private init(red: Double, green: Double, blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }
    func blended(with other: ThemeRGB, amount: Double) -> ThemeRGB {
        ThemeRGB(red: red + (other.red - red) * amount,
                 green: green + (other.green - green) * amount,
                 blue: blue + (other.blue - blue) * amount)
    }
    var color: Color { Color(red: red, green: green, blue: blue) }
    var cssHex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
    private var luminance: Double {
        func linear(_ n: Double) -> Double { n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
    func contrast(with other: ThemeRGB) -> Double {
        (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
    }
}

/// Owned UI colors, never a filter on archived HTML, media or tag colors.
struct ThemeSurfaceColors {
    let action: ThemeRGB
    let swatch: ThemeRGB
    let sidebar: ThemeRGB
    let chrome: ThemeRGB
    let reader: ThemeRGB
    let panel: ThemeRGB
    let selected: ThemeRGB
    let filter: ThemeRGB
    let divider: ThemeRGB
}

struct AccentPalette {
    let swatch: ThemeRGB
    let lightAction: ThemeRGB
    let darkAction: ThemeRGB
    init(swatch: UInt32, lightAction: UInt32, darkAction: UInt32) {
        self.swatch = ThemeRGB(swatch)
        self.lightAction = ThemeRGB(lightAction)
        self.darkAction = ThemeRGB(darkAction)
    }
    func resolved(dark: Bool) -> ThemeSurfaceColors {
        let action = dark ? darkAction : lightAction
        let tint = dark ? darkAction : swatch
        let neutral = ThemeRGB(dark ? 0x202024 : 0xFDFDFE)
        let sidebar = neutral.blended(with: tint, amount: dark ? 0.075 : 0.105)
        let chrome = neutral.blended(with: tint, amount: 0.04)
        let reader = neutral.blended(with: tint, amount: dark ? 0.055 : 0.075)
        let panel = ThemeRGB(dark ? 0x29292D : 0xFFFFFF).blended(with: tint, amount: dark ? 0.045 : 0.015)
        return ThemeSurfaceColors(action: action, swatch: dark ? darkAction : swatch,
            sidebar: sidebar, chrome: chrome, reader: reader, panel: panel,
            selected: sidebar.blended(with: tint, amount: dark ? 0.15 : 0.30),
            filter: sidebar.blended(with: tint, amount: dark ? 0.13 : 0.25),
            divider: sidebar.blended(with: action, amount: dark ? 0.30 : 0.23))
    }
    /// Follow the actual presenting appearance, including native sheets.
    func adaptive(_ role: KeyPath<ThemeSurfaceColors, ThemeRGB>) -> Color {
        let light = resolved(dark: false)[keyPath: role]
        let dark = resolved(dark: true)[keyPath: role]
        #if os(macOS)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb.red), green: CGFloat(rgb.green), blue: CGFloat(rgb.blue), alpha: 1)
        })
        #elseif os(iOS)
        return Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb.red), green: CGFloat(rgb.green), blue: CGFloat(rgb.blue), alpha: 1)
        })
        #else
        return light.color
        #endif
    }
}

@MainActor final class ThemePreferences: ObservableObject {
    private let defaults: UserDefaults
    static let appearanceKey = "ioant.clip.preferences.appearance.v1"
    static let accentKey = "ioant.clip.preferences.accent.v1"

    @Published var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Self.appearanceKey) }
    }
    @Published var accent: AppAccent {
        didSet { defaults.set(accent.rawValue, forKey: Self.accentKey) }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = AppAppearance(rawValue: defaults.string(forKey: Self.appearanceKey) ?? "") ?? .system
        accent = AppAccent(rawValue: defaults.string(forKey: Self.accentKey) ?? "") ?? .purple
    }
    func reset() {
        appearance = .system
        accent = .purple
    }
}
