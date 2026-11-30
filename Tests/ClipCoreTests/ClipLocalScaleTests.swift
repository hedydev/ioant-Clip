import Foundation
import XCTest
@testable import ClipCore

/// Opt-in measurement, separate from normal CI. Only generated data in a
/// unique temporary root; never opens the daily library or any cloud account.
final class ClipLocalScaleTests: XCTestCase {
    private func measureMillis<T>(_ action: () throws -> T) rethrows -> (T,Double) {
        let start = DispatchTime.now().uptimeNanoseconds
        let value = try action()
        return (value,Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000)
    }

    private func report(_ name: String, count: Int, action: () throws -> Void) throws {
        var values: [Double] = []
        for _ in 0..<20 {
            let (_,ms) = try measureMillis(action)
            values.append(ms)
        }
        values.sort()
        print(String(format:"SCALE n=%d %@ p50=%.2fms p95=%.2fms max=%.2fms",
                     count,name,values[9],values[18],values[19]))
    }

    func testSyntheticLibraryScale() throws {
        guard ProcessInfo.processInfo.environment["CLIP_RUN_SCALE"] == "1" else {
            throw XCTSkip("Run explicit local scale task")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-scale-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let png = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jH0cAAAAASUVORK5CYII=")!
        let text = String(repeating:"Generated searchable article paragraph. ",count:100)
        let parts = (0..<100).map { i in
            NotePart(html:"<article><h1>Topic \(i)</h1><p>\(text)</p></article>",
                     text:"Topic \(i) "+text,image:i%10 == 0 ? png:nil,
                     imageMIME:i%10 == 0 ? "image/png":nil)
        }
        let base = Date(timeIntervalSince1970:1700000000)
        var inserted = 0
        for size in [1000,5000,10000] {
            let (_,seedMs) = try measureMillis {
                for i in inserted..<size {
                    let note = Note(title:"Scale clip \(i)",createdAt:base.addingTimeInterval(Double(i/3)),
                                    tags:i%5 == 0 ? []:["Tag \(i%20)"],parts:[parts[i%100]])
                    try db.insert(note)
                }
            }
            print(String(format:"SCALE n=%d seed_added=%d elapsed=%.2fms",size,size-inserted,seedMs))
            inserted = size
            let reader = try ClipLocalRepository(root:root,create:false)
            XCTAssertNil(try reader.activeCloudAccount())
            let first = try reader.readPage(limit:40)
            XCTAssertEqual(first.total,size)
            XCTAssertEqual(first.rows.count,40)
            try report("first_page",count:size) {
                let p = try reader.readPage(limit:40)
                XCTAssertEqual(p.total,size)
                XCTAssertEqual(p.rows.count,40)
            }
            try report("next_page",count:size) {
                let p = try reader.readPage(after:first.rows.last,limit:40)
                XCTAssertEqual(p.rows.count,40)
                XCTAssertNil(p.total)
            }
            try report("search_body",count:size) {
                let p = try reader.readPage(query:"Topic 99",limit:40)
                XCTAssertEqual(p.total,size/100)
            }
            try report("search_miss",count:size) {
                XCTAssertEqual(try reader.readPage(query:"not-present-7fbc",limit:40).total,0)
            }
            try report("tag_filter",count:size) {
                XCTAssertEqual(try reader.readPage(filter:.tag("Tag 1"),limit:40).total,size/20)
            }
            try report("metadata",count:size) {
                let m = try reader.metadata()
                XCTAssertEqual(m.totalCount,size)
                XCTAssertEqual(m.untaggedCount,size/5)
            }
            try report("usage",count:size) {
                let u = try reader.usage()
                XCTAssertEqual(u.clips,size)
                XCTAssertEqual(u.referencedAssets,201)
            }
            let firstID = try XCTUnwrap(first.rows.first?.id)
            try report("detail_read",count:size) {
                XCTAssertNotNil(try reader.note(firstID))
            }
            var seen = Set<UUID>()
            var cursor: ClipLocalRepository.Row?
            let (_,scanMs) = try measureMillis {
                while true {
                    let page = try reader.page(after:cursor,limit:100)
                    guard !page.isEmpty else { break }
                    for row in page { XCTAssertTrue(seen.insert(row.id).inserted) }
                    cursor = page.last
                }
            }
            XCTAssertEqual(seen.count,size)
            print(String(format:"SCALE n=%d full_cursor_scan=%.2fms unique=%d",size,scanMs,seen.count))
        }
    }
}
