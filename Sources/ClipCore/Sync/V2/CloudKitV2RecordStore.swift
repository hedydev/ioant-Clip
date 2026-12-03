import Foundation
import CloudKit

/// Native private-zone record primitives for the V2 coordinator. Not
/// instantiated by the daily app. All writes use change-tag CAS; no record
/// implicit deletion, automatic enrollment or V1 access. CloudKit has no application
/// server validator: the future coordinator must enforce protocol transitions.
struct CloudKitV2RecordStore {
    enum Failure: Error { case accountUnavailable, accountChanged, invalidRecord, existingZoneWithoutControl }
    static let zoneName = "ioantClipStorageV2"
    static let controlType = "ClipV2Control"
    static let operationType = "ClipV2Operation"
    static let assetType = "ClipV2Asset"
    static let pageType = "ClipV2MetadataPage"

    private let container: CKContainer
    private let database: CKDatabase
    private let namespace: String
    private let zone: CKRecordZone

    struct ControlSnapshot {
        fileprivate let record: CKRecord
        fileprivate let layout: ClipCloudShards.Layout
        fileprivate let pages: [String:CKRecord]
        let value: ClipCloudV2Control
    }
    struct OperationSnapshot {
        fileprivate let record: CKRecord
        let value: ClipCloudV2Operation
    }
    struct OperationMutation {
        let prior: OperationSnapshot?
        let value: ClipCloudV2Operation
    }
    struct AssetUpload {
        let reference: ClipAssetReference
        let file: URL
    }

    init(containerIdentifier: String, environment: String) {
        self.init(containerIdentifier:containerIdentifier,environment:environment,zoneName:Self.zoneName)
    }

    #if CLIP_CLOUDKIT_REVIEW && ((os(macOS) && CLIP_CLOUDKIT_SMOKE) || (os(iOS) && targetEnvironment(simulator) && CLIP_CLOUDKIT_SIM_SMOKE))
    /// Only the separately signed smoke executable can select a test zone.
    /// The caller supplies a UUID, never a production/daily zone name.
    init(containerIdentifier: String, environment: String, smokeID: UUID) throws {
        guard environment == "Development", containerIdentifier == "iCloud.com.ioant.clip" else {
            throw Failure.invalidRecord
        }
        self.init(containerIdentifier:containerIdentifier,environment:environment,
                  zoneName:"ioantClipV2Smoke-" + smokeID.uuidString)
    }
    #endif

    private init(containerIdentifier: String, environment: String, zoneName: String) {
        let container = CKContainer(identifier:containerIdentifier)
        self.container = container
        database = container.privateCloudDatabase
        namespace = containerIdentifier + ":" + environment + ":" + zoneName
        zone = CKRecordZone(zoneName:zoneName)
    }

    func identity() async throws -> SyncAccount {
        guard try await container.accountStatus() == .available else { throw Failure.accountUnavailable }
        let user = try await container.userRecordID()
        return SyncAccount(provider:"icloud",namespace:namespace,accountID:user.recordName)
    }

