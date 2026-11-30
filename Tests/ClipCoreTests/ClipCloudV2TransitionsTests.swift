import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudV2TransitionsTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")

    func testPartialFenceRetainsInventoryAndNextUploadReusesBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let part = NotePart(text:"body",image:Data(repeating:1,count:8192))
        let a = Note(title:"A",parts:[part]), b = Note(title:"B",parts:[part])
        try db.insert(a)
        try db.insert(b)
        let first = try db.enqueueCloudPublish(account:account,clipID:a.id,expectedGeneration:0,expectedVersion:nil)
        let second = try db.enqueueCloudPublish(account:account,clipID:b.id,expectedGeneration:0,expectedVersion:nil)
        let blank = ClipCloudV2Control(manifest:.init(account:account,generation:UUID()),pending:nil)
        let reserved = try ClipCloudV2Transitions.reserve(blank,intent:first,expectedGeneration:blank.manifest.generation)
        XCTAssertEqual(reserved.operation.status,.reserved)
        XCTAssertThrowsError(try ClipCloudV2Transitions.reserve(reserved.control,intent:second,expectedGeneration:blank.manifest.generation))
        let plan = try first.plan(in:blank.manifest)
        let one = try XCTUnwrap(plan.uploads.first)
        let partial = try ClipCloudV2Transitions.stage(reserved.control,account:account,operation:first.id,asset:one)
        XCTAssertThrowsError(try ClipCloudV2Transitions.commit(partial,account:account,operation:first.id))
        let unrelated = try ClipCloudV2Transitions.fence(partial,account:account,operation:second.id)
        XCTAssertEqual(unrelated.control,partial)
        let aborted = try ClipCloudV2Transitions.fence(partial,account:account,operation:first.id)
        XCTAssertEqual(aborted.operation.status,.fenced)
        XCTAssertNil(aborted.control.pending)
        XCTAssertTrue(aborted.control.manifest.entries.isEmpty)
        XCTAssertEqual(aborted.control.manifest.inventory,[one.sha256:one])
        XCTAssertNotEqual(aborted.control.manifest.generation,blank.manifest.generation)
        XCTAssertThrowsError(try ClipCloudV2Transitions.reserve(aborted.control,intent:second,expectedGeneration:blank.manifest.generation))
        let next = try ClipCloudV2Transitions.reserve(aborted.control,intent:second,
                                                      expectedGeneration:aborted.control.manifest.generation)
        let secondPlan = try second.plan(in:next.control.manifest)
        XCTAssertEqual(secondPlan.uploads,plan.uploads.subtracting([one]))
        var complete = next.control
        for asset in secondPlan.uploads {
            complete = try ClipCloudV2Transitions.stage(complete,account:account,operation:second.id,asset:asset)
        }
        let committed = try ClipCloudV2Transitions.commit(complete,account:account,operation:second.id)
        XCTAssertNil(committed.control.pending)
        XCTAssertEqual(committed.control.manifest.entries[b.id],secondPlan.entry)
        XCTAssertEqual(committed.operation.proof?.entries,[b.id:secondPlan.entry])
        XCTAssertEqual(Set(committed.control.manifest.inventory.values),plan.uploads)
        try committed.operation.validate(account:account,id:second.id)
    }

    func testBatchStageMatchesSerialAndRejectsUnexpectedOrDuplicate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"Batch",parts:(1...3).map { NotePart(text:"body",image:Data(repeating:UInt8($0),count:8192)) })
        try db.insert(note)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let blank = ClipCloudV2Control(manifest:.init(account:account,generation:UUID()),pending:nil)
        let reserved = try ClipCloudV2Transitions.reserve(blank,intent:item,expectedGeneration:blank.manifest.generation).control
        let assets = Array(try item.plan(in:blank.manifest).uploads)
        let first = try XCTUnwrap(assets.first)
        XCTAssertGreaterThan(assets.count,1)
        let batched = try ClipCloudV2Transitions.stageBatch(reserved,account:account,operation:item.id,assets:assets)
        var serial = reserved
        for ref in assets { serial = try ClipCloudV2Transitions.stage(serial,account:account,operation:item.id,asset:ref) }
        XCTAssertEqual(batched,serial)
        XCTAssertThrowsError(try ClipCloudV2Transitions.stageBatch(reserved,account:account,operation:item.id,assets:[first,first]))
        XCTAssertThrowsError(try ClipCloudV2Transitions.stageBatch(reserved,account:account,operation:item.id,assets:[first,.init(sha256:String(repeating:"f",count:64),byteCount:1)]))
        XCTAssertTrue(reserved.pending?.staged.isEmpty == true)
        XCTAssertNil(try ClipCloudV2Transitions.commit(batched,account:account,operation:item.id).control.pending)
    }

    func testMetadataLimitRejectsBeforeReservation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:String(repeating:"x",count:ClipCloudV2Wire.maxMetadataBytes),parts:[.init(text:"body")])
        try db.insert(note)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let blank = ClipCloudV2Control(manifest:.init(account:account,generation:UUID()),pending:nil)
        XCTAssertThrowsError(try ClipCloudV2Transitions.reserve(blank,intent:item,expectedGeneration:blank.manifest.generation)) {
            XCTAssertEqual($0 as? ClipCloudV2Wire.Error,.metadataLimit)
        }
        XCTAssertNil(blank.pending)
        XCTAssertNotNil(try db.note(note.id))
    }
}
