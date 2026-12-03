import SwiftUI

/// The product identity is independent of the user's selected accent.
struct SettingsBrandHeader: View {
    @EnvironmentObject private var language: LanguagePreferences

    var body: some View {
        HStack(alignment: .center, spacing: LayoutMetrics.medium) {
            Image("ClipBrandLogo")
                .renderingMode(.original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) {
                Text(verbatim: "ioant Clip")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: language.localized("settings.brand.description"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("clipSettingsBrandHeader")
    }
}
