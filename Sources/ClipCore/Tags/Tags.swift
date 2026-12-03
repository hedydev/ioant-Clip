import Foundation

/// Preset names retain their original single-string Codable representation.
public struct TagColor: RawRepresentable, Codable, Hashable, CaseIterable, Sendable {
    public let rawValue: String
    private init(preset: String) { rawValue = preset }
    public static let gray = Self(preset: "gray")
    public static let red = Self(preset: "red")
    public static let orange = Self(preset: "orange")
    public static let yellow = Self(preset: "yellow")
    public static let green = Self(preset: "green")
    public static let teal = Self(preset: "teal")
    public static let blue = Self(preset: "blue")
    public static let purple = Self(preset: "purple")
    public static let pink = Self(preset: "pink")
    public static let allCases: [Self] = [.gray, .red, .orange, .yellow, .green, .teal, .blue, .purple, .pink]
    public init?(rawValue: String) {
        if Self.allCases.contains(where: { $0.rawValue == rawValue }) {
            self.rawValue = rawValue
        } else {
            let hex = rawValue.uppercased()
            guard hex.utf8.count == 7, hex.hasPrefix("#"),
                  hex.dropFirst().utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else { return nil }
            self.rawValue = hex
        }
    }
    public var rgb: UInt32? {
        guard rawValue.hasPrefix("#") else { return nil }
        return UInt32(rawValue.dropFirst(), radix: 16)
    }
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let value = Self(rawValue: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid tag color")
        }
        self = value
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
    public static func key(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

public struct ClipMarker: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case favorite, important }
    public var kind: Kind
    public var color: TagColor
    public init(kind: Kind, color: TagColor) { self.kind = kind; self.color = color }
}

public enum TagFilter: Hashable, Sendable {
    case all, untagged, tag(String)
    /// Stable UI preference encoding; no localized names or ambiguous reserved tag names.
    public var preference: String {
        switch self {
        case .all: "all"
        case .untagged: "untagged"
        case .tag(let name): "tag:" + name
        }
    }
    public init(preference: String) {
        if preference == "untagged" { self = .untagged }
        else if preference.hasPrefix("tag:"), !TagColor.key(String(preference.dropFirst(4))).isEmpty {
            self = .tag(String(preference.dropFirst(4)))
        } else { self = .all }
    }
    public func includes(_ note: Note) -> Bool {
        switch self {
        case .all: return true
        case .untagged: return note.tags.isEmpty
        case .tag(let name): return note.tags.contains { TagColor.key($0) == TagColor.key(name) }
        }
    }
}

/// The sidebar can hold a predictable number of filters even in a short window.
public enum VisibleLibraryTags {
    public static let limit = 5

    public static func resolve(_ preference: String, available: [String]) -> [String] {
        guard let saved = try? JSONDecoder().decode([String].self, from: Data(preference.utf8))
        else { return Array(available.prefix(limit)) }
        let keys = Set(saved.map(TagColor.key))
        return Array(available.lazy.filter { keys.contains(TagColor.key($0)) }.prefix(limit))
    }

    public static func preference(for keys: Set<String>) -> String {
        guard let encoded = try? JSONEncoder().encode(keys.sorted()) else { return "[]" }
        return String(decoding: encoded, as: UTF8.self)
    }
}

