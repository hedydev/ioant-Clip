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
        // Only the isolated Xcode test service can create this transaction.
        print("STOREKIT_STAGE product.loaded")
        print("STOREKIT_STAGE testPurchase.begin")
        do {
            let transaction = try await session.buyProduct(identifier: ClipPurchaseController.proposedProductID, options: [])
            guard transaction.environment == .xcode else {
                XCTFail("Unexpected transaction environment; stopping")
                return
            }
        } catch {
            let failure = error as NSError
            print("STOREKIT_STAGE testPurchase.failed domain=\(failure.domain) code=\(failure.code) error=\(error)")
            throw error
        }
        print("STOREKIT_STAGE testPurchase.returned")
        try await waitFor(.pro, controller)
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
        try await waitFor(.free, restored)
        print("PASS: refund removes Pro entitlement")
        await restored.restore()
        XCTAssertEqual(restored.access, .free)
        XCTAssertEqual(restored.notice, "settings.purchase.none")
        print("PASS: restore without valid purchase remains Free")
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
