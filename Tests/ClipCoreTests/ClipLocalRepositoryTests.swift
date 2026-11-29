import Foundation
import XCTest
@testable import ClipCore

final class ClipLocalRepositoryTests: XCTestCase {
    func testOfflineCRUDAndDeduplicatedReferencesAcrossReopen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let part = NotePart(html: "<p>原文🌏</p>", text: "Searchable body", image: Data(repeating: 42,count: 2_000_000),imageMIME:"image/png")
        let a = Note(title:"First", tags:["Keep"],parts:[part])
        let b = Note(title:"Second",parts:[part])
        let firstUsage: ClipLocalRepository.Usage
        do {
            let db = try ClipLocalRepository(root: root)
            try db.insert(a)
            firstUsage = try db.usage()
            try db.insert(b)
            XCTAssertEqual(try db.usage().referencedBytes,firstUsage.referencedBytes)
            XCTAssertEqual(try db.usage().referencedAssets,3)
            XCTAssertEqual(try db.note(a.id),a)
            XCTAssertEqual(try db.note(b.id),b)
            XCTAssertEqual(try db.page(query:"searchable").count,2)
            XCTAssertEqual(try db.page(filter:.tag("Keep")).map(\.id),[a.id])
            XCTAssertEqual(try db.page(filter:.untagged).map(\.id),[b.id])
            let generation = try XCTUnwrap(db.record(a.id)).generation
            XCTAssertTrue(try db.edit(a.id,expectedGeneration:generation,title:"Renamed",tags:["New"],marker:nil,colors:["New":.blue]))
            XCTAssertFalse(try db.edit(a.id,expectedGeneration:generation,title:"Stale",tags:[],marker:nil))
            XCTAssertEqual(try db.note(a.id)?.parts,[part])
            XCTAssertEqual(try db.colors()["new"],.blue)
            XCTAssertEqual(try db.usage().referencedBytes,firstUsage.referencedBytes)
        }
        let db = try ClipLocalRepository(root:root)
        XCTAssertEqual(try db.note(a.id)?.title,"Renamed")
        XCTAssertEqual(try db.note(a.id)?.tags,["New"])
        let merged = try XCTUnwrap(db.merge([a.id,b.id]))
        XCTAssertEqual(try db.note(merged)?.parts,[part,part])
        XCTAssertEqual(try db.usage().referencedBytes,firstUsage.referencedBytes)
        try db.delete([a.id,b.id])
        XCTAssertNil(try db.note(a.id))
        XCTAssertEqual(try db.note(merged)?.parts,[part,part])
        try db.delete([merged])
        XCTAssertEqual(try db.usage().referencedBytes,0)
        XCTAssertEqual(try db.usage().retainedUnreferencedBytes,firstUsage.referencedBytes)
        XCTAssertNil(try db.merge([a.id,b.id]))
    }

    func testPaginationAndPartMutationsKeepSharedBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let parts = [NotePart(text:"One"),NotePart(text:"Two"),NotePart(text:"Three")]
        let date = Date(timeIntervalSinceReferenceDate:100)
        let notes = (0..<45).map { Note(title:"Clip \($0)",createdAt:date,parts:parts) }
        for note in notes { try db.insert(note) }
        let first = try db.page(limit:40)
        let second = try db.page(after:first.last,limit:40)
        XCTAssertEqual(first.count,40)
        XCTAssertEqual(second.count,5)
        XCTAssertEqual(Set((first+second).map(\.id)),Set(notes.map(\.id)))
        let id = notes[0].id
        XCTAssertTrue(try db.movePart(id,expectedGeneration:0,from:0,to:3))
        XCTAssertEqual(try db.note(id)?.parts,[parts[1],parts[2],parts[0]])
        XCTAssertFalse(try db.removePart(id,expectedGeneration:0,at:0))
        XCTAssertTrue(try db.removePart(id,expectedGeneration:1,at:0))
        XCTAssertTrue(try db.removePart(id,expectedGeneration:2,at:0))
        XCTAssertFalse(try db.removePart(id,expectedGeneration:3,at:0))
        XCTAssertEqual(try db.note(notes[1].id)?.parts,parts)
        XCTAssertEqual(try db.usage().referencedAssets,3)
    }
}
