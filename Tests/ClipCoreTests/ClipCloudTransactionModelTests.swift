import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudTransactionModelTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"one")
    private let other = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"two")

    func testCASStagingDedupAndHistoricalCommitProof() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let part = NotePart(text:"body",image:Data(repeating:9,count:8192))
        let a = Note(title:"A",parts:[part]), b = Note(title:"B",parts:[part])
        try db.insert(a)
        try db.insert(b)
        try db.setActiveCloudAccount(account)
        let first = try db.enqueueCloudPublish(account:account,clipID:a.id,expectedGeneration:0,expectedVersion:nil)
        let second = try db.enqueueCloudPublish(account:account,clipID:b.id,expectedGeneration:0,expectedVersion:nil)
        let initial = ClipCloudManifest(account:account,generation:UUID())
        var server = ClipCloudTransactionModel(manifest:initial)
        let plan = try db.reserveCloudDispatch(account:account,id:first.id,manifest:initial)
        try server.reserve(intent:first,expectedGeneration:initial.generation)
        XCTAssertThrowsError(try server.reserve(intent:second,expectedGeneration:initial.generation))
        XCTAssertThrowsError(try server.commit(account:account,operation:first.id))
        XCTAssertTrue(server.manifest.entries.isEmpty)
        XCTAssertTrue(server.manifest.inventory.isEmpty)
        let asset = try XCTUnwrap(plan.uploads.first)
        XCTAssertThrowsError(try server.stage(account:other,operation:first.id,asset:asset,bytes:Data()))
        XCTAssertThrowsError(try server.stage(account:account,operation:first.id,asset:asset,bytes:Data()))
        for ref in plan.uploads {
            let bytes = try db.assets.data(for:ref)
            try server.stage(account:account,operation:first.id,asset:ref,bytes:bytes)
            try server.stage(account:account,operation:first.id,asset:ref,bytes:bytes)
        }
        let committed = try server.commit(account:account,operation:first.id)
        XCTAssertEqual(try server.fence(account:account,operation:first.id),committed)
        XCTAssertThrowsError(try server.reserve(intent:second,expectedGeneration:initial.generation))
        let next = try db.reserveCloudDispatch(account:account,id:second.id,manifest:server.manifest)
        XCTAssertTrue(next.uploads.isEmpty)
        try server.reserve(intent:second,expectedGeneration:server.manifest.generation)
        _ = try server.commit(account:account,operation:second.id)
        XCTAssertEqual(server.manifest.inventory.count,plan.uploads.count)
        XCTAssertEqual(server.manifest.entries.count,2)
        XCTAssertEqual(try server.outcome(account:account,operation:first.id),committed)
        if case .committed(let proof) = committed {
            XCTAssertTrue(try db.acknowledgeCloudDispatch(account:account,id:first.id,confirmed:proof))
        } else { XCTFail("Missing commit proof") }
    }

    func testFenceBeforeReservationRejectsDelayedRequestAndReleasesLocalPins() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let note = Note(title:"Local",parts:[.init(text:"body")])
        let db = try ClipLocalRepository(root:root)
        try db.insert(note)
        try db.setActiveCloudAccount(account)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let initial = ClipCloudManifest(account:account,generation:UUID())
        _ = try db.reserveCloudDispatch(account:account,id:item.id,manifest:initial)
        var server = ClipCloudTransactionModel(manifest:initial)
        XCTAssertEqual(try server.outcome(account:account,operation:item.id),.unknown)
        XCTAssertThrowsError(try db.discardFencedCloudDispatch(account:account,id:item.id,
            proof:.init(account:other,operation:item.id)))
        let fenced = try server.fence(account:account,operation:item.id)
        XCTAssertThrowsError(try server.reserve(intent:item,expectedGeneration:initial.generation))
        XCTAssertEqual(try server.commit(account:account,operation:item.id),fenced)
        XCTAssertEqual(server.manifest,initial)
        if case .fenced(let proof) = fenced {
            XCTAssertTrue(try db.discardFencedCloudDispatch(account:account,id:item.id,proof:proof))
        } else { XCTFail("Missing fence proof") }
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.localOnly)
        XCTAssertEqual(try db.note(note.id),note)
        let retry = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        XCTAssertNotEqual(retry.id,item.id)
        try server.reserve(intent:retry,expectedGeneration:initial.generation)
        XCTAssertEqual(try server.fence(account:account,operation:retry.id),.fenced(.init(account:account,operation:retry.id)))
        XCTAssertEqual(server.manifest,initial)
    }

    func testAuthoritativeQuotaRejectsReservation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"Local",parts:[.init(text:"body")])
        try db.insert(note)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let manifest = ClipCloudManifest(account:account,generation:UUID(),policy:.init(budgetBytes:0))
        var server = ClipCloudTransactionModel(manifest:manifest)
        XCTAssertThrowsError(try server.reserve(intent:item,expectedGeneration:manifest.generation)) {
            XCTAssertEqual($0 as? ClipCloudPlanningError,.quotaExceeded)
        }
        XCTAssertEqual(server.manifest,manifest)
        XCTAssertEqual(try server.outcome(account:account,operation:item.id),.unknown)
        XCTAssertEqual(try db.note(note.id),note)
    }
}
