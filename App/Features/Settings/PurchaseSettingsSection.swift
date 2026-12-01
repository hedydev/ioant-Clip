import SwiftUI
struct PurchaseSettingsSection: View {
    @EnvironmentObject private var purchase: ClipPurchaseController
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
            LabeledContent { Text(LocalizedStringKey(statusKey)) } label: { Text("settings.purchase.status") }
            if let code = purchase.accountCode {
                LabeledContent { Text(verbatim: code).monospacedDigit().textSelection(.enabled) }
                label: { Text("settings.purchase.accountCode") }
            }
            if purchase.configured {
                if purchase.access != .pro, let product = purchase.product {
                    Button { Task { await purchase.purchase() } } label: {
                        HStack { Text("settings.purchase.upgrade"); Spacer(); Text(verbatim: product.displayPrice) }
                    }.buttonStyle(.borderedProminent).disabled(purchase.busy)
                }
                Button("settings.purchase.restore") { Task { await purchase.restore() } }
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
