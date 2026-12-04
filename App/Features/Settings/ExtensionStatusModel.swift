import SwiftUI
import SafariServices
#if os(macOS)
import AppKit
#endif

@MainActor final class ExtensionStatusModel: ObservableObject {
    enum SafariStatus {
        case checking, notEmbedded, unavailable, enabled, disabled, unknown, registeredUnverified, otherVersion
        var label: String {
            switch self {
            case .checking: "settings.extensions.checking"
            case .notEmbedded: "settings.extensions.notEmbedded"
            case .unavailable: "settings.extensions.manual"
            case .enabled: "settings.extensions.enabled"
            case .disabled: "settings.extensions.disabled"
            case .unknown: "settings.extensions.unknown"
            case .registeredUnverified: "settings.extensions.registeredUnverified"
            case .otherVersion: "settings.extensions.otherVersion"
            }
        }
    }
    @Published private(set) var safari: SafariStatus = .checking
    @Published private(set) var checking = false
    @Published private(set) var safariIdentifier: String?
    @Published private(set) var safariEvidence: SharedExtensionEvidence?
    @Published private(set) var shareEvidence: SharedExtensionEvidence?
    @Published private(set) var shareEmbedded = false
    @Published private(set) var safariVersion: String?
    @Published private(set) var shareVersion: String?
    @Published private(set) var shareStatus: SafariStatus = .checking
    #if os(macOS)
    @Published private(set) var chrome = ChromeExtensionEvidence(registration: .unknown, lastContact: nil)
    @Published private(set) var chromeInstalled = false
    @Published private(set) var safariRegistrations: [MacExtensionRegistration] = []
    @Published private(set) var shareRegistrations: [MacExtensionRegistration] = []
    #endif

    func refresh() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        #if CLIP_CAPTURE_EXTENSIONS
        safariEvidence = SharedExtensionEvidence.read(.safari)
        shareEvidence = SharedExtensionEvidence.read(.share)
        #endif
        let embedded = (Bundle.main.builtInPlugInsURL.flatMap {
            try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
        } ?? []).compactMap(Bundle.init(url:))
        func extensionPoint(_ bundle: Bundle) -> String? {
            (bundle.infoDictionary?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String
        }
        let safariBundle = embedded.first { extensionPoint($0) == "com.apple.Safari.web-extension" }
        let shareBundle = embedded.first { extensionPoint($0) == "com.apple.share-services" }
        safariIdentifier = safariBundle?.bundleIdentifier
        shareEmbedded = shareBundle != nil
        safariVersion = safariBundle.flatMap(Self.bundleVersion)
        shareVersion = shareBundle.flatMap(Self.bundleVersion)
        #if os(macOS)
        refreshChrome()
        // Match only Clip's known development and store IDs, not unrelated
        // extensions. All registered versions/duplicates are requested.
        let safariIDs = MacExtensionRegistration.identifiers(kind: "safari", current: safariIdentifier)
        let shareIDs = MacExtensionRegistration.identifiers(kind: "share", current: shareBundle?.bundleIdentifier)
        let registrations = await Task.detached(priority: .utility) {
            MacExtensionRegistration.read(identifiers: safariIDs + shareIDs)
        }.value
        safariRegistrations = registrations.filter { safariIDs.contains($0.identifier) }
        shareRegistrations = registrations.filter { shareIDs.contains($0.identifier) }
        shareStatus = Self.registeredStatus(bundle: shareBundle, registrations: shareRegistrations, share: true)
        #else
        shareStatus = shareEmbedded ? .unavailable : .notEmbedded
        #endif
        guard let id = safariIdentifier else { safari = .notEmbedded; return }
        safari = .checking
        do {
            #if os(macOS)
            let state = try await SFSafariExtensionManager.stateOfSafariExtension(withIdentifier: id)
            safari = state.isEnabled ? .enabled : .disabled
            #else
            if #available(iOS 26.2, *) {
                let state = try await SFSafariExtensionManager.stateOfExtension(withIdentifier: id)
                safari = state.isEnabled ? .enabled : .disabled
            } else { safari = .unavailable }
            #endif
        } catch {
            #if os(macOS)
            safari = Self.registeredStatus(bundle: safariBundle, registrations: safariRegistrations, share: false)
            #else
            safari = .unknown
            #endif
        }
    }

    private static func bundleVersion(_ bundle: Bundle) -> String? {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let version, let build { return "\(version) (\(build))" }
        return version ?? build
    }

    var shareSummary: String {
        #if os(macOS)
        return shareStatus.label
        #else
        return shareEmbedded ? "settings.extensions.shareAvailable" : "settings.extensions.notEmbedded"
        #endif
    }

    var shareColor: Color {
        switch shareStatus {
        case .enabled: .green
        case .disabled, .notEmbedded, .otherVersion: .orange
        default: .secondary
        }
    }

    #if os(macOS)
    private static func registeredStatus(bundle: Bundle?, registrations: [MacExtensionRegistration], share: Bool) -> SafariStatus {
        guard let bundle else { return .notEmbedded }
        let path = bundle.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let exact = registrations.filter { $0.identifier == bundle.bundleIdentifier && $0.path == path }
        guard !exact.isEmpty else {
            return registrations.isEmpty ? .unknown : .otherVersion
        }
        let elections = Set(exact.map(\.election))
        // PluginKit election is not Safari's per-profile enablement.
        // Share has an explicit user election; default/ambiguous remains unknown.
        if share && elections == ["+"] { return .enabled }
        if share && elections == ["-"] { return .disabled }
        if elections == ["="] { return .otherVersion }
        return .registeredUnverified
    }
    #endif

    var safariColor: Color {
        switch safari {
        case .enabled: .green
        case .disabled, .notEmbedded, .otherVersion: .orange
        default: .secondary
        }
    }
    #if os(macOS)
    func refreshChrome() {
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil
        let next = ChromeExtensionEvidence.read()
        if chromeInstalled != installed { chromeInstalled = installed }
        if chrome != next { chrome = next }
        let recent = installed && next.registration == .registered && next.isRecent()
        if chromeRecentlyConnected != recent { chromeRecentlyConnected = recent }
    }

    @Published private(set) var chromeRecentlyConnected = false
    var chromeSummary: String {
        guard chromeInstalled else { return "settings.extensions.browserNotFound" }
        guard chrome.registration == .registered else { return chrome.registration.label }
        if chromeRecentlyConnected { return "settings.extensions.recentContactShort" }
        return chrome.lastContact == nil ? "settings.extensions.unverifiedShort" : "settings.extensions.previousContactShort"
    }
    #endif
}

