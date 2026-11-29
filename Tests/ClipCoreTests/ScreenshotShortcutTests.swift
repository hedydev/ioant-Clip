import XCTest
@testable import ClipCore

final class ScreenshotShortcutTests: XCTestCase {
    func testLegacyMigrationAndRoundTrip() throws {
        for preset in ["disabled", "command", "control"] {
            let value = ScreenshotShortcutSettings(legacyPreset: preset)
            XCTAssertTrue(value.valid)
            XCTAssertEqual(value.enabled, preset != "disabled")
            XCTAssertEqual(value.shortcut(for: .region)?.keyCode, 18)
            XCTAssertEqual(value.shortcut(for: .window)?.keyCode, 19)
            XCTAssertEqual(value.shortcut(for: .full)?.keyCode, 20)
            XCTAssertEqual(try JSONDecoder().decode(ScreenshotShortcutSettings.self, from: JSONEncoder().encode(value)), value)
        }
    }
    func testDuplicateUsesPhysicalKeyRatherThanLabel() throws {
        var settings = ScreenshotShortcutSettings(legacyPreset: "command")
        let existing = try XCTUnwrap(settings.shortcut(for: .region))
        let candidate = ScreenshotShortcut(keyCode: existing.keyCode, modifiers: existing.modifiers | 1, keyLabel: "Different")
        XCTAssertTrue(settings.conflicts(candidate, excluding: .window))
        XCTAssertFalse(settings.conflicts(candidate, excluding: .region))
        settings.bindings["window"] = candidate
        XCTAssertFalse(settings.valid)
    }
    func testInvalidModifiersAndLabels() {
        XCTAssertFalse(ScreenshotShortcut(keyCode: 0, modifiers: 0, keyLabel: "A").valid)
        XCTAssertFalse(ScreenshotShortcut(keyCode: 0, modifiers: ScreenshotShortcut.shift, keyLabel: "A").valid)
        XCTAssertFalse(ScreenshotShortcut(keyCode: 255, modifiers: ScreenshotShortcut.command, keyLabel: "A").valid)
        XCTAssertTrue(ScreenshotShortcut(keyCode: 0, modifiers: ScreenshotShortcut.control | ScreenshotShortcut.option, keyLabel: "A").valid)
    }
}
