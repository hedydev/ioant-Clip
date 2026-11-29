import Foundation

/// Carbon virtual key codes and normalized modifier bits are portable stored
/// values; no global key monitoring or cloud preference dependency.
public struct ScreenshotShortcut: Codable, Equatable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let keyLabel: String
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12
    public static let mask = command | shift | option | control

    public init(keyCode: UInt32, modifiers: UInt32, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.mask
        self.keyLabel = String(keyLabel.prefix(16))
    }

    public var valid: Bool {
        keyCode <= 127 && !keyLabel.isEmpty && modifiers & ~Self.mask == 0 &&
            modifiers & (Self.command | Self.option | Self.control) != 0
    }

    public func matches(_ other: Self) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    public var label: String {
        (modifiers & Self.control != 0 ? "⌃" : "") +
        (modifiers & Self.option != 0 ? "⌥" : "") +
        (modifiers & Self.shift != 0 ? "⇧" : "") +
        (modifiers & Self.command != 0 ? "⌘" : "") + keyLabel
    }
}

public struct ScreenshotShortcutSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var bindings: [String: ScreenshotShortcut]

    public init(legacyPreset: String = "disabled") {
        enabled = legacyPreset == "command" || legacyPreset == "control"
        let modifiers = ScreenshotShortcut.option | ScreenshotShortcut.shift |
            (legacyPreset == "control" ? ScreenshotShortcut.control : ScreenshotShortcut.command)
        let codes: [UInt32] = [18,19,20]
        bindings = Dictionary(uniqueKeysWithValues: ScreenScreenshot.Mode.allCases.enumerated().map {
            ($0.element.rawValue, ScreenshotShortcut(keyCode: codes[$0.offset], modifiers: modifiers, keyLabel: String($0.offset + 1)))
        })
    }

    public func shortcut(for mode: ScreenScreenshot.Mode) -> ScreenshotShortcut? {
        bindings[mode.rawValue]
    }

    public func conflicts(_ shortcut: ScreenshotShortcut, excluding mode: ScreenScreenshot.Mode) -> Bool {
        ScreenScreenshot.Mode.allCases.contains { other in
            other != mode && self.shortcut(for: other)?.matches(shortcut) == true
        }
    }

    public var valid: Bool {
        bindings.count == ScreenScreenshot.Mode.allCases.count &&
            ScreenScreenshot.Mode.allCases.allSatisfy { mode in
                guard let shortcut = shortcut(for: mode) else { return false }
                return shortcut.valid && !conflicts(shortcut, excluding: mode)
            }
    }
}
