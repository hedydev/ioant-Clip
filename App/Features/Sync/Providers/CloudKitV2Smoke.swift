#if os(macOS) && CLIP_CLOUDKIT_REVIEW && CLIP_CLOUDKIT_SMOKE
import Foundation
import CloudKit

/// Isolated signed native conformance. No daily library, App Group, V1
/// provider, or production CloudKit zone. No implicit repeat on failure;
/// the printed synthetic zone and operation IDs are retained as evidence.
enum CloudKitV2Smoke {
    private enum Failure: Error { case unexpectedState, wrongNamespace }

    private static func require(_ value: Bool) throws {
        guard value else { throw Failure.unexpectedState }
    }

    static func run(config: CloudKitReviewConfiguration, log: (String)->Void) async throws {
        let smokeID = UUID()
        let zone = "ioantClipV2Smoke-" + smokeID.uuidString
        log("Synthetic V2 development zone: " + zone)
        let first = try CloudKitV2TransactionTransport(containerIdentifier:config.container,
                                                       environment:config.environment,smokeID:smokeID)
        let second = try CloudKitV2TransactionTransport(containerIdentifier:config.container,
                                                        environment:config.environment,smokeID:smokeID)
        let account = try await first.identity()
        guard account.namespace == config.namespace + ":" + zone,
              try await second.identity() == account else { throw Failure.wrongNamespace }
        let initial = try await first.initializeNewZone(account:account)
        try require(initial.entries.isEmpty && initial.inventory.isEmpty && initial.policy.newClips == .localOnly)
        log("PASS: isolated V2 zone and independent signed account identity")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-v2-smoke-" + smokeID.uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        log("Synthetic local evidence retained: " + root.lastPathComponent)
        let aRoot = root.appendingPathComponent("a")
        let bRoot = root.appendingPathComponent("b")
        let a = try ClipLocalRepository(root:aRoot)
        let b = try ClipLocalRepository(root:bRoot)
        try a.setActiveCloudAccount(account)
        try b.setActiveCloudAccount(account)
        let one = Note(title:"Synthetic V2 first",parts:[.init(text:"Synthetic shared asset; no user content.")])
        let two = Note(title:"Synthetic V2 second",parts:[.init(text:"Synthetic shared asset; no user content.")])
        try a.insert(one)
        try a.insert(two)
        let dispatcher = try ClipCloudDispatchWorker(root:aRoot,transport:first)
        let importer = try ClipCloudImportWorker(root:bRoot,transport:second)
        let firstIntent = try a.enqueueCloudPublish(account:account,clipID:one.id,expectedGeneration:0,expectedVersion:nil)
        log("Publish first operation: " + firstIntent.id.uuidString)
        try require(try await dispatcher.dispatch(account:account,id:firstIntent.id) == .acknowledged)
        let firstManifest = try await second.fetchManifest(account:account)
        try require(firstManifest.entries[one.id]?.version == firstIntent.id)
        try require(firstManifest.entries.count == 1 && !firstManifest.inventory.isEmpty)
        let secondIntent = try a.enqueueCloudPublish(account:account,clipID:two.id,expectedGeneration:0,expectedVersion:nil)
        try require(try secondIntent.plan(in:firstManifest).uploads.isEmpty)
        log("Publish shared-resource operation: " + secondIntent.id.uuidString)
        try require(try await dispatcher.dispatch(account:account,id:secondIntent.id) == .acknowledged)
        let shared = try await second.fetchManifest(account:account)
        try require(shared.entries.count == 2 && shared.inventory == firstManifest.inventory)
        let page = try await importer.remotePage(account:account,limit:40)
        try require(page.rows.count == 2 && page.rows.allSatisfy { $0.decision == .insert })
        let download = try await importer.pullBatch(account:account,selections:page.rows.map { .init(id:$0.id,version:$0.version) })
        try require(download.rows.count == 2 && download.rows.allSatisfy { $0.status == .imported(.insert) })
        try require(try b.note(one.id)?.plainText == one.plainText && b.note(two.id)?.plainText == two.plainText)
        log("PASS: native publish, verified asset deduplication, catalog and independent local import")

        let maintenance = try ClipCloudMaintenanceWorker(root:aRoot,transport:first)
        let usage = try await maintenance.usage(account:account)
        try require(usage.synchronizedClips == 2 && usage.retainedUnusedAssetBytes == 0)
        let reduced = try await maintenance.setBudget(account:account,expectedGeneration:usage.generation,bytes:0)
        try require(reduced.logicalBudgetBytes == 0 && reduced.synchronizedClips == 2)
        let withdrawOne = try a.enqueueCloudRemoval(account:account,clipID:one.id,expectedVersion:firstIntent.id)
        log("Withdraw first operation: " + withdrawOne.id.uuidString)
        try require(try await dispatcher.dispatch(account:account,id:withdrawOne.id) == .acknowledged)
        let stillShared = try await maintenance.previewCleanup(account:account)
        try require(stillShared.assets.isEmpty)
        let withdrawTwo = try a.enqueueCloudRemoval(account:account,clipID:two.id,expectedVersion:secondIntent.id)
        log("Withdraw second operation: " + withdrawTwo.id.uuidString)
        try require(try await dispatcher.dispatch(account:account,id:withdrawTwo.id) == .acknowledged)
        let preview = try await maintenance.previewCleanup(account:account)
        try require(preview.assets == Set(shared.inventory.values) && preview.estimatedAssetBytes > 0)
        log("Cleanup confirmed synthetic asset count: " + String(preview.assets.count))
        let cleaned = try await maintenance.cleanup(account:account,confirmed:preview)
        try require(cleaned.referencedAssetBytes == 0 && cleaned.retainedUnusedAssetBytes == 0 &&
                    cleaned.withdrawnClips == 2)
        let final = try await second.fetchManifest(account:account)
        try require(final.inventory.isEmpty && final.entries.values.allSatisfy { $0.disposition == .withdrawn })
        let empty = try ClipLocalRepository(root:root.appendingPathComponent("verification"))
        for ref in preview.assets {
            do {
                try await second.downloadAsset(ref,account:account,into:empty.assets)
                throw Failure.unexpectedState
            } catch let error as CKError where error.code == .unknownItem {}
        }
        try require(try a.note(one.id) != nil && a.note(two.id) != nil &&
                        b.note(one.id) != nil && b.note(two.id) != nil)
        log("PASS: budget reduction, shared-reference protection, exact cleanup and independent asset absence")
        log("PASS: V2 CloudKit Development conformance; synthetic tombstones and receipts retained")
    }
}
#endif
