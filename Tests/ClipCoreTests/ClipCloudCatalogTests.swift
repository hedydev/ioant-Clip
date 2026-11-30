import Foundation
import XCTest
@testable import ClipCore

private actor CatalogFixture: ClipCloudDownloadTransport {
    var manifest: ClipCloudManifest
    let source: ClipAssetStore
    private(set) var downloads = 0
    init(manifest: ClipCloudManifest, source: ClipAssetStore) { self.manifest = manifest; self.source = source }
    func replace(_ value: ClipCloudManifest) { manifest = value }
    func fetchManifest(account: SyncAccount) async throws -> ClipCloudManifest {
        guard manifest.account == account else { throw ClipCloudPlanningError.wrongAccount }
        return manifest
    }
    func downloadAsset(_ reference: ClipAssetReference, account: SyncAccount, into store: ClipAssetStore) async throws {
        guard manifest.account == account else { throw ClipCloudPlanningError.wrongAccount }
        downloads += 1
        try store.putVerifiedFile(source.file(for:reference),expected:reference)
    }
}

final class ClipCloudCatalogTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")

    func testPageIsGenerationBoundAndCopiesAreLocalOnlyAndIdempotent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let source = try ClipLocalRepository(root:root.appendingPathComponent("source"))
        let destination = root.appendingPathComponent("destination")
        let db = try ClipLocalRepository(root:destination)
        try db.setActiveCloudAccount(account)
        let a = Note(title:"A",parts:[.init(text:"body")]), b = Note(title:"B",parts:[.init(text:"body")])
        try source.insert(a); try source.insert(b); try db.insert(a)
        let entries = try [a,b].map { note in
            ClipCloudEntry(id:note.id,version:UUID(),disposition:.synchronized,
                           payload:.init(record:try XCTUnwrap(source.record(note.id))))
        }
        let manifest = ClipCloudManifest(account:account,generation:UUID(),entries:Dictionary(uniqueKeysWithValues:entries.map { ($0.id,$0) }),
            inventory:Dictionary(uniqueKeysWithValues:Set(entries.flatMap { $0.payload?.assets ?? [] }).map { ($0.sha256,$0) }))
        let fixture = CatalogFixture(manifest:manifest,source:source.assets)
        let worker = try ClipCloudImportWorker(root:destination,transport:fixture)
        let page = try await worker.remotePage(account:account,limit:1)
        let cursor = try XCTUnwrap(page.nextAfter)
        let next = try await worker.remotePage(account:account,generation:page.generation,after:cursor,limit:1)
        XCTAssertEqual(Set((page.rows+next.rows).map(\.id)),Set([a.id,b.id]))
        XCTAssertNil(next.nextAfter)
        let initialDownloads = await fixture.downloads
        XCTAssertEqual(initialDownloads,0)
        let entry = try XCTUnwrap(manifest.entries[a.id])
        let first = try await worker.keepRemoteCopy(account:account,clipID:a.id,version:entry.version)
        let id = try XCTUnwrap(first)
        XCTAssertNotEqual(id,a.id)
        XCTAssertEqual(try db.note(a.id),a)
        XCTAssertEqual(try db.note(id)?.title,a.title)
        XCTAssertEqual(try db.cloudState(account:account,clipID:id),.localOnly)
        let repeated = try await worker.keepRemoteCopy(account:account,clipID:a.id,version:entry.version)
        XCTAssertEqual(repeated,id)
        try db.delete([id])
        let deleted = try await worker.keepRemoteCopy(account:account,clipID:a.id,version:entry.version)
        XCTAssertNil(deleted)
        XCTAssertTrue(try db.pendingCloudIntents(account:account).isEmpty)
        await fixture.replace(.init(account:account,generation:UUID(),entries:manifest.entries,inventory:manifest.inventory))
        do {
            _ = try await worker.remotePage(account:account,generation:page.generation,after:cursor)
            XCTFail("Stale cursor")
        } catch ClipCloudPlanningError.staleVersion {}
        try db.delete([a.id])
        let conflict = try await worker.pull(account:account,clipID:a.id)
        XCTAssertEqual(conflict,.conflict)
        XCTAssertNil(try db.note(a.id))
    }
}
