import SwiftUI

/// Reflect local authorization only; not a live network success indicator.
struct CloudStorageToolbarButton: View {
    @Environment(\.clipTheme) private var theme
    @EnvironmentObject private var store: LocalLibraryStore
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: store.activeCloudAccount == nil ? "internaldrive" : "icloud")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 28, height: 24)
                .foregroundStyle(theme.action)
        }
        .accessibilityLabel(Text("sync.title"))
        .accessibilityValue(Text(store.activeCloudAccount == nil ? "sync.local" : "sync.bound"))
        .accessibilityIdentifier("clip-cloud-storage")
        #if os(macOS)
        .help(Text("sync.title"))
        #endif
    }
}
