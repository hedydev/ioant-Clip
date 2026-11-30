import Foundation
import SwiftUI

@main struct LanguagePreferenceTest {
    @MainActor static func main() {
        let name = "ioant-clip-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = LanguagePreferences(defaults: defaults)
        precondition(model.selection == .system)
        precondition(model.resolvedLocale(system: Locale(identifier: "fr_FR")).identifier == "en")
        for language in AppLanguage.allCases where language != .system {
            model.selection = language
            let restored = LanguagePreferences(defaults: defaults)
            precondition(restored.selection == language)
            precondition(restored.resolvedLocale(system: Locale(identifier:"en")).identifier == Locale(identifier:language.rawValue).identifier)
        }
        defaults.set("invalid",forKey:"ioant.clip.preferences.language.v1")
        precondition(LanguagePreferences(defaults:defaults).selection == .system)
        precondition(CaptureLanguage.resolve(selection: "system", preferred: ["zh-TW", "en-US"]) == "zh-Hant")
        precondition(CaptureLanguage.resolve(selection: "system", preferred: ["zh-CN"]) == "zh-Hans")
        precondition(CaptureLanguage.resolve(selection: "system", preferred: ["fr-FR", "ja-JP"]) == "ja")
        precondition(CaptureLanguage.resolve(selection: "ko", preferred: ["en-US"]) == "ko")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let receipt = temporary.appendingPathComponent("interface-language.json")
        for code in CaptureLanguage.codes {
            try! CaptureLanguage.write(code, to: receipt)
            precondition(CaptureLanguage.read(from: receipt) == code)
        }
        let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Website")
        // Deliberately select a language different from the preferred system language.
        for language in AppLanguage.allCases where language != .system {
            model.selection = language
            let code = model.resolvedLanguage(preferredLanguages: ["en-US"])
            precondition(code == language.rawValue)
            for platform in ["mac", "ios"] {
                for theme in ["light", "dark"] {
                    let html = UsageGuideDocument.load(resources: resources, language: code, platform: platform, theme: theme)
                    precondition(html?.contains("<html lang=\"\(code)\" data-platform=\"\(platform)\" data-theme=\"\(theme)\">") == true)
                }
            }
        }
        model.selection = .system
        precondition(model.resolvedLanguage(preferredLanguages: ["fr-FR", "zh-TW"]) == "zh-Hant")
        precondition(model.resolvedLanguage(preferredLanguages: ["en-US"]) == "en")
        let empty = temporary.appendingPathComponent("missing")
        precondition(UsageGuideDocument.load(resources: empty, language: "zh-Hans", platform: "mac", theme: "light") == nil)
        precondition(UsageGuideDocument.load(resources: resources, language: "../en", platform: "mac", theme: "light") == nil)
        print("Language preference persistence, extension handoff and exact HTML guide selection passed")
    }
}
