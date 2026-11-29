import XCTest
@testable import ClipCore

final class ScreenScreenshotTests: XCTestCase {
    func testScreenshotUsesImageNoteFormatAndRoundTrips() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ioAAAAASUVORK5CYII="))
        let part = try ScreenScreenshot.part(png: png)
        XCTAssertEqual(part.image, png)
        XCTAssertEqual(part.imageMIME, "image/png")
        XCTAssertEqual(part.captureMode, "screen-screenshot")
        XCTAssertFalse(part.isEmpty)
        var library = NoteLibrary()
        let id = try XCTUnwrap(library.add(part, title: "Screenshot"))
        XCTAssertEqual(library.notes.first?.id, id)
        XCTAssertEqual(library.notes.first?.media.first?.kind, .image)
        let restored = try JSONDecoder().decode(NoteLibrary.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(restored, library)
    }

    func testBoundsAndInvalidInput() throws {
        XCTAssertNoThrow(try ScreenScreenshot.validateDimensions(width: 5120, height: 2880))
        XCTAssertThrowsError(try ScreenScreenshot.validateDimensions(width: 0, height: 10))
        XCTAssertThrowsError(try ScreenScreenshot.validateDimensions(width: Int.max, height: Int.max))
        XCTAssertThrowsError(try ScreenScreenshot.part(png: Data()))
        XCTAssertThrowsError(try ScreenScreenshot.part(png: Data(count: ScreenScreenshot.maxBytes + 1)))
    }
}
