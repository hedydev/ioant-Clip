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
        let reopened=try ClipLocalRepository(root:root,create:false)
        #if CLIP_CLOUDKIT_PRODUCTION
        XCTAssertFalse(try db.hasLocalProTestClip())
        XCTAssertFalse(try reopened.hasLocalProTestClip())
        #else
        XCTAssertTrue(try db.hasLocalProTestClip())
        XCTAssertTrue(try reopened.hasLocalProTestClip())
        #endif
        // Both environments preserve the marker as ordinary user content.
        XCTAssertNotNil(try reopened.note(marker.id))
        try reopened.delete([marker.id])
        XCTAssertFalse(try db.hasLocalProTestClip())
    }

    func testMarkerEntitlement() {
        let favorite = ClipMarker(kind: .favorite, color: .red)
        for access in [ClipPurchasePolicy.Access.free, .unverified, .notConfigured] {
            XCTAssertFalse(ClipPurchasePolicy.permitsMarkers(for: access))
            XCTAssertNil(ClipPurchasePolicy.markerForEdit(access: access, existing: nil, requested: favorite))
            XCTAssertEqual(ClipPurchasePolicy.markerForEdit(access: access, existing: favorite, requested: nil), favorite)
        }
        XCTAssertTrue(ClipPurchasePolicy.permitsMarkers(for: .pro))
        XCTAssertEqual(ClipPurchasePolicy.markerForEdit(access: .pro, existing: nil, requested: favorite), favorite)
        XCTAssertNil(ClipPurchasePolicy.markerForEdit(access: .pro, existing: favorite, requested: nil))
    }

    func testCaptureDefaultTag() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db=try ClipLocalRepository(root:root)
        XCTAssertTrue(try db.createTag(name:"Research",color:.purple))
        let note=Note(title:"capture",parts:[.init(text:"fixture")])
        try db.insert(note,defaultTag:"research")
        XCTAssertEqual(try db.note(note.id)?.tags,["Research"])
        let missing=Note(title:"missing",parts:[.init(text:"fixture")])
        try db.insert(missing,defaultTag:"deleted")
        XCTAssertEqual(try db.note(missing.id)?.tags,[])
        XCTAssertEqual(try db.tagDefinitions().map(\.name),["Research"])
    }

    func testCustomTagLimitAndExistingTags() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        for access in [ClipPurchasePolicy.Access.free,.unverified,.notConfigured] {
            XCTAssertEqual(ClipPurchasePolicy.maximumCustomTags(for:access),3)
        }
        XCTAssertNil(ClipPurchasePolicy.maximumCustomTags(for:.pro))
        let db=try ClipLocalRepository(root:root,maximumCustomTags:3)
        for tag in ["A","B","C"] { XCTAssertTrue(try db.createTag(name:tag,color:.gray)) }
        let note=Note(title:"clip",parts:[.init(text:"fixture")])
        try db.insert(note)
        XCTAssertThrowsError(try db.createTag(name:"D",color:.gray)) { XCTAssertEqual($0 as? ClipPurchasePolicy.LimitError,.customTagLimit) }
        XCTAssertThrowsError(try db.acceptTagSuggestion("D",for:note.id,color:.gray))
        XCTAssertTrue(try db.acceptTagSuggestion("A",for:note.id,color:.gray))
        let pro=try ClipLocalRepository(root:root,create:false)
        XCTAssertTrue(try pro.createTag(name:"D",color:.gray))
        XCTAssertEqual(try db.tagDefinitions().count,4)
        XCTAssertTrue(try db.acceptTagSuggestion("D",for:note.id,color:.gray))
        XCTAssertThrowsError(try db.createTag(name:"E",color:.gray))
        let existing=try XCTUnwrap(db.tagDefinitions().first { $0.name=="D" })
        XCTAssertTrue(try db.updateTag(existing,name:"Renamed",color:.gray))
        XCTAssertEqual(try db.tagDefinitions().count,4)
        for tag in try db.tagDefinitions().filter({["B","C"].contains($0.name)}) {
            XCTAssertTrue(try db.deleteTag(tag))
        }
        XCTAssertTrue(try db.createTag(name:"E",color:.gray))
        XCTAssertEqual(try db.tagDefinitions().count,3)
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
