import Foundation

/// Immutable local media payloads. No database or cloud mutation takes place here.
public struct MediaFileStore: Sendable {
    public struct Reference: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case movie = "mp4" }
        public let id: UUID
        public let kind: Kind
        public let byteCount: Int64
    }
    public enum Failure: Error, Equatable {
        case invalidSource, empty, tooLarge, invalidReference
    }
    private let root: URL
    public init(root: URL) { self.root = root }

    /// Stream a caller-owned, finalized file to a staging directory on the same volume.
    /// Only publish the immutable reference after the complete file is moved into place.
    public func importMovie(from source: URL, maxBytes: Int64) throws -> Reference {
        let fm = FileManager.default
        guard maxBytes > 0, source.isFileURL else { throw Failure.invalidSource }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize else { throw Failure.invalidSource }
        guard size > 0 else { throw Failure.empty }
        guard Int64(size) <= maxBytes else { throw Failure.tooLarge }
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let id = UUID()
        let staging = root.appendingPathComponent(".staging-" + id.uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("payload")
        guard fm.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }
        var total: Int64 = 0
        while let chunk = try input.read(upToCount: 256 * 1024), !chunk.isEmpty {
            guard Int64(chunk.count) <= maxBytes - total else { throw Failure.tooLarge }
            try output.write(contentsOf: chunk)
            total += Int64(chunk.count)
        }
        guard total > 0 else { throw Failure.empty }
        guard total == Int64(size) else { throw Failure.invalidSource }
        try output.synchronize()
        try output.close()
        let reference = Reference(id: id, kind: .movie, byteCount: total)
        try fm.moveItem(at: temporary, to: location(reference))
        return reference
    }

    /// Resolve only store-generated names; reject missing, symlinked or size-mismatched data.
    public func file(for reference: Reference) throws -> URL {
        guard reference.byteCount > 0 else { throw Failure.invalidReference }
        let url = location(reference)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, Int64(size) == reference.byteCount else { throw Failure.invalidReference }
        return url
    }

    private func location(_ reference: Reference) -> URL {
        root.appendingPathComponent(reference.id.uuidString).appendingPathExtension(reference.kind.rawValue)
    }
}
