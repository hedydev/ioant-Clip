import Foundation
import XCTest
@testable import ClipCore

private actor BatchFixture: ClipCloudDownloadTransport {
    let manifest: ClipCloudManifest
    let source: ClipAssetStore
    private(set) var downloaded: Int64 = 0
    init(manifest: ClipCloudManifest, source: ClipAssetStore) { self.manifest = manifest; self.source = source }
    func fetchManifest(account: SyncAccount) async throws -> ClipCloudManifest {
        guard manifest.account == account else { throw ClipCloudPlanningError.wrongAccount }
        return manifest
    }
    func downloadAsset(_ reference: ClipAssetReference, account: SyncAccount, into store: ClipAssetStore) async throws {
        guard manifest.account == account else { throw ClipCloudPlanningError.wrongAccount }
        try store.putVerifiedFile(source.file(for:reference),expected:reference)
        downloaded += reference.byteCount
    }
}

final class ClipCloudBatchUsageTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")

    func testBoundedBatchReusesAssetsAndSkipsChangedVersions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let source = try ClipLocalRepository(root:root.appendingPathComponent("source"))
        let destination = root.appendingPathComponent("destination")
        let db = try ClipLocalRepository(root:destination)
        try db.setActiveCloudAccount(account)
        let part = NotePart(text:"shared",image:Data(repeating:3,count:8192))
        let a = Note(title:"A",parts:[part]), b = Note(title:"B",parts:[part])
        try source.insert(a); try source.insert(b)
        let entries = try [a,b].map { note in
            ClipCloudEntry(id:note.id,version:UUID(),disposition:.synchronized,
                           payload:.init(record:try XCTUnwrap(source.record(note.id))))
        }
        let refs = Set(entries.flatMap { $0.payload?.assets ?? [] })
        let bytes = refs.reduce(Int64(0)) { $0+$1.byteCount }
        let manifest = ClipCloudManifest(account:account,generation:UUID(),
            entries:Dictionary(uniqueKeysWithValues:entries.map { ($0.id,$0) }),
            inventory:Dictionary(uniqueKeysWithValues:refs.map { ($0.sha256,$0) }))
        let fixture = BatchFixture(manifest:manifest,source:source.assets)
        let worker = try ClipCloudImportWorker(root:destination,transport:fixture)
        let selections = entries.map { ClipCloudImportWorker.Selection(id:$0.id,version:$0.version) }
        let deferred = try await worker.pullBatch(account:account,selections:selections,maxDownloadBytes:bytes-1)
        XCTAssertEqual(deferred.rows.map(\.status),[.deferredBudget,.deferredBudget])
        XCTAssertEqual(deferred.attemptedDownloadBytes,0)
        let batch = try await worker.pullBatch(account:account,selections:selections,maxDownloadBytes:bytes)
        XCTAssertEqual(batch.rows.map(\.status),[.imported(.insert),.imported(.insert)])
        XCTAssertEqual(batch.attemptedDownloadBytes,bytes)
        let downloaded = await fixture.downloaded
        XCTAssertEqual(downloaded,bytes)
        let stale = try await worker.pullBatch(account:account,selections:[.init(id:a.id,version:UUID()),selections[1]],maxDownloadBytes:0)
        XCTAssertEqual(stale.rows.map(\.status),[.remoteChanged,.imported(.unchanged)])
        XCTAssertEqual(stale.attemptedDownloadBytes,0)
        XCTAssertEqual(try db.note(a.id),a)
        XCTAssertEqual(try db.note(b.id),b)
    }

    func testUsageCountsSharedAndFencedStagingOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"A",parts:[.init(text:"body",image:Data(repeating:2,count:8192))])
        try db.insert(note)
        let intent = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let blank = ClipCloudV2Control(manifest:.init(account:account,generation:UUID()),pending:nil)
        let reserved = try ClipCloudV2Transitions.reserve(blank,intent:intent,expectedGeneration:blank.manifest.generation)
        let plan = try intent.plan(in:blank.manifest)
        let one = try XCTUnwrap(plan.uploads.first)
        let staged = try ClipCloudV2Transitions.stage(reserved.control,account:account,operation:intent.id,asset:one)
        let usage = try ClipCloudUsage.estimate(control:staged,account:account)
        XCTAssertEqual(usage.stagedAssetBytes,one.byteCount)
        XCTAssertEqual(usage.remainingReservedAssetBytes,plan.projectedAssetBytes-one.byteCount)
        XCTAssertEqual(usage.referencedAssetBytes,0)
        XCTAssertTrue(usage.unusedAssets.isEmpty)
        let fenced = try ClipCloudV2Transitions.fence(staged,account:account,operation:intent.id)
        let after = try ClipCloudUsage.estimate(control:fenced.control,account:account)
        XCTAssertEqual(after.stagedAssetBytes,0)
        XCTAssertEqual(after.remainingReservedAssetBytes,0)
        XCTAssertEqual(after.retainedUnusedAssetBytes,one.byteCount)
        XCTAssertEqual(after.unusedAssets,[one])
        XCTAssertEqual(after.estimatedUsedBytes,one.byteCount)
    }
}
