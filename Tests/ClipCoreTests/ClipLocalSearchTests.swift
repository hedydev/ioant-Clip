import Foundation
import XCTest
@testable import ClipCore

final class ClipLocalSearchTests: XCTestCase {
    func testLiteralSearchDeduplicatesAcrossFieldsAndPreservesPagingAndFilters() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let date = Date(timeIntervalSinceReferenceDate:123)
        let a = Note(title:"CAFÉ 中文 100%",createdAt:date,tags:["Café"],parts:[.init(text:"cafe"),.init(text:"CAFÉ")])
        let b = Note(title:"Body",createdAt:date,parts:[.init(text:"Café 中文 100%")])
        let c = Note(title:"Tag",createdAt:date,tags:["café"],parts:[.init(text:"other")])
        let d = Note(title:"Unrelated",createdAt:date,tags:["Keep"],parts:[.init(text:"100X 中文")])
        for note in [a,b,c,d] { try db.insert(note) }

        let all = try db.readPage(query:"ＣＡＦＥ",limit:2)
        XCTAssertEqual(all.total,3)
        XCTAssertEqual(all.rows.count,2)
        let next = try db.readPage(query:"ＣＡＦＥ",after:all.rows.last,limit:2)
        XCTAssertNil(next.total)
        XCTAssertEqual(next.rows.count,1)
        XCTAssertEqual(Set((all.rows+next.rows).map(\.id)),[a.id,b.id,c.id])
        XCTAssertEqual(try db.readPage(query:"café",filter:.untagged).rows.map(\.id),[b.id])
        XCTAssertEqual(try db.readPage(query:"cafe",filter:.tag("Café")).total,2)
        XCTAssertEqual(Set(try db.readPage(query:"中文").rows.map(\.id)),[a.id,b.id,d.id])
        XCTAssertEqual(Set(try db.readPage(query:"100%").rows.map(\.id)),[a.id,b.id])
        XCTAssertEqual(try db.readPage(query:"'_%").total,0)
        XCTAssertEqual(try db.readPage(query:"not found").total,0)

        XCTAssertTrue(try db.edit(a.id,expectedGeneration:0,title:"Renamed",tags:[],marker:nil))
        // Still matches its two content parts, and the untagged filter.
        XCTAssertEqual(try db.readPage(query:"cafe",filter:.untagged).total,2)
        try db.delete([a.id])
        XCTAssertEqual(try db.readPage(query:"cafe").total,2)
    }
}
