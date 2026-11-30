import Foundation

struct MediaEngineSource: Equatable, Sendable {
    let provider: String
    let videoID: String
    let url: URL
    init?(_ source: URL) {
        guard source.absoluteString.utf8.count <= 1024,
              let c = URLComponents(url: source, resolvingAgainstBaseURL: false),
              c.scheme == "https", c.user == nil, c.password == nil, c.port == nil || c.port == 443,
              let host = c.host?.lowercased() else { return nil }
        let path = c.path
        let id: String
        if ["youtube.com","www.youtube.com","m.youtube.com","youtu.be","www.youtube-nocookie.com"].contains(host) {
            if host == "youtu.be" { id = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            else if path == "/watch", host != "www.youtube-nocookie.com" {
                let values = (c.queryItems ?? []).filter { $0.name == "v" }
                guard values.count == 1, let value = values.first?.value else { return nil }
                id = value
            } else {
                guard path.range(of: #"^/(shorts|live|embed)/[A-Za-z0-9_-]{11}/?$"#, options: .regularExpression) != nil else { return nil }
                id = String(path.split(separator: "/")[1])
            }
            guard id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil,
                  let canonical = URL(string: "https://www.youtube.com/watch?v=" + id) else { return nil }
            provider = "youtube"; videoID = id; url = canonical
        } else if ["tiktok.com","www.tiktok.com","m.tiktok.com"].contains(host) {
            guard path.range(of: #"^/@[A-Za-z0-9_.-]{2,32}/video/[0-9]{12,25}/?$"#, options: .regularExpression) != nil else { return nil }
            let segments = path.split(separator: "/")
            id = String(segments[2])
            guard let canonical = URL(string: "https://www.tiktok.com/" + segments.joined(separator: "/")) else { return nil }
            provider = "tiktok"; videoID = id; url = canonical
        } else { return nil }
    }
}

enum MediaEngineError: Error, Sendable {
    case unavailable, invalid, busy, failed, authorization, unsupported, timeout, prepareUnavailable, mediaLimit, botCheck, accessDenied, protectedMedia, rateLimited, sourceUnavailable, networkError, serverAuthorization, mediaValidation
    var key: String {
        switch self {
        case .unavailable: "mediaEngine.notInstalled"
        case .invalid: "mediaEngine.invalid"
        case .busy: "mediaEngine.busy"
        case .failed: "mediaEngine.failed"
        case .authorization: "mediaEngine.authorization"
        case .unsupported: "mediaEngine.unsupported"
        case .timeout: "mediaEngine.timeout"
        case .prepareUnavailable: "mediaEngine.prepareUnavailable"
        case .mediaLimit: "mediaEngine.mediaLimit"
        case .botCheck: "mediaEngine.botCheck"
        case .accessDenied: "mediaEngine.accessDenied"
        case .protectedMedia: "mediaEngine.protectedMedia"
        case .rateLimited: "mediaEngine.rateLimited"
        case .sourceUnavailable: "mediaEngine.sourceUnavailable"
        case .networkError: "mediaEngine.networkError"
        case .serverAuthorization: "mediaServer.authFailed"
        case .mediaValidation: "mediaServer.mediaValidation"
        }
    }
}

struct MediaEngineAnalysis: Decodable, Sendable {
    let provider, videoID, sourceURL: String
    let title: String?
    let duration: Int?
    let heights: [Int]
    let hasAudio, directCandidate, playbackVerified: Bool
}

final class MediaEnginePreparedMedia: Sendable {
    let url: URL
    let bytes: Int
    private let directory: URL
    init(url: URL, bytes: Int, directory: URL) {
        self.url = url; self.bytes = bytes; self.directory = directory
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
}
