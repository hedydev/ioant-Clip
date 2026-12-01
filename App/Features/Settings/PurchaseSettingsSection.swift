import SwiftUI
struct PurchaseSettingsSection: View {
    @EnvironmentObject private var purchase: ClipPurchaseController
    @EnvironmentObject private var language: LanguagePreferences
    @EnvironmentObject private var store: LocalLibraryStore
    private var statusKey: String {
        switch purchase.access {
        case .notConfigured: "settings.purchase.preview"
        case .unverified: "settings.purchase.unverified"
        case .free: "settings.purchase.free"
        case .pro: "settings.purchase.pro"
        }
    }
    var body: some View {
        ModalSection(title: "settings.purchase.title") {
            LabeledContent { Text(verbatim: language.localized(statusKey)) } label: { Text(verbatim: language.localized("settings.purchase.status")) }
            LabeledContent {
                if let limit = store.localClipLimit {
                    Text(verbatim: "\(store.totalCount) / \(limit)").monospacedDigit()
                } else { Text(verbatim: language.localized("settings.purchase.unlimited")) }
            } label: { Text(verbatim: language.localized("settings.purchase.localClips")) }
            ModalDescription(key: "settings.purchase.proFeatures")
            if let code = purchase.accountCode {
                LabeledContent { Text(verbatim: code).monospacedDigit().textSelection(.enabled) }
                label: { Text(verbatim: language.localized("settings.purchase.accountCode")) }
            }
            if purchase.configured {
                if purchase.access != .pro, let product = purchase.product {
                    Button { Task { await purchase.purchase() } } label: {
                        HStack { Text(verbatim: language.localized("settings.purchase.upgrade")); Spacer(); Text(verbatim: product.displayPrice) }
                    }.buttonStyle(.borderedProminent).disabled(purchase.busy)
                }
                if purchase.access != .pro && purchase.productUnavailable {
                    ModalDescription(key: "settings.purchase.productUnavailable")
                    Button { Task { await purchase.loadProduct() } } label: {
                        Text(verbatim: language.localized("settings.purchase.retry"))
                    }.buttonStyle(.bordered).disabled(purchase.busy || purchase.loadingProduct)
                }
                if purchase.loadingProduct { ProgressView().controlSize(.small) }
                Button { Task { await purchase.restore() } } label: {
                    Text(verbatim: language.localized("settings.purchase.restore"))
                }
                    .buttonStyle(.bordered).disabled(purchase.busy)
                if purchase.busy { ProgressView().controlSize(.small) }
                if let notice = purchase.notice { ModalDescription(key: notice) }
            }
            ModalDescription(key: "settings.purchase.independent")
        }
        .task {
            await purchase.refreshEntitlements()
            await purchase.loadProduct()
            await purchase.loadAccountCode()
        }
    }
}
