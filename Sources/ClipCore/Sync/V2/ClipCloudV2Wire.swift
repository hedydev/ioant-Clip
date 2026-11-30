import Foundation

/// Bounded CloudKit control record. Assets live in separate CKAsset records.
/// No local paths or raw media in metadata. A future coordinator owns allowed
/// state transitions; this layer validates the representation.
struct ClipCloudV2Control: Codable, Equatable, Sendable {
    struct Pending: Codable, Equatable, Sendable {
        let intent: ClipCloudIntent
        var staged: Set<ClipAssetReference>
    }
    var manifest: ClipCloudManifest
    var pending: Pending?

    func validate(account: SyncAccount) throws {
        try ClipCloudPlanner.validateManifest(manifest,expectedAccount:account)
        if let pending {
            guard pending.intent.account == account else { throw ClipCloudPlanningError.wrongAccount }
            let plan = try pending.intent.plan(in:manifest)
            guard pending.staged.isSubset(of:plan.uploads) else { throw ClipCloudV2Wire.Error.invalidRecord }
        }
    }
}

/// One record per operation token: create atomically with reservation, then
/// replace by change-tag CAS with terminal proof. No deletion/reuse.
struct ClipCloudV2Operation: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable { case reserved, committed, fenced }
    let account: SyncAccount
    let id: UUID
    let status: Status
    let proof: ClipCloudManifest?

    func validate(account expected: SyncAccount, id expectedID: UUID) throws {
        guard account == expected, id == expectedID else { throw ClipCloudV2Wire.Error.invalidRecord }
        switch status {
        case .reserved, .fenced:
            guard proof == nil else { throw ClipCloudV2Wire.Error.invalidRecord }
        case .committed:
            guard let proof, proof.entries.count == 1,
                  let entry = proof.entries.values.first, entry.version == id,
                  Set(proof.inventory.values) == (entry.payload?.assets ?? []) else {
                throw ClipCloudV2Wire.Error.invalidRecord
            }
            try ClipCloudPlanner.validateManifest(proof,expectedAccount:expected)
        }
    }
}

enum ClipCloudV2Wire {
    enum Error: Swift.Error, Equatable { case invalidRecord, metadataLimit }
    // Conservative cap below CloudKit's per-record non-asset size limit.
    // This first native representation is bounded, not an unbounded library.
    static let maxMetadataBytes = 512 * 1024

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let data = try JSONEncoder().encode(value)
        guard data.count <= maxMetadataBytes else { throw Error.metadataLimit }
        return data
    }
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard data.count <= maxMetadataBytes else { throw Error.metadataLimit }
        return try JSONDecoder().decode(type,from:data)
    }
}