#if os(macOS)
struct ChromeExtensionEvidence: Equatable {
    enum Registration: Equatable {
        case registered, absent, wrongTarget, unknown
        var label: String {
            switch self {
            case .registered: "settings.extensions.registered"
            case .absent: "settings.extensions.notRegistered"
            case .wrongTarget: "settings.extensions.wrongTarget"
            case .unknown: "settings.extensions.unknown"
            }
        }
    }
    let registration: Registration
    let lastContact: Date?
    func isRecent(now: Date = Date()) -> Bool {
        guard let lastContact else { return false }
        let age = now.timeIntervalSince(lastContact)
        return age >= -5 && age <= 150
    }
    static func read() -> Self {
        #if CLIP_CLOUDKIT_PRODUCTION
        // The sandbox cannot inspect Chrome's private support directory.
        // Only accept a production contact receipt written to our App Group.
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.ioant.clip") else {
            return Self(registration: .unknown, lastContact: nil)
        }
        let url = group.appendingPathComponent("production-chrome-contact.json")
        guard let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink != true,
              let size = attrs.fileSize, size <= 4096,
              let data = try? Data(contentsOf: url),
              let receipt = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              receipt["version"] as? Int == 1, receipt["environment"] as? String == "Production",
              let target = receipt["appPath"] as? String,
              URL(fileURLWithPath: target).resolvingSymlinksInPath() == Bundle.main.bundleURL.resolvingSymlinksInPath(),
              let timestamp = receipt["unixSeconds"] as? Double,
              timestamp > 0, timestamp <= Date().timeIntervalSince1970 + 60 else {
            return Self(registration: .unknown, lastContact: nil)
        }
        return Self(registration: .registered, lastContact: Date(timeIntervalSince1970: timestamp))
        #else
        // Only read this app's own native host manifest/config/receipt.
        // Do not inspect Chrome profiles or claim current extension enablement.
        let support = URL.applicationSupportDirectory
        let root = support.appending(path: "ioant-Clip/NativeMessaging")
        let manifest = support.appending(path: "Google/Chrome/NativeMessagingHosts/com.ioant.clip.capture.json")
        func object(_ url: URL) throws -> [String: Any] {
            guard let value = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
            return value
        }
        var status: Registration = .unknown
        do {
            let config = try object(root.appending(path: "config.json"))
            let entry = try object(manifest)
            let expectedOrigin = "chrome-extension://jafafphgjkhcbohicihofmafobligkdj/"
            if entry["name"] as? String == "com.ioant.clip.capture",
               entry["allowed_origins"] as? [String] == [expectedOrigin],
               config["allowed_origins"] as? [String] == [expectedOrigin],
               let path = entry["path"] as? String,
               URL(fileURLWithPath: path).standardizedFileURL.path == root.appending(path: "host.py").standardizedFileURL.path,
               FileManager.default.isExecutableFile(atPath: path) {
                if let target = config["app_path"] as? String,
                   URL(fileURLWithPath: target).resolvingSymlinksInPath() == Bundle.main.bundleURL.resolvingSymlinksInPath() {
                    status = .registered
                } else { status = .wrongTarget }
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            status = .absent
        } catch {}
        let receipt = try? object(root.appending(path: "last-contact.json"))
        let date: Date?
        if receipt?["version"] as? Int == 1, let timestamp = receipt?["unixSeconds"] as? Double,
           timestamp > 0, timestamp <= Date().timeIntervalSince1970 + 60 {
            date = Date(timeIntervalSince1970: timestamp)
        } else { date = nil }
        return Self(registration: status, lastContact: date)
        #endif
    }
}
#endif

