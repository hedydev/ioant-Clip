import Foundation
import XCTest
@testable import ClipCore

private actor ImportFixture: ClipCloudDownloadTransport {
    var manifest: ClipCloudManifest
    let source: ClipAssetStore
    private(set) var downloads = 0
    init(manifest: ClipCloudManifest, source: ClipAssetStore) {
        self.manifest = manifest
        self.source = source
    }
    func replace(_ next: ClipCloudManifest) { manifest = next }
    func fetchManifest(account: SyncAccount) async throws -> ClipCloudManifest {
        guard account == manifest.account else { throw ClipCloudPlanningError.wrongAccount }
        return manifest
    }
    func downloadAsset(_ reference: ClipAssetReference, account: SyncAccount, into store: ClipAssetStore) async throws {
        guard account == manifest.account else { throw ClipCloudPlanningError.wrongAccount }
        downloads += 1
        try store.putVerifiedFile(source.file(for:reference),expected:reference)
    }
}

final class ClipCloudImportWorkerTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")
    private func manifest(_ entry: ClipCloudEntry) -> ClipCloudManifest {
        .init(account:account,generation:UUID(),entries:[entry.id:entry],
              inventory:Dictionary(uniqueKeysWithValues:(entry.payload?.assets ?? []).map { ($0.sha256,$0) }))
    }

    func testPullUpdateConflictAndTombstonePreserveLocalData() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let source = try ClipLocalRepository(root:root.appendingPathComponent("source"))
        let destination = root.appendingPathComponent("destination")
        let db = try ClipLocalRepository(root:destination)
        try db.setActiveCloudAccount(account)
        let note = Note(title:"First",parts:[.init(text:"body",image:Data(repeating:6,count:8192))])
        try source.insert(note)
        let payload = ClipCloudPayload(record:try XCTUnwrap(source.record(note.id)))
        let initial = ClipCloudEntry(id:note.id,version:UUID(),disposition:.synchronized,payload:payload)
        let fixture = ImportFixture(manifest:manifest(initial),source:source.assets)
        let worker = try ClipCloudImportWorker(root:destination,transport:fixture)
        let inserted = try await worker.pull(account:account,clipID:note.id)
        XCTAssertEqual(inserted,.insert)
        XCTAssertEqual(try db.note(note.id),note)
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.synchronized(initial.version))
        let count = await fixture.downloads
        XCTAssertEqual(count,payload.assets.count)
        XCTAssertTrue(try source.edit(note.id,expectedGeneration:0,title:"Remote edit",tags:["cloud"],marker:nil))
        let updated = ClipCloudEntry(id:note.id,version:UUID(),disposition:.synchronized,
                                    payload:.init(record:try XCTUnwrap(source.record(note.id))))
        await fixture.replace(manifest(updated))
        let result = try await worker.pull(account:account,clipID:note.id)
        XCTAssertEqual(result,.update)
        XCTAssertEqual(try db.note(note.id)?.title,"Remote edit")
        let reused = await fixture.downloads
        XCTAssertEqual(reused,count)
        let stalePlan = try db.prepareCloudImport(account:account,entry:.init(id:note.id,version:UUID(),
                                                                             disposition:.withdrawn,payload:nil))
        XCTAssertTrue(try db.edit(note.id,expectedGeneration:1,title:"Local edit",tags:[],marker:nil))
        XCTAssertEqual(try db.applyCloudImport(stalePlan),.conflict)
        let removed = ClipCloudEntry(id:note.id,version:UUID(),disposition:.deleted,payload:nil)
        await fixture.replace(manifest(removed))
        let conflict = try await worker.pull(account:account,clipID:note.id)
        XCTAssertEqual(conflict,.conflict)
        XCTAssertEqual(try db.note(note.id)?.title,"Local edit")
        XCTAssertTrue(try db.edit(note.id,expectedGeneration:2,title:"Remote edit",tags:["cloud"],marker:nil))
        let tombstone = try await worker.pull(account:account,clipID:note.id)
        XCTAssertEqual(tombstone,.recordTombstone)
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.deleted(removed.version))
        XCTAssertNotNil(try db.note(note.id))
        XCTAssertTrue(try db.pendingCloudIntents(account:account).isEmpty)
    }

    func testLocalCollisionAndDeletedSynchronizedClipAreNotOverwritten() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let source = try ClipLocalRepository(root:root.appendingPathComponent("source"))
        let destination = root.appendingPathComponent("destination")
        let db = try ClipLocalRepository(root:destination)
        try db.setActiveCloudAccount(account)
        let note = Note(title:"Remote",parts:[.init(text:"body")])
        try source.insert(note)
        try db.insert(note)
        let entry = ClipCloudEntry(id:note.id,version:UUID(),disposition:.synchronized,
                                  payload:.init(record:try XCTUnwrap(source.record(note.id))))
        let fixture = ImportFixture(manifest:manifest(entry),source:source.assets)
        let worker = try ClipCloudImportWorker(root:destination,transport:fixture)
        let collision = try await worker.pull(account:account,clipID:note.id)
        XCTAssertEqual(collision,.conflict)
        // An independently synchronized clip can later be deleted locally.
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let blank = ClipCloudManifest(account:account,generation:UUID())
        let plan = try db.reserveCloudDispatch(account:account,id:item.id,manifest:blank)
        XCTAssertTrue(try db.acknowledgeCloudDispatch(account:account,id:item.id,confirmed:manifest(plan.entry)))
        try db.delete([note.id])
        let deleted = try await worker.pull(account:account,clipID:note.id)
        XCTAssertEqual(deleted,.conflict)
        XCTAssertNil(try db.note(note.id))
        let count = await fixture.downloads
        XCTAssertEqual(count,0)
    }
}
