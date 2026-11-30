import SwiftUI

/// Reflect local authorization only; not a live network success indicator.
struct CloudStorageToolbarButton: View {
    @Environment(\.clipTheme) private var theme
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: store.activeCloudAccount == nil ? "internaldrive" : "icloud")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 28, height: 24)
                .foregroundStyle(theme.action)
        }
        .accessibilityLabel(Text(verbatim: language.localized("sync.title")))
        .accessibilityValue(Text(verbatim: language.localized(store.activeCloudAccount == nil ? "sync.local" : "sync.bound")))
        .accessibilityIdentifier("clip-cloud-storage")
        #if os(macOS)
        .help(Text(verbatim: language.localized("sync.title")))
        #endif
    }
}
