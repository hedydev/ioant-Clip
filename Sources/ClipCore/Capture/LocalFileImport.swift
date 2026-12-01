import Foundation
import UniformTypeIdentifiers
import ImageIO
import CoreGraphics

/// User-selected local files only. Media is staged by the repository in bounded
/// chunks; no web URL, arbitrary HTML file path or browser credential is resolved.
public enum LocalFileImport {
    public static let maxMediaBytes: Int64 = 1_024 * 1_024 * 1_024
    public static let maxContentBytes = WebCapture.maxBytes
    public static let allowedTypes: [UTType] = [.text, .html, .rtf, .json, .image, .audio, .movie, .video]
    public enum Prepared: Sendable {
        case content(NotePart, title: String, truncated: Bool)
        case richText(Data, title: String)
        case media(NotePart, title: String)
    }
    public static func prepare(_ url: URL) throws -> Prepared {
        guard url.isFileURL else { throw WebCapture.ImportError.unsupported }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentTypeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let bytes = info.fileSize else {
            throw WebCapture.ImportError.unsupported
        }
        guard bytes > 0 else { throw WebCapture.ImportError.empty }
        let filename = url.lastPathComponent
        guard MediaFileReference.validFilename(filename) else { throw WebCapture.ImportError.unsupported }
        let type = UTType(filenameExtension: url.pathExtension) ?? info.contentType ?? .data
        if type.conforms(to: .audio) || type.conforms(to: .movie) || type.conforms(to: .video) {
            guard Int64(bytes) <= maxMediaBytes else { throw ClipAssetStore.Failure.tooLarge }
            let kind: MediaFileReference.Kind = type.conforms(to: .audio) ? .audio : .movie
            let reference = MediaFileReference(id: UUID(), kind: kind, byteCount: Int64(bytes), filename: filename)
            return .media(NotePart(text: filename, captureMode: "local", mediaFile: reference), title: filename)
        }
        guard bytes <= maxContentBytes else { throw WebCapture.ImportError.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count == bytes, data.count <= maxContentBytes else { throw WebCapture.ImportError.tooLarge }
        if type.conforms(to: .json), let capture = try? WebCapture.decode(data) {
            return .content(capture.part, title: capture.title, truncated: capture.truncated == true)
        }
        if type.conforms(to: .rtf) { return .richText(data, title: filename) }
        if type.conforms(to: .image) {
            let mime = type.preferredMIMEType ?? ""
            if mime == "image/svg+xml" || url.pathExtension.lowercased() == "svg" {
                let html = "<img alt=\"\(NotePart.escape(filename))\" src=\"data:image/svg+xml;base64,\(data.base64EncodedString())\">"
                return .content(NotePart(html: html, text: filename, captureMode: "local"), title: filename, truncated: false)
            }
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) > 0 else { throw WebCapture.ImportError.unsupported }
            if ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mime) {
                return .content(NotePart(text: filename, image: data, imageMIME: mime, captureMode: "local"), title: filename, truncated: false)
            }
            // Match the clipboard's static image normalization for HEIC/TIFF
            // and other ImageIO-readable still images. Bound decoded dimensions.
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.doubleValue > 0, height.doubleValue > 0, width.doubleValue * height.doubleValue <= 40_000_000,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(width.intValue, height.intValue)
                  ] as CFDictionary) else { throw WebCapture.ImportError.unsupported }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { throw WebCapture.ImportError.unsupported }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination), output.length <= maxContentBytes else { throw WebCapture.ImportError.tooLarge }
            return .content(NotePart(text: filename, image: output as Data, imageMIME: "image/png", captureMode: "local"), title: filename, truncated: false)
        }
        guard type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .html) else { throw WebCapture.ImportError.unsupported }
        let string: String?
        if data.starts(with: [0xff,0xfe]) || data.starts(with: [0xfe,0xff]) {
            string = String(data: data, encoding: .utf16)
        } else { string = String(data: data, encoding: .utf8) }
        guard let string, !string.contains("\0"), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WebCapture.ImportError.empty }
        let part = type.conforms(to: .html)
            ? NotePart(html: string, text: filename, captureMode: "local")
            : NotePart(text: string, captureMode: "local")
        return .content(part, title: filename, truncated: false)
    }
}
