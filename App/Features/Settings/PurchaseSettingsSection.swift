import SwiftUI

struct PurchaseSettingsSection: View {
    @EnvironmentObject private var purchase: ClipPurchaseController
    @EnvironmentObject private var language: LanguagePreferences
    @EnvironmentObject private var store: LocalLibraryStore
    @Environment(\.clipTheme) private var theme
    var parentSize: CGSize = PresentationMetrics.mainDefault
    @State private var showingPaywall = false

    private var statusKey: String {
        switch store.purchaseAccess {
        case .notConfigured: "settings.purchase.free"
        case .unverified: "settings.purchase.unverified"
        case .free: "settings.purchase.free"
        case .pro: "settings.purchase.pro"
        }
    }

    var body: some View {
        ModalSection(title: "settings.purchase.title") {
            Button { showingPaywall = true } label: {
                HStack(spacing: LayoutMetrics.medium) {
                    Image("ClipBrandLogo")
                        .renderingMode(.original).resizable().scaledToFit()
                        .frame(width: 38,height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) {
                        Text(verbatim: "Clip 💎 Pro").font(.headline).foregroundStyle(ClipProPalette.ink)
                        Text(verbatim: language.localized(statusKey)).font(.caption).foregroundStyle(ClipProPalette.mutedInk)
                        Text(verbatim: language.localized("settings.purchase.paywallDescription"))
                            .font(.callout).foregroundStyle(ClipProPalette.mutedInk)
                            .fixedSize(horizontal: false,vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(ClipProPalette.ink)
                }
                .padding(LayoutMetrics.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipProSurface(radius: 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("clip-pro-settings-entry")
            LabeledContent {
                if let limit = store.localClipLimit {
                    Text(verbatim: "\(store.totalCount) / \(limit)").monospacedDigit()
                } else { Text(verbatim: language.localized("settings.purchase.unlimited")) }
            } label: { Text(verbatim: language.localized("settings.purchase.localClips")) }
            if purchase.configured {
                Button { Task { await purchase.restore() } } label: {
                    Text(verbatim: language.localized("settings.purchase.restore"))
                }.disabled(purchase.busy)
                if let notice = purchase.notice { ModalDescription(key: notice) }
            }
        }
        .sheet(isPresented: $showingPaywall) {
            PurchasePaywallSheet(entry: .settings, parentSize: parentSize)
        }
        .task { await purchase.refreshEntitlements() }
    }
}
