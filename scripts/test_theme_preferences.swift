import Foundation
import SwiftUI

@main struct ThemePreferenceTest {
    @MainActor static func main() {
        let name = "ioant-clip-theme-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = ThemePreferences(defaults: defaults)
        precondition(model.appearance == .system && model.accent == .purple)
        precondition(AppAppearance.system.preferredScheme == nil)
        precondition(AppAppearance.light.preferredScheme == .light)
        precondition(AppAppearance.dark.preferredScheme == .dark)
        precondition(AppAccent.allCases.count == 7)
        for appearance in AppAppearance.allCases {
            for accent in AppAccent.allCases {
                model.appearance = appearance
                model.accent = accent
                let restored = ThemePreferences(defaults: defaults)
                precondition(restored.appearance == appearance && restored.accent == accent)
            }
        }
        var worst = Double.infinity
        for accent in AppAccent.allCases {
            for dark in [false, true] {
                let p = accent.palette.resolved(dark: dark)
                let surfaces = [p.sidebar, p.chrome, p.reader, p.panel, p.selected, p.filter]
                for surface in surfaces {
                    let ratio = p.action.contrast(with: surface)
                    worst = min(worst, ratio)
                    precondition(ratio >= 4.5, "Action contrast failed: \(accent.rawValue), dark=\(dark), ratio=\(ratio)")
                    let text = ThemeRGB(dark ? 0xF3F3F4 : 0x212126)
                    precondition(text.contrast(with: surface) >= 4.5)
                }
                precondition(p.sidebar != p.chrome && p.selected != p.sidebar && p.filter != p.sidebar)
                precondition(p.divider.contrast(with: p.sidebar) >= 1.2)
            }
        }
        print("PASS: 14 adaptive palettes, 84 action/background contrasts; minimum=\(worst)")
        model.reset()
        precondition(ThemePreferences(defaults: defaults).appearance == .system)
        precondition(ThemePreferences(defaults: defaults).accent == .purple)
        defaults.set("invalid", forKey: ThemePreferences.appearanceKey)
        defaults.set("invalid", forKey: ThemePreferences.accentKey)
        precondition(ThemePreferences(defaults: defaults).appearance == .system)
        precondition(ThemePreferences(defaults: defaults).accent == .purple)
        print("Theme preference: 21 mode/accent combinations, reset and fallback passed")
    }
}
