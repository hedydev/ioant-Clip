import SwiftUI

/// V2 local-only stage. Do not expose or instantiate the V1 cloud controller.
struct CloudStorageToolbarButton: View {
    @Environment(\.clipTheme) private var theme
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "internaldrive")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 28, height: 24)
                .foregroundStyle(theme.action)
        }
        .accessibilityLabel(Text("sync.title"))
        .accessibilityValue(Text("sync.local"))
        .accessibilityIdentifier("clip-cloud-storage")
        #if os(macOS)
        .help(Text("sync.title"))
        #endif
    }
}
