import Foundation

/// V2 persistence envelope. Repeated HTML and binary image bytes have one
/// identity even when referenced by different clips or metadata revisions.
/// Large canonical base64 media can be shared across different HTML documents.
public struct StoredClipPart: Codable, Equatable, Sendable {
    public let html: ClipAssetReference?
    public let htmlSegments: ClipHTMLSegments?
    public let text: ClipAssetReference
    public let image: ClipAssetReference?
    public let imageMIME: String?
    public let sourceURL: String?
    public let captureMode: String?
    public let mediaFile: ClipAssetReference?
    public let mediaIdentity: UUID?
    public let mediaKind: MediaFileReference.Kind?
    public let mediaFilename: String?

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
        mediaIdentity = part.mediaFile?.id
        // Omit legacy movie kind when no new metadata was supplied.
        mediaKind = part.mediaFile.flatMap { $0.kind == .movie && $0.filename == nil ? nil : $0.kind }
        mediaFilename = part.mediaFile?.filename
        guard mediaFilename.map(MediaFileReference.validFilename) ?? true else { throw ClipAssetStore.Failure.invalidReference }
        if let original = part.html, let split = try ClipHTMLSegments.extract(original, store: store) {
            html = nil
            htmlSegments = split
        } else {
            html = try part.html.map { try store.put(Data($0.utf8)) }
            htmlSegments = nil
        }
        text = try store.put(Data(part.text.utf8))
        image = try part.image.map { try store.put($0) }
        imageMIME = part.imageMIME
        sourceURL = part.sourceURL
        captureMode = part.captureMode
    }

    public var assets: Set<ClipAssetReference> {
        Set([html, text, image, mediaFile].compactMap { $0 }).union(htmlSegments?.assets ?? [])
    }

    /// Resolve inline content without replacing any original HTML or image.
    /// A typed movie reference points into the V2 asset store, not a path.
    public func inlinePart(store: ClipAssetStore) throws -> NotePart {
        let movie: MediaFileReference?
        if let mediaFile {
            guard let mediaIdentity else { throw ClipAssetStore.Failure.invalidReference }
            guard mediaFilename.map(MediaFileReference.validFilename) ?? true else { throw ClipAssetStore.Failure.invalidReference }
            movie = MediaFileReference(id: mediaIdentity, kind: mediaKind ?? .movie, byteCount: mediaFile.byteCount, asset: mediaFile, filename: mediaFilename)
        } else {
            guard mediaIdentity == nil, mediaKind == nil, mediaFilename == nil else { throw ClipAssetStore.Failure.invalidReference }
            movie = nil
        }
        func string(_ ref: ClipAssetReference) throws -> String {
            guard let value = String(data: try store.data(for: ref), encoding: .utf8) else {
                throw ClipAssetStore.Failure.corruptAsset
            }
            return value
        }
        guard html == nil || htmlSegments == nil else { throw ClipAssetStore.Failure.corruptAsset }
        let originalHTML = try htmlSegments?.restore(store: store) ?? html.map(string)
        return NotePart(html: originalHTML, text: try string(text),
                        image: try image.map { try store.data(for: $0) }, imageMIME: imageMIME,
                        sourceURL: sourceURL, captureMode: captureMode, mediaFile: movie)
    }
}
