import Foundation
import XCTest
@testable import ClipCore

final class ClipReaderCancellationTests: XCTestCase {
    func testCancelledExtractionDoesNotReturnPartialMediaOrLinks() async {
        let note = Note(title:"Synthetic reader",parts:[.init(html:"<a href=\"https://example.com/a\"><img src=\"data:image/png;base64,AA==\"></a>",text:"https://example.com/a")])
        XCTAssertEqual(note.media.count,1)
        XCTAssertEqual(note.links.count,1)
        let cancelled = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return (note.media.count,note.links.count)
        }.value
        XCTAssertEqual(cancelled.0,0)
        XCTAssertEqual(cancelled.1,0)
        XCTAssertEqual(note.media.count,1)
        XCTAssertEqual(note.links.count,1)
    }

    func testCancelledAnchorRewriteReturnsOriginalInsteadOfPartialMarkup() async {
        let source = "<a data-source-href=\"https://example.com/a\">A</a><a data-source-href=\"https://example.com/b\">B</a>"
        XCTAssertNotEqual(Note.clickableAnchors(in:source,relativeTo:nil),source)
        let cancelled = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return Note.clickableAnchors(in:source,relativeTo:nil)
        }.value
        XCTAssertEqual(cancelled,source)
    }
}
