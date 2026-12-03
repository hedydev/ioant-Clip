import Foundation

enum UsageGuideDocument {
    static func load(resources: URL, language: String, platform: String, theme: String, colors: [String: String] = [:]) -> String? {
        guard CaptureLanguage.codes.contains(language),
              ["mac", "ios"].contains(platform), ["light", "dark"].contains(theme) else { return nil }
        // Exact filename in a nonlocalized folder. Bundle's localized-resource
        // search and silent English fallback can hide an incorrect language.
        let url = resources.appendingPathComponent("guide", isDirectory: true)
            .appendingPathComponent(language + ".html")
        let marker = "<html lang=\"\(language)\" data-platform=\"all\" data-theme=\"auto\">"
        guard let source = try? String(contentsOf: url, encoding: .utf8),
              source.contains(marker) else { return nil }
        let page = source.replacingOccurrences(of: marker,
            with: "<html lang=\"\(language)\" data-platform=\"\(platform)\" data-theme=\"\(theme)\">")
        let allowed = ["bg", "card", "text", "sub", "line", "accent", "step", "number"]
        let values = allowed.compactMap { key -> String? in
            guard let value = colors[key], value.range(of:"^#[0-9A-Fa-f]{6}$",options:.regularExpression) != nil else { return nil }
            return "--guide-\(key):\(value);"
        }
        guard !values.isEmpty else { return page }
        return page.replacingOccurrences(of:"</style>",with:":root[data-theme=\"\(theme)\"]{\(values.joined())}\n</style>")
    }
}
