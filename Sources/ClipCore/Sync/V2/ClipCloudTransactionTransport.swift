import Foundation
import CryptoKit

/// A provider must implement these operations against the actual authenticated
/// private V2 namespace, with atomic conditional updates and durable outcomes.
/// The reference model below is NOT a CloudKit implementation.
public protocol ClipCloudTransactionTransport: Sendable {
    func fetchManifest(account: SyncAccount) async throws -> ClipCloudManifest
    func reserve(intent: ClipCloudIntent, expectedGeneration: UUID) async throws
    func upload(account: SyncAccount, operation: UUID, asset: ClipAssetReference, verifiedLocalFile: URL) async throws
    func uploadBatch(account: SyncAccount, operation: UUID, files: [ClipCloudUpload]) async throws
    func commit(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome
    func outcome(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome
    func fence(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome
}

public struct ClipCloudUpload: Sendable {
    public let reference: ClipAssetReference
    public let verifiedLocalFile: URL
    public init(reference: ClipAssetReference, verifiedLocalFile: URL) {
        self.reference = reference
        self.verifiedLocalFile = verifiedLocalFile
    }
}

public extension ClipCloudTransactionTransport {
    /// Existing adapters remain correct without a native batch implementation.
    func uploadBatch(account: SyncAccount, operation: UUID, files: [ClipCloudUpload]) async throws {
        for file in files {
            try Task.checkCancellation()
            try await upload(account:account,operation:operation,asset:file.reference,
                             verifiedLocalFile:file.verifiedLocalFile)
        }
    }
}

public enum ClipCloudTransactionOutcome: Equatable, Sendable {
    case unknown
    case reserved
    /// Historical commit proof, even if a later transaction changes the entry.
    case committed(ClipCloudManifest)
    /// Durable terminal negative proof; this operation token can never commit.
    case fenced(ClipCloudFenceProof)
}

public struct ClipCloudFenceProof: Codable, Equatable, Sendable {
    public let account: SyncAccount
    public let operation: UUID
    public init(account: SyncAccount, operation: UUID) {
        self.account = account
        self.operation = operation
    }
}

public enum ClipCloudTransactionError: Error, Equatable {
    case wrongAccount, staleManifest, busy, terminalOperation, missingReservation
    case unexpectedAsset, corruptAsset, incompleteAssets, fixtureLimit
}

/// Pure single-writer reference state machine for transport conformance tests.
/// Copy/update a whole instance atomically in a test harness. It does not
/// persist data, perform networking, or model provider overhead. Real providers
/// must retain terminal receipts and account for abandoned physical uploads.
struct ClipCloudTransactionModel {
    private struct Reservation {
        let intent: ClipCloudIntent
        let plan: ClipCloudPlanner.Plan
        var staged: Set<ClipAssetReference> = []
    }

    private(set) var manifest: ClipCloudManifest
    private var reservation: Reservation?
    private var outcomes: [UUID: ClipCloudTransactionOutcome] = [:]

    init(manifest: ClipCloudManifest) { self.manifest = manifest }

    private func check(_ account: SyncAccount) throws {
        guard account == manifest.account else { throw ClipCloudTransactionError.wrongAccount }
    }

    func outcome(account: SyncAccount, operation: UUID) throws -> ClipCloudTransactionOutcome {
        try check(account)
        if let result = outcomes[operation] { return result }
        return reservation?.intent.id == operation ? .reserved : .unknown
    }

    mutating func reserve(intent: ClipCloudIntent, expectedGeneration: UUID) throws {
        try check(intent.account)
        guard outcomes[intent.id] == nil else { throw ClipCloudTransactionError.terminalOperation }
        guard reservation == nil else { throw ClipCloudTransactionError.busy }
        guard manifest.generation == expectedGeneration else { throw ClipCloudTransactionError.staleManifest }
        // Recompute quota, entry CAS and unique assets on the authoritative
        // manifest; never trust a plan calculated by a client.
        let plan = try intent.plan(in:manifest)
        reservation = Reservation(intent:intent,plan:plan)
    }

    /// Bounded fixture bytes stand in for verified server-side file staging.
    /// The real adapter must stream/hash exact bytes, not trust client hashes.
    mutating func stage(account: SyncAccount, operation: UUID,
                        asset: ClipAssetReference, bytes: Data) throws {
        try check(account)
        guard var pending = reservation, pending.intent.id == operation else {
            throw ClipCloudTransactionError.missingReservation
        }
        guard pending.plan.uploads.contains(asset) else { throw ClipCloudTransactionError.unexpectedAsset }
        guard bytes.count <= 8 * 1024 * 1024 else { throw ClipCloudTransactionError.fixtureLimit }
        let hash = SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
        guard Int64(bytes.count) == asset.byteCount, hash == asset.sha256 else {
            throw ClipCloudTransactionError.corruptAsset
        }
        pending.staged.insert(asset)
        reservation = pending
    }

    mutating func commit(account: SyncAccount, operation: UUID) throws -> ClipCloudTransactionOutcome {
        try check(account)
        if let terminal = outcomes[operation] { return terminal }
        guard let pending = reservation, pending.intent.id == operation else {
            throw ClipCloudTransactionError.missingReservation
        }
        guard pending.staged == pending.plan.uploads else { throw ClipCloudTransactionError.incompleteAssets }
        guard manifest.generation == pending.plan.expectedGeneration else { throw ClipCloudTransactionError.staleManifest }
        let plan = try pending.intent.plan(in:manifest)
        guard plan == pending.plan else { throw ClipCloudTransactionError.staleManifest }
        var entries = manifest.entries
        entries[plan.entry.id] = plan.entry
        var inventory = manifest.inventory
        for ref in plan.uploads { inventory[ref.sha256] = ref }
        manifest = .init(account:account,generation:UUID(),policy:manifest.policy,entries:entries,inventory:inventory)
        let result = ClipCloudTransactionOutcome.committed(manifest)
        outcomes[operation] = result
        reservation = nil
        return result
    }

    /// Atomic cancellation/fence, including an operation not yet received.
    /// A late reserve or commit with this token can never publish. If commit
    /// won the race, return its historical proof instead of claiming abort.
    mutating func fence(account: SyncAccount, operation: UUID) throws -> ClipCloudTransactionOutcome {
        try check(account)
        if let terminal = outcomes[operation] { return terminal }
        if reservation?.intent.id == operation { reservation = nil }
        let result = ClipCloudTransactionOutcome.fenced(.init(account:account,operation:operation))
        outcomes[operation] = result
        return result
    }
}
