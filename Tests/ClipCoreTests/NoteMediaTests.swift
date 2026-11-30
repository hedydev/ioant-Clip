import XCTest
@testable import ClipCore

final class NoteMediaTests: XCTestCase {
    func testExtractsEmbeddedAndLinkedMediaFromSavedFragments() {
        let html = """
        <img alt="A &amp; B" src="data:image/png;base64,AA==">
        <img src='data:image/svg+xml;base64,AA=='>
        <span hidden data-ioant-media="video" data-ioant-media-src="/movie.mp4?x=1&amp;y=2"></span>
        <audio controls src="data:audio/mpeg;base64,AA=="></audio>
        <!-- <img src="https://example.com/comment.png"> -->
        <img src="javascript:alert(1)">
        """
        let part = NotePart(html: html, sourceURL: "https://example.com/story")
        let items = NoteMedia.extract(from: [part, part])
        XCTAssertEqual(items.map(\.kind), [.image, .svg, .video, .audio])
        XCTAssertEqual(items.first?.title, "A & B")
        XCTAssertEqual(items.first(where: { $0.kind == .video })?.source?.absoluteString,
                       "https://example.com/movie.mp4?x=1&y=2")
        XCTAssertNil(items.first(where: { $0.kind == .video })?.previewDocument)
        XCTAssertTrue(items.last?.previewDocument?.contains("<audio controls") == true)
    }

    func testObservedMediaSeparatesPageAndDirectFile() throws {
        let html = """
        <span data-ioant-media="video" data-ioant-media-src="https://example.com/watch" data-ioant-media-direct="https://cdn.example.com/video.mp4" data-ioant-media-duration="83" data-ioant-media-width="1280" data-ioant-media-height="720"></span>
        <span data-ioant-media="audio" data-ioant-media-src="https://example.com/story" data-ioant-media-direct="https://cdn.example.com/audio.mp3"></span>
        <span data-ioant-media="video" data-ioant-media-src="https://example.com/stream" data-ioant-media-direct="https://cdn.example.com/stream.m3u8"></span>
        <span data-ioant-media="video" data-ioant-media-src="https://example.com/locked" data-ioant-media-direct="https://cdn.example.com/a.mp4?token=secret"></span>
        """
        let items = NoteMedia.extract(from: [NotePart(html: html)])
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items[0].directURL?.absoluteString, "https://cdn.example.com/video.mp4")
        XCTAssertEqual(items[0].source?.absoluteString, "https://example.com/watch")
        XCTAssertEqual(items[0].duration, 83)
        XCTAssertEqual(items[0].width, 1280)
        XCTAssertNil(items[0].embedded)
        XCTAssertEqual(items[1].directURL?.pathExtension, "mp3")
        XCTAssertTrue(items[2].isStream)
        XCTAssertNil(items[3].directURL)
    }

    func testVectorThumbnailsAndPreviewsUseAThemeIndependentBackground() throws {
        let part = NotePart(html: """
            <img src="data:image/svg+xml;base64,AA==">
            <img src="data:image/png;base64,AA==">
            """)
        let items = NoteMedia.extract(from: [part])
        XCTAssertEqual(items.map(\.kind), [.svg, .image])
        let vector = try XCTUnwrap(items.first)
        XCTAssertTrue(vector.thumbnailDocument?.contains("background-color:#757575") == true)
        XCTAssertTrue(vector.previewDocument?.contains("background-color:#757575") == true)
        XCTAssertTrue(vector.thumbnailDocument?.contains("width:min(88vw,480px)") == true)
        XCTAssertFalse(items.last?.thumbnailDocument?.contains("width:min(88vw,480px)") == true)
        XCTAssertFalse(items.last?.thumbnailDocument?.contains("background-color:#757575") == true)
    }

    func testVectorNamesPreserveSourceAndRecoverLegacyLabels() {
        func encoded(_ xml: String) -> String {
            "data:image/svg+xml;base64," + Data(xml.utf8).base64EncodedString()
        }
        let named = encoded("<svg><title>Settings &amp; Tools</title></svg>")
        let symbol = encoded("<svg><use href='#icon-search'/></svg>")
        let unnamed = encoded("<svg><circle r='1'/></svg>")
        let explicit = encoded("<svg><rect width='1'/></svg>")
        let remote = encoded("<svg><path d='M0 0'/></svg>")
        let html = """
            <img alt="Diagram" src="\(named)">
            <img alt="Diagram" src="\(symbol)">
            <img alt="Diagram" src="\(unnamed)">
            <img data-ioant-media-name="Preferences" src="\(explicit)">
            <img alt="[Image unavailable offline]" data-ioant-image-origin="https://example.com/icons/download.svg" src="\(remote)">
            """
        let items = NoteMedia.extract(from: [NotePart(html: html)])
        XCTAssertEqual(items.map(\.title), ["Settings & Tools", "icon-search", "", "Preferences", "download.svg"])
    }

    func testSavedVideoFileUsesLocalPlaybackAndKeepsItsSource() throws {
        let html = """
        <span data-ioant-media="video" title="Sample" data-ioant-media-src="https://example.com/watch"
        data-ioant-media-file="data:video/mp4;base64,AA=="></span>
        <span data-ioant-media="video" title="First stream"></span>
        <span data-ioant-media="video" title="Second stream"></span>
        """
        let items = NoteMedia.extract(from: [NotePart(html: html, sourceURL: "https://example.com/page")])
        XCTAssertEqual(items.map(\.title), ["Sample", "First stream", "Second stream"])
        let video = try XCTUnwrap(items.first)
        XCTAssertEqual(video.source?.absoluteString, "https://example.com/watch")
        XCTAssertEqual(video.embedded, "data:video/mp4;base64,AA==")
        XCTAssertTrue(video.previewDocument?.contains("<video controls") == true)
        XCTAssertNil(items.last?.previewDocument)
    }

    func testExtractsPastedImageAndUsesPageForUnavailableMedia() {
        let items = NoteMedia.extract(from: [
            NotePart(image: Data([0]), imageMIME: "image/png"),
            NotePart(html: "<span data-ioant-media='video'></span>", sourceURL: "https://example.com/story"),
        ])
        XCTAssertEqual(items.map(\.kind), [.image, .video])
        XCTAssertEqual(items.last?.source?.absoluteString, "https://example.com/story")
    }
}
