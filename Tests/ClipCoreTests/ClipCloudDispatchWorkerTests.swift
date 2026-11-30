import Foundation
import XCTest
@testable import ClipCore

private actor DispatchFixture: ClipCloudTransactionTransport {
    enum Failure: Error { case lostCommitReply, lostReserveRequest }
    private var model: ClipCloudTransactionModel
    private let loseCommit: Bool
    private let loseReserve: Bool
    private(set) var reserves = 0
    private(set) var uploads = 0
    private(set) var commits = 0
    private(set) var batchSizes: [Int] = []
    init(account: SyncAccount, loseCommit: Bool = false, loseReserve: Bool = false) {
        model = .init(manifest:.init(account:account,generation:UUID()))
        self.loseCommit = loseCommit
        self.loseReserve = loseReserve
    }
    func fetchManifest(account: SyncAccount) async throws -> ClipCloudManifest {
        guard model.manifest.account == account else { throw ClipCloudTransactionError.wrongAccount }
        return model.manifest
    }
    func reserve(intent: ClipCloudIntent, expectedGeneration: UUID) async throws {
        reserves += 1
        if loseReserve { throw Failure.lostReserveRequest }
        try model.reserve(intent:intent,expectedGeneration:expectedGeneration)
    }
    func upload(account: SyncAccount, operation: UUID, asset: ClipAssetReference, verifiedLocalFile: URL) async throws {
        uploads += 1
        try model.stage(account:account,operation:operation,asset:asset,bytes:Data(contentsOf:verifiedLocalFile))
    }
    func uploadBatch(account: SyncAccount, operation: UUID, files: [ClipCloudUpload]) async throws {
        var next = model
        for file in files {
            try next.stage(account:account,operation:operation,asset:file.reference,
                           bytes:Data(contentsOf:file.verifiedLocalFile))
        }
        model = next
        batchSizes.append(files.count)
        uploads += files.count
    }
    func commit(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome {
        commits += 1
        let result = try model.commit(account:account,operation:operation)
        if loseCommit { throw Failure.lostCommitReply }
        return result
    }
    func outcome(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome {
        try model.outcome(account:account,operation:operation)
    }
    func fence(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome {
        try model.fence(account:account,operation:operation)
    }
}

final class ClipCloudDispatchWorkerTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")
    private let other = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"two")

    func testDispatchUsesBoundedAssetBatches() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let parts = (1...11).map { NotePart(text:"body",image:Data(repeating:UInt8($0),count:8192)) }
        let note = Note(title:"Batch",parts:parts)
        try db.insert(note)
        try db.setActiveCloudAccount(account)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let expected = try item.plan(in:.init(account:account,generation:UUID())).uploads.count
        XCTAssertGreaterThan(expected,8)
        let fixture = DispatchFixture(account:account)
        let worker = try ClipCloudDispatchWorker(root:root,transport:fixture)
        let result = try await worker.dispatch(account:account,id:item.id)
        XCTAssertEqual(result,.acknowledged)
        let batches = await fixture.batchSizes
        XCTAssertTrue(batches.allSatisfy { $0 > 0 && $0 <= 8 })
        XCTAssertEqual(batches.reduce(0,+),expected)
        XCTAssertEqual(batches.count,(expected+7)/8)
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.synchronized(item.id))
    }

    func testLostCommitReplyReconcilesAfterWorkerRecreationWithoutReplay() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"A",parts:[.init(text:"body",image:Data(repeating:2,count:8192))])
        try db.insert(note)
        try db.setActiveCloudAccount(account)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let fixture = DispatchFixture(account:account,loseCommit:true)
        do {
            let worker = try ClipCloudDispatchWorker(root:root,transport:fixture)
            do {
                _ = try await worker.dispatch(account:account,id:item.id)
                XCTFail("Expected lost response")
            } catch DispatchFixture.Failure.lostCommitReply {}
        }
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.reconciliationRequired(item.id))
        let worker = try ClipCloudDispatchWorker(root:root,transport:fixture)
        try db.setActiveCloudAccount(other)
        do {
            _ = try await worker.reconcile(account:account,id:item.id)
            XCTFail("Wrong account")
        } catch ClipCloudQueueError.inactiveAccount {}
        try db.setActiveCloudAccount(account)
        let result = try await worker.reconcile(account:account,id:item.id)
        XCTAssertEqual(result,.acknowledged)
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.synchronized(item.id))
        let reserves = await fixture.reserves
        let commits = await fixture.commits
        XCTAssertEqual(reserves,1)
        XCTAssertEqual(commits,1)
        XCTAssertEqual(try db.note(note.id),note)
    }

    func testUnknownReservationNeedsExplicitFenceAndNeverUploadsDeletedClip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"A",parts:[.init(text:"body")])
        try db.insert(note)
        try db.setActiveCloudAccount(account)
        let item = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let fixture = DispatchFixture(account:account,loseReserve:true)
        let worker = try ClipCloudDispatchWorker(root:root,transport:fixture)
        do {
            _ = try await worker.dispatch(account:account,id:item.id)
            XCTFail("Expected lost request")
        } catch DispatchFixture.Failure.lostReserveRequest {}
        let unknown = try await worker.reconcile(account:account,id:item.id)
        XCTAssertEqual(unknown,.needsReconciliation)
        let fenced = try await worker.cancelReserved(account:account,id:item.id)
        XCTAssertEqual(fenced,.fenced)
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.localOnly)
        let next = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        try db.delete([note.id])
        do {
            _ = try await worker.dispatch(account:account,id:next.id)
            XCTFail("Deleted clip must not dispatch")
        } catch ClipCloudQueueError.staleLocalClip {}
        let reserves = await fixture.reserves
        let uploads = await fixture.uploads
        XCTAssertEqual(reserves,1)
        XCTAssertEqual(uploads,0)
        XCTAssertEqual(try db.cloudState(account:account,clipID:note.id),.stalePending(next.id))
    }
}
