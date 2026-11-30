import Foundation

public enum ClipCloudImportDecision: Equatable, Sendable {
    case insert, update, recordTombstone, unchanged, conflict
}

struct ClipCloudImportPlan: Equatable, Sendable {
    let account: SyncAccount
    let entry: ClipCloudEntry
    let baseline: ClipCloudEntry?
    let local: ClipCloudPayload?
    let generation: Int?
    let decision: ClipCloudImportDecision
}

/// Provider must validate actual account identity and exact asset bytes.
public protocol ClipCloudDownloadTransport: Sendable {
    func fetchManifest(account: SyncAccount) async throws -> ClipCloudManifest
    func downloadAsset(_ reference: ClipAssetReference, account: SyncAccount, into store: ClipAssetStore) async throws
}

/// Pull one explicitly selected remote entry. No automatic enumeration,
/// destructive reconciliation, or cloud writes. Asset store lease prevents
/// exclusive cleanup during staging; only commit registers references.
public actor ClipCloudImportWorker {
    private let repository: ClipLocalRepository
    private let transport: any ClipCloudDownloadTransport
    private var working = false

    public init(root: URL, transport: any ClipCloudDownloadTransport) throws {
        repository = try ClipLocalRepository(root:root,create:false)
        self.transport = transport
    }

    private func requireAccount(_ account: SyncAccount) throws {
        try Task.checkCancellation()
        guard try repository.activeCloudAccount() == account else { throw ClipCloudQueueError.inactiveAccount }
    }

    public func pull(account: SyncAccount, clipID: UUID) async throws -> ClipCloudImportDecision {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        let manifest = try await transport.fetchManifest(account:account)
        try requireAccount(account)
        try ClipCloudPlanner.validateManifest(manifest,expectedAccount:account)
        guard let entry = manifest.entries[clipID] else { throw ClipCloudPlanningError.staleVersion }
        let plan = try repository.prepareCloudImport(account:account,entry:entry)
        guard plan.decision == .insert || plan.decision == .update || plan.decision == .recordTombstone else {
            return plan.decision
        }
        for ref in (entry.payload?.assets ?? []).sorted(by:{ $0.sha256 < $1.sha256 }) {
            try requireAccount(account)
            do { _ = try repository.assets.file(for:ref) }
            catch {
                try requireAccount(account)
                try await transport.downloadAsset(ref,account:account,into:repository.assets)
                try requireAccount(account)
                _ = try repository.assets.file(for:ref)
            }
        }
        // Re-fetch after staging: a superseded remote entry is not applied.
        // Local baseline is independently compared in the SQLite commit.
        let latest = try await transport.fetchManifest(account:account)
        try requireAccount(account)
        try ClipCloudPlanner.validateManifest(latest,expectedAccount:account)
        guard latest.entries[clipID] == entry else { throw ClipCloudPlanningError.staleVersion }
        return try repository.applyCloudImport(plan)
    }
}
