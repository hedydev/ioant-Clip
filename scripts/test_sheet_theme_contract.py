from pathlib import Path
root=Path(__file__).resolve().parents[1]
sheet=(root/"App/DesignSystem/Presentation/ClipSheet.swift").read_text()
theme=(root/"App/DesignSystem/Theme/ThemePreferences.swift").read_text()
library=(root/"App/Features/Library/LibraryView.swift").read_text()
assert "@EnvironmentObject private var themePreferences: ThemePreferences" in sheet
assert ".preferredColorScheme(themePreferences.appearance.preferredScheme)" in sheet
assert ".environment(\\.clipTheme, ClipTheme(accent: themePreferences.accent))" in sheet
assert ".tint(themePreferences.accent.color)" in sheet
assert "case .system: nil" in theme and "case .light: .light" in theme and "case .dark: .dark" in theme
assert '.sheet(isPresented: $appSettings)' in library and 'ClipSheet(title: "settings.title"' in library
assert ".id(themePreferences" not in sheet
print("PASS: shared iOS sheet observes live theme, system clears override, no forced presentation recreation")
