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

    private let container: CKContainer
    private let database: CKDatabase
    private let namespace: String
    private let zone: CKRecordZone

    struct ControlSnapshot {
        fileprivate let record: CKRecord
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
        let container = CKContainer(identifier:containerIdentifier)
        self.container = container
        database = container.privateCloudDatabase
        namespace = containerIdentifier + ":" + environment + ":" + Self.zoneName
        zone = CKRecordZone(zoneName:Self.zoneName)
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
            record["payload"] = try ClipCloudV2Wire.encode(value) as CKRecordValue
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
        let value = try decode(ClipCloudV2Control.self,record:record,id:controlID,recordType:Self.controlType)
        try value.validate(account:account)
        return .init(record:record,value:value)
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
                       asset: AssetUpload? = nil) async throws {
        try prior.value.validate(account:account)
        try next.validate(account:account)
        guard prior.record.recordID == controlID, prior.record.recordType == Self.controlType,
              prior.record.recordChangeTag != nil else { throw Failure.invalidRecord }
        let encoded = try ClipCloudV2Wire.encode(next)
        var records = [prior.record]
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
        if let asset {
            guard operation == nil, let old = prior.value.pending, let new = next.pending,
                  old.intent == new.intent, prior.value.manifest == next.manifest,
                  !old.staged.contains(asset.reference),
                  new.staged == old.staged.union([asset.reference]) else { throw Failure.invalidRecord }
            try ClipAssetStore.verifyExternalFile(asset.file,expected:asset.reference)
            let record = CKRecord(recordType:Self.assetType,recordID:try assetID(asset.reference))
            record["reference"] = try ClipCloudV2Wire.encode(asset.reference) as CKRecordValue
            record["payload"] = CKAsset(fileURL:asset.file)
            records.append(record)
        }
        prior.record["payload"] = encoded as CKRecordValue
        try await saveAtomic(records,account:account)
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
        prior.record["payload"] = try ClipCloudV2Wire.encode(next) as CKRecordValue
        try await require(account)
        let result = try await database.modifyRecords(saving:[prior.record],deleting:ids,
                                                       savePolicy:.ifServerRecordUnchanged,atomically:true)
        guard let saved = result.saveResults[controlID] else { throw Failure.invalidRecord }
        let actual = try saved.get()
        guard actual.recordID == controlID, actual.recordType == Self.controlType else { throw Failure.invalidRecord }
        for id in ids {
            guard let deleted = result.deleteResults[id] else { throw Failure.invalidRecord }
            _ = try deleted.get()
        }
        try await require(account)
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

    private func decodeAssetReference(_ record: CKRecord, id: CKRecord.ID) throws -> ClipAssetReference {
        guard record.recordID == id, record.recordType == Self.assetType,
              let data = record["reference"] as? Data else { throw Failure.invalidRecord }
        return try ClipCloudV2Wire.decode(ClipAssetReference.self,from:data)
    }

    private func saveAtomic(_ records: [CKRecord], account: SyncAccount) async throws {
        try await require(account)
        let result = try await database.modifyRecords(saving:records,deleting:[],
                                                       savePolicy:.ifServerRecordUnchanged,atomically:true)
        for record in records {
            guard let saved = result.saveResults[record.recordID] else { throw Failure.invalidRecord }
            let actual = try saved.get()
            guard actual.recordID == record.recordID, actual.recordType == record.recordType else {
                throw Failure.invalidRecord
            }
        }
        try await require(account)
    }
}
