import Foundation

enum UpdateChannel: String, Codable, CaseIterable {
    case macStore = "mac-app-store", macDirect = "mac-direct", iosStore = "ios-app-store"
    case testFlight = "testflight", macTest = "macos-test", iosAdHoc = "ios-adhoc", simulator = "ios-simulator"
    var isInternal: Bool { self == .macTest || self == .iosAdHoc || self == .simulator || self == .testFlight }
    var platform: String { self == .macStore || self == .macDirect || self == .macTest ? "macOS" : "iOS" }
}

struct UpdateVersion: Comparable {
    let parts: [Int]
    init?(_ text: String) {
        let items = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(items.count), items.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let values = Optional(items.compactMap { Int($0) }), values.count == items.count,
              values.allSatisfy({ $0 <= 1_000_000 }) else { return nil }
        parts = values + Array(repeating: 0, count: 3 - values.count)
    }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

struct UpdateRelease: Codable, Equatable {
    let channel: UpdateChannel
    let version: String
    let build: Int
    let minimumOS: String
    let url: String
    let notes: [String: [String]]
    var identifier: String { channel.rawValue + ":" + version + ":" + String(build) }
    func localizedNotes(_ language: String) -> [String] { notes[language] ?? notes["en"] ?? [] }
}

struct UpdateFeed: Codable {
    let schemaVersion: Int
    let releases: [UpdateRelease]
}

struct UpdatePolicy {
    let channel: UpdateChannel
    let version: String
    let build: Int
    let os: String
    let endpoint: URL

    static func secureURL(_ value: String) -> URL? {
        guard let parts = URLComponents(string: value), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, let url = parts.url else { return nil }
        return url
    }

    func destination(_ release: UpdateRelease) -> URL? {
        guard release.channel == channel, let url = Self.secureURL(release.url) else { return nil }
        switch channel {
        case .macStore, .iosStore:
            return url.host == "apps.apple.com" && url.path.split(separator: "/").contains(where: { segment in
                segment.hasPrefix("id") && segment.count > 2 && segment.dropFirst(2).allSatisfy { $0.isASCII && $0.isNumber }
            }) ? url : nil
        case .testFlight:
            return url.host == "testflight.apple.com" ? url : nil
        case .macDirect, .macTest, .iosAdHoc, .simulator:
            return url.host == endpoint.host ? url : nil
        }
    }

    func candidate(_ data: Data) throws -> UpdateRelease? {
        guard data.count <= 128 * 1024, let current = UpdateVersion(version), let system = UpdateVersion(os) else {
            throw URLError(.cannotDecodeContentData)
        }
        let feed = try JSONDecoder().decode(UpdateFeed.self, from: data)
        guard feed.schemaVersion == 1, feed.releases.count <= 32 else { throw URLError(.cannotDecodeContentData) }
        let matching = feed.releases.filter { $0.channel == channel }
        guard matching.count <= 1 else { throw URLError(.cannotDecodeContentData) }
        guard let next = matching.first else { return nil }
        guard let v = UpdateVersion(next.version), let minimum = UpdateVersion(next.minimumOS),
              next.build > 0, destination(next) != nil,
              Set(next.notes.keys) == Set(["en","zh-Hans","zh-Hant","ja","ko"]),
              next.notes.values.allSatisfy({ !$0.isEmpty && $0.count <= 12 && $0.allSatisfy { !$0.isEmpty && $0.count <= 500 } }) else {
            throw URLError(.cannotDecodeContentData)
        }
        guard system >= minimum else { return nil }
        return v > current || (channel.isInternal && v == current && next.build > build) ? next : nil
    }

    static func shouldCheck(last: Date?, now: Date, force: Bool) -> Bool {
        force || last == nil || now.timeIntervalSince(last!) < 0 || now.timeIntervalSince(last!) >= 86400
    }

    static func shouldNotify(_ release: UpdateRelease?, ignored: String?, snoozed: String?, until: Date?, now: Date) -> Bool {
        guard let release, ignored != release.identifier else { return false }
        return snoozed != release.identifier || until.map { $0 <= now } != false
    }
}
