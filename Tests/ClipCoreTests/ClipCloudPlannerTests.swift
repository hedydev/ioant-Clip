import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudPlannerTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"fixture")
    func testSharedAssetsMetadataUpdatesAndWithdrawal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let part = NotePart(text:"body",image:Data(repeating:7,count:50_000))
        let a = Note(title:"A",parts:[part]), b = Note(title:"B",parts:[part])
        try db.insert(a)
        try db.insert(b)
        let first = ClipCloudPayload(record:try XCTUnwrap(db.record(a.id)))
        let second = ClipCloudPayload(record:try XCTUnwrap(db.record(b.id)))
        let blank = ClipCloudManifest(account:account,generation:UUID())
        XCTAssertEqual(blank.policy.newClips,.localOnly)
        let initial = try ClipCloudPlanner.plan(manifest:blank,expectedAccount:account,
            intent:.publish(first,expectedVersion:nil,version:UUID(),explicitlyRestore:false))
        XCTAssertEqual(initial.uploads,first.assets)
        XCTAssertEqual(initial.projectedAssetBytes,50_004)
        let inventory = Dictionary(uniqueKeysWithValues:first.assets.map { ($0.sha256,$0) })
        let cloud = ClipCloudManifest(account:account,generation:UUID(),entries:[a.id:initial.entry],inventory:inventory)
        let add = try ClipCloudPlanner.plan(manifest:cloud,expectedAccount:account,
            intent:.publish(second,expectedVersion:nil,version:UUID(),explicitlyRestore:false))
        XCTAssertTrue(add.uploads.isEmpty)
        XCTAssertEqual(add.projectedAssetBytes,initial.projectedAssetBytes)
        XCTAssertTrue(try db.edit(a.id,expectedGeneration:0,title:"Edited",tags:["Work"],marker:nil))
        let edited = ClipCloudPayload(record:try XCTUnwrap(db.record(a.id)))
        let update = try ClipCloudPlanner.plan(manifest:cloud,expectedAccount:account,
            intent:.publish(edited,expectedVersion:initial.entry.version,version:UUID(),explicitlyRestore:false))
        XCTAssertTrue(update.uploads.isEmpty)
        XCTAssertEqual(update.expectedGeneration,cloud.generation)
        let both = ClipCloudManifest(account:account,generation:UUID(),entries:[a.id:update.entry,b.id:add.entry],inventory:inventory)
        let withdrawn = try ClipCloudPlanner.plan(manifest:both,expectedAccount:account,
            intent:.withdraw(id:a.id,expectedVersion:update.entry.version,version:UUID()))
        XCTAssertEqual(withdrawn.entry.disposition,.withdrawn)
        XCTAssertNil(withdrawn.entry.payload)
        XCTAssertTrue(withdrawn.retainedUnusedAssets.isEmpty)
        let after = ClipCloudManifest(account:account,generation:UUID(),entries:[a.id:withdrawn.entry,b.id:add.entry],inventory:inventory)
        XCTAssertThrowsError(try ClipCloudPlanner.plan(manifest:after,expectedAccount:account,
            intent:.publish(edited,expectedVersion:update.entry.version,version:UUID(),explicitlyRestore:false))) {
            XCTAssertEqual($0 as? ClipCloudPlanningError,.staleVersion)
        }
        XCTAssertThrowsError(try ClipCloudPlanner.plan(manifest:after,expectedAccount:account,
            intent:.publish(edited,expectedVersion:withdrawn.entry.version,version:UUID(),explicitlyRestore:false))) {
            XCTAssertEqual($0 as? ClipCloudPlanningError,.explicitRestoreRequired)
        }
        let deleted = try ClipCloudPlanner.plan(manifest:after,expectedAccount:account,
            intent:.delete(id:b.id,expectedVersion:add.entry.version,version:UUID()))
        XCTAssertEqual(deleted.entry.disposition,.deleted)
        XCTAssertEqual(deleted.retainedUnusedAssets,first.assets)
        XCTAssertEqual(deleted.projectedAssetBytes,initial.projectedAssetBytes)
        XCTAssertNotNil(try db.note(a.id))
        XCTAssertNotNil(try db.note(b.id))
    }

    func testQuotaAndAccountMismatchDoNotAffectLocalCapture() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"Local",parts:[.init(text:"test",image:Data(repeating:1,count:8192))])
        try db.insert(note)
        let payload = ClipCloudPayload(record:try XCTUnwrap(db.record(note.id)))
        let cloud = ClipCloudManifest(account:account,generation:UUID(),policy:.init(budgetBytes:100))
        let intent = ClipCloudPlanner.Intent.publish(payload,expectedVersion:nil,version:UUID(),explicitlyRestore:false)
        XCTAssertThrowsError(try ClipCloudPlanner.plan(manifest:cloud,expectedAccount:account,intent:intent)) {
            XCTAssertEqual($0 as? ClipCloudPlanningError,.quotaExceeded)
        }
        let other = SyncAccount(provider:"icloud",namespace:"v2-test",accountID:"other")
        XCTAssertThrowsError(try ClipCloudPlanner.plan(manifest:cloud,expectedAccount:other,intent:intent)) {
            XCTAssertEqual($0 as? ClipCloudPlanningError,.wrongAccount)
        }
        XCTAssertEqual(try db.note(note.id),note)
        let malformed = ClipCloudManifest(account:account,generation:UUID(),
            inventory:["bad":.init(sha256:"bad",byteCount:0)])
        XCTAssertThrowsError(try ClipCloudPlanner.plan(manifest:malformed,expectedAccount:account,intent:intent))
    }
}
