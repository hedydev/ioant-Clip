#if CLIP_CLOUDKIT_REVIEW && ((os(macOS) && CLIP_CLOUDKIT_SMOKE) || (os(iOS) && targetEnvironment(simulator) && CLIP_CLOUDKIT_SIM_SMOKE))
import Foundation

/// A one-time, exact synthetic cross-device fixture. Never enroll the daily
/// app or access V1. A partial run is evidence, not permission to repeat.
enum CloudKitV2CrossDevice {
    static let smokeID = UUID(uuidString:"B192F7C8-320C-4985-84BF-A541A79D2E07")!
    static let noteID = UUID(uuidString:"A61975E7-EA38-4FD4-99DF-983882A44BA1")!
    // Exact successful Mac operation from S6b first attempt, not a new intent.
    static let publishedVersion = UUID(uuidString:"CBD27710-F68C-4252-BD68-EB8C62D7B1D3")!
    static let zone = "ioantClipV2Smoke-" + smokeID.uuidString
    enum Failure: Error { case unexpectedState, wrongAccount }

    private static var original: Note {
        let png = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jH0cAAAAASUVORK5CYII=")!
        return Note(id:noteID,title:"Synthetic V2 Mac fixture",createdAt:Date(timeIntervalSince1970:1700000000),
                    tags:["Synthetic"],parts:[.init(html:"<p><strong>Mac to iPhone</strong></p>",text:"Mac to iPhone"),
                                              .init(image:png,imageMIME:"image/png")])
    }
    private static var edited: Note {
        var note = original
        note.title = "Synthetic V2 iPhone edit"
        note.tags = ["Synthetic","iPhone"]
        return note
    }
    private static func require(_ condition: Bool) throws {
        guard condition else { throw Failure.unexpectedState }
    }
    private static func connect(_ config: CloudKitReviewConfiguration) async throws -> (CloudKitV2TransactionTransport,SyncAccount) {
        let transport = try CloudKitV2TransactionTransport(containerIdentifier:config.container,environment:config.environment,smokeID:smokeID)
        let account = try await transport.identity()
        guard account.namespace == config.namespace + ":" + zone else { throw Failure.wrongAccount }
        return (transport,account)
    }
    private static func freshRoot(_ role: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-v2-cross-"+smokeID.uuidString+"-"+role)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        return url
    }
    private static func matches(_ note: Note?,_ expected: Note) -> Bool {
        note == expected
    }

    static func prepareMac(config: CloudKitReviewConfiguration,log:(String)->Void) async throws {
        log("Synthetic V2 cross-device zone: "+zone)
        let (transport,account) = try await connect(config)
        let root = try freshRoot("mac")
        let db = try ClipLocalRepository(root:root)
        try db.setActiveCloudAccount(account)
        try db.insert(original)
        let initial = try await transport.initializeNewZone(account:account)
        try require(initial.entries.isEmpty && initial.inventory.isEmpty)
        let intent = try db.enqueueCloudPublish(account:account,clipID:noteID,expectedGeneration:0,expectedVersion:nil)
        log("Mac publish operation: "+intent.id.uuidString)
        let worker = try ClipCloudDispatchWorker(root:root,transport:transport)
        try require(try await worker.dispatch(account:account,id:intent.id) == .acknowledged)
        let manifest = try await transport.fetchManifest(account:account)
        try require(manifest.entries.count == 1 && manifest.entries[noteID]?.version == intent.id)
        log("PASS: Mac published exact synthetic HTML, text, tag and PNG")
    }

