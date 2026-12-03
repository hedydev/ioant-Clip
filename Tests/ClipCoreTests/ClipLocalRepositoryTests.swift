import Foundation
import XCTest
@testable import ClipCore

final class ClipLocalRepositoryTests: XCTestCase {
    func testIndependentTagCatalogAndGlobalChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        XCTAssertTrue(try db.createTag(name:"Design",color:.purple))
        XCTAssertFalse(try db.createTag(name:" design ",color:.red))
        XCTAssertEqual(try db.metadata().tagCounts,["Design":0])
        let a = Note(title:"A",tags:["Design"],parts:[.init(text:"keep a")])
        let b = Note(title:"B",tags:["design"],parts:[.init(text:"keep b")])
        try db.insert(a); try db.insert(b)
        let original = try XCTUnwrap(db.tagDefinitions().first)
        XCTAssertEqual(original.clipCount,2)
        XCTAssertTrue(try db.updateTag(original,name:"Research",color:.teal))
        let renamed = try XCTUnwrap(db.tagDefinitions().first)
        XCTAssertEqual(renamed.id,original.id)
        XCTAssertEqual(renamed.color,.teal)
        XCTAssertEqual(try db.note(a.id)?.tags,["Research"])
        XCTAssertEqual(try db.note(b.id)?.tags,["Research"])
        XCTAssertFalse(try db.edit(a.id,expectedGeneration:0,title:"Stale",tags:["Design"],marker:nil,existingTagsOnly:true))
        XCTAssertFalse(try db.deleteTag(original))
        XCTAssertTrue(try db.deleteTag(renamed))
        XCTAssertEqual(try db.note(a.id)?.parts,a.parts)
        XCTAssertEqual(try db.note(b.id)?.parts,b.parts)
        XCTAssertEqual(try db.note(a.id)?.tags,[])
        XCTAssertFalse(try db.appendTag("Research",to:a.id,existingOnly:true))
        XCTAssertTrue(try db.createTag(name:"Unused",color:.blue))
        let worker = try ClipLocalRepository(root:root,create:false)
        XCTAssertEqual(try worker.metadata().tagCounts,["Unused":0])
        XCTAssertTrue(try worker.appendTag("Unused",to:a.id,existingOnly:true))
        try worker.delete([a.id])
        XCTAssertEqual(try db.metadata().tagCounts,["Unused":0])
    }

    func testExclusiveCleanupPreservesSharedAssetsAndRetries() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let shared = NotePart(text:"shared",image:Data(repeating:21,count:8192))
        let unique = NotePart(text:"unique",image:Data(repeating:22,count:4096))
        let a = Note(title:"A",parts:[shared,unique])
        let b = Note(title:"B",parts:[shared])
        var retained: Int64 = 0
        do {
            let db = try ClipLocalRepository(root:root)
            try db.insert(a)
            try db.insert(b)
            try db.delete([a.id])
            retained = try db.usage().retainedUnreferencedBytes
            XCTAssertGreaterThan(retained,0)
            XCTAssertThrowsError(try ClipLocalRepository.reclaimUnusedAssets(root:root))
            XCTAssertEqual(try db.note(b.id),b)
        }
        let result = try ClipLocalRepository.reclaimUnusedAssets(root:root)
        XCTAssertEqual(result.removedBytes,retained)
        XCTAssertEqual(result.removedAssets,2)
        XCTAssertEqual(try ClipLocalRepository.reclaimUnusedAssets(root:root).removedAssets,0)
        let db = try ClipLocalRepository(root:root,create:false)
        XCTAssertEqual(try db.usage().retainedUnreferencedBytes,0)
        XCTAssertEqual(try db.note(b.id),b)
    }

    func testMovieReferencesAndMetadataWithoutReadingPayloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        XCTAssertThrowsError(try ClipLocalRepository(root:root,create:false))
        let db = try ClipLocalRepository(root:root)
        let input = root.appendingPathComponent("source.mp4")
        let bytes = Data(repeating: 7,count: 700_000)
        try bytes.write(to:input)
        let ref = MediaFileReference(id:UUID(),kind:.movie,byteCount:Int64(bytes.count))
        let a = Note(title:"Movie",tags:["Shared"],parts:[.init(mediaFile:ref)])
        let b = Note(title:"Target",parts:[.init(text:"body")])
        try db.insert(a,mediaFiles:[0:input])
        try db.insert(b)
        let worker = try ClipLocalRepository(root:root,create:false)
        let restored = try XCTUnwrap(worker.note(a.id)?.parts.first?.mediaFile)
        XCTAssertEqual(restored.id,ref.id)
        XCTAssertEqual(try db.assets.data(for:XCTUnwrap(restored.asset)),bytes)
        XCTAssertTrue(try worker.insertParts(from:a.id,into:b.id,expectedGeneration:0,at:1))
        XCTAssertFalse(try db.insertParts(from:a.id,into:b.id,expectedGeneration:0,at:0))
        XCTAssertEqual(try db.note(b.id)?.parts.last?.mediaFile,restored)
        XCTAssertTrue(try worker.appendTag("Other",to:b.id))
        XCTAssertEqual(try db.metadata().tagCounts,["Shared":2,"Other":1])
        XCTAssertEqual(try db.readPage(filter:.tag("Shared")).total,2)
        XCTAssertTrue(try db.matchesFilter(.tag("Other"),note:b.id))
        try db.delete([a.id])
        XCTAssertEqual(try db.assets.data(for:XCTUnwrap(restored.asset)),bytes)
    }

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
