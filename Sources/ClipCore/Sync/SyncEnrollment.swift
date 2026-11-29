import Foundation

/// Persist with the library, never in an unrelated preference file. A paused
/// enrollment still owns its history and cannot be silently rebound.
public struct SyncEnrollment: Codable, Equatable, Sendable {
    public let account: SyncAccount
    public private(set) var isPaused: Bool
    public init(account: SyncAccount, isPaused: Bool = false) {
        self.account = account
        self.isPaused = isPaused
    }
    public mutating func setPaused(_ paused: Bool) { isPaused = paused }
}

public enum SyncSessionError: Error, Equatable {
    case notEnrolled, paused, accountMismatch, invalidAccount, historyConsentRequired
    case unresolvedHistory, historyLimit, persistenceFailed, busy
}

/// Bound transfer work, not local editing. A limit never drops history.
public struct SyncLimits: Sendable {
    public let revisionCount: Int
    public let payloadBytes: Int
    public let totalBytes: Int
    public static let review = SyncLimits(revisionCount: 4000, payloadBytes: 128 * 1024 * 1024, totalBytes: 256 * 1024 * 1024)
    // Interim bounded budget for the daily iCloud library. A measured 92
    // revisions exceed the review budget; never delete history to fit it.
    // Large-history streaming and physical iOS memory acceptance remain needed.
    public static let iCloud = SyncLimits(revisionCount: 4000, payloadBytes: 128 * 1024 * 1024, totalBytes: 384 * 1024 * 1024)
    public static let iCloudCheckpointBytes = 512 * 1024 * 1024
    public init(revisionCount: Int, payloadBytes: Int, totalBytes: Int) {
        self.revisionCount = revisionCount; self.payloadBytes = payloadBytes; self.totalBytes = totalBytes
    }
    public func validate(_ revisions: [SyncRevision]) throws {
        _ = try validatedSizes(revisions)
    }

    /// Internal to a single preparation. A reused size is safe only after
    /// graph ingestion has proved the revision with that ID is identical.
    func validatedSizes(_ revisions: [SyncRevision], identicalSizes: [UUID: Int] = [:]) throws -> [UUID: Int] {
        guard revisions.count <= revisionCount else { throw SyncSessionError.historyLimit }
        var used = 0
        var sizes: [UUID: Int] = [:]
        let encoder = JSONEncoder()
        for revision in revisions {
            try Task.checkCancellation()
            let size: Int
            if let previous = identicalSizes[revision.id] { size = previous }
            else { size = try encoder.encode(revision).count }
            guard size <= payloadBytes, size <= totalBytes - used else { throw SyncSessionError.historyLimit }
            used += size
            sizes[revision.id] = size
        }
        return sizes
    }
}
