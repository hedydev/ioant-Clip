import XCTest
@testable import ClipCore
final class ClipCommerceTests: XCTestCase {
    func testExactPlainTextLocalProTestClip() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db=try ClipLocalRepository(root:root)
        XCTAssertFalse(try db.hasLocalProTestClip())
        for part in [
            NotePart(text:"Freecat"),
            NotePart(text:" freecat "),
            NotePart(text:"freecat and more"),
            NotePart(html:"<p>freecat</p>",text:"freecat"),
            NotePart(text:"freecat",sourceURL:"https://example.org")
        ] {
            try db.insert(Note(title:"freecat",parts:[part]))
            XCTAssertFalse(try db.hasLocalProTestClip())
        }
        try db.insert(Note(title:"merged",parts:[.init(text:"freecat"),.init(text:"another part")]))
        XCTAssertFalse(try db.hasLocalProTestClip())
        let marker=Note(title:"any title",parts:[.init(text:"freecat")])
        try db.insert(marker)
        XCTAssertTrue(try db.hasLocalProTestClip())
        let reopened=try ClipLocalRepository(root:root,create:false)
        XCTAssertTrue(try reopened.hasLocalProTestClip())
        try reopened.delete([marker.id])
        XCTAssertFalse(try db.hasLocalProTestClip())
    }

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
