import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudSelectionTests: XCTestCase {
    func testConfirmedSelectionRejectsChangedLocalAndQueuedVersion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let account = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"one")
        try db.setActiveCloudAccount(account)
        let note = Note(title:"Original",parts:[.init(text:"body")])
        try db.insert(note)
        let before = try XCTUnwrap(db.cloudSelections(account:account,ids:[note.id]).first)
        XCTAssertTrue(try db.edit(note.id,expectedGeneration:0,title:"Changed",tags:[],marker:nil))
        XCTAssertThrowsError(try db.enqueueConfirmedCloudSelection(account:account,selection:before,publish:true,allowRestore:false))
        let fresh = try XCTUnwrap(db.cloudSelections(account:account,ids:[note.id]).first)
        let item = try XCTUnwrap(db.enqueueConfirmedCloudSelection(account:account,selection:fresh,publish:true,allowRestore:false))
        XCTAssertEqual(item.payload?.title,"Changed")
        XCTAssertThrowsError(try db.enqueueConfirmedCloudSelection(account:account,selection:fresh,publish:true,allowRestore:false))
        try db.setActiveCloudAccount(nil)
        XCTAssertThrowsError(try db.enqueueConfirmedCloudSelection(account:account,selection:fresh,publish:false,allowRestore:false))
    }
}
