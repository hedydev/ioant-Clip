import Foundation

/// Durable, immutable user intent. A local clip edit or deletion cannot
/// silently change this captured upload snapshot or authorize a remote delete.
public struct ClipCloudIntent: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case publish, withdraw, delete }
    public let id: UUID
    public let account: SyncAccount
    public let clipID: UUID
    public let kind: Kind
    public let expectedVersion: UUID?
    public let payload: ClipCloudPayload?
    public let explicitlyRestore: Bool

    init(account: SyncAccount, clipID: UUID, kind: Kind, expectedVersion: UUID?,
         payload: ClipCloudPayload?, explicitlyRestore: Bool) {
        id = UUID()
        self.account = account
        self.clipID = clipID
        self.kind = kind
        self.expectedVersion = expectedVersion
        self.payload = payload
        self.explicitlyRestore = explicitlyRestore
    }

    var isValid: Bool {
        switch kind {
        case .publish:
            return payload?.id == clipID && payload?.parts.isEmpty == false && id != expectedVersion
        case .withdraw, .delete:
            return payload == nil && expectedVersion != nil && id != expectedVersion && !explicitlyRestore
        }
    }

    /// A stable version token across retries. No cloud execution is implemented.
    public func plan(in manifest: ClipCloudManifest) throws -> ClipCloudPlanner.Plan {
        guard isValid else { throw ClipCloudPlanningError.invalidIntent }
        let intent: ClipCloudPlanner.Intent
        switch kind {
        case .publish:
            guard let payload else { throw ClipCloudPlanningError.invalidIntent }
            intent = .publish(payload,expectedVersion:expectedVersion,version:id,explicitlyRestore:explicitlyRestore)
        case .withdraw:
            guard let expectedVersion else { throw ClipCloudPlanningError.invalidIntent }
            intent = .withdraw(id:clipID,expectedVersion:expectedVersion,version:id)
        case .delete:
            guard let expectedVersion else { throw ClipCloudPlanningError.invalidIntent }
            intent = .delete(id:clipID,expectedVersion:expectedVersion,version:id)
        }
        return try ClipCloudPlanner.plan(manifest:manifest,expectedAccount:account,intent:intent)
    }
}

public enum ClipCloudQueueError: Error, Equatable {
    case staleLocalClip, pendingIntentExists, invalidReferenceIndex
    case inactiveAccount, missingIntent, reconciliationRequired, notDispatched
}


/// Local durable status, scoped to a specific account. An acknowledged version
/// reflects the last verified remote commit, not a live server query.
public enum ClipCloudLocalState: Equatable, Sendable {
    case localOnly
    case pending(UUID)
    case stalePending(UUID)
    case reconciliationRequired(UUID)
    case synchronized(UUID)
    case localChanges(UUID)
    case withdrawn(UUID)
    case deleted(UUID)
}
