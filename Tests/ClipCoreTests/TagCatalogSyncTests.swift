import XCTest
import Foundation
@testable import ClipCore

final class TagCatalogSyncTests: XCTestCase {
    typealias S = TagCatalogSnapshot
    func testFirstJoinAndIndependentEdits() throws {
        let id=UUID(), other=UUID()
        let old=S.Entry(id:id,name:"Design",color:.blue)
        let baseline=S(entries:[old],visible:[id])
        let renamed=S.Entry(id:id,name:"Research",color:.blue)
        let recolored=S.Entry(id:id,name:"Design",color:.purple)
        let added=S.Entry(id:other,name:"Unused",color:.gray)
        let result=try S.merge(local:S(entries:[renamed,added],visible:[id]),remote:S(entries:[recolored],visible:[]),baseline:baseline)
        XCTAssertEqual(result,S(entries:[.init(id:id,name:"Research",color:.purple),added],visible:[]))
        XCTAssertEqual(try S.merge(local:baseline,remote:S(entries:[],visible:[]),baseline:baseline),S(entries:[],visible:[]))
        let duplicate=S(entries:[.init(id:UUID(),name:" design ",color:.gray)],visible:[])
        XCTAssertThrowsError(try S.merge(local:duplicate,remote:baseline,baseline:nil))
        let validDuplicate=S(entries:[.init(id:UUID(),name:"design",color:.gray)],visible:[])
        XCTAssertEqual(try S.merge(local:validDuplicate,remote:baseline,baseline:nil),baseline)
        XCTAssertThrowsError(try S.merge(local:S(entries:[renamed],visible:[]),remote:S(entries:[],visible:[]),baseline:baseline))
    }

    func testRemoteRenameAndDeletePreserveClip() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db=try ClipLocalRepository(root:root)
        let account=SyncAccount(provider:"icloud",namespace:"test",accountID:"one")
        let other=SyncAccount(provider:"icloud",namespace:"test",accountID:"two")
        try db.setActiveCloudAccount(account)
        let note=Note(title:"A",tags:["Design"],parts:[.init(text:"keep")])
        try db.insert(note)
        let initial=try db.tagDefinitions().map { S.Entry(id:$0.id,name:$0.name,color:$0.color) }
        let renamed=S(entries:[.init(id:initial[0].id,name:"Research",color:.purple)],visible:[])
        XCTAssertFalse(try db.applyTagCatalog(expected:initial,next:renamed,account:other))
        XCTAssertTrue(try db.applyTagCatalog(expected:initial,next:renamed,account:account))
        XCTAssertEqual(try db.note(note.id)?.tags,["Research"])
        XCTAssertEqual(try db.note(note.id)?.parts,note.parts)
        XCTAssertFalse(try db.applyTagCatalog(expected:initial,next:renamed,account:account))
        XCTAssertTrue(try db.applyTagCatalog(expected:renamed.entries,next:S(entries:[],visible:[]),account:account))
        XCTAssertEqual(try db.note(note.id)?.tags,[])
        XCTAssertEqual(try db.note(note.id)?.parts,note.parts)
    }
}
