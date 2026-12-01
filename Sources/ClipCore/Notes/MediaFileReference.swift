import Foundation

/// Small, transportable media identity; contains no local path or file IO.
public struct MediaFileReference: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case movie = "mp4"; case audio = "audio" }
    public let id: UUID
    public let kind: Kind
    public let byteCount: Int64
    public let asset: ClipAssetReference?
    /// Display filename only; never a filesystem path or cloud record name.
    public let filename: String?
    public init(id: UUID, kind: Kind, byteCount: Int64, asset: ClipAssetReference? = nil, filename: String? = nil) {
        self.id = id; self.kind = kind; self.byteCount = byteCount; self.asset = asset; self.filename = filename
    }
    public static func validFilename(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 255 && name != "." && name != ".." &&
        !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0 == "/" || $0 == "\\" }
    }
}
