import XCTest
import StoreKit
import StoreKitTest
@testable import ClipCommerceHarness

final class CommerceStoreKitTests: XCTestCase {
    @MainActor func testPurchaseRestoreRefundAndEmptyRestore() async throws {
        // Never reset transactions in the daily or production application.
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.ioant.clip.commerce-harness")
        guard Bundle.main.bundleIdentifier == "com.ioant.clip.commerce-harness" else { return }
        let config = try XCTUnwrap(Bundle.main.url(forResource: "ClipCommerce", withExtension: "storekit"))
        print("STOREKIT_STAGE session.initialize")
        let session = try SKTestSession(contentsOf: config)
        print("STOREKIT_STAGE session.initialized")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        print("STOREKIT_STAGE controller.initialized")
        let controller = ClipPurchaseController()
        guard controller.configured else { XCTFail("Harness product Info.plist key missing"); return }
        await controller.refreshEntitlements()
        XCTAssertEqual(controller.access, .free)
        print("STOREKIT_STAGE product.load")
        await controller.loadProduct()
        XCTAssertEqual(controller.product?.id, ClipPurchaseController.proposedProductID)
        guard controller.product?.type == .nonConsumable else { XCTFail("Local StoreKit product missing"); return }
        // The local product name and price prove fixture metadata is loaded.
        // No real app identifier or App Store credentials are used.
        guard controller.product?.displayName == "Clip Pro (Test)" ||
              controller.product?.displayName == "Clip Pro（测试）" else {
            XCTFail("Unexpected product metadata; refusing to purchase")
            return
        }
        print("STOREKIT_STAGE product.loaded")
        // Mirror ClipApp startup: subscribe before starting a purchase so
        // StoreKit can deliver the signed transaction update to the controller.
        let transactionUpdates = Task { await controller.observeTransactions() }
        defer { transactionUpdates.cancel() }
        for _ in 0..<50 {
            if controller.isObservingTransactions { break }
            await Task.yield()
        }
        XCTAssertTrue(controller.isObservingTransactions, "Transaction updates listener did not start")
        print("STOREKIT_STAGE transaction_updates.listening")
        // Keep this unit harness deterministic: SKTestSession creates a signed
        // local transaction without requiring an interactive StoreKit sheet.
        // Product.purchase() is covered separately by an app UI test.
        print("STOREKIT_STAGE testPurchase.begin")
        let testTransaction = try await session.buyProduct(identifier: ClipPurchaseController.proposedProductID, options: [])
        guard testTransaction.environment == .xcode else {
            XCTFail("Unexpected transaction environment; stopping")
            return
        }
        print("STOREKIT_STAGE testPurchase.returned")
        try await waitForObservedAccess(.pro, controller)
        var foundXcode = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == ClipPurchaseController.proposedProductID,
               transaction.environment == .xcode, transaction.revocationDate == nil {
                foundXcode = true
            }
        }
        guard foundXcode else { XCTFail("No verified local Xcode transaction"); return }
        XCTAssertNil(ClipPurchasePolicy.maximumLocalClips(for:controller.access))
        XCTAssertTrue(ClipPurchasePolicy.permitsCloudActivation(for:controller.access))
        await controller.recoverUnfinishedTransactions()
        print("PASS: signed non-consumable purchase restored from currentEntitlements")

        // Recreate the controller with no cached Pro state (new-launch semantics).
        let restored = ClipPurchaseController()
        XCTAssertEqual(restored.access, .unverified)
        await restored.refreshEntitlements()
        XCTAssertEqual(restored.access, .pro)
        print("PASS: automatic restore with fresh controller")
        print("STOREKIT_STAGE restore.begin")
        await restored.restore()
        XCTAssertEqual(restored.access, .pro)
        XCTAssertEqual(restored.notice, "settings.purchase.restored")
        print("PASS: explicit AppStore.sync restore")

        let transaction = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == ClipPurchaseController.proposedProductID })
        print("STOREKIT_STAGE refund.begin")
        try session.refundTransaction(identifier: transaction.identifier)
        try await waitForObservedAccess(.free, restored)
        XCTAssertEqual(ClipPurchasePolicy.maximumLocalClips(for:restored.access),15)
        XCTAssertFalse(ClipPurchasePolicy.permitsCloudActivation(for:restored.access))
        print("PASS: refund removes Pro entitlement")
        await restored.restore()
        XCTAssertEqual(restored.access, .free)
        XCTAssertEqual(restored.notice, "settings.purchase.none")
        print("PASS: restore without valid purchase remains Free")
    }

    @MainActor private func waitForObservedAccess(_ expected: ClipPurchasePolicy.Access, _ controller: ClipPurchaseController) async throws {
        for _ in 0..<40 {
            if controller.access == expected { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw NSError(domain: "CommerceHarness.TransactionUpdateTimeout", code: 1, userInfo: [NSLocalizedDescriptionKey: "Transaction updates did not produce \(expected); got \(controller.access)"])
    }

    @MainActor private func waitFor(_ expected: ClipPurchasePolicy.Access, _ controller: ClipPurchaseController) async throws {
        for _ in 0..<40 {
            await controller.refreshEntitlements()
            if controller.access == expected { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw NSError(domain: "CommerceHarness.EntitlementTimeout", code: 1, userInfo: [NSLocalizedDescriptionKey: "Expected \(expected), got \(controller.access)"])
    }
}
