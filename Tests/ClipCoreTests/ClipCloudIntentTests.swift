import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudIntentTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"one")
    private let other = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"two")

    func testExplicitAccountQueuePersistsAndPinsDeletedClipAssets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let note = Note(title:"Local",parts:[.init(text:"body",image:Data(repeating:5,count:8192))])
        let item: ClipCloudIntent
        do {
            let db = try ClipLocalRepository(root:root)
            try db.insert(note)
            XCTAssertTrue(try db.pendingCloudIntents(account:account).isEmpty)
            XCTAssertThrowsError(try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:1,expectedVersion:nil)) {
                XCTAssertEqual($0 as? ClipCloudQueueError,.staleLocalClip)
            }
            item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
            XCTAssertThrowsError(try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)) {
                XCTAssertEqual($0 as? ClipCloudQueueError,.pendingIntentExists)
            }
            XCTAssertTrue(try db.pendingCloudIntents(account:other).isEmpty)
            XCTAssertFalse(try db.cancelUndispatchedCloudIntent(account:other,id:item.id))
            XCTAssertTrue(try db.edit(note.id,expectedGeneration:0,title:"Changed",tags:[],marker:nil))
            try db.delete([note.id])
            XCTAssertEqual(try db.pendingCloudIntents(account:account),[item])
        }
        XCTAssertEqual(try ClipLocalRepository.reclaimUnusedAssets(root:root).removedAssets,0)
        do {
            let db = try ClipLocalRepository(root:root,create:false)
            XCTAssertNil(try db.note(note.id))
            let persisted = try XCTUnwrap(db.pendingCloudIntents(account:account).first)
            XCTAssertEqual(persisted,item)
            XCTAssertEqual(persisted.payload?.title,"Local")
            let manifest = ClipCloudManifest(account:account,generation:UUID())
            let plan = try persisted.plan(in:manifest)
            XCTAssertEqual(plan.entry.version,item.id)
            for asset in plan.uploads { _ = try db.assets.data(for:asset) }
            XCTAssertThrowsError(try persisted.plan(in:.init(account:other,generation:UUID())))
            XCTAssertTrue(try db.cancelUndispatchedCloudIntent(account:account,id:item.id))
            XCTAssertFalse(try db.cancelUndispatchedCloudIntent(account:account,id:item.id))
        }
        XCTAssertEqual(try ClipLocalRepository.reclaimUnusedAssets(root:root).removedAssets,2)
    }

    func testRemovalIsExplicitAndNeverDeletesLocalClip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"Keep",parts:[.init(text:"body")])
        try db.insert(note)
        let payload = ClipCloudPayload(record:try XCTUnwrap(db.record(note.id)))
        let version = UUID()
        let manifest = ClipCloudManifest(account:account,generation:UUID(),
            entries:[note.id:.init(id:note.id,version:version,disposition:.synchronized,payload:payload)],
            inventory:Dictionary(uniqueKeysWithValues:payload.assets.map { ($0.sha256,$0) }))
        let intent = try db.enqueueCloudRemoval(account:account,clipID:note.id,expectedVersion:version)
        XCTAssertEqual(try intent.plan(in:manifest).entry.disposition,.withdrawn)
        XCTAssertEqual(try db.note(note.id),note)
        XCTAssertTrue(try db.cancelUndispatchedCloudIntent(account:account,id:intent.id))
        let deletion = try db.enqueueCloudRemoval(account:account,clipID:note.id,expectedVersion:version,delete:true)
        XCTAssertEqual(try deletion.plan(in:manifest).entry.disposition,.deleted)
        XCTAssertEqual(try db.note(note.id),note)
    }
}
