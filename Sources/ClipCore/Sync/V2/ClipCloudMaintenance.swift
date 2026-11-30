import Foundation

/// A bounded, account- and generation-specific selection for explicit user
/// confirmation. This estimates bytes of unique assets, not Apple's quota.
public struct ClipCloudCleanupPreview: Equatable, Sendable {
    public let account: SyncAccount
    public let generation: UUID
    public let assets: Set<ClipAssetReference>
    public let estimatedAssetBytes: Int64
}

public enum ClipCloudMaintenanceError: Error, Equatable {
    case invalidSelection, stalePreview, stillReferenced
}

enum ClipCloudMaintenance {
    static let maxCleanupAssets = 40

    static func budget(_ control: ClipCloudV2Control, account: SyncAccount,
                       expectedGeneration: UUID, bytes: Int64?) throws -> ClipCloudV2Control {
        try control.validate(account:account)
        guard control.manifest.generation == expectedGeneration else { throw ClipCloudPlanningError.staleVersion }
        guard control.pending == nil else { throw ClipCloudTransactionError.busy }
        guard bytes.map({ $0 >= 0 }) ?? true else { throw ClipCloudPlanningError.invalidBudget }
        if control.manifest.policy.budgetBytes == bytes { return control }
        var policy = control.manifest.policy
        policy.budgetBytes = bytes
        // Lowering a budget never removes content. The existing planner
        // rejects new publish operations that increase usage above the cap.
        let next = ClipCloudV2Control(manifest:.init(account:account,generation:UUID(),policy:policy,
            entries:control.manifest.entries,inventory:control.manifest.inventory),pending:nil)
        try next.validate(account:account)
        _ = try ClipCloudV2Wire.encode(next)
        return next
    }

    static func preview(_ control: ClipCloudV2Control, account: SyncAccount,
                        selected: Set<ClipAssetReference>? = nil) throws -> ClipCloudCleanupPreview {
        try control.validate(account:account)
        guard control.pending == nil else { throw ClipCloudTransactionError.busy }
        let usage = try ClipCloudUsage.estimate(control:control,account:account)
        let candidates = selected ?? Set(usage.unusedAssets.sorted { $0.sha256 < $1.sha256 }.prefix(maxCleanupAssets))
        guard candidates.count <= maxCleanupAssets else { throw ClipCloudMaintenanceError.invalidSelection }
        guard candidates.isSubset(of:usage.unusedAssets) else { throw ClipCloudMaintenanceError.stillReferenced }
        var bytes: Int64 = 0
        for ref in candidates {
            guard ref.byteCount <= Int64.max-bytes else { throw ClipCloudPlanningError.sizeOverflow }
            bytes += ref.byteCount
        }
        return .init(account:account,generation:control.manifest.generation,assets:candidates,estimatedAssetBytes:bytes)
    }

    static func remove(_ control: ClipCloudV2Control, confirmed: ClipCloudCleanupPreview,
                       account: SyncAccount) throws -> ClipCloudV2Control {
        guard confirmed.account == account, confirmed.generation == control.manifest.generation else {
            throw ClipCloudMaintenanceError.stalePreview
        }
        let actual = try preview(control,account:account,selected:confirmed.assets)
        guard actual == confirmed, !confirmed.assets.isEmpty else { throw ClipCloudMaintenanceError.invalidSelection }
        var inventory = control.manifest.inventory
        for ref in confirmed.assets { inventory.removeValue(forKey:ref.sha256) }
        let next = ClipCloudV2Control(manifest:.init(account:account,generation:UUID(),policy:control.manifest.policy,
            entries:control.manifest.entries,inventory:inventory),pending:nil)
        try next.validate(account:account)
        _ = try ClipCloudV2Wire.encode(next)
        return next
    }
}

/// Narrow management API. A caller must explicitly approve a preview before
/// cleanup; no automatic physical deletion or setting change during sync.
public protocol ClipCloudMaintenanceTransport: Sendable {
    func usage(account: SyncAccount) async throws -> ClipCloudUsage
    func setBudget(account: SyncAccount, expectedGeneration: UUID, bytes: Int64?) async throws -> ClipCloudUsage
    func previewCleanup(account: SyncAccount, selected: Set<ClipAssetReference>?) async throws -> ClipCloudCleanupPreview
    func cleanup(account: SyncAccount, confirmed: ClipCloudCleanupPreview) async throws -> ClipCloudUsage
}

/// UI-facing gate for management, with its own SQLite connection. A pause
/// stops new calls; an already issued provider call may still complete.
/// On ambiguous failure, refresh usage and obtain a new preview, never
/// blindly replay a deletion or claim success.
public actor ClipCloudMaintenanceWorker {
    private let repository: ClipLocalRepository
    private let transport: any ClipCloudMaintenanceTransport
    private var working = false

    public init(root: URL, transport: any ClipCloudMaintenanceTransport) throws {
        repository = try ClipLocalRepository(root:root,create:false)
        self.transport = transport
    }

    private func requireAccount(_ account: SyncAccount) throws {
        try Task.checkCancellation()
        guard try repository.activeCloudAccount() == account else { throw ClipCloudQueueError.inactiveAccount }
    }

    public func usage(account: SyncAccount) async throws -> ClipCloudUsage {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        let result = try await transport.usage(account:account)
        try requireAccount(account)
        return result
    }

    public func setBudget(account: SyncAccount, expectedGeneration: UUID, bytes: Int64?) async throws -> ClipCloudUsage {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        let result = try await transport.setBudget(account:account,expectedGeneration:expectedGeneration,bytes:bytes)
        try requireAccount(account)
        return result
    }

    public func previewCleanup(account: SyncAccount, selected: Set<ClipAssetReference>? = nil) async throws -> ClipCloudCleanupPreview {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        let result = try await transport.previewCleanup(account:account,selected:selected)
        try requireAccount(account)
        guard result.account == account else { throw ClipCloudPlanningError.wrongAccount }
        return result
    }

    public func cleanup(account: SyncAccount, confirmed: ClipCloudCleanupPreview) async throws -> ClipCloudUsage {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        guard confirmed.account == account else { throw ClipCloudPlanningError.wrongAccount }
        let result = try await transport.cleanup(account:account,confirmed:confirmed)
        try requireAccount(account)
        return result
    }
}
