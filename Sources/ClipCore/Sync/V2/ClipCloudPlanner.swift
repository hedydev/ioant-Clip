import Foundation

/// V2 cloud protocol values contain reference-only content, no local paths,
/// local SQLite generations or embedded media bytes.
public struct ClipCloudPayload: Codable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let createdAt: Date
    public let tags: [String]
    public let marker: ClipMarker?
    public let parts: [StoredClipPart]

    public init(record: ClipLocalRepository.Record) {
        id = record.row.id
        title = record.row.title
        createdAt = record.row.createdAt
        tags = record.row.tags
        marker = record.row.marker
        parts = record.parts
    }

    public var assets: Set<ClipAssetReference> {
        Set(parts.flatMap { $0.assets })
    }
}

public struct ClipCloudPolicy: Codable, Equatable, Sendable {
    public enum NewClipDefault: String, Codable, Sendable {
        case localOnly, synchronize
    }
    public var newClips: NewClipDefault
    /// Clip's own payload budget, not the Apple account's free space.
    /// nil means no user-defined budget (provider limits still apply).
    public var budgetBytes: Int64?
    public init(newClips: NewClipDefault = .localOnly, budgetBytes: Int64? = 1_073_741_824) {
        self.newClips = newClips
        self.budgetBytes = budgetBytes
    }
}

public enum ClipCloudDisposition: String, Codable, Sendable {
    case synchronized, withdrawn, deleted
}

/// A withdrawn tombstone retains no content reference and means keep local
/// copies. A deleted tombstone is a distinct user deletion. Both retain a
/// version token to stop stale devices implicitly resurrecting a clip.
public struct ClipCloudEntry: Codable, Equatable, Sendable {
    public let id: UUID
    public let version: UUID
    public let disposition: ClipCloudDisposition
    public let payload: ClipCloudPayload?

    public init(id: UUID, version: UUID, disposition: ClipCloudDisposition, payload: ClipCloudPayload?) {
        self.id = id; self.version = version; self.disposition = disposition; self.payload = payload
    }
}

/// Snapshot of one isolated V2 account/namespace. Inventory includes retained
/// unreferenced remote assets: withdrawal is not a claim of reclaimed space.
public struct ClipCloudManifest: Codable, Equatable, Sendable {
    public let account: SyncAccount
    public let generation: UUID
    public let policy: ClipCloudPolicy
    public let entries: [UUID: ClipCloudEntry]
    public let inventory: [String: ClipAssetReference]

    public init(account: SyncAccount, generation: UUID, policy: ClipCloudPolicy = .init(),
                entries: [UUID:ClipCloudEntry] = [:], inventory: [String:ClipAssetReference] = [:]) {
        self.account = account; self.generation = generation; self.policy = policy
        self.entries = entries; self.inventory = inventory
    }
}

public enum ClipCloudPlanningError: Error, Equatable {
    case wrongAccount, invalidManifest, invalidAsset, invalidBudget, invalidIntent
    case staleVersion, explicitRestoreRequired, quotaExceeded, sizeOverflow
}

/// Pure planner. No automatic enumeration of the local library. A caller must
/// supply explicit synchronization intents from an enrolled account's queue.
/// A future transport must enforce account, generation and entry CAS on the
/// server, reserve capacity for staged assets and confirm complete uploads
/// before publishing a new manifest. This type itself performs no cloud IO.
public enum ClipCloudPlanner {
    public enum Intent: Sendable {
        case publish(ClipCloudPayload, expectedVersion: UUID?, version: UUID, explicitlyRestore: Bool)
        case withdraw(id: UUID, expectedVersion: UUID, version: UUID)
        case delete(id: UUID, expectedVersion: UUID, version: UUID)
    }

    public struct Plan: Equatable, Sendable {
        public let expectedGeneration: UUID
        public let expectedVersion: UUID?
        public let entry: ClipCloudEntry
        public let uploads: Set<ClipAssetReference>
        public let currentAssetBytes: Int64
        public let projectedAssetBytes: Int64
        public let currentMetadataBytes: Int64
        public let projectedMetadataBytes: Int64
        public let retainedUnusedAssets: Set<ClipAssetReference>
    }