#if os(macOS)
/// Read-only, bounded PluginKit diagnostics. No registry writes, no browser
/// profile inspection, and no assumption that a default election is enabled.
struct MacExtensionRegistration: Equatable, Sendable {
    let identifier: String
    let version: String
    let election: String
    let path: String?

    static func identifiers(kind: String, current: String?) -> [String] {
        Array(Set(["com.ioant.clip.macos."+kind, "com.ioant.clip.store.macos."+kind] + [current].compactMap { $0 })).sorted()
    }

    static func parse(_ output: String, identifier: String) -> [Self] {
        let escaped = NSRegularExpression.escapedPattern(for: identifier)
        guard let header = try? NSRegularExpression(pattern: "^\\s*([+\\-!=?]?)\\s*"+escaped+"\\(([^)]+)\\)") else { return [] }
        var result: [Self] = []
        var election: String?, version: String?, path: String?
        func finish() {
            if let election, let version {
                result.append(.init(identifier: identifier, version: version, election: election, path: path))
            }
        }
        for raw in output.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = line as NSString
            if let match = header.firstMatch(in: line, range: NSRange(location: 0,length: ns.length)) {
                finish()
                let symbol = ns.substring(with: match.range(at: 1))
                election = symbol.isEmpty ? "?" : symbol
                version = String(ns.substring(with: match.range(at: 2)).prefix(64))
                path = nil
            } else if line.hasPrefix("Path = "), election != nil {
                let value = String(line.dropFirst(7))
                if value.hasPrefix("/") && value.hasSuffix(".appex") {
                    path = URL(fileURLWithPath: value).resolvingSymlinksInPath().standardizedFileURL.path
                }
            }
        }
        finish()
        return result
    }

    static func read(identifiers: [String]) -> [Self] {
        var result: [Self] = []
        for id in identifiers {
            guard !Task.isCancelled else { return [] }
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            process.arguments = ["-m","-A","-D","-vv","-i",id]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            // Scope to exact IDs; verbose output is ordinarily very small.
            // A bounded timeout also protects against oversized output.
            do { try process.run() } catch { continue }
            let reader = pipe.fileHandleForReading
            let deadline = Date().addingTimeInterval(2)
            while process.isRunning && Date() < deadline && !Task.isCancelled {
                Thread.sleep(forTimeInterval: 0.025)
            }
            if process.isRunning { process.terminate(); try? reader.close(); continue }
            let data = reader.readDataToEndOfFile()
            try? reader.close()
            guard process.terminationStatus == 0, data.count <= 1024*1024 else { continue }
            result += parse(String(decoding: data, as: UTF8.self), identifier: id)
        }
        return result
    }
}
#endif
