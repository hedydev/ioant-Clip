import XCTest
import StoreKitTest

final class CommerceStoreKitUITests: XCTestCase {
    @MainActor func testPurchaseButtonCompletesStoreKitPurchase() throws {
        let configuration = try XCTUnwrap(
            Bundle(for: CommerceStoreKitUITests.self).url(forResource: "ClipCommerce", withExtension: "storekit")
        )
        let session = try SKTestSession(contentsOf: configuration)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let app = XCUIApplication()
        app.launchArguments = ["--ui-storekit-test"]
        app.launch()

        let purchaseButton = app.buttons["purchaseProButton"]
        XCTAssertTrue(purchaseButton.waitForExistence(timeout: 30), "The Clip Pro purchase button did not load")
        XCTAssertTrue(purchaseButton.isEnabled, "The purchase button should be enabled before purchase")
        purchaseButton.tap()

        let proStatus = app.staticTexts["purchaseStatusPro"]
        XCTAssertTrue(proStatus.waitForExistence(timeout: 30), "StoreKit purchase did not unlock Pro in the app")
        print("PASS: app UI purchase button completes StoreKit purchase")
    }
}