    public static func plan(manifest: ClipCloudManifest, expectedAccount: SyncAccount,
                            intent: Intent) throws -> Plan {
        try validateManifest(manifest,expectedAccount:expectedAccount)

        let next: ClipCloudEntry
        let expectedVersion: UUID?
        switch intent {
        case .publish(let payload, let expected, let version, let restore):
            let prior = manifest.entries[payload.id]
            guard prior?.version == expected else { throw ClipCloudPlanningError.staleVersion }
            guard !payload.parts.isEmpty, version != expected else { throw ClipCloudPlanningError.invalidIntent }
            if let prior, prior.disposition != .synchronized, !restore {
                throw ClipCloudPlanningError.explicitRestoreRequired
            }
            expectedVersion = expected
            next = .init(id:payload.id,version:version,disposition:.synchronized,payload:payload)
        case .withdraw(let id, let expected, let version):
            guard let prior = manifest.entries[id], prior.version == expected else { throw ClipCloudPlanningError.staleVersion }
            guard prior.disposition == .synchronized, version != expected else { throw ClipCloudPlanningError.invalidIntent }
            expectedVersion = expected
            next = .init(id:id,version:version,disposition:.withdrawn,payload:nil)
        case .delete(let id, let expected, let version):
            guard let prior = manifest.entries[id], prior.version == expected else { throw ClipCloudPlanningError.staleVersion }
            guard prior.disposition == .synchronized, version != expected else { throw ClipCloudPlanningError.invalidIntent }
            expectedVersion = expected
            next = .init(id:id,version:version,disposition:.deleted,payload:nil)
        }

        var inventory = manifest.inventory
        var uploads: Set<ClipAssetReference> = []
        for asset in next.payload?.assets ?? [] {
            try validate(asset)
            if let known = inventory[asset.sha256] {
                guard known == asset else { throw ClipCloudPlanningError.invalidAsset }
            } else {
                inventory[asset.sha256] = asset
                uploads.insert(asset)
            }
        }
        var entries = manifest.entries
        entries[next.id] = next
        let currentAssetBytes = try sum(manifest.inventory.values.map(\.byteCount))
        let projectedAssetBytes = try sum(inventory.values.map(\.byteCount))
        // Estimate serialized current-entry metadata only. Provider overhead,
        // staging reservations, policy/index and physical iCloud accounting
        // must be included separately by the concrete transport.
        let encoder = JSONEncoder()
        let currentMetadataBytes = try sum(manifest.entries.values.map { Int64(try encoder.encode($0).count) })
        let projectedMetadataBytes = try sum(entries.values.map { Int64(try encoder.encode($0).count) })
        let current = try sum([currentAssetBytes,currentMetadataBytes])
        let projected = try sum([projectedAssetBytes,projectedMetadataBytes])
        if next.disposition == .synchronized, let budget = manifest.policy.budgetBytes,
           projected > budget, projected > current {
            throw ClipCloudPlanningError.quotaExceeded
        }
        let live = Set(entries.values.flatMap { $0.payload?.assets ?? [] })
        return Plan(expectedGeneration:manifest.generation,expectedVersion:expectedVersion,entry:next,
                    uploads:uploads,currentAssetBytes:currentAssetBytes,projectedAssetBytes:projectedAssetBytes,
                    currentMetadataBytes:currentMetadataBytes,projectedMetadataBytes:projectedMetadataBytes,
                    retainedUnusedAssets:Set(inventory.values).subtracting(live))
    }

    static func validateManifest(_ manifest: ClipCloudManifest, expectedAccount: SyncAccount) throws {
        guard manifest.account == expectedAccount else { throw ClipCloudPlanningError.wrongAccount }
        guard manifest.policy.budgetBytes.map({ $0 >= 0 }) ?? true else { throw ClipCloudPlanningError.invalidBudget }
        for (hash, asset) in manifest.inventory {
            try validate(asset)
            guard hash == asset.sha256 else { throw ClipCloudPlanningError.invalidManifest }
        }
        for (id, entry) in manifest.entries {
            guard id == entry.id else { throw ClipCloudPlanningError.invalidManifest }
            if entry.disposition == .synchronized {
                guard let payload = entry.payload, payload.id == id, !payload.parts.isEmpty else { throw ClipCloudPlanningError.invalidManifest }
                for asset in payload.assets {
                    guard manifest.inventory[asset.sha256] == asset else { throw ClipCloudPlanningError.invalidManifest }
                }
            } else if entry.payload != nil { throw ClipCloudPlanningError.invalidManifest }
        }

    }

    private static func validate(_ asset: ClipAssetReference) throws {
        guard asset.byteCount >= 0, asset.sha256.utf8.count == 64,
              asset.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw ClipCloudPlanningError.invalidAsset }
    }
    private static func sum(_ values: [Int64]) throws -> Int64 {
        var total: Int64 = 0
        for value in values {
            guard value >= 0, value <= Int64.max - total else { throw ClipCloudPlanningError.sizeOverflow }
            total += value
        }
        return total
    }
}
