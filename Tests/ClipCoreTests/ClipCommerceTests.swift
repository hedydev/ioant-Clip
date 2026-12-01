import XCTest
@testable import ClipCore
final class ClipCommerceTests: XCTestCase {
    func testPurchaseEvidence() {
        let id = "com.ioant.clip.pro.lifetime"
        func e(_ product: String, _ verified: Bool, _ kind: Bool, _ revoked: Bool) -> ClipPurchasePolicy.Evidence {
            .init(productID: product, verified: verified, nonConsumable: kind, revoked: revoked)
        }
        XCTAssertEqual(ClipPurchasePolicy.access(productID:nil,evidence:[e(id,true,true,false)]),.notConfigured)
        XCTAssertEqual(ClipPurchasePolicy.access(productID:id,evidence:[]),.free)
        XCTAssertEqual(ClipPurchasePolicy.access(productID:id,evidence:[e("other",true,true,false)]),.free)
        XCTAssertEqual(ClipPurchasePolicy.access(productID:id,evidence:[e(id,false,true,false)]),.unverified)
        XCTAssertEqual(ClipPurchasePolicy.access(productID:id,evidence:[e(id,true,false,false)]),.free)
        XCTAssertEqual(ClipPurchasePolicy.access(productID:id,evidence:[e(id,true,true,true)]),.free)
        XCTAssertEqual(ClipPurchasePolicy.access(productID:id,evidence:[e(id,true,true,false)]),.pro)
    }
}
