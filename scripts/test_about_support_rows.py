from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / "App/Features/Settings/AboutSupportSection.swift").read_text()
assert source.count("AboutSupportRow(title:") == 2
assert source.count(".buttonStyle(.plain)") == 2
assert "UsageGuideView()" in source and "NavigationLink" in source
assert "HStack(spacing: LayoutMetrics.small)" in source
assert ".frame(width: Self.iconWidth, alignment: .center)" in source
assert ".frame(width: 16, alignment: .trailing)" in source
assert ".foregroundStyle(theme.action)" in source
assert ".frame(minHeight: ClipControlMetrics.actionTarget)" in source
assert "AboutSupportRow.iconWidth + LayoutMetrics.small" in source
assert 'indicator: "chevron.right"' in source and 'indicator: "arrow.up.right"' in source
print("PASS: shared support row alignment, theme, platform hit targets and native destinations")
