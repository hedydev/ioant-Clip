import Foundation
import CryptoKit

/// Local-first immutable blobs. Call on a background worker. A published
/// reference always denotes complete, verified bytes, independent of iCloud.
/// No deletion until a separate durable reference-index/GC layer exists.
public struct ClipAssetStore: Sendable {
    public enum Failure: Error, Equatable {
        case invalidReference, invalidSource, invalidDirectory, tooLarge, corruptAsset
    }
    private let root: URL
    private static let chunkSize = 256 * 1024
    public init(root: URL) { self.root = root }

    public func put(_ data: Data, maxBytes: Int64 = Int64.max) throws -> ClipAssetReference {
        guard maxBytes >= 0, Int64(data.count) <= maxBytes else { throw Failure.tooLarge }
        let reference = ClipAssetReference(sha256: Self.hex(SHA256.hash(data: data)), byteCount: Int64(data.count))
        // Repeated images and HTML segments should not rewrite a staging file.
        let destination = try location(reference)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try file(for: reference)
            return reference
        }
        return try stage { file in
            try Task.checkCancellation()
            try data.write(to: file)
            return reference
        }
    }

    /// Copy and hash in bounded chunks. The caller must supply a finalized
    /// regular file. Never trust a captured URL as a filesystem reference.
    public func putFile(_ source: URL, maxBytes: Int64 = Int64.max) throws -> ClipAssetReference {
        guard source.isFileURL else { throw Failure.invalidSource }
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size >= 0 else { throw Failure.invalidSource }
        guard maxBytes >= 0, Int64(size) <= maxBytes else { throw Failure.tooLarge }
        return try stage { destination in
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            let reference = try Self.hash(input: input, maxBytes: maxBytes) { chunk in
                try output.write(contentsOf: chunk)
            }
            guard reference.byteCount == Int64(size) else { throw Failure.invalidSource }
            try output.synchronize()
            return reference
        }
    }

    /// Verify a provider-owned temporary file against its advertised identity
    /// before publishing anything in the local content-addressed store.
    /// Do not register a local reference until the caller's transaction commits.
    func putVerifiedFile(_ source: URL, expected: ClipAssetReference) throws {
        _ = try location(expected)
        try Self.verifyExternalFile(source,expected:expected)
        let result = try stage { destination in
            let input = try FileHandle(forReadingFrom:source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo:destination)
            defer { try? output.close() }
            let actual = try Self.hash(input:input,maxBytes:expected.byteCount) {
                try output.write(contentsOf:$0)
            }
            guard actual == expected else { throw Failure.corruptAsset }
            try output.synchronize()
            return actual
        }
        guard result == expected else { throw Failure.corruptAsset }
    }

    static func verifyExternalFile(_ source: URL, expected: ClipAssetReference) throws {
        guard source.isFileURL, expected.byteCount >= 0 else { throw Failure.invalidSource }
        let info = try source.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, Int64(size) == expected.byteCount else { throw Failure.corruptAsset }
        let input = try FileHandle(forReadingFrom:source)
        defer { try? input.close() }
        guard try hash(input:input,maxBytes:expected.byteCount,consume:{ _ in }) == expected else {
            throw Failure.corruptAsset
        }
    }

    /// Verified resolution; callers never supply a path component directly.
    public func file(for reference: ClipAssetReference) throws -> URL {
        let url = try location(reference)
        try Self.requireDirectory(root)
        try Self.requireDirectory(url.deletingLastPathComponent())
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, Int64(size) == reference.byteCount else { throw Failure.corruptAsset }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let actual = try Self.hash(input: input, maxBytes: reference.byteCount) { _ in }
        guard actual == reference else { throw Failure.corruptAsset }
        return url
    }

    public func data(for reference: ClipAssetReference) throws -> Data {
        // Read and verify the same bytes in one pass. Previously file(for:)
        // hashed the file and data(for:) reopened it for a second read.
        let url = try location(reference)
        try Self.requireDirectory(root)
        try Self.requireDirectory(url.deletingLastPathComponent())
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, Int64(size) == reference.byteCount else { throw Failure.corruptAsset }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var bytes = Data()
        bytes.reserveCapacity(min(size, 16 * 1024 * 1024))
        let actual = try Self.hash(input: input, maxBytes: reference.byteCount) { bytes.append($0) }
        guard actual == reference else { throw Failure.corruptAsset }
        return bytes
    }

    /// Only the exclusive V2 repository maintenance transaction may call this.
    /// A missing previously registered file is safe to reconcile; a corrupt
    /// file, invalid directory or symbolic link is not.
    func removeUnreferencedFile(_ reference: ClipAssetReference) throws -> Bool {
        let url = try location(reference)
        do {
            try Self.requireDirectory(root)
            try Self.requireDirectory(url.deletingLastPathComponent())
            let verified = try file(for:reference)
            try FileManager.default.removeItem(at:verified)
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }

    private func location(_ reference: ClipAssetReference) throws -> URL {
        guard reference.byteCount >= 0, reference.sha256.utf8.count == 64,
              reference.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw Failure.invalidReference }
        return root.appendingPathComponent(String(reference.sha256.prefix(2)), isDirectory: true)
            .appendingPathComponent(reference.sha256)
    }

    private func stage(_ write: (URL) throws -> ClipAssetReference) throws -> ClipAssetReference {
        let fm = FileManager.default
        try Self.createDirectory(root)
        let staging = root.appendingPathComponent(".staging-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("payload")
        guard fm.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let reference = try write(temporary)
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }
        try output.synchronize()
        try output.close()
        let destination = try location(reference)
        try Self.createDirectory(destination.deletingLastPathComponent())
        try Task.checkCancellation()
        // Concurrent identical puts may race; never replace an existing blob.
        if fm.fileExists(atPath: destination.path) {
            _ = try file(for: reference)
            return reference
        }
        do { try fm.moveItem(at: temporary, to: destination) }
        catch {
            guard fm.fileExists(atPath: destination.path) else { throw error }
            _ = try file(for: reference)
        }
        return reference
    }

    private static func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try requireDirectory(url)
    }
    private static func requireDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw Failure.invalidDirectory }
    }
    private static func hex(_ digest: SHA256.Digest) -> String {
        let alphabet = Array("0123456789abcdef".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(64)
        for byte in digest {
            output.append(alphabet[Int(byte >> 4)])
            output.append(alphabet[Int(byte & 15)])
        }
        return String(decoding: output, as: UTF8.self)
    }
    private static func hash(input: FileHandle, maxBytes: Int64, consume: (Data) throws -> Void) throws -> ClipAssetReference {
        var hasher = SHA256()
        var total: Int64 = 0
        while let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty {
            try Task.checkCancellation()
            guard Int64(chunk.count) <= maxBytes - total else { throw Failure.tooLarge }
            hasher.update(data: chunk)
            try consume(chunk)
            total += Int64(chunk.count)
        }
        return ClipAssetReference(sha256: hex(hasher.finalize()), byteCount: total)
    }
}
