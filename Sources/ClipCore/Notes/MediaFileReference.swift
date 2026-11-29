import Foundation

/// Small, transportable media identity; contains no local path or file IO.
public struct MediaFileReference: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case movie = "mp4" }
    public let id: UUID
    public let kind: Kind
    public let byteCount: Int64
}
