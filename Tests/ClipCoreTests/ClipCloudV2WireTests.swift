import Foundation
import XCTest
@testable import ClipCore

final class ClipCloudV2WireTests: XCTestCase {
    private let account = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"one")
    private let other = SyncAccount(provider:"icloud",namespace:"test:v2",accountID:"two")

    func testBoundedControlAndOperationRecords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let note = Note(title:"Local",parts:[.init(text:"body")])
        try db.insert(note)
        let intent = try db.enqueueCloudPublish(account:account,clipID:note.id,expectedGeneration:0,expectedVersion:nil)
        let blank = ClipCloudManifest(account:account,generation:UUID())
        let plan = try intent.plan(in:blank)
        let state = ClipCloudV2Control(manifest:blank,pending:.init(intent:intent,staged:plan.uploads))
        try state.validate(account:account)
        XCTAssertEqual(try ClipCloudV2Wire.decode(ClipCloudV2Control.self,from:ClipCloudV2Wire.encode(state)),state)
        XCTAssertThrowsError(try state.validate(account:other))
        let invalid = ClipCloudV2Control(manifest:blank,pending:.init(intent:intent,
            staged:[.init(sha256:String(repeating:"a",count:64),byteCount:1)]))
        XCTAssertThrowsError(try invalid.validate(account:account))
        let proof = ClipCloudManifest(account:account,generation:UUID(),entries:[note.id:plan.entry],
            inventory:Dictionary(uniqueKeysWithValues:plan.uploads.map { ($0.sha256,$0) }))
        let operation = ClipCloudV2Operation(account:account,id:intent.id,status:.committed,proof:proof)
        try operation.validate(account:account,id:intent.id)
        XCTAssertThrowsError(try operation.validate(account:account,id:UUID()))
        XCTAssertThrowsError(try ClipCloudV2Operation(account:account,id:intent.id,status:.fenced,proof:proof)
            .validate(account:account,id:intent.id))
        XCTAssertThrowsError(try ClipCloudV2Wire.encode(String(repeating:"x",count:ClipCloudV2Wire.maxMetadataBytes))) {
            XCTAssertEqual($0 as? ClipCloudV2Wire.Error,.metadataLimit)
        }
        XCTAssertThrowsError(try ClipCloudV2Wire.decode(String.self,from:Data(count:ClipCloudV2Wire.maxMetadataBytes+1)))
    }

    func testVerifiedDownloadNeverPublishesWrongBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let source = ClipAssetStore(root:root.appendingPathComponent("source"))
        let target = ClipAssetStore(root:root.appendingPathComponent("target"))
        let expected = try source.put(Data(repeating:4,count:8192))
        let wrong = try source.put(Data(repeating:5,count:8192))
        XCTAssertThrowsError(try target.putVerifiedFile(source.file(for:wrong),expected:expected))
        XCTAssertThrowsError(try target.file(for:expected))
        XCTAssertThrowsError(try target.file(for:wrong))
        try target.putVerifiedFile(source.file(for:expected),expected:expected)
        XCTAssertEqual(try target.data(for:expected),try source.data(for:expected))
    }
}
