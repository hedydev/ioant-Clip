import Foundation
import Security
import AVFoundation

enum MediaServerConfiguration {
    static let endpointKey = "ioant.clip.mediaServer.endpoint.v1"
    private static let service = "com.ioant.clip.media-server.v1"
    static func endpoint(_ value: String) throws -> URL {
        guard value.utf8.count <= 512, var c = URLComponents(string:value.trimmingCharacters(in:.whitespacesAndNewlines)),
              let host = c.host?.lowercased(), !host.isEmpty, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, c.path.isEmpty || c.path == "/",
              c.port.map({ (1...65535).contains($0) }) ?? true else { throw MediaEngineError.invalid }
        #if os(macOS)
        let allowed = c.scheme == "https" || (c.scheme == "http" && host == "127.0.0.1")
        #else
        let allowed = c.scheme == "https"
        #endif
        guard allowed else { throw MediaEngineError.invalid }
        c.host = host; c.path = ""
        guard let url = c.url else { throw MediaEngineError.invalid }
        return url
    }
    private static func query(_ endpoint: URL) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:service,kSecAttrAccount as String:endpoint.absoluteString,
         kSecAttrSynchronizable as String:false]
    }
    static func store(_ token: String, endpoint: URL) throws {
        guard token.range(of:#"^[A-Za-z0-9_-]{43}$"#,options:.regularExpression) != nil else { throw MediaEngineError.authorization }
        let q = query(endpoint)
        let data = Data(token.utf8)
        let status = SecItemUpdate(q as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = q
            item[kSecValueData as String] = data
            guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw MediaEngineError.authorization }
        } else if status != errSecSuccess { throw MediaEngineError.authorization }
    }
    static func token(_ endpoint: URL) throws -> String {
        var q = query(endpoint)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result) == errSecSuccess,
              let data = result as? Data, let token = String(data:data,encoding:.utf8),
              token.range(of:#"^[A-Za-z0-9_-]{43}$"#,options:.regularExpression) != nil else { throw MediaEngineError.authorization }
        return token
    }
    static func remove(_ endpoint: URL) throws {
        let result = SecItemDelete(query(endpoint) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw MediaEngineError.authorization }
    }
}

private final class MediaServerNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

