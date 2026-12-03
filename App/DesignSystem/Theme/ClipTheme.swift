import SwiftUI

/// Semantic roles, not view-specific hard-coded brand colors.
/// Keep native text, status and presentation roles; tint app-owned surfaces.
struct ClipTheme {
    let accent: AppAccent
    var action: Color { accent.color }
    var primaryText: Color { .primary }
    var secondaryText: Color { .secondary }
    var sidebarSurface: Color { accent.palette.adaptive(\.sidebar) }
    var chromeSurface: Color { accent.palette.adaptive(\.chrome) }
    var readerSurface: Color { accent.palette.adaptive(\.reader) }
    var panelSurface: Color { accent.palette.adaptive(\.panel) }
    var selectedRow: Color { accent.palette.adaptive(\.selected) }
    var selectedFilter: Color { accent.palette.adaptive(\.filter) }
    var divider: Color { accent.palette.adaptive(\.divider) }
    var success: Color { .green }
    var warning: Color { .orange }
    var destructive: Color { .red }
    func columnSeparator(for scheme: ColorScheme) -> Color {
        accent.palette.resolved(dark: scheme == .dark).divider.color
    }
}

/// A one-device-pixel divider for themed chrome.
struct ClipThemeDivider: View {
    @Environment(\.clipTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        Rectangle().fill(theme.divider)
            .frame(height: 1 / max(displayScale, 1))
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

private struct ClipThemeKey: EnvironmentKey {
    static let defaultValue = ClipTheme(accent: .purple)
}
extension EnvironmentValues {
    var clipTheme: ClipTheme {
        get { self[ClipThemeKey.self] }
        set { self[ClipThemeKey.self] = newValue }
    }
}

struct AppThemeScope<Content: View>: View {
    @ObservedObject var preferences: ThemePreferences
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .environmentObject(preferences)
            .environment(\.clipTheme, ClipTheme(accent: preferences.accent))
            .tint(preferences.accent.color)
            .preferredColorScheme(preferences.appearance.preferredScheme)
    }
}
