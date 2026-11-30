import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudShardsTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")

    func testLargeLibraryRoundTripAndSingleEntryChangeTouchesOnePage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        var entries: [UUID:ClipCloudEntry] = [:]
        var inventory: [String:ClipAssetReference] = [:]
        for i in 0..<160 {
            let id = try XCTUnwrap(UUID(uuidString:String(format:"%x0000000-0000-4000-8000-%012x",i % 16,i)))
            let note = Note(id:id,title:String(repeating:"x",count:4096),parts:[.init(text:"shared")])
            try db.insert(note)
            let payload = ClipCloudPayload(record:try XCTUnwrap(db.record(id)))
            entries[id] = .init(id:id,version:UUID(),disposition:.synchronized,payload:payload)
            for ref in payload.assets { inventory[ref.sha256] = ref }
        }
        let original = ClipCloudV2Control(manifest:.init(account:account,generation:UUID(),entries:entries,inventory:inventory),pending:nil)
        XCTAssertThrowsError(try ClipCloudV2Wire.encode(original))
        let layout = try ClipCloudShards.layout(original)
        XCTAssertEqual(layout.pages.count,17)
        XCTAssertLessThan(layout.rootBytes.count,8192)
        XCTAssertEqual(try ClipCloudShards.assemble(root:layout.root,pages:layout.pages,account:account),original)
        XCTAssertEqual(try ClipCloudShards.layout(original).pages,layout.pages)
        let first = try XCTUnwrap(entries.values.first)
        entries[first.id] = .init(id:first.id,version:UUID(),disposition:.synchronized,payload:first.payload)
        let updated = ClipCloudV2Control(manifest:.init(account:account,generation:UUID(),entries:entries,inventory:inventory),pending:nil)
        let next = try ClipCloudShards.layout(updated)
        XCTAssertEqual(Set(ClipCloudShards.changedPages(prior:layout,next:next).keys),[ClipCloudShards.entryPage(first.id)])
        XCTAssertTrue(ClipCloudShards.removedPages(prior:layout,next:next).isEmpty)
        try ClipCloudShards.validateMutation(prior:layout,next:next)
        var corrupt = layout.pages
        let name = try XCTUnwrap(corrupt.keys.first)
        corrupt[name] = Data(repeating:0,count:corrupt[name]!.count)
        XCTAssertThrowsError(try ClipCloudShards.assemble(root:layout.root,pages:corrupt,account:account))
        corrupt.removeValue(forKey:name)
        XCTAssertThrowsError(try ClipCloudShards.assemble(root:layout.root,pages:corrupt,account:account))
        XCTAssertThrowsError(try ClipCloudShards.assemble(root:layout.root,pages:layout.pages,
            account:.init(provider:"icloud",namespace:"test:v2",accountID:"two")))
    }

    func testCleanupDropsOnlyEmptyInventoryPage() throws {
        let ref = ClipAssetReference(sha256:String(repeating:"a",count:64),byteCount:12)
        let before = ClipCloudV2Control(manifest:.init(account:account,generation:UUID(),inventory:[ref.sha256:ref]),pending:nil)
        let prior = try ClipCloudShards.layout(before)
        let preview = try ClipCloudMaintenance.preview(before,account:account)
        let after = try ClipCloudMaintenance.remove(before,confirmed:preview,account:account)
        let next = try ClipCloudShards.layout(after)
        XCTAssertEqual(ClipCloudShards.removedPages(prior:prior,next:next),["a-a"])
        XCTAssertTrue(ClipCloudShards.changedPages(prior:prior,next:next).isEmpty)
        try ClipCloudShards.validateMutation(prior:prior,next:next,companionRecords:1)
        XCTAssertEqual(try ClipCloudShards.assemble(root:next.root,pages:next.pages,account:account),after)
    }
}
