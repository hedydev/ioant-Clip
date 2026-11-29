import Foundation

/// Content identity, never a path or a cloud record ID.
public struct ClipAssetReference: Codable, Hashable, Sendable {
    public let sha256: String
    public let byteCount: Int64
    public init(sha256: String, byteCount: Int64) {
        self.sha256 = sha256; self.byteCount = byteCount
    }
}
