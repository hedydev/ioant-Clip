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

    public init(root: URL, transport: any ClipCloudDownloadTransport, maximumLocalClips: Int? = nil) throws {
        repository = try ClipLocalRepository(root:root,create:false,maximumLocalClips:maximumLocalClips)
        self.transport = transport
    }

    private func requireAccount(_ account: SyncAccount) throws {
        try Task.checkCancellation()
        guard try repository.activeCloudAccount() == account else { throw ClipCloudQueueError.inactiveAccount }
    }

    public struct RemoteRow: Equatable, Sendable {
        public let id: UUID
        public let version: UUID
        public let disposition: ClipCloudDisposition
        public let title: String?
        public let createdAt: Date?
        public let decision: ClipCloudImportDecision
    }
    public struct RemotePage: Sendable {
        public let generation: UUID
        public let rows: [RemoteRow]
        public let nextAfter: UUID?
    }

    /// Stable ID cursor, bound to a manifest generation. Only one bounded
    /// page is classified; no asset transfer or local content mutation.
    public func remotePage(account: SyncAccount, generation: UUID? = nil,
                           after: UUID? = nil, limit: Int = 40) async throws -> RemotePage {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        let manifest = try await transport.fetchManifest(account:account)
        try requireAccount(account)
        try ClipCloudPlanner.validateManifest(manifest,expectedAccount:account)
        guard (after == nil || generation != nil),
              generation == nil || generation == manifest.generation else { throw ClipCloudPlanningError.staleVersion }
        let ids = manifest.entries.keys.sorted { $0.uuidString < $1.uuidString }
            .filter { id in after.map { id.uuidString > $0.uuidString } ?? true }
        let size = max(1,min(limit,100))
        let page = Array(ids.prefix(size))
        let rows = try page.map { id -> RemoteRow in
            try Task.checkCancellation()
            guard let entry = manifest.entries[id] else { throw ClipCloudPlanningError.invalidManifest }
            let plan = try repository.prepareCloudImport(account:account,entry:entry)
            return .init(id:id,version:entry.version,disposition:entry.disposition,
                         title:entry.payload?.title,createdAt:entry.payload?.createdAt,decision:plan.decision)
        }
        return .init(generation:manifest.generation,rows:rows,nextAfter:ids.count > size ? page.last : nil)
    }

    public struct Selection: Equatable, Sendable {
        public let id: UUID
        public let version: UUID
        public init(id: UUID, version: UUID) { self.id = id; self.version = version }
    }
    public struct BatchRow: Equatable, Sendable {
        public enum Status: Equatable, Sendable {
            case imported(ClipCloudImportDecision), remoteChanged, deferredBudget
        }
        public let selection: Selection
        public let status: Status
    }
    public struct BatchResult: Sendable {
        public let rows: [BatchRow]
        public let attemptedDownloadBytes: Int64
    }

    /// Explicit bounded selection; use the exact versions shown in the
    /// directory. Each clip commits independently. A thrown IO/account error
    /// stops the batch; previous commits remain valid and a fresh directory
    /// refresh shows them. No automatic retry, upload or local deletion.
    public func pullBatch(account: SyncAccount, selections: [Selection],
                          maxDownloadBytes: Int64 = 64 * 1024 * 1024,
                          progress: (@Sendable (UUID, ClipCloudActivityStage) async -> Void)? = nil) async throws -> BatchResult {
        guard !working else { throw ClipCloudTransactionError.busy }
        guard !selections.isEmpty, selections.count <= 40,
              Set(selections.map(\.id)).count == selections.count,
              maxDownloadBytes >= 0 else { throw ClipCloudPlanningError.invalidIntent }
        working = true
        defer { working = false }
        try requireAccount(account)
        var rows: [BatchRow] = []
        var used: Int64 = 0
        for selection in selections {
            await progress?(selection.id,.checking)
            try requireAccount(account)
            let manifest = try await transport.fetchManifest(account:account)
            try requireAccount(account)
            try ClipCloudPlanner.validateManifest(manifest,expectedAccount:account)
            guard let entry = manifest.entries[selection.id], entry.version == selection.version else {
                rows.append(.init(selection:selection,status:.remoteChanged))
                continue
            }
            let plan = try repository.prepareCloudImport(account:account,entry:entry)
            guard plan.decision == .insert || plan.decision == .update || plan.decision == .recordTombstone else {
                rows.append(.init(selection:selection,status:.imported(plan.decision)))
                continue
            }
            var missing: [ClipAssetReference] = []
            var needed: Int64 = 0
            var fits = true
            for ref in (entry.payload?.assets ?? []).sorted(by:{ $0.sha256 < $1.sha256 }) {
                try requireAccount(account)
                do { _ = try repository.assets.file(for:ref) }
                catch {
                    guard ref.byteCount <= maxDownloadBytes - used - needed else { fits = false; break }
                    needed += ref.byteCount
                    missing.append(ref)
                }
            }
            guard fits else {
                rows.append(.init(selection:selection,status:.deferredBudget))
                continue
            }
            for (index,ref) in missing.enumerated() {
                await progress?(selection.id,.downloading(completed:index,total:missing.count))
                try requireAccount(account)
                used += ref.byteCount
                try await transport.downloadAsset(ref,account:account,into:repository.assets)
                try requireAccount(account)
                _ = try repository.assets.file(for:ref)
            }
            await progress?(selection.id,.committing)
            let latest = try await transport.fetchManifest(account:account)
            try requireAccount(account)
            try ClipCloudPlanner.validateManifest(latest,expectedAccount:account)
            guard latest.entries[entry.id] == entry else {
                rows.append(.init(selection:selection,status:.remoteChanged))
                continue
            }
            let decision = try repository.applyCloudImport(plan)
            rows.append(.init(selection:selection,status:.imported(decision)))
        }
        return .init(rows:rows,attemptedDownloadBytes:used)
    }

    /// Copy only the exact remote version explicitly chosen by the user;
    /// no acknowledgement of the original conflict or automatic upload.
    public func keepRemoteCopy(account: SyncAccount, clipID: UUID, version: UUID) async throws -> UUID? {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        let manifest = try await transport.fetchManifest(account:account)
        try requireAccount(account)
        try ClipCloudPlanner.validateManifest(manifest,expectedAccount:account)
        guard let entry = manifest.entries[clipID], entry.version == version,
              entry.disposition == .synchronized else { throw ClipCloudPlanningError.staleVersion }
        let plan = try repository.prepareCloudImport(account:account,entry:entry)
        guard plan.decision == .conflict else { throw ClipCloudPlanningError.invalidIntent }
        try await stage(entry,account:account)
        return try repository.saveCloudConflictCopy(plan)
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
        try await stage(entry,account:account)
        return try repository.applyCloudImport(plan)
    }

    private func stage(_ entry: ClipCloudEntry, account: SyncAccount) async throws {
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
        guard latest.entries[entry.id] == entry else { throw ClipCloudPlanningError.staleVersion }
    }
}
