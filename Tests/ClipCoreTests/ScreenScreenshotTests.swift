import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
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

    func testCropMappingReversedClampedAndRetina() throws {
        let size = CGSize(width: 500, height: 300)
        XCTAssertEqual(ScreenScreenshot.cropRect(start: CGPoint(x: 200, y: 150), end: CGPoint(x: 50, y: 25),
            preview: size, width: 2000, height: 1200), CGRect(x: 200, y: 100, width: 600, height: 500))
        XCTAssertEqual(ScreenScreenshot.cropRect(start: CGPoint(x: -10, y: -10), end: CGPoint(x: 520, y: 330),
            preview: size, width: 2000, height: 1200), CGRect(x: 0, y: 0, width: 2000, height: 1200))
        XCTAssertNil(ScreenScreenshot.cropRect(start: .zero, end: .zero, preview: size, width: 2000, height: 1200))
        XCTAssertNil(ScreenScreenshot.cropRect(start: .zero, end: CGPoint(x: 5, y: 5), preview: .zero, width: 2000, height: 1200))
    }

    func testNativeScreenshotModesAreExplicit() {
        XCTAssertEqual(ScreenScreenshot.Mode.region.arguments, ["-i", "-s", "-x", "-t", "png"])
        XCTAssertEqual(ScreenScreenshot.Mode.window.arguments, ["-i", "-w", "-x", "-t", "png"])
        XCTAssertEqual(ScreenScreenshot.Mode.full.arguments, ["-m", "-x", "-t", "png"])
        XCTAssertTrue(ScreenScreenshot.Mode.allCases.allSatisfy { !$0.arguments.contains("-c") })
    }

    func testBoundsAndInvalidInput() throws {
        XCTAssertNoThrow(try ScreenScreenshot.validateDimensions(width: 5120, height: 2880))
        XCTAssertThrowsError(try ScreenScreenshot.validateDimensions(width: 0, height: 10))
        XCTAssertThrowsError(try ScreenScreenshot.validateDimensions(width: Int.max, height: Int.max))
        XCTAssertThrowsError(try ScreenScreenshot.part(png: Data()))
        XCTAssertThrowsError(try ScreenScreenshot.part(png: Data(count: ScreenScreenshot.maxBytes + 1)))
    }
}
