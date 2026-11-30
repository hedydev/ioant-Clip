import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudMaintenanceTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")
    private let other = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"two")

    func testBudgetReductionNeverDeletesAndStalePreviewFails() throws {
        let ref = ClipAssetReference(sha256:String(repeating:"a",count:64),byteCount:4096)
        let blank = ClipCloudV2Control(manifest:.init(account:account,generation:UUID(),inventory:[ref.sha256:ref]),pending:nil)
        let preview = try ClipCloudMaintenance.preview(blank,account:account)
        XCTAssertEqual(preview.assets,[ref])
        XCTAssertEqual(preview.estimatedAssetBytes,4096)
        let lower = try ClipCloudMaintenance.budget(blank,account:account,expectedGeneration:blank.manifest.generation,bytes:0)
        XCTAssertEqual(lower.manifest.inventory,blank.manifest.inventory)
        XCTAssertEqual(lower.manifest.policy.budgetBytes,0)
        XCTAssertEqual(lower.manifest.policy.newClips,.localOnly)
        XCTAssertThrowsError(try ClipCloudMaintenance.remove(lower,confirmed:preview,account:account)) {
            XCTAssertEqual($0 as? ClipCloudMaintenanceError,.stalePreview)
        }
        XCTAssertThrowsError(try ClipCloudMaintenance.budget(lower,account:account,expectedGeneration:lower.manifest.generation,bytes:-1))
        XCTAssertThrowsError(try ClipCloudMaintenance.remove(blank,confirmed:preview,account:other))
        let fresh = try ClipCloudMaintenance.preview(lower,account:account)
        let cleaned = try ClipCloudMaintenance.remove(lower,confirmed:fresh,account:account)
        XCTAssertTrue(cleaned.manifest.inventory.isEmpty)
        XCTAssertEqual(cleaned.manifest.policy,lower.manifest.policy)
        XCTAssertNotEqual(cleaned.manifest.generation,lower.manifest.generation)
        XCTAssertThrowsError(try ClipCloudMaintenance.remove(cleaned,confirmed:fresh,account:account))
    }

    func testLiveAndPendingAssetsCannotBeCleaned() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"Keep",parts:[.init(text:"body",image:Data(repeating:8,count:8192))])
        try db.insert(note)
        let intent = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let unused = ClipAssetReference(sha256:String(repeating:"b",count:64),byteCount:32)
        let blank = ClipCloudV2Control(manifest:.init(account:account,generation:UUID(),inventory:[unused.sha256:unused]),pending:nil)
        let preview = try ClipCloudMaintenance.preview(blank,account:account)
        let reserved = try ClipCloudV2Transitions.reserve(blank,intent:intent,expectedGeneration:blank.manifest.generation)
        XCTAssertThrowsError(try ClipCloudMaintenance.remove(reserved.control,confirmed:preview,account:account))
        XCTAssertThrowsError(try ClipCloudMaintenance.budget(reserved.control,account:account,expectedGeneration:blank.manifest.generation,bytes:nil))
        let plan = try intent.plan(in:blank.manifest)
        var staged = reserved.control
        for ref in plan.uploads {
            staged = try ClipCloudV2Transitions.stage(staged,account:account,operation:intent.id,asset:ref)
        }
        let committed = try ClipCloudV2Transitions.commit(staged,account:account,operation:intent.id).control
        XCTAssertThrowsError(try ClipCloudMaintenance.preview(committed,account:account,selected:plan.uploads)) {
            XCTAssertEqual($0 as? ClipCloudMaintenanceError,.stillReferenced)
        }
        let safe = try ClipCloudMaintenance.preview(committed,account:account)
        XCTAssertEqual(safe.assets,[unused])
        let cleaned = try ClipCloudMaintenance.remove(committed,confirmed:safe,account:account)
        XCTAssertEqual(cleaned.manifest.entries,committed.manifest.entries)
        XCTAssertEqual(Set(cleaned.manifest.inventory.values),plan.uploads)
        XCTAssertNotNil(try db.note(note.id))
    }
}