actor MediaServerClient {
    static let shared = MediaServerClient()
    private var running = false
    private let limit = 64 * 1024 * 1024
    private struct Reply<T:Decodable>: Decodable {
        let version: Int
        let ok: Bool
        let result: T?
        let error: String?
    }
    private struct Capabilities: Decodable {
        let extractorAvailable, cookies: Bool
        let prepareAvailable: Bool?
        let operations: [String]
    }
    private struct ErrorReply: Decodable { let error: String? }

    private func makeRequest(_ endpoint: String,action: String,source: MediaEngineSource?) throws -> URLRequest {
        let base = try MediaServerConfiguration.endpoint(endpoint)
        var req = URLRequest(url:base.appending(path:"v1").appending(path:action))
        req.setValue("Bearer "+(try MediaServerConfiguration.token(base)),forHTTPHeaderField:"Authorization")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let source {
            req.httpMethod = "POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONEncoder().encode(["sourceURL":source.url.absoluteString])
        }
        return req
    }
    private func session(transfer: Bool) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = transfer ? 435 : 85
        c.timeoutIntervalForResource = transfer ? 480 : 90
        return URLSession(configuration:c,delegate:MediaServerNoRedirect(),delegateQueue:nil)
    }
    private func bounded(_ bytes: URLSession.AsyncBytes,max: Int) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            guard data.count < max else { throw MediaEngineError.invalid }
            data.append(byte)
            if data.count % 32768 == 0 { try Task.checkCancellation() }
        }
        return data
    }
    private func error(_ code: String?) -> MediaEngineError {
        switch code {
        case "SERVER_UNAUTHORIZED","AUTHORIZATION_REQUIRED": .authorization
        case "SERVER_BUSY": .busy
        case "PLATFORM_BOT_CHECK","PLATFORM_VERIFICATION_REQUIRED": .botCheck
        case "PROTECTED_MEDIA": .protectedMedia
        case "ACCESS_DENIED": .accessDenied
        case "SOURCE_UNAVAILABLE": .sourceUnavailable
        case "RATE_LIMITED": .rateLimited
        case "NETWORK_ERROR": .networkError
        case "EXTRACTOR_TIMEOUT","PREPARE_TIMEOUT": .timeout
        case "PREPARE_UNAVAILABLE","EXTRACTOR_UNAVAILABLE": .prepareUnavailable
        case "MEDIA_SIZE_LIMIT","MEDIA_DURATION_LIMIT","MEDIA_QUALITY_LIMIT": .mediaLimit
        case "UNSUPPORTED_SOURCE","NO_FORMATS","NO_PREPARABLE_FORMAT","LIVE_UNSUPPORTED": .unsupported
        default: .failed
        }
    }
    private func json<T:Decodable>(_ request: URLRequest) async throws -> T {
        let session = session(transfer:false)
        defer { session.invalidateAndCancel() }
        let (bytes,response) = try await session.bytes(for:request)
        guard let http = response as? HTTPURLResponse, http.mimeType == "application/json",
              http.expectedContentLength <= 65536 else { throw MediaEngineError.invalid }
        let data = try await bounded(bytes,max:65536)
        guard let reply = try? JSONDecoder().decode(Reply<T>.self,from:data),reply.version == 1 else { throw MediaEngineError.invalid }
        guard http.statusCode == 200, reply.ok, let result = reply.result else { throw error(reply.error) }
        return result
    }
    func check(endpoint: String) async throws {
        let value: Capabilities = try await json(makeRequest(endpoint,action:"capabilities",source:nil))
        guard value.extractorAvailable,!value.cookies,value.prepareAvailable == true,
              value.operations.contains("prepare"),value.operations.contains("inspect") else { throw MediaEngineError.prepareUnavailable }
    }
    func inspect(_ source: MediaEngineSource,endpoint: String) async throws -> MediaEngineAnalysis {
        guard !running else { throw MediaEngineError.busy }
        running = true
        defer { running = false }
        let value: MediaEngineAnalysis = try await json(makeRequest(endpoint,action:"inspect",source:source))
        guard value.provider == source.provider,value.videoID == source.videoID,value.sourceURL == source.url.absoluteString,
              value.hasAudio,!value.playbackVerified,!value.heights.isEmpty,value.heights.count <= 64,
              value.heights.allSatisfy({ (144...4320).contains($0) }),
              value.duration.map({ (0...604800).contains($0) }) ?? true,
              value.title.map({ $0.utf8.count <= 4096 }) ?? true else { throw MediaEngineError.invalid }
        return value
    }
    func prepare(_ source: MediaEngineSource,endpoint: String) async throws -> MediaEnginePreparedMedia {
        guard !running else { throw MediaEngineError.busy }
        running = true
        defer { running = false }
        let request = try makeRequest(endpoint,action:"prepare",source:source)
        let session = session(transfer:true)
        defer { session.invalidateAndCancel() }
        let (bytes,response) = try await session.bytes(for:request)
        guard let http = response as? HTTPURLResponse else { throw MediaEngineError.invalid }
        guard http.statusCode == 200 else {
            guard http.mimeType == "application/json",http.expectedContentLength <= 65536 else { throw MediaEngineError.failed }
            let data = try await bounded(bytes,max:65536)
            throw error((try? JSONDecoder().decode(ErrorReply.self,from:data))?.error)
        }
        guard http.mimeType == "video/mp4",http.value(forHTTPHeaderField:"X-Media-ID") == source.videoID,
              http.value(forHTTPHeaderField:"X-Media-Provider") == source.provider,
              (1024...Int64(limit)).contains(http.expectedContentLength) else { throw MediaEngineError.invalid }
        let directory = FileManager.default.temporaryDirectory.appending(path:"clip-server-"+UUID().uuidString,directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        var retained = false
        defer { if !retained { try? FileManager.default.removeItem(at:directory) } }
        let file = directory.appending(path:"prepared.mp4")
        guard FileManager.default.createFile(atPath:file.path,contents:nil,attributes:[.posixPermissions:0o600]) else { throw MediaEngineError.failed }
        let handle = try FileHandle(forWritingTo:file)
        defer { try? handle.close() }
        var buffer = Data()
        var count = 0
        for try await byte in bytes {
            guard count < Int(http.expectedContentLength), count < limit else { throw MediaEngineError.invalid }
            buffer.append(byte); count += 1
            if buffer.count >= 65536 {
                try Task.checkCancellation()
                try handle.write(contentsOf:buffer); buffer.removeAll(keepingCapacity:true)
            }
        }
        try handle.write(contentsOf:buffer)
        try handle.close()
        guard count == Int(http.expectedContentLength) else { throw MediaEngineError.invalid }
        let asset = AVURLAsset(url:file)
        let duration = try await asset.load(.duration).seconds
        let playable = try await asset.load(.isPlayable)
        let video = try await asset.loadTracks(withMediaType:.video)
        let audio = try await asset.loadTracks(withMediaType:.audio)
        guard playable, duration.isFinite, duration > 0, duration <= 1805,
              !video.isEmpty,!audio.isEmpty else { throw MediaEngineError.invalid }
        try Task.checkCancellation()
        retained = true
        return .init(url:file,bytes:count,directory:directory)
    }
}
