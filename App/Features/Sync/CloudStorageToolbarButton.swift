import SwiftUI

/// Green indicates the current linked iCloud identity was verified this session.
/// No yellow badge or persisted connection claim; activity follows real dispatch.
struct CloudStorageToolbarButton: View {
    @Environment(\.clipTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    let action: () -> Void
    private var statusKey: String {
        if store.activeCloudAccount == nil { return "sync.local" }
        return store.cloudConnected ? "sync.v2.accountVerified" : "sync.v2.accountUnverified"
    }
    private var syncing: Bool {
        store.activeCloudAccount != nil && store.cloudActivity != nil
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: store.activeCloudAccount == nil ? "internaldrive" : "icloud")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(theme.action)
                .symbolEffect(.pulse, options: .repeating, isActive: syncing && !reduceMotion)
                .frame(width: 28, height: 24)
                .overlay(alignment: .topTrailing) {
                    if store.cloudConnected {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                            .padding(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
        .accessibilityLabel(Text(verbatim: language.localized("sync.title")))
        .accessibilityValue(Text(verbatim: language.localized(statusKey)))
        .accessibilityIdentifier("clip-cloud-storage")
        #if os(macOS)
        .help(Text(verbatim: language.localized("sync.title")))
        #endif
    }
}
