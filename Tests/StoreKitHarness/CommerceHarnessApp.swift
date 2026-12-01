import SwiftUI

// Isolated app identity: no Clip database, CloudKit or browser extensions.
@main struct CommerceHarnessApp: App {
    @StateObject private var purchase = ClipPurchaseController()

    var body: some Scene {
        WindowGroup("Clip StoreKit Local Test") {
            VStack(spacing: 16) {
                Text(purchase.access == .pro ? "Pro enabled" : "Free")
                    .accessibilityIdentifier(purchase.access == .pro ? "purchaseStatusPro" : "purchaseStatusFree")

                if let product = purchase.product {
                    Button("Buy Pro \(product.displayPrice)") {
                        Task { await purchase.purchase() }
                    }
                    .accessibilityIdentifier("purchaseProButton")
                    .disabled(purchase.busy || purchase.access == .pro)
                } else {
                    ProgressView()
                        .accessibilityIdentifier("purchaseLoading")
                }

                if let notice = purchase.notice {
                    Text(notice)
                        .accessibilityIdentifier("purchaseNotice")
                }
            }
            .padding()
            .task {
                await purchase.refreshEntitlements()
                await purchase.loadProduct()
                await purchase.loadAccountCode()
            }
            .task {
                await purchase.observeTransactions()
            }
        }
    }
}
