import Foundation

/// Ephemeral execution evidence, never persisted as a cloud acknowledgement.
public enum ClipCloudActivityStage: Equatable, Sendable {
    case checking, reserving, uploading(completed: Int, total: Int)
    case downloading(completed: Int, total: Int), committing, reconciling, removing
    public var label: String {
        switch self {
        case .checking: "sync.activity.checking"
        case .reserving: "sync.activity.reserving"
        case .uploading: "sync.activity.uploading"
        case .downloading: "sync.activity.downloading"
        case .committing: "sync.activity.committing"
        case .reconciling: "sync.activity.reconciling"
        case .removing: "sync.activity.removing"
        }
    }
    public var counts: (Int, Int)? {
        switch self {
        case .uploading(let completed, let total), .downloading(let completed, let total): (completed,total)
        default: nil
        }
    }
    public var symbol: String {
        switch self {
        case .uploading: "icloud.and.arrow.up"
        case .downloading: "icloud.and.arrow.down"
        default: "icloud"
        }
    }
}
