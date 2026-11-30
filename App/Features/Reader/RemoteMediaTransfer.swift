import Foundation
import AVFoundation
import UniformTypeIdentifiers

/// Explicit export only. No background downloads, cookies, or redirects.
enum RemoteMediaTransfer {
    static let limit = 64 * 1024 * 1024
    struct Result: Sendable { let data: Data; let type: UTType }
    static func fetch(_ url: URL, kind: NoteMedia.Kind) async throws -> Result {
        guard kind == .video || kind == .audio, url.scheme == "https", url.user == nil, url.password == nil else {
            throw URLError(.unsupportedURL)
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config, delegate: RejectMediaRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        let allowed = kind == .video ? ["video/mp4","video/quicktime","video/webm","video/ogg","video/x-m4v"] :
            ["audio/mpeg","audio/mp4","audio/aac","audio/wav","audio/x-wav","audio/flac","audio/ogg","audio/webm"]
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= Int64(limit),
              let mime = http.mimeType?.lowercased(), allowed.contains(mime), let type = UTType(mimeType: mime) else {
            throw URLError(.cannotDecodeContentData)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
            if data.count % 32768 == 0 { try Task.checkCancellation() }
        }
        guard !data.isEmpty, http.expectedContentLength < 0 || Int64(data.count) == http.expectedContentLength else {
            throw URLError(.cannotDecodeContentData)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("media").appendingPathExtension(type.preferredFilenameExtension ?? "bin")
        try data.write(to: file, options: .atomic)
        let asset = AVURLAsset(url: file)
        let playable = try await asset.load(.isPlayable)
        let duration = try await asset.load(.duration)
        let tracks = try await asset.loadTracks(withMediaType: kind == .video ? .video : .audio)
        guard playable, duration.seconds.isFinite, duration.seconds > 0, !tracks.isEmpty else {
            throw URLError(.cannotDecodeContentData)
        }
        try Task.checkCancellation()
        return .init(data: data, type: type)
    }
}
private final class RejectMediaRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
