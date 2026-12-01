import Foundation
import XCTest
@testable import ClipCore

final class ClipFreeLimitTests: XCTestCase {
    func testPolicyAndLocalLimitAcrossConnections() throws {
        XCTAssertEqual(ClipPurchasePolicy.maximumLocalClips(for:.free),15)
        XCTAssertEqual(ClipPurchasePolicy.maximumLocalClips(for:.unverified),15)
        XCTAssertNil(ClipPurchasePolicy.maximumLocalClips(for:.pro))
        XCTAssertNil(ClipPurchasePolicy.maximumLocalClips(for:.notConfigured))
        XCTAssertFalse(ClipPurchasePolicy.permitsCloudActivation(for:.free))
        XCTAssertFalse(ClipPurchasePolicy.permitsCloudActivation(for:.unverified))
        XCTAssertTrue(ClipPurchasePolicy.permitsCloudActivation(for:.pro))
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let a=try ClipLocalRepository(root:root,maximumLocalClips:15)
        let b=try ClipLocalRepository(root:root,create:false,maximumLocalClips:15)
        var ids: [UUID] = []
        for index in 0..<15 {
            ids.append(try (index.isMultiple(of:2) ? a : b).insert(Note(title:"Fixture",parts:[.init(text:"text")])))
        }
        XCTAssertEqual(try a.metadata().totalCount,15)
        XCTAssertThrowsError(try b.insert(Note(title:"Blocked",parts:[.init(text:"text")]))) {
            XCTAssertEqual($0 as? ClipPurchasePolicy.LimitError,.localClipLimit)
        }
        XCTAssertThrowsError(try a.merge(Set(ids.prefix(2))))
        XCTAssertNotNil(try b.note(ids[0]))
        try a.delete([ids[0]])
        _ = try b.insert(Note(title:"Freed slot",parts:[.init(text:"text")]))
        XCTAssertEqual(try a.metadata().totalCount,15)
        let pro=try ClipLocalRepository(root:root,create:false)
        _ = try pro.insert(Note(title:"Pro",parts:[.init(text:"text")]))
        XCTAssertEqual(try b.metadata().totalCount,16)
        XCTAssertNotNil(try b.note(ids[1]))
        XCTAssertThrowsError(try b.insert(Note(title:"Over limit",parts:[.init(text:"text")])))
        XCTAssertEqual(try a.metadata().totalCount,16)
    }

    func testInboxRetainsCaptureUntilSlotAvailable() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db=try ClipLocalRepository(root:root,maximumLocalClips:15)
        var ids:[UUID]=[]
        for _ in 0..<15 { ids.append(try db.insert(Note(title:"Fixture",parts:[.init(text:"body")]))) }
        let dir=root.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        let id=UUID(),file=dir.appendingPathComponent(id.uuidString+".json")
        try Data(#"{"version":1,"title":"Capture","mode":"page","html":"<b>body</b>","text":"body","sourceURL":"https://example.com"}"#.utf8).write(to:file)
        let blocked=try db.drainInbox(dir)
        XCTAssertTrue(blocked.blockedByLocalLimit)
        XCTAssertTrue(blocked.failures.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath:file.path))
        XCTAssertNil(try db.note(id))
        try db.delete([ids[0]])
        XCTAssertEqual(try db.drainInbox(dir).imported,[id])
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
        XCTAssertEqual(try db.metadata().totalCount,15)
    }
}
