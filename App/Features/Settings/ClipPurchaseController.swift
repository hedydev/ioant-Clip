import Foundation
import StoreKit
import SwiftUI
import CryptoKit

/// Purchase authority is signed StoreKit evidence, never CloudKit identity or a cached flag.
@MainActor final class ClipPurchaseController: ObservableObject {
    static let proposedProductID = "com.ioant.clip.pro.lifetime"
    private let productID: String?
    @Published private(set) var access: ClipPurchasePolicy.Access = .notConfigured
    @Published private(set) var product: Product?
    @Published private(set) var loadingProduct = false
    @Published private(set) var productUnavailable = false
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var accountCode: String?
    private var generation = 0
    private var observing = false

    init(bundle: Bundle = .main) {
        // Normal application bundles configure the lifetime StoreKit product.
        // Local test access is evaluated separately by the library, not here.
        let configured = bundle.object(forInfoDictionaryKey: "ClipStoreProductID") as? String
        productID = configured == Self.proposedProductID ? configured : nil
        access = productID == nil ? .notConfigured : .unverified
    }
    var configured: Bool { productID != nil }
    var isObservingTransactions: Bool { observing }

    func observeTransactions() async {
        guard let productID, !observing else { return }
        observing = true
        defer { observing = false }
        for await update in StoreKit.Transaction.updates {
            guard !Task.isCancelled else { return }
            switch update {
            case .verified(let transaction) where transaction.productID == productID && transaction.productType == .nonConsumable:
                await refreshEntitlements()
                await transaction.finish()
            case .unverified(let transaction, _) where transaction.productID == productID:
                await refreshEntitlements()
            default: break
            }
        }
    }
    /// Recover a transaction interrupted before finish. Called at startup,
    /// independently of the optional cloud binding.
    func recoverUnfinishedTransactions() async {
        guard let productID else { return }
        for await result in StoreKit.Transaction.unfinished {
            guard !Task.isCancelled else { return }
            if case .verified(let transaction) = result,
               transaction.productID == productID, transaction.productType == .nonConsumable {
                await refreshEntitlements()
                await transaction.finish()
            }
        }
    }
    func refreshEntitlements() async {
        guard let productID else { return }
        generation += 1
        let requested = generation
        var evidence: [ClipPurchasePolicy.Evidence] = []
        for await result in StoreKit.Transaction.currentEntitlements {
            let transaction: StoreKit.Transaction
            let verified: Bool
            switch result {
            case .verified(let value): transaction = value; verified = true
            case .unverified(let value, _): transaction = value; verified = false
            }
            if transaction.productID == productID {
                evidence.append(.init(productID: transaction.productID, verified: verified,
                    nonConsumable: transaction.productType == .nonConsumable, revoked: transaction.revocationDate != nil))
            }
        }
        guard !Task.isCancelled, generation == requested else { return }
        access = ClipPurchasePolicy.access(productID: productID, evidence: evidence)
    }
    func loadProduct() async {
        guard let productID, !loadingProduct else { return }
        loadingProduct = true
        productUnavailable = false
        defer { loadingProduct = false }
        do {
            let products = try await Product.products(for: [productID])
            guard !Task.isCancelled else { return }
            product = products.first { $0.id == productID && $0.type == .nonConsumable }
            productUnavailable = product == nil
        } catch {
            if !Task.isCancelled { product = nil; productUnavailable = true }
        }
    }
    func loadAccountCode() async {
        accountCode = nil
        guard configured else { return }
        if #available(macOS 15.4, iOS 18.4, *) {
            if let result = try? await AppTransaction.shared,
               case .verified(let transaction) = result, !Task.isCancelled {
                accountCode = SHA256.hash(data: Data(transaction.appTransactionID.utf8))
                    .prefix(5).map { String(format: "%02X", Int($0)) }.joined()
            }
        }
    }
    func restore() async {
        guard configured, !busy else { return }
        busy = true; notice = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            notice = access == .pro ? "settings.purchase.restored" : access == .unverified ? "settings.purchase.failed" : "settings.purchase.none"
        } catch { notice = "settings.purchase.failed" }
    }
    func purchase() async {
        guard let product, let productID, access != .pro, !busy else { return }
        busy = true; notice = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result,
                      transaction.productID == productID, transaction.productType == .nonConsumable else {
                    notice = "settings.purchase.failed"; return
                }
                await refreshEntitlements()
                await transaction.finish()
                notice = access == .pro ? "settings.purchase.restored" : "settings.purchase.failed"
            case .pending: notice = "settings.purchase.pending"
            case .userCancelled: break
            @unknown default: notice = "settings.purchase.failed"
            }
        } catch { notice = "settings.purchase.failed" }
    }
}
