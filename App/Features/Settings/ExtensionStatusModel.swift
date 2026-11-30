import SwiftUI
import SafariServices
#if os(macOS)
import AppKit
#endif

@MainActor final class ExtensionStatusModel: ObservableObject {
    enum SafariStatus {
        case checking, notEmbedded, unavailable, enabled, disabled, unknown
        var label: String {
            switch self {
            case .checking: "settings.extensions.checking"
            case .notEmbedded: "settings.extensions.notEmbedded"
            case .unavailable: "settings.extensions.manual"
            case .enabled: "settings.extensions.enabled"
            case .disabled: "settings.extensions.disabled"
            case .unknown: "settings.extensions.unknown"
            }
        }
    }
    @Published private(set) var safari: SafariStatus = .checking
    @Published private(set) var checking = false
    @Published private(set) var safariIdentifier: String?
    @Published private(set) var safariEvidence: SharedExtensionEvidence?
    @Published private(set) var shareEvidence: SharedExtensionEvidence?
    #if os(macOS)
    @Published private(set) var chrome = ChromeExtensionEvidence(registration: .unknown, lastContact: nil)
    @Published private(set) var chromeInstalled = false
    #else
    @Published private(set) var shareEmbedded = false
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
        safariIdentifier = safariBundle?.bundleIdentifier
        #if os(macOS)
        refreshChrome()
        #else
        shareEmbedded = embedded.contains { extensionPoint($0) == "com.apple.share-services" }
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
        } catch { safari = .unknown }
    }

    var safariColor: Color {
        switch safari {
        case .enabled: .green
        case .disabled, .notEmbedded: .orange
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
    }
}
#endif
