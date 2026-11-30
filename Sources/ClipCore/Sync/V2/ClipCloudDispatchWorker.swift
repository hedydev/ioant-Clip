import Foundation

/// Outbound local-to-provider orchestration.
/// Owns a dedicated repository connection, never a UI connection. No
/// SQLite transaction spans an await; local reads/writes continue separately.
/// A single in-flight action per instance avoids actor-reentrancy overlap.
/// Across instances, SQLite reservation and provider CAS arbitrate writes.
public actor ClipCloudDispatchWorker {
    public enum Result: Equatable, Sendable {
        case acknowledged
        case fenced
        case needsReconciliation
    }

    private let repository: ClipLocalRepository
    private let transport: any ClipCloudTransactionTransport
    private var working = false

    public init(root: URL, transport: any ClipCloudTransactionTransport) throws {
        repository = try ClipLocalRepository(root:root,create:false)
        self.transport = transport
    }

    private func requireAccount(_ account: SyncAccount) throws {
        try Task.checkCancellation()
        guard try repository.activeCloudAccount() == account else {
            throw ClipCloudQueueError.inactiveAccount
        }
    }

    private func requireReservation(_ account: SyncAccount, _ id: UUID) throws {
        try Task.checkCancellation()
        try repository.requireReservedCloudDispatch(account:account,id:id)
    }

    /// Execute one explicitly queued, never-dispatched intent. Network or
    /// cancellation failures after local reservation leave the durable intent
    /// reserved. This method never retries, silently fences or re-enqueues.
    public func dispatch(account: SyncAccount, id: UUID,
                         progress: (@Sendable (ClipCloudActivityStage) async -> Void)? = nil) async throws -> Result {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireAccount(account)
        let item = try repository.dispatchIntent(account:account,id:id)
        guard let row = try repository.cloudQueueItem(account:account,id:id) else {
            throw ClipCloudQueueError.missingIntent
        }
        switch row.state {
        case .pending(id): break
        case .stalePending(id): throw ClipCloudQueueError.staleLocalClip
        default: throw ClipCloudQueueError.reconciliationRequired
        }
        await progress?(.checking)
        let manifest = try await transport.fetchManifest(account:account)
        try requireAccount(account)
        // A stale or over-budget plan fails before local reservation. Verify
        // required local assets before creating an ambiguous network operation.
        let preview = try item.plan(in:manifest)
        for ref in preview.uploads {
            try Task.checkCancellation()
            _ = try repository.assets.file(for:ref)
        }
        await progress?(.reserving)
        let plan = try repository.reserveCloudDispatch(account:account,id:id,manifest:manifest)
        try requireReservation(account,id)
        try await transport.reserve(intent:item,expectedGeneration:plan.expectedGeneration)
        let uploads = Array(plan.uploads)
        var completed = 0
        for batch in ClipCloudVerificationBatch.plan(uploads) {
            await progress?(.uploading(completed:completed,total:uploads.count))
            try requireReservation(account,id)
            let files = try batch.map { ref -> ClipCloudUpload in
                try requireReservation(account,id)
                return .init(reference:ref,verifiedLocalFile:try repository.assets.file(for:ref))
            }
            try requireReservation(account,id)
            try await transport.uploadBatch(account:account,operation:id,files:files)
            completed += files.count
        }
        try requireReservation(account,id)
        await progress?(.committing)
        let outcome = try await transport.commit(account:account,operation:id)
        return try apply(outcome,account:account,id:id)
    }

    /// A reserved operation after restart is not authorization to resend.
    /// Read the exact terminal receipt. Unknown/reserved remains unresolved.
    public func reconcile(account: SyncAccount, id: UUID) async throws -> Result {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireReservation(account,id)
        let outcome = try await transport.outcome(account:account,operation:id)
        return try apply(outcome,account:account,id:id)
    }

    /// Explicit user cancellation of an uncertain operation. Only a terminal
    /// fence can release pins. If commit won the race, acknowledge it instead.
    public func cancelReserved(account: SyncAccount, id: UUID) async throws -> Result {
        guard !working else { throw ClipCloudTransactionError.busy }
        working = true
        defer { working = false }
        try requireReservation(account,id)
        let outcome = try await transport.fence(account:account,operation:id)
        return try apply(outcome,account:account,id:id)
    }

    private func apply(_ outcome: ClipCloudTransactionOutcome, account: SyncAccount,
                       id: UUID) throws -> Result {
        try requireReservation(account,id)
        switch outcome {
        case .committed(let proof):
            guard try repository.acknowledgeCloudDispatch(account:account,id:id,confirmed:proof) else {
                throw ClipCloudQueueError.reconciliationRequired
            }
            return .acknowledged
        case .fenced(let proof):
            guard try repository.discardFencedCloudDispatch(account:account,id:id,proof:proof) else {
                throw ClipCloudQueueError.reconciliationRequired
            }
            return .fenced
        case .unknown, .reserved:
            return .needsReconciliation
        }
    }
}
