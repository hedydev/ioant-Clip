import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudDispatchTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"one")
    private let other = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"two")

    func testReservationSurvivesRestartAndRequiresExactRemoteConfirmation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let note = Note(title:"Original",parts:[.init(text:"body",image:Data(repeating:8,count:8192))])
        let item: ClipCloudIntent
        let plan: ClipCloudPlanner.Plan
        let blank = ClipCloudManifest(account:account,generation:UUID())
        do {
            let db = try ClipLocalRepository(root:root)
            XCTAssertNil(try db.activeCloudAccount())
            try db.insert(note)
            XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.localOnly)
            item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
            XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.pending(item.id))
            XCTAssertThrowsError(try db.reserveCloudDispatch(account:account,id:item.id,manifest:blank))
            try db.setActiveCloudAccount(account)
            plan = try db.reserveCloudDispatch(account:account,id:item.id,manifest:blank)
            XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.reconciliationRequired(item.id))
            XCTAssertThrowsError(try db.cancelUndispatchedCloudIntent(account:account,id:item.id))
            XCTAssertThrowsError(try db.reserveCloudDispatch(account:account,id:item.id,manifest:blank))
            try db.setActiveCloudAccount(other)
            XCTAssertThrowsError(try db.acknowledgeCloudDispatch(account:account,id:item.id,confirmed:blank))
        }
        let confirmed = ClipCloudManifest(account:account,generation:UUID(),
            entries:[note.id:plan.entry],inventory:Dictionary(uniqueKeysWithValues:plan.uploads.map { ($0.sha256,$0) }))
        do {
            let db = try ClipLocalRepository(root:root,create:false)
            XCTAssertEqual(try db.activeCloudAccount(),other)
            try db.setActiveCloudAccount(account)
            XCTAssertThrowsError(try db.acknowledgeCloudDispatch(account:account,id:item.id,confirmed:blank))
            XCTAssertThrowsError(try db.acknowledgeCloudDispatch(account:account,id:item.id,
                confirmed:.init(account:account,generation:UUID(),entries:[note.id:plan.entry])))
            XCTAssertTrue(try db.acknowledgeCloudDispatch(account:account,id:item.id,confirmed:confirmed))
            XCTAssertFalse(try db.acknowledgeCloudDispatch(account:account,id:item.id,confirmed:confirmed))
            XCTAssertTrue(try db.pendingCloudIntents(account:account).isEmpty)
            XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.synchronized(item.id))
            XCTAssertEqual(try db.cloudState(account:other,clipID:note.id),.localOnly)
            XCTAssertTrue(try db.edit(note.id,expectedGeneration:0,title:"Edited",tags:[],marker:nil))
            XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.localChanges(item.id))
            let removal = try db.enqueueCloudRemoval(account:account,clipID:note.id,expectedVersion:item.id)
            let withdraw = try db.reserveCloudDispatch(account:account,id:removal.id,manifest:confirmed)
            let remote = ClipCloudManifest(account:account,generation:UUID(),entries:[note.id:withdraw.entry],inventory:confirmed.inventory)
            XCTAssertTrue(try db.acknowledgeCloudDispatch(account:account,id:removal.id,confirmed:remote))
            XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.withdrawn(removal.id))
            XCTAssertEqual(try db.note(note.id)?.title,"Edited")
            try db.setActiveCloudAccount(nil)
            XCTAssertNil(try db.activeCloudAccount())
        }
    }

    func testEditedOrDeletedPendingSnapshotCannotDispatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let otherConnection = try ClipLocalRepository(root:root,create:false)
        let note = Note(title:"Local",parts:[.init(text:"body")])
        try db.insert(note)
        try db.setActiveCloudAccount(account)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        XCTAssertTrue(try otherConnection.edit(note.id,expectedGeneration:0,title:"Changed",tags:[],marker:nil))
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.stalePending(item.id))
        let blank = ClipCloudManifest(account:account,generation:UUID())
        XCTAssertThrowsError(try db.reserveCloudDispatch(account:account,id:item.id,manifest:blank)) {
            XCTAssertEqual($0 as? ClipCloudQueueError,.staleLocalClip)
        }
        XCTAssertTrue(try db.cancelUndispatchedCloudIntent(account:account,id:item.id))
        let newer = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:1,expectedVersion:nil)
        try otherConnection.delete([note.id])
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.stalePending(newer.id))
        XCTAssertThrowsError(try db.reserveCloudDispatch(account:account,id:newer.id,manifest:blank))
        XCTAssertTrue(try db.cancelUndispatchedCloudIntent(account:account,id:newer.id))
        XCTAssertTrue(try db.pendingCloudIntents(account:account).isEmpty)
    }
}
