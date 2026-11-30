import Foundation
import SQLite3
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

    // Compare the exact first-page SQL algorithms on one read-only
    // connection and identical fixture, alternating order to reduce drift.
    // Row hydration is identical and intentionally excluded.
    private func compareSearchSQL(root: URL) throws {
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(root.appendingPathComponent("library-v2.sqlite3").path,&handle,SQLITE_OPEN_READONLY,nil)
        defer { sqlite3_close(handle) }
        guard rc == SQLITE_OK, let db = handle else { throw NSError(domain:"SearchAB",code:Int(rc)) }
        let old = " WHERE (instr(c.title_search,?)>0 OR EXISTS(SELECT 1 FROM clip_parts p WHERE p.note_id=c.id AND instr(p.search,?)>0) OR EXISTS(SELECT 1 FROM clip_tags t WHERE t.note_id=c.id AND instr(t.key,?)>0))"
        let new = " WHERE c.id IN (SELECT id FROM clips WHERE instr(title_search,?)>0 UNION ALL SELECT note_id FROM clip_parts WHERE instr(search,?)>0 UNION ALL SELECT note_id FROM clip_tags WHERE instr(key,?)>0)"
        let order = " ORDER BY c.created DESC,c.id ASC LIMIT 40"
        func run(_ sql: String,_ key: String) throws -> [(String,Int)] {
            var stmt: OpaquePointer?
            let status = sqlite3_prepare_v2(db,sql,-1,&stmt,nil)
            guard status == SQLITE_OK, let stmt else { throw NSError(domain:"SearchAB.prepare",code:Int(status)) }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            for i in 1...3 {
                guard key.withCString({ sqlite3_bind_text(stmt,Int32(i),$0,-1,transient) }) == SQLITE_OK else {
                    throw NSError(domain:"SearchAB.bind",code:1)
                }
            }
            var rows: [(String,Int)] = []
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { return rows }
                guard code == SQLITE_ROW else { throw NSError(domain:"SearchAB.step",code:Int(code)) }
                let id = String(cString:sqlite3_column_text(stmt,0))
                let total = sqlite3_column_count(stmt) > 1 ? Int(sqlite3_column_int64(stmt,1)) : 0
                rows.append((id,total))
            }
        }
        for key in ["topic 99","not-present-7fbc","generated searchable"] {
            func original() throws -> (Int,[String]) {
                let total = try run("SELECT CAST(COUNT(*) AS TEXT) FROM clips c"+old,key)
                let rows = try run("SELECT c.id FROM clips c"+old+order,key)
                return (Int(total.first?.0 ?? "") ?? -1,rows.map(\.0))
            }
            func optimized() throws -> (Int,[String]) {
                let rows = try run("SELECT c.id,COUNT(*) OVER () FROM clips c"+new+order,key)
                return (rows.first?.1 ?? 0,rows.map(\.0))
            }
            var a: [Double] = [], b: [Double] = []
            for i in 0..<22 {
                let first: ((Int,[String]),Double)
                let second: ((Int,[String]),Double)
                if i%2 == 0 {
                    first = try measureMillis(original)
                    second = try measureMillis(optimized)
                } else {
                    second = try measureMillis(optimized)
                    first = try measureMillis(original)
                }
                XCTAssertEqual(first.0.0,second.0.0)
                XCTAssertEqual(first.0.1,second.0.1)
                if i >= 2 { a.append(first.1); b.append(second.1) }
            }
            a.sort(); b.sort()
            print(String(format:"SEARCH_AB n=10000 key=%@ old_p50=%.2fms old_p95=%.2fms new_p50=%.2fms new_p95=%.2fms",key,a[9],a[18],b[9],b[18]))
        }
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
            if size == 10000, ProcessInfo.processInfo.environment["CLIP_RUN_SEARCH_AB"] == "1" {
                try compareSearchSQL(root:root)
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
