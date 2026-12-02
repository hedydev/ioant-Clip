import SwiftUI

/// Miniature of native chrome; never renders or modifies saved content.
struct ThemePreview: View {
    @Environment(\.clipTheme) private var theme
    @EnvironmentObject private var language: LanguagePreferences
    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.small) {
            Text(verbatim: language.localized("settings.appearance.preview"))
                .font(.caption).foregroundStyle(theme.secondaryText)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: LayoutMetrics.small) {
                    Label { Text(verbatim: language.localized("library.all")) } icon: { Image(systemName: "tray.full") }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.action)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(LayoutMetrics.xSmall)
                        .background(theme.selectedFilter, in: RoundedRectangle(cornerRadius: 5))
                    ForEach(0..<3) { index in
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(index == 0 ? theme.action.opacity(0.65) : theme.divider).frame(width: 40, height: 4)
                            Capsule().fill(theme.divider).frame(height: 3)
                        }
                        .padding(LayoutMetrics.xSmall)
                        .background(index == 0 ? theme.selectedRow : Color.clear)
                    }
                }
                .padding(LayoutMetrics.small)
                .frame(maxWidth: 112, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.sidebarSurface)
                Rectangle().fill(theme.divider).frame(width: 1)
                VStack(alignment: .leading, spacing: LayoutMetrics.small) {
                    Label { Text(verbatim: language.localized("reader.original")) } icon: { Image(systemName: "doc.richtext") }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.action)
                        .padding(LayoutMetrics.xSmall)
                        .background(theme.selectedFilter, in: RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().fill(theme.action.opacity(0.6)).frame(width: 56, height: 5)
                        Capsule().fill(theme.divider).frame(height: 4)
                        Capsule().fill(theme.divider).frame(height: 4).padding(.trailing, 18)
                        RoundedRectangle(cornerRadius: 4).fill(theme.selectedFilter).frame(height: 22)
                    }
                    .padding(LayoutMetrics.small)
                    .frame(maxWidth: .infinity)
                    .background(theme.panelSurface, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(LayoutMetrics.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.readerSurface)
            }
            .frame(height: 142)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(theme.divider, lineWidth: 1) }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