    /// Recovery is read-only. Confirm the exact prior committed operation
    /// and payload; do not initialize the zone or enqueue another publish.
    static func verifyOriginalMac(config: CloudKitReviewConfiguration,log:(String)->Void) async throws {
        let (transport,account) = try await connect(config)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-v2-cross-"+smokeID.uuidString+"-mac")
        let db = try ClipLocalRepository(root:root,create:false)
        guard try db.activeCloudAccount() == account, try matches(db.note(noteID),original),
              try db.cloudState(account:account,clipID:noteID) == .synchronized(publishedVersion),
              let record = try db.record(noteID) else { throw Failure.unexpectedState }
        let expected = ClipCloudPayload(record:record)
        let manifest = try await transport.fetchManifest(account:account)
        guard manifest.entries.count == 1, let entry = manifest.entries[noteID],
              entry.version == publishedVersion, entry.disposition == .synchronized,
              entry.payload == expected,
              case .committed(let proof) = try await transport.outcome(account:account,operation:publishedVersion),
              proof.entries[noteID] == entry else { throw Failure.unexpectedState }
        log("PASS: original Mac publish receipt and exact cloud payload verified; no replay")
        log("Original synthetic zone: "+zone)
        log("Original publish operation: "+publishedVersion.uuidString)
    }

    static func runPhone(config: CloudKitReviewConfiguration,log:(String)->Void) async throws {
        log("Synthetic V2 cross-device zone: "+zone)
        let (transport,account) = try await connect(config)
        let manifest = try await transport.fetchManifest(account:account)
        guard manifest.entries.count == 1, let entry = manifest.entries[noteID],
              entry.version == publishedVersion, entry.disposition == .synchronized, entry.payload?.title == original.title else { throw Failure.unexpectedState }
        let root = try freshRoot("phone")
        let db = try ClipLocalRepository(root:root)
        try db.setActiveCloudAccount(account)
        let importer = try ClipCloudImportWorker(root:root,transport:transport)
        let downloaded = try await importer.pullBatch(account:account,selections:[.init(id:noteID,version:entry.version)])
        try require(downloaded.rows.count == 1 && downloaded.rows.first?.status == .imported(.insert))
        try require(try matches(db.note(noteID),original))
        log("PASS: iPhone independently imported exact Mac HTML, text, tag and PNG")
        try require(try db.edit(noteID,expectedGeneration:0,title:edited.title,tags:edited.tags,marker:nil))
        guard let local = try db.record(noteID) else { throw Failure.unexpectedState }
        let intent = try db.enqueueCloudPublish(account:account,clipID:noteID,expectedGeneration:local.generation,expectedVersion:entry.version)
        log("iPhone edit operation: "+intent.id.uuidString)
        let worker = try ClipCloudDispatchWorker(root:root,transport:transport)
        try require(try await worker.dispatch(account:account,id:intent.id) == .acknowledged)
        let final = try await transport.fetchManifest(account:account)
        try require(final.entries.count == 1 && final.entries[noteID]?.version == intent.id && final.inventory == manifest.inventory)
        log("PASS: iPhone metadata edit published without duplicate asset storage")
    }

    static func verifyMac(config: CloudKitReviewConfiguration,log:(String)->Void) async throws {
        let (transport,account) = try await connect(config)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-v2-cross-"+smokeID.uuidString+"-mac")
        let db = try ClipLocalRepository(root:root,create:false)
        guard try db.activeCloudAccount() == account, try matches(db.note(noteID),original),
              case .synchronized(let originalVersion) = try db.cloudState(account:account,clipID:noteID) else { throw Failure.unexpectedState }
        let manifest = try await transport.fetchManifest(account:account)
        guard manifest.entries.count == 1, let entry = manifest.entries[noteID],
              entry.version != originalVersion, entry.payload?.title == edited.title else { throw Failure.unexpectedState }
        let importer = try ClipCloudImportWorker(root:root,transport:transport)
        let result = try await importer.pullBatch(account:account,selections:[.init(id:noteID,version:entry.version)])
        try require(result.rows.count == 1 && result.rows.first?.status == .imported(.update))
        try require(try matches(db.note(noteID),edited))
        log("PASS: Mac independently imported iPhone metadata edit, preserved HTML and PNG")
        log("PASS: V2 Mac/iPhone simulator bidirectional CloudKit conformance")
    }
}
#endif
