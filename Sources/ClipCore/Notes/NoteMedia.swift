import Foundation
import ImageIO

public struct NoteMedia: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case image, svg, animation, video, audio
    }

    public let kind: Kind
    public let title: String
    public let embedded: String?
    public let poster: String?
    public let source: URL?
    public let fileReference: MediaFileStore.Reference?
    public let directURL: URL?
    public let mimeType: String?
    public let duration: Int?
    public let width: Int?
    public let height: Int?

    init(kind: Kind, title: String, embedded: String?, poster: String?, source: URL?, fileReference: MediaFileStore.Reference? = nil,
         directURL: URL? = nil, mimeType: String? = nil, duration: Int? = nil, width: Int? = nil, height: Int? = nil) {
        self.kind = kind; self.title = title; self.embedded = embedded
        self.poster = poster; self.source = source; self.fileReference = fileReference
        self.directURL = directURL; self.mimeType = mimeType; self.duration = duration; self.width = width; self.height = height
    }

    public static func stored(_ reference: MediaFileReference, title: String = "") -> Self {
        Self(kind: reference.kind == .audio ? .audio : .video,
             title: reference.filename ?? title, embedded: nil, poster: nil, source: nil, fileReference: reference)
    }

    public var previewDocument: String? {
        guard let embedded else { return nil }
        let value = NotePart.escape(embedded)
        let markup: String
        switch kind {
        case .image, .svg, .animation: markup = "<img src=\"\(value)\" alt=\"\(NotePart.escape(title))\">"
        case .video, .audio:
            let tag = kind.rawValue
            markup = "<\(tag) controls playsinline src=\"\(value)\"></\(tag)>"
        }
        return Self.document(markup, vectorBackground: kind == .svg, enlargeVector: kind == .svg)
    }

    public var thumbnailSource: String? {
        poster ?? (kind == .image || kind == .svg || kind == .animation ? embedded : nil)
    }

    public var thumbnailDocument: String? {
        guard let source = thumbnailSource else { return nil }
        return Self.document("<img src=\"\(NotePart.escape(source))\" alt=\"\(NotePart.escape(title))\">",
                             vectorBackground: source.prefix(100).lowercased().hasPrefix("data:image/svg+xml"),
                             enlargeVector: source.prefix(100).lowercased().hasPrefix("data:image/svg+xml"))
    }

    private static func document(_ markup: String, vectorBackground: Bool, enlargeVector: Bool = false) -> String {
        // This gray provides contrast for both black and white transparent artwork.
        let background = vectorBackground ? "background-color:#757575" : ""
        let vectorSize = enlargeVector ? "img{width:min(88vw,480px);height:min(84vh,380px);object-fit:contain}" : ""
        return """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; media-src data:; style-src 'unsafe-inline'; base-uri 'none'">
        <style>html,body{width:100%;height:100%;margin:0;overflow:hidden}html{color-scheme:light dark}body{display:flex;align-items:center;justify-content:center;box-sizing:border-box;padding:8px;\(background)}img,video{display:block;max-width:100%;max-height:100%;object-fit:contain}audio{width:100%;max-width:560px}\(vectorSize)</style>
        \(markup)
        """
    }

    private static let tags = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->|<(script|style|textarea)\b[^>]*>[\s\S]*?</\1\s*>|<(img|video|audio|source|span)\b((?:"[^"]*"|'[^']*'|[^'">])*)>"#,
        options: .caseInsensitive
    )
    private static let attributes = try! NSRegularExpression(
        pattern: #"([a-zA-Z_:][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>\x60]+))"#
    )

    static func extract(from parts: [NotePart]) -> [Self] {
        var items: [Self] = []
        var seen: Set<String> = []
        for part in parts {
            guard !Task.isCancelled else { return [] }
            guard items.count < 256 else { break }
            if let reference = part.mediaFile, reference.byteCount > 0,
               seen.insert("file:" + reference.id.uuidString).inserted {
                items.append(Self.stored(reference, title: part.text))
            }
            guard items.count < 256 else { break }
            let html = part.renderedHTML
            let document = html as NSString
            tags.enumerateMatches(in: html, options: [.reportProgress], range: NSRange(location: 0, length: document.length)) { match, _, stop in
                guard !Task.isCancelled else { stop.pointee = true; return }
                guard items.count < 256 else { stop.pointee = true; return }
                guard let match, match.range(at: 2).location != NSNotFound else { return }
                let tag = document.substring(with: match.range(at: 2)).lowercased()
                let raw = document.substring(with: match.range(at: 3))
                let values = parseAttributes(raw)
                let src = values["data-ioant-media-src"] ?? values["src"] ?? values["data-ioant-image-origin"] ?? ""
                let lower = src.prefix(100).lowercased()
                let kind: Kind?
                switch tag {
                case "img":
                    let path = webURL(src, relativeTo: part.sourceURL)?.pathExtension.lowercased()
                    kind = lower.hasPrefix("data:image/svg+xml") || path == "svg" ? .svg : .image
                case "video": kind = .video
                case "audio": kind = .audio
                case "source":
                    let type = values["type"]?.lowercased() ?? lower.replacingOccurrences(of: "data:", with: "")
                    kind = type.hasPrefix("video/") ? .video : type.hasPrefix("audio/") ? .audio : nil
                default: kind = values["data-ioant-media"].flatMap(Kind.init(rawValue:))
                }
                guard let kind else { return }
                let prefixes = kind == .svg ? ["data:image/svg+xml"] :
                    kind == .image ? ["data:image/png", "data:image/jpeg", "data:image/gif", "data:image/webp", "data:image/avif", "data:image/apng"] :
                    ["data:\(kind.rawValue)/"]
                let file = values["data-ioant-media-file"] ?? src
                let embedded = prefixes.contains { file.prefix(100).lowercased().hasPrefix($0) } ? file : nil
                let explicitSource = webURL(src, relativeTo: part.sourceURL)
                let source = explicitSource ?? (embedded == nil && (kind == .audio || kind == .video)
                    ? webURL(part.sourceURL ?? "", relativeTo: nil) : nil)
                guard embedded != nil || source != nil else { return }
                let mime = values["data-ioant-media-mime"] ?? values["type"]
                // New captures separate a source page from an observed direct URL.
                // Legacy direct file links remain usable; a watch-page URL never becomes a player URL.
                let direct = directMediaURL(values["data-ioant-media-direct"] ?? src, kind: kind, mime: mime, relativeTo: part.sourceURL)
                if let key = direct?.absoluteString ?? explicitSource?.absoluteString ?? embedded,
                   !seen.insert(kind.rawValue + key).inserted { return }
                let title = kind == .svg
                    ? vectorTitle(values: values, embedded: embedded, relativeTo: part.sourceURL)
                    : values["alt"] ?? values["title"] ?? ""
                let poster = (values["data-ioant-media-poster"] ?? values["poster"]).flatMap {
                    $0.prefix(11).lowercased() == "data:image/" ? $0 : nil
                }
                let classified: Kind = kind == .image && isAnimated(embedded) ? .animation : kind
                items.append(Self(kind: classified, title: title, embedded: embedded, poster: poster, source: source,
                                  directURL: direct, mimeType: mime,
                                  duration: boundedInt(values["data-ioant-media-duration"], max: 604800),
                                  width: boundedInt(values["data-ioant-media-width"], max: 16384),
                                  height: boundedInt(values["data-ioant-media-height"], max: 16384)))
            }
        }
        return Task.isCancelled ? [] : items
    }

    private static func boundedInt(_ value: String?, max: Int) -> Int? {
        guard let value, let n = Int(value), n > 0, n <= max else { return nil }
        return n
    }

    private static func isAnimated(_ embedded: String?) -> Bool {
        guard let embedded, embedded.utf8.count <= 12 * 1024 * 1024 else { return false }
        let header = embedded.prefix(100).lowercased()
        guard ["data:image/gif", "data:image/webp", "data:image/png", "data:image/apng"].contains(where: { header.hasPrefix($0) }),
              let data = MediaData(url: embedded),
              let image = CGImageSourceCreateWithData(data.bytes as CFData, [kCGImageSourceShouldCache:false] as CFDictionary) else { return false }
        return CGImageSourceGetCount(image) > 1
    }

    static func directMediaURL(_ raw: String, kind: Kind, mime: String?, relativeTo base: String?) -> URL? {
        guard kind == .video || kind == .audio, let url = webURL(raw, relativeTo: base),
              url.scheme == "https", url.user == nil, url.password == nil, url.absoluteString.utf8.count <= 8192,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let sensitive = ["token","access_token","auth","authorization","signature","sig","expires","expire","key","policy","credential"]
        guard !(components.queryItems ?? []).contains(where: {
            let k = $0.name.lowercased()
            return sensitive.contains(k) || k.hasPrefix("x-amz-") || k.hasPrefix("x-goog-")
        }) else { return nil }
        let ext = url.pathExtension.lowercased()
        let allowed = kind == .video ? ["mp4","m4v","mov","webm","ogv"] : ["mp3","m4a","aac","wav","flac","ogg","oga","opus"]
        let type = mime?.lowercased().components(separatedBy: ";").first ?? ""
        guard allowed.contains(ext) || ext == "m3u8" || type.hasPrefix(kind.rawValue + "/") ||
              ["application/vnd.apple.mpegurl","application/x-mpegurl"].contains(type) else { return nil }
        return url
    }

    public var isStream: Bool {
        directURL?.pathExtension.lowercased() == "m3u8" ||
        ["application/vnd.apple.mpegurl","application/x-mpegurl"].contains(mimeType?.lowercased() ?? "")
    }

    // Recover source metadata from old snapshots without executing SVG or
    // fetching network resources. Limit work on large embedded diagrams.
    private static let svgRoot = try! NSRegularExpression(
        pattern: #"<svg\b((?:"[^"]*"|'[^']*'|[^'">])*)>"#, options: .caseInsensitive)
    private static let svgTitle = try! NSRegularExpression(
        pattern: #"<title\b[^>]*>([^<]{1,500})</title\s*>"#, options: .caseInsensitive)
    private static let svgUse = try! NSRegularExpression(
        pattern: #"<use\b((?:"[^"]*"|'[^']*'|[^'">])*)>"#, options: .caseInsensitive)

    private static func vectorTitle(values: [String: String], embedded: String?, relativeTo base: String?) -> String {
        func clean(_ raw: String?) -> String? {
            guard let raw else { return nil }
            let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !name.isEmpty, name.lowercased() != "diagram", name != "[Image unavailable offline]" else { return nil }
            return String(name.prefix(200))
        }
        for key in ["data-ioant-media-name", "alt", "aria-label", "title", "data-icon"] {
            if let name = clean(values[key]) { return name }
        }
        if let embedded, embedded.utf8.count <= 1024 * 1024,
           let data = MediaData(url: embedded), let xml = String(data: data.bytes, encoding: .utf8) {
            let ns = xml as NSString
            let range = NSRange(location: 0, length: ns.length)
            if let match = svgTitle.firstMatch(in: xml, range: range),
               let name = clean(decode(ns.substring(with: match.range(at: 1)))) { return name }
            if let match = svgRoot.firstMatch(in: xml, range: range) {
                let attrs = parseAttributes(ns.substring(with: match.range(at: 1)))
                for key in ["aria-label", "title", "data-icon", "id"] {
                    if let name = clean(attrs[key]) { return name }
                }
            }
            if let match = svgUse.firstMatch(in: xml, range: range) {
                let attrs = parseAttributes(ns.substring(with: match.range(at: 1)))
                if let href = attrs["href"] ?? attrs["xlink:href"], href.hasPrefix("#"),
                   let name = clean(String(href.dropFirst())) { return name }
            }
        }
        for key in ["data-ioant-image-origin", "src"] {
            if let raw = values[key], let url = webURL(raw, relativeTo: base),
               url.pathExtension.lowercased() == "svg", let name = clean(url.lastPathComponent) { return name }
        }
        return ""
    }

    static func parseAttributes(_ raw: String) -> [String: String] {
        let fields = raw as NSString
        var values: [String: String] = [:]
        for field in attributes.matches(in: raw, range: NSRange(location: 0, length: fields.length)) {
            guard let value = (2...4).map({ field.range(at: $0) }).first(where: { $0.location != NSNotFound }) else { continue }
            let name = fields.substring(with: field.range(at: 1)).lowercased()
            values[name] = values[name] ?? decode(fields.substring(with: value))
        }
        return values
    }

    static func webURL(_ value: String, relativeTo base: String?) -> URL? {
        guard !value.isEmpty, value.prefix(5).lowercased() != "data:",
              let url = URL(string: value, relativeTo: base.flatMap { URL(string: $0) })?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host != nil else { return nil }
        return url
    }

    static func decode(_ value: String) -> String {
        value.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

extension Note {
    public var media: [NoteMedia] { NoteMedia.extract(from: parts) }
}
