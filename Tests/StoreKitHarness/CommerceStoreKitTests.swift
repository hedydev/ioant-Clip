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
        let session = try SKTestSession(contentsOf: config)
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let controller = ClipPurchaseController()
        guard controller.configured else { XCTFail("Harness product Info.plist key missing"); return }
        await controller.refreshEntitlements()
        XCTAssertEqual(controller.access, .free)
        await controller.loadProduct()
        XCTAssertEqual(controller.product?.id, ClipPurchaseController.proposedProductID)
        guard controller.product?.type == .nonConsumable else { XCTFail("Local StoreKit product missing"); return }
        // SKTestSession creates a local purchase, then the actual production
        // controller reads verified StoreKit 2 evidence. Never issue real payment.
        try session.buyProduct(productIdentifier: ClipPurchaseController.proposedProductID)
        try await waitFor(.pro, controller)
        await controller.recoverUnfinishedTransactions()
        print("PASS: signed non-consumable purchase restored from currentEntitlements")

        // Recreate the controller with no cached Pro state (new-launch semantics).
        let restored = ClipPurchaseController()
        XCTAssertEqual(restored.access, .unverified)
        await restored.refreshEntitlements()
        XCTAssertEqual(restored.access, .pro)
        print("PASS: automatic restore with fresh controller")
        await restored.restore()
        XCTAssertEqual(restored.access, .pro)
        XCTAssertEqual(restored.notice, "settings.purchase.restored")
        print("PASS: explicit AppStore.sync restore")

        let transaction = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == ClipPurchaseController.proposedProductID })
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
        XCTFail("Expected \(expected), got \(controller.access)")
    }
}
