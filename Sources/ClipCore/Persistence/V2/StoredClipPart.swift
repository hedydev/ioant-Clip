import Foundation

/// V2 persistence envelope. Repeated HTML and binary image bytes have one
/// identity even when referenced by different clips or metadata revisions.
/// Embedded data URLs remain part of the exact HTML at this stage.
public struct StoredClipPart: Codable, Equatable, Sendable {
    public let html: ClipAssetReference?
    public let text: ClipAssetReference
    public let image: ClipAssetReference?
    public let imageMIME: String?
    public let sourceURL: String?
    public let captureMode: String?
    public let mediaFile: ClipAssetReference?

    public init(part: NotePart, store: ClipAssetStore, resolvedMediaFile: URL? = nil) throws {
        // External movie identities cannot be saved as unresolved local paths.
        if (part.mediaFile != nil) != (resolvedMediaFile != nil) {
            throw ClipAssetStore.Failure.invalidSource
        }
        if let reference = part.mediaFile, let file = resolvedMediaFile {
            let asset = try store.putFile(file, maxBytes: reference.byteCount)
            guard asset.byteCount == reference.byteCount else { throw ClipAssetStore.Failure.invalidSource }
            mediaFile = asset
        } else { mediaFile = nil }
        html = try part.html.map { try store.put(Data($0.utf8)) }
        text = try store.put(Data(part.text.utf8))
        image = try part.image.map { try store.put($0) }
        imageMIME = part.imageMIME
        sourceURL = part.sourceURL
        captureMode = part.captureMode
    }

    public var assets: Set<ClipAssetReference> {
        Set([html, text, image, mediaFile].compactMap { $0 })
    }

    /// Resolve inline content without replacing any original HTML or image.
    /// A movie reference needs the V2 playback adapter, not a fabricated V1 ID.
    public func inlinePart(store: ClipAssetStore) throws -> NotePart {
        guard mediaFile == nil else { throw ClipAssetStore.Failure.invalidReference }
        func string(_ ref: ClipAssetReference) throws -> String {
            guard let value = String(data: try store.data(for: ref), encoding: .utf8) else {
                throw ClipAssetStore.Failure.corruptAsset
            }
            return value
        }
        return NotePart(html: try html.map(string), text: try string(text),
                        image: try image.map { try store.data(for: $0) }, imageMIME: imageMIME,
                        sourceURL: sourceURL, captureMode: captureMode)
    }
}
