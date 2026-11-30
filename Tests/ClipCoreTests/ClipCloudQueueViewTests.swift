import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudQueueViewTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"one")

    func testDeletedLocalClipRetainsExactQueueAndRejectsStaleCancellation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        try db.setActiveCloudAccount(account)
        let note = Note(title:"Local",parts:[.init(text:"body")])
        try db.insert(note)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let before = try XCTUnwrap(db.cloudQueue(account:account).first)
        XCTAssertEqual(before.state,.pending(item.id))
        XCTAssertTrue(before.localExists)
        try db.delete([note.id])
        let stale = try XCTUnwrap(db.cloudQueueItem(account:account,id:item.id))
        XCTAssertEqual(stale.state,.stalePending(item.id))
        XCTAssertFalse(stale.localExists)
        XCTAssertEqual(stale.title,"Local")
        XCTAssertThrowsError(try db.cancelConfirmedUndispatchedCloudIntent(account:account,expected:before))
        XCTAssertTrue(try db.cancelConfirmedUndispatchedCloudIntent(account:account,expected:stale))
        XCTAssertTrue(try db.cloudQueue(account:account).isEmpty)
    }

    func testReservationCannotBeCancelledAsUndispatched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        try db.setActiveCloudAccount(account)
        let note = Note(title:"Keep",parts:[.init(text:"body")])
        try db.insert(note)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let before = try XCTUnwrap(db.cloudQueue(account:account).first)
        _ = try db.reserveCloudDispatch(account:account,id:item.id,manifest:.init(account:account,generation:UUID()))
        try db.delete([note.id])
        let reserved = try XCTUnwrap(db.cloudQueue(account:account).first)
        XCTAssertEqual(reserved.state,.reconciliationRequired(item.id))
        XCTAssertFalse(reserved.localExists)
        XCTAssertThrowsError(try db.cancelConfirmedUndispatchedCloudIntent(account:account,expected:before))
        XCTAssertThrowsError(try db.cancelConfirmedUndispatchedCloudIntent(account:account,expected:reserved))
        try db.setActiveCloudAccount(nil)
        XCTAssertThrowsError(try db.cloudQueue(account:account))
    }
}
