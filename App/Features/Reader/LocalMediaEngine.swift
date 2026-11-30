#if os(macOS)
import Foundation
import CryptoKit
import AVFoundation
import Darwin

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
    case unavailable, invalid, busy, failed, authorization, unsupported, timeout, prepareUnavailable, mediaLimit, botCheck, accessDenied, protectedMedia, rateLimited, sourceUnavailable, networkError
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
        }
    }
}

actor LocalMediaEngine {
    static let shared = LocalMediaEngine()
    static let root = URL.applicationSupportDirectory.appending(path: "ioant-Clip/Plugins/MediaEngine", directoryHint: .isDirectory)
    static let enabledKey = "ioant.clip.mediaEngine.enabled.v1"
    private static let id = "com.ioant.clip.media-resolver.ads"
    private var running = false
    struct Receipt: Decodable, Sendable {
        let schemaVersion: Int
        let id, version, release, resolverSHA256: String
    }
    struct Capabilities: Decodable, Sendable {
        let pluginVersion: String
        let providers, operations: [String]
        let extractorAvailable, downloads, cookies: Bool
        let prepareAvailable: Bool?
    }
    struct Analysis: Decodable, Sendable {
        let provider, videoID, sourceURL: String
        let title: String?
        let duration: Int?
        let heights: [Int]
        let hasAudio, directCandidate, playbackVerified: Bool
    }
    private struct PreparedReply: Decodable {
        struct Media: Decodable {
            let filename, videoCodec, audioCodec: String
            let bytes, width, height: Int
            let duration: Double
        }
        let provider, videoID, sourceURL: String
        let media: Media
    }
    final class PreparedMedia: Sendable {
        let url: URL
        let bytes: Int
        private let directory: URL
        fileprivate init(url: URL, bytes: Int, directory: URL) {
            self.url = url; self.bytes = bytes; self.directory = directory
        }
        deinit { try? FileManager.default.removeItem(at: directory) }
    }
    private struct Reply<T: Decodable>: Decodable {
        let version: Int
        let ok: Bool
        let result: T?
        let error: String?
    }
    private struct Request: Encodable {
        let version = 1
        let action: String
        let sourceURL: String?
    }
    private struct Installation {
        let receipt: Receipt
        let interpreter, script: URL
    }

    private let base: URL
    init(root: URL = LocalMediaEngine.root) { base = root }

    private func owned(_ url: URL, directory: Bool) throws {
        let v = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (v[.type] as? FileAttributeType) == (directory ? .typeDirectory : .typeRegular),
              (v[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let mode = (v[.posixPermissions] as? NSNumber)?.uint16Value, mode & 0o022 == 0 else { throw MediaEngineError.invalid }
    }
    private func smallFile(_ url: URL, limit: Int) throws -> Data {
        try owned(url, directory: false)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw MediaEngineError.invalid }
        return bytes
    }
    private func installation() throws -> Installation {
        let receiptURL = base.appending(path: "current.json")
        guard FileManager.default.fileExists(atPath: receiptURL.path) else { throw MediaEngineError.unavailable }
        do {
            try owned(base, directory: true)
            let receipt = try JSONDecoder().decode(Receipt.self, from: smallFile(receiptURL, limit: 4096))
            guard receipt.id == Self.id, receipt.schemaVersion == 1,
                  receipt.version.range(of: #"^\d{1,4}\.\d{1,4}\.\d{1,4}$"#, options: .regularExpression) != nil,
                  receipt.release.hasPrefix(receipt.version + "-"),
                  receipt.release.range(of: #"^\d{1,4}\.\d{1,4}\.\d{1,4}-[a-f0-9]{32}$"#, options: .regularExpression) != nil,
                  receipt.resolverSHA256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil else { throw MediaEngineError.invalid }
            let releases = base.appending(path: "releases", directoryHint: .isDirectory)
            try owned(releases, directory: true)
            let release = releases.appending(path: receipt.release, directoryHint: .isDirectory)
            try owned(release, directory: true)
            let script = release.appending(path: "resolver.py")
            let data = try smallFile(script, limit: 512 * 1024)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hash == receipt.resolverSHA256 else { throw MediaEngineError.invalid }
            let runtime = release.appending(path: "runtime", directoryHint: .isDirectory)
            try owned(runtime, directory: true)
            let bin = runtime.appending(path: "bin", directoryHint: .isDirectory)
            try owned(bin, directory: true)
            let python = bin.appending(path: "python")
            // venv normally links the trusted system interpreter; the receipt never supplies an executable path.
            guard FileManager.default.isExecutableFile(atPath: python.path) else { throw MediaEngineError.invalid }
            return Installation(receipt: receipt, interpreter: python, script: script)
        } catch { throw MediaEngineError.invalid }
    }

    // Only filesystem checks, no launch and no network.
    func installedVersion() throws -> String { try installation().receipt.version }

    func capabilities() async throws -> Capabilities {
        let install = try installation()
        let result: Capabilities = try await invoke(Request(action: "capabilities", sourceURL: nil), install: install, limit: 15)
        guard result.pluginVersion == install.receipt.version, result.extractorAvailable,
              !result.cookies, result.operations.contains("inspect") else { throw MediaEngineError.invalid }
        return result
    }

    func inspect(_ source: MediaEngineSource) async throws -> Analysis {
        let result: Analysis = try await invoke(Request(action: "inspect", sourceURL: source.url.absoluteString), install: installation(), limit: 80)
        guard result.provider == source.provider, result.videoID == source.videoID,
              result.sourceURL == source.url.absoluteString, result.hasAudio, !result.playbackVerified,
              !result.heights.isEmpty, result.heights.count <= 64, result.heights.allSatisfy({ (144...4320).contains($0) }),
              result.duration.map({ (0...604800).contains($0) }) ?? true,
              result.title.map({ $0.utf8.count <= 4096 }) ?? true else { throw MediaEngineError.invalid }
        return result
    }

    func prepare(_ source: MediaEngineSource) async throws -> PreparedMedia {
        let install = try installation()
        let capabilities: Capabilities = try await invoke(Request(action: "capabilities", sourceURL: nil), install: install, limit: 15)
        guard capabilities.pluginVersion == install.receipt.version, capabilities.extractorAvailable,
              !capabilities.cookies, capabilities.operations.contains("prepare"),
              capabilities.prepareAvailable == true else { throw MediaEngineError.prepareUnavailable }
        let dir = try scratchDirectory()
        var retained = false
        defer { if !retained { try? FileManager.default.removeItem(at: dir) } }
        let result: PreparedReply = try await invoke(Request(action: "prepare", sourceURL: source.url.absoluteString),
                                                     install: install, limit: 420, directory: dir)
        let m = result.media
        guard result.provider == source.provider, result.videoID == source.videoID, result.sourceURL == source.url.absoluteString,
              m.filename == "prepared.mp4", m.videoCodec == "h264", m.audioCodec == "aac",
              (1024...64*1024*1024).contains(m.bytes), (1...720).contains(min(m.width,m.height)),
              max(m.width,m.height) <= 1920, m.duration.isFinite, m.duration > 0, m.duration <= 1805 else { throw MediaEngineError.invalid }
        let file = dir.appending(path: "prepared.mp4")
        try owned(file, directory: false)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard (attributes[.size] as? NSNumber)?.intValue == m.bytes else { throw MediaEngineError.invalid }
        let asset = AVURLAsset(url: file)
        let duration = try await asset.load(.duration).seconds
        let playable = try await asset.load(.isPlayable)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        guard playable, duration.isFinite, abs(duration-m.duration) <= 3,
              !video.isEmpty, !audio.isEmpty else { throw MediaEngineError.invalid }
        try Task.checkCancellation()
        // Retain only the media. Request/reply and transfer scratch are not persistent.
        try? FileManager.default.removeItem(at: dir.appending(path: "request.json"))
        try? FileManager.default.removeItem(at: dir.appending(path: "reply.json"))
        retained = true
        return PreparedMedia(url: file, bytes: m.bytes, directory: dir)
    }

    private func scratchDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "clip-engine-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return dir
    }

    private func invoke<T: Decodable>(_ request: Request, install: Installation, limit: TimeInterval, directory: URL? = nil) async throws -> T {
        guard !running else { throw MediaEngineError.busy }
        running = true
        defer { running = false }
        try Task.checkCancellation()
        // Preparation may transfer one fixed output to a caller-owned private scratch directory.
        let dir = try directory ?? scratchDirectory()
        defer { if directory == nil { try? FileManager.default.removeItem(at: dir) } }
        let input = dir.appending(path: "request.json")
        let output = dir.appending(path: "reply.json")
        try JSONEncoder().encode(request).write(to: input, options: .atomic)
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw MediaEngineError.failed }
        let stdin = try FileHandle(forReadingFrom: input), stdout = try FileHandle(forWritingTo: output)
        defer { try? stdin.close(); try? stdout.close() }
        let process = Process()
        process.executableURL = install.interpreter
        process.arguments = ["-I", install.script.path]
        process.currentDirectoryURL = dir
        process.environment = ["PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                               "HOME":dir.path,"TMPDIR":dir.path,"LANG":"en_US.UTF-8","PYTHONDONTWRITEBYTECODE":"1"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw MediaEngineError.failed }
        defer {
            if process.isRunning {
                process.terminate()
                // Python handles SIGTERM and cancels its owned extractor group.
                for _ in 0..<40 {
                    if !process.isRunning { break }
                    usleep(50_000)
                }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
            }
        }
        let deadline = ContinuousClock.now + .seconds(limit)
        while process.isRunning {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw MediaEngineError.timeout }
            if let size = try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber,
               size.intValue > 64 * 1024 { throw MediaEngineError.invalid }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw MediaEngineError.failed }
        let bytes = try smallFile(output, limit: 64 * 1024)
        guard let reply = try? JSONDecoder().decode(Reply<T>.self, from: bytes), reply.version == 1 else { throw MediaEngineError.invalid }
        guard reply.ok, let result = reply.result else {
            switch reply.error {
            case "AUTHORIZATION_REQUIRED": throw MediaEngineError.authorization
            case "PLATFORM_BOT_CHECK", "PLATFORM_VERIFICATION_REQUIRED": throw MediaEngineError.botCheck
            case "ACCESS_DENIED": throw MediaEngineError.accessDenied
            case "PROTECTED_MEDIA": throw MediaEngineError.protectedMedia
            case "RATE_LIMITED": throw MediaEngineError.rateLimited
            case "SOURCE_UNAVAILABLE": throw MediaEngineError.sourceUnavailable
            case "NETWORK_ERROR": throw MediaEngineError.networkError
            case "UNSUPPORTED_SOURCE", "LIVE_UNSUPPORTED", "NO_FORMATS": throw MediaEngineError.unsupported
            case "EXTRACTOR_TIMEOUT", "PREPARE_TIMEOUT": throw MediaEngineError.timeout
            case "PREPARE_UNAVAILABLE": throw MediaEngineError.prepareUnavailable
            case "MEDIA_SIZE_LIMIT", "MEDIA_DURATION_LIMIT", "MEDIA_QUALITY_LIMIT": throw MediaEngineError.mediaLimit
            case "NO_PREPARABLE_FORMAT": throw MediaEngineError.unsupported
            default: throw MediaEngineError.failed
            }
        }
        return result
    }
}
#endif
