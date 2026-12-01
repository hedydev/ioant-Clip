import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// A temporary, correctly named copy of verified local bytes. AVFoundation
/// and the share sheet never receive a caller-supplied path to the asset store.
/// Copies use filesystem I/O rather than loading the movie into memory.
public final class LocalMediaPlaybackFile: Sendable {
    public let url: URL
    private let directory: URL

    public init(reference: MediaFileReference, store: ClipAssetStore) throws {
        guard let asset = reference.asset, asset.byteCount == reference.byteCount else { throw ClipAssetStore.Failure.invalidReference }
        let name = reference.filename ?? (reference.kind == .audio ? "Clip.m4a" : "Clip.mp4")
        guard MediaFileReference.validFilename(name) else { throw ClipAssetStore.Failure.invalidReference }
        let source = try store.file(for: asset)
        let dir = try Self.makeDirectory()
        let target = dir.appendingPathComponent(name)
        do {
            try Task.checkCancellation()
            try FileManager.default.copyItem(at: source, to: target)
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        directory = dir
        url = target
    }

    public init(embedded: MediaData) throws {
        let type = UTType(mimeType: embedded.mimeType)
        let suffix = type?.preferredFilenameExtension ?? "media"
        let dir = try Self.makeDirectory()
        let target = dir.appendingPathComponent("Clip").appendingPathExtension(suffix)
        do { try embedded.bytes.write(to: target, options: .atomic) }
        catch { try? FileManager.default.removeItem(at: dir); throw error }
        directory = dir
        url = target
    }

    private static func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clip-media-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return dir
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

public struct LocalMediaPresentation: @unchecked Sendable {
    public let playable: Bool
    public let cover: CGImage?
    public init(playable: Bool, cover: CGImage?) { self.playable = playable; self.cover = cover }
}

/// Native local inspection only. Never probe remote URLs when a list scrolls.
public enum LocalMediaPlayback {
    public static func presentation(url: URL, audio: Bool) async -> LocalMediaPresentation {
        guard url.isFileURL, !Task.isCancelled else { return .init(playable: false, cover: nil) }
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true, !Task.isCancelled else {
            return .init(playable: false, cover: nil)
        }
        if audio {
            if let metadata = try? await asset.load(.commonMetadata) {
                for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork) {
                    if let bytes = try? await item.load(.dataValue), let cover = image(bytes) {
                        return .init(playable: true, cover: cover)
                    }
                }
            }
            return .init(playable: true, cover: nil)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let second = duration.isFinite && duration > 0 ? min(2, duration * 0.1) : 0
        let cover = await withTaskCancellationHandler { () -> CGImage? in
            if let result = try? await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)) {
                return result.image
            }
            guard !Task.isCancelled else { return nil as CGImage? }
            return (try? await generator.image(at: .zero))?.image
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
        return .init(playable: true, cover: cover)
    }

    private static func image(_ bytes: Data) -> CGImage? {
        guard bytes.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 480
        ] as CFDictionary)
    }
}
