import Foundation
import SwiftUI

/// No app data, account identifier, installation or background notification.
@MainActor final class UpdateController: ObservableObject {
    @Published private(set) var release: UpdateRelease?
    @Published private(set) var checking = false
    @Published private(set) var status = "settings.update.notConfigured"
    @Published private(set) var showReminder = false
    let version: String
    let build: String
    private let policy: UpdatePolicy?
    private let defaults: UserDefaults
    private let prefix: String
    var configured: Bool { policy != nil }

    init(bundle: Bundle = .main, defaults: UserDefaults = ClipPreferencesScope.defaults) {
        self.defaults = defaults
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        #if os(macOS)
        let platform = "macOS"
        #else
        let platform = "iOS"
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let rawChannel = bundle.object(forInfoDictionaryKey: "ClipUpdateChannel") as? String ?? ""
        let rawURL = bundle.object(forInfoDictionaryKey: "ClipUpdateFeedURL") as? String ?? ""
        if let channel = UpdateChannel(rawValue: rawChannel), channel.platform == platform,
           let endpoint = UpdatePolicy.secureURL(rawURL), let number = Int(build), number > 0,
           UpdateVersion(version) != nil {
            policy = UpdatePolicy(channel: channel, version: version, build: number,
                                  os: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", endpoint: endpoint)
            prefix = "ioant.clip.update.v1." + channel.rawValue + "." + endpoint.absoluteString + "."
            status = "settings.update.notChecked"
        } else {
            policy = nil
            prefix = "ioant.clip.update.disabled."
        }
        if let policy, let data = defaults.data(forKey: prefix + "feed"),
           let checked = try? policy.candidate(data) {
            release = checked
            status = "settings.update.available"
        }
        refreshReminder()
    }

    func refreshReminder(now: Date = Date()) {
        showReminder = UpdatePolicy.shouldNotify(release, ignored: defaults.string(forKey: prefix + "ignored"),
            snoozed: defaults.string(forKey: prefix + "snoozed"), until: defaults.object(forKey: prefix + "until") as? Date, now: now)
    }

    func later() {
        guard let release else { return }
        defaults.set(release.identifier, forKey: prefix + "snoozed")
        defaults.set(Date().addingTimeInterval(86400), forKey: prefix + "until")
        refreshReminder()
    }

    func ignore() {
        guard let release else { return }
        defaults.set(release.identifier, forKey: prefix + "ignored")
        refreshReminder()
    }

    func destination() -> URL? {
        guard let release else { return nil }
        return policy?.destination(release)
    }

    func check(force: Bool = false) async {
        refreshReminder()
        guard let policy, !checking,
              UpdatePolicy.shouldCheck(last: defaults.object(forKey: prefix + "lastAttempt") as? Date, now: Date(), force: force) else { return }
        checking = true
        defaults.set(Date(), forKey: prefix + "lastAttempt")
        defer { checking = false; refreshReminder() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: UpdateNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            var request = URLRequest(url: policy.endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.expectedContentLength <= 128 * 1024 else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 128 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            try Task.checkCancellation()
            release = try policy.candidate(data)
            defaults.set(data, forKey: prefix + "feed")
            status = release == nil ? "settings.update.current" : "settings.update.available"
        } catch {
            if !Task.isCancelled { status = "settings.update.checkFailed" }
        }
    }
}

private final class UpdateNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
