import XCTest
@testable import ClipCore
final class TagTests: XCTestCase {
    func testLegacyLibraryAndSharedColors() throws {
        let data = Data(#"{"notes":[{"id":"00000000-0000-0000-0000-000000000001","title":"old","createdAt":0,"tags":["Work"],"parts":[{"text":"legacy"}]}]}"#.utf8)
        var library = try JSONDecoder().decode(NoteLibrary.self, from: data)
        XCTAssertEqual(library.color(for: "Work"), .gray)
        library.setColor(.blue, for: " work ")
        XCTAssertEqual(library.color(for: "WORK"), .blue)
        XCTAssertEqual(try JSONDecoder().decode(NoteLibrary.self, from: JSONEncoder().encode(library)), library)
        XCTAssertEqual(library.notes.first?.parts.first?.text, "legacy")
    }
    func testDefaultUntaggedSuggestionsAndFilter() throws {
        var library = NoteLibrary()
        let id = try XCTUnwrap(library.add(.init(text: "Monthly listeners", sourceURL: "https://open.spotify.com/artist/123")))
        let note = try XCTUnwrap(library.notes.first)
        XCTAssertTrue(note.tags.isEmpty)
        XCTAssertEqual(TagSuggestions.forNote(note), ["Music"])
        XCTAssertEqual(library.filtered(query: "", filter: .untagged).count, 1)
        library.update(id, title: note.title, tags: ["Music","music"])
        library.setColor(.green, for: "Music")
        XCTAssertEqual(library.allTags, ["Music"])
        XCTAssertEqual(library.filtered(query: "listeners", filter: .tag("music")).count, 1)
        XCTAssertTrue(library.filtered(query: "", filter: .untagged).isEmpty)
        XCTAssertTrue(TagSuggestions.forNote(library.notes[0]).isEmpty)
    }
    func testNoFalseDomainAndExistingTag() {
        let note = Note(title: "SoWhat project", parts: [.init(text: "项目概览", sourceURL: "https://spotify.com.example.test")])
        XCTAssertEqual(TagSuggestions.forNote(note, existingTags: ["SoWhat"]), ["Development", "SoWhat"])
        XCTAssertTrue(TagSuggestions.forNote(Note(title: "hello", parts: [.init(text: "hello")])).isEmpty)
    }
    func testBroadRecommendationsAndDistinctPalette() {
        let names = TagSuggestions.categoryNames
        XCTAssertEqual(Set(names.map(TagColor.key)).count,names.count)
        XCTAssertEqual(Set(names.map { TagSuggestions.color(for:$0) }).count,names.count)
        let note=Note(title:"SwiftUI video tutorial",parts:[.init(text:"unit test",sourceURL:"https://www.youtube.com/watch?v=example")])
        let result=TagSuggestions.forNote(note)
        XCTAssertTrue(result.contains("Video"))
        XCTAssertTrue(result.contains("Development"))
        XCTAssertEqual(result.count,Set(result.map(TagColor.key)).count)
        XCTAssertFalse(TagSuggestions.forNote(note,dismissed:["video"]).contains("Video"))
        XCTAssertEqual(TagSuggestions.forNote(Note(title:"hello",parts:[.init(text:"hello",sourceURL:"https://amazon.com.example.org")])),[])
    }

    func testSearchAndUnclassifiedWebCapture() {
        let bing=Note(title:"Search - Microsoft Bing",parts:[.init(text:"Images Videos Maps News",sourceURL:"https://www.bing.com/",captureMode:"page")])
        XCTAssertTrue(TagSuggestions.forNote(bing).contains("Search"))
        XCTAssertTrue(TagSuggestions.forNote(bing,dismissed:["search"]).isEmpty)
        let google=Note(title:"Search",parts:[.init(text:"Results",sourceURL:"https://www.google.com.sg/search?q=test",captureMode:"page")])
        XCTAssertTrue(TagSuggestions.forNote(google).contains("Search"))
        let docs=Note(title:"Document",parts:[.init(text:"A document",sourceURL:"https://docs.google.com/document/d/example",captureMode:"page")])
        XCTAssertEqual(TagSuggestions.forNote(docs),["Documents"])
        let unknown=Note(title:"Example",parts:[.init(text:"Unclassified content",sourceURL:"https://example.org/",captureMode:"page")])
        XCTAssertEqual(TagSuggestions.forNote(unknown),["Web"])
        XCTAssertTrue(TagSuggestions.forNote(unknown,dismissed:["web"]).isEmpty)
        let tagged=Note(title:"Example",tags:["Custom"],parts:unknown.parts)
        XCTAssertTrue(TagSuggestions.forNote(tagged).isEmpty)
    }

    func testDismissalsSurviveReopenAndUnassignWithoutChangingOtherClips() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let first=Note(title:"Music",parts:[.init(text:"playlist",sourceURL:"https://open.spotify.com/artist/123")])
        let second=Note(title:"Second",parts:[.init(text:"playlist")])
        do {
            let db=try ClipLocalRepository(root:root)
            try db.insert(first); try db.insert(second)
            XCTAssertTrue(try db.dismissTagSuggestion("Music",for:first.id))
            XCTAssertFalse(try db.acceptTagSuggestion("Music",for:first.id,color:.pink))
            XCTAssertTrue(try db.tagDefinitions().isEmpty)
            XCTAssertTrue(try db.acceptTagSuggestion("Music",for:second.id,color:.pink))
            XCTAssertEqual(try db.colors()["music"],.pink)
            let record=try XCTUnwrap(db.record(second.id))
            XCTAssertTrue(try db.edit(second.id,expectedGeneration:record.generation,title:second.title,tags:[],marker:nil,existingTagsOnly:true))
        }
        let db=try ClipLocalRepository(root:root)
        XCTAssertEqual(try db.dismissedSuggestions(for:first.id),["music"])
        XCTAssertEqual(try db.dismissedSuggestions(for:second.id),["music"])
        XCTAssertTrue(TagSuggestions.forNote(first,dismissed:try db.dismissedSuggestions(for:first.id)).isEmpty)
        XCTAssertEqual(try db.note(second.id)?.parts,second.parts)
        let third=Note(title:"Third",parts:[.init(text:"playlist")])
        try db.insert(third)
        XCTAssertTrue(try db.acceptTagSuggestion("Music",for:third.id,color:.blue))
        XCTAssertEqual(try db.colors()["music"],.pink)
    }

    func testMergeRetainsGlobalTagColor() throws {
        var library = NoteLibrary()
        let a = try XCTUnwrap(library.add(.init(text: "a")))
        let b = try XCTUnwrap(library.add(.init(text: "b")))
        library.update(a, title: "a", tags: ["Work"])
        library.setColor(.orange, for: "work")
        let merged = try XCTUnwrap(library.merge([a,b]))
        XCTAssertEqual(library.notes.first(where: { $0.id == merged })?.tags, ["Work"])
        XCTAssertEqual(library.color(for: "Work"), .orange)
    }
}