    private func require(_ account: SyncAccount) async throws {
        try Task.checkCancellation()
        guard try await identity() == account else { throw Failure.accountChanged }
    }
    private func recordID(_ name: String) -> CKRecord.ID {
        CKRecord.ID(recordName:name,zoneID:zone.zoneID)
    }
    private var controlID: CKRecord.ID { recordID("control") }
    private func pageID(_ name: String) -> CKRecord.ID { recordID("metadata-" + name) }
    private func operationID(_ id: UUID) -> CKRecord.ID { recordID("operation-" + id.uuidString) }
    private func assetID(_ reference: ClipAssetReference) throws -> CKRecord.ID {
        guard reference.byteCount >= 0, reference.sha256.utf8.count == 64,
              reference.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw Failure.invalidRecord }
        return recordID("asset-" + reference.sha256)
    }
    private func decode<T: Decodable>(_ type: T.Type, record: CKRecord, id: CKRecord.ID,
                                      recordType: String) throws -> T {
        guard record.recordID == id, record.recordType == recordType,
              let data = record["payload"] as? Data else { throw Failure.invalidRecord }
        return try ClipCloudV2Wire.decode(type,from:data)
    }

    /// Separate explicit first-time enrollment only. If a zone already
    /// exists but control is missing, fail closed rather than reset history.
    /// If a first-time creation is interrupted, recovery needs verification.
    func initializeNewZone(account: SyncAccount) async throws -> ControlSnapshot {
        try await require(account)
        do {
            _ = try await database.recordZone(for:zone.zoneID)
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .unknownItem {
            try await require(account)
            _ = try await database.save(zone)
            let value = ClipCloudV2Control(manifest:.init(account:account,generation:UUID()),pending:nil)
            let record = CKRecord(recordType:Self.controlType,recordID:controlID)
            record["payload"] = try ClipCloudShards.layout(value).rootBytes as CKRecordValue
            try await saveAtomic([record],account:account)
            return try await readControl(account:account)
        }
        do { return try await readControl(account:account) }
        catch let error as CKError where error.code == .unknownItem {
            throw Failure.existingZoneWithoutControl
        }
    }

    func readControl(account: SyncAccount) async throws -> ControlSnapshot {
        try await require(account)
        let record = try await database.record(for:controlID)
        try await require(account)
        let root = try decode(ClipCloudShards.Root.self,record:record,id:controlID,recordType:Self.controlType)
        try root.validate(account:account)
        var pages: [String:CKRecord] = [:]
        var data: [String:Data] = [:]
        if !root.pages.isEmpty {
            try await require(account)
            let fetched = try await database.records(for:root.pages.keys.map { pageID($0) },desiredKeys:["payload"])
            for name in root.pages.keys {
                let id = pageID(name)
                guard let result = fetched[id] else { throw Failure.invalidRecord }
                let page = try result.get()
                guard page.recordID == id, page.recordType == Self.pageType,
                      page.recordChangeTag != nil, let bytes = page["payload"] as? Data else { throw Failure.invalidRecord }
                pages[name] = page
                data[name] = bytes
            }
        }
        try await require(account)
        let value = try ClipCloudShards.assemble(root:root,pages:data,account:account)
        guard let rootBytes = record["payload"] as? Data else { throw Failure.invalidRecord }
        return .init(record:record,layout:.init(root:root,rootBytes:rootBytes,pages:data),pages:pages,value:value)
    }

    /// A separate metadata record in the already enrolled private V2 zone.
    /// Uses an existing record type and does not mutate the clip manifest.
    func syncTagCatalog(account: SyncAccount, local: TagCatalogSnapshot, baseline: TagCatalogSnapshot?) async throws -> TagCatalogSnapshot {
        try await require(account)
        let id = recordID("tag-catalog-v1")
        let prior: CKRecord?
        do { prior = try await database.record(for:id) }
        catch let error as CKError where error.code == .unknownItem { prior = nil }
        try await require(account)
        let remote: TagCatalogSnapshot?
        if let prior {
            guard prior.recordType == Self.pageType, prior.recordID == id, prior.recordChangeTag != nil,
                  let bytes = prior["payload"] as? Data, bytes.count <= 256 * 1024 else { throw Failure.invalidRecord }
            remote = try JSONDecoder().decode(TagCatalogSnapshot.self,from:bytes)
        } else { remote = nil }
        let next = try TagCatalogSnapshot.merge(local:local,remote:remote,baseline:baseline)
        if next != remote {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let bytes = try encoder.encode(next)
            guard bytes.count <= 256 * 1024 else { throw Failure.invalidRecord }
            let record = prior ?? CKRecord(recordType:Self.pageType,recordID:id)
            record["payload"] = bytes as CKRecordValue
            try await saveAtomic([record],account:account)
        }
        try await require(account)
        return next
    }

    func readOperation(account: SyncAccount, id: UUID) async throws -> OperationSnapshot? {
        try await require(account)
        let record: CKRecord
        do { record = try await database.record(for:operationID(id)) }
        catch let error as CKError where error.code == .unknownItem {
            try await require(account)
            return nil
        }
        try await require(account)
        let value = try decode(ClipCloudV2Operation.self,record:record,id:operationID(id),recordType:Self.operationType)
        try value.validate(account:account,id:id)
        return .init(record:record,value:value)
    }

    /// All companion writes share the exact fetched control record change tag.
    /// A new operation/asset uses a stable ID and no change tag, so an existing
    /// record is not overwritten. Caller must discard snapshots after attempt,
    /// including on ambiguous network errors; never retry blindly.
    func updateControl(_ prior: ControlSnapshot, next: ClipCloudV2Control,
                       account: SyncAccount, operation: OperationMutation? = nil,
                       assets: [AssetUpload] = []) async throws {
        try prior.value.validate(account:account)
        try next.validate(account:account)
        guard prior.record.recordID == controlID, prior.record.recordType == Self.controlType,
              prior.record.recordChangeTag != nil else { throw Failure.invalidRecord }
        let layout = try ClipCloudShards.layout(next)
        let companionBytes = try operation.map { try ClipCloudV2Wire.encode($0.value).count } ?? 0
        try ClipCloudShards.validateMutation(prior:prior.layout,next:layout,companionBytes:companionBytes,
                                            companionRecords:(operation == nil ? 0 : 1) + assets.count)
        let changes = try metadataChanges(prior,next:layout)
        var records = [prior.record] + changes.saving
        if let operation {
            try operation.value.validate(account:account,id:operation.value.id)
            let id = operationID(operation.value.id)
            let record: CKRecord
            if let previous = operation.prior {
                try previous.value.validate(account:account,id:operation.value.id)
                guard previous.value.status == .reserved,
                      operation.value.status != .reserved,
                      previous.record.recordID == id, previous.record.recordType == Self.operationType,
                      previous.record.recordChangeTag != nil else { throw Failure.invalidRecord }
                record = previous.record
            } else {
                guard operation.value.status != .committed else { throw Failure.invalidRecord }
                record = CKRecord(recordType:Self.operationType,recordID:id)
            }
            record["payload"] = try ClipCloudV2Wire.encode(operation.value) as CKRecordValue
            records.append(record)
        }
        if !assets.isEmpty {
            let references = assets.map(\.reference)
            let unique = Set(references)
            guard operation == nil, let old = prior.value.pending, let new = next.pending,
                  old.intent == new.intent, prior.value.manifest == next.manifest,
                  unique.count == assets.count, old.staged.isDisjoint(with:unique),
                  ClipCloudVerificationBatch.plan(references).count == 1,
                  new.staged == old.staged.union(unique) else { throw Failure.invalidRecord }
            for asset in assets {
                try Task.checkCancellation()
                try ClipAssetStore.verifyExternalFile(asset.file,expected:asset.reference)
                let record = CKRecord(recordType:Self.assetType,recordID:try assetID(asset.reference))
                record["reference"] = try ClipCloudV2Wire.encode(asset.reference) as CKRecordValue
                record["payload"] = CKAsset(fileURL:asset.file)
                records.append(record)
            }
        }
        prior.record["payload"] = layout.rootBytes as CKRecordValue
        try await saveAtomic(records,deleting:changes.deleting,account:account)
    }

    /// Explicit bounded cleanup only: recompute the confirmed selection from
    /// the fetched control, then atomically remove those asset records and
    /// publish the reduced inventory under the same control change tag.
    /// Never delete from a stale preview or while a transaction is reserved.
    func cleanup(_ prior: ControlSnapshot, confirmed: ClipCloudCleanupPreview,
                 account: SyncAccount) async throws {
        let next = try ClipCloudMaintenance.remove(prior.value,confirmed:confirmed,account:account)
        guard prior.record.recordID == controlID, prior.record.recordType == Self.controlType,
              prior.record.recordChangeTag != nil else { throw Failure.invalidRecord }
        let ids = try confirmed.assets.map { try assetID($0) }
        let layout = try ClipCloudShards.layout(next)
        try ClipCloudShards.validateMutation(prior:prior.layout,next:layout,companionRecords:ids.count)
        let changes = try metadataChanges(prior,next:layout)
        prior.record["payload"] = layout.rootBytes as CKRecordValue
        try await saveAtomic([prior.record]+changes.saving,deleting:ids+changes.deleting,account:account)
    }

    /// CKAsset temporary URL is consumed while its record remains alive.
    /// Stream verification and local publication precede reference creation;
    /// a corrupt download is never stored under its advertised hash.
    func downloadAsset(_ reference: ClipAssetReference, account: SyncAccount,
                       into store: ClipAssetStore) async throws {
        try await require(account)
        let id = try assetID(reference)
        let record = try await database.record(for:id)
        try await require(account)
        let actual = try decodeAssetReference(record,id:id)
        guard actual == reference, let asset = record["payload"] as? CKAsset,
              let file = asset.fileURL else { throw Failure.invalidRecord }
        try withExtendedLifetime(record) {
            try store.putVerifiedFile(file,expected:reference)
        }
        try await require(account)
    }

    /// Verify server readback before publishing an entry. This is bounded
    /// streaming verification, not a trust decision based on metadata alone.
    func verifyAsset(_ reference: ClipAssetReference, account: SyncAccount) async throws {
        try await require(account)
        let id = try assetID(reference)
        let record = try await database.record(for:id)
        try await require(account)
        guard try decodeAssetReference(record,id:id) == reference,
              let asset = record["payload"] as? CKAsset, let file = asset.fileURL else {
            throw Failure.invalidRecord
        }
        try withExtendedLifetime(record) {
            try ClipAssetStore.verifyExternalFile(file,expected:reference)
        }
        try await require(account)
    }

    /// Fetch multiple immutable assets in one bounded CloudKit request, while
    /// still validating the exact bytes of every referenced asset before CAS.
    /// No cache, skipped checks, or weakened account verification.
    func verifyAssets(_ references: [ClipAssetReference], account: SyncAccount) async throws {
        for batch in ClipCloudVerificationBatch.plan(references) {
            try await require(account)
            let ids = try batch.map { try assetID($0) }
            let fetched = try await database.records(for:ids,desiredKeys:["reference","payload"])
            try await require(account)
            for (reference,id) in zip(batch,ids) {
                try Task.checkCancellation()
                guard let result = fetched[id] else { throw Failure.invalidRecord }
                let record = try result.get()
                guard try decodeAssetReference(record,id:id) == reference,
                      let asset = record["payload"] as? CKAsset, let file = asset.fileURL else {
                    throw Failure.invalidRecord
                }
                try withExtendedLifetime(record) {
                    try ClipAssetStore.verifyExternalFile(file,expected:reference)
                }
            }
            try await require(account)
        }
    }

    private func decodeAssetReference(_ record: CKRecord, id: CKRecord.ID) throws -> ClipAssetReference {
        guard record.recordID == id, record.recordType == Self.assetType,
              let data = record["reference"] as? Data else { throw Failure.invalidRecord }
        return try ClipCloudV2Wire.decode(ClipAssetReference.self,from:data)
    }

    private func metadataChanges(_ prior: ControlSnapshot, next: ClipCloudShards.Layout) throws
        -> (saving:[CKRecord],deleting:[CKRecord.ID]) {
        var saving: [CKRecord] = []
        for (name,bytes) in ClipCloudShards.changedPages(prior:prior.layout,next:next) {
            let id = pageID(name)
            let record: CKRecord
            if let old = prior.pages[name] {
                guard old.recordID == id, old.recordType == Self.pageType, old.recordChangeTag != nil else {
                    throw Failure.invalidRecord
                }
                record = old
            } else {
                guard prior.layout.pages[name] == nil else { throw Failure.invalidRecord }
                record = CKRecord(recordType:Self.pageType,recordID:id)
            }
            record["payload"] = bytes as CKRecordValue
            saving.append(record)
        }
        let deleting = try ClipCloudShards.removedPages(prior:prior.layout,next:next).map { name -> CKRecord.ID in
            guard let old = prior.pages[name], old.recordID == pageID(name) else { throw Failure.invalidRecord }
            return old.recordID
        }
        return (saving,deleting)
    }

    private func saveAtomic(_ records: [CKRecord], deleting: [CKRecord.ID] = [], account: SyncAccount) async throws {
        try await require(account)
        let result = try await database.modifyRecords(saving:records,deleting:deleting,
                                                       savePolicy:.ifServerRecordUnchanged,atomically:true)
        for record in records {
            guard let saved = result.saveResults[record.recordID] else { throw Failure.invalidRecord }
            let actual = try saved.get()
            guard actual.recordID == record.recordID, actual.recordType == record.recordType else {
                throw Failure.invalidRecord
            }
        }
        for id in deleting {
            guard let deleted = result.deleteResults[id] else { throw Failure.invalidRecord }
            _ = try deleted.get()
        }
        try await require(account)
    }
}
