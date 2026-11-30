import XCTest
@testable import ClipCore

final class ClipCloudVerificationBatchTests: XCTestCase {
    private func ref(_ id: Int, _ bytes: Int64) -> ClipAssetReference {
        .init(sha256:String(format:"%064x",id),byteCount:bytes)
    }
    func testLimitsAndOversizeSingleton() {
        let refs = [ref(1,4),ref(2,4),ref(3,3),ref(4,12),ref(5,2),ref(6,2),ref(7,2)]
        let batches = ClipCloudVerificationBatch.plan(refs.reversed().map { $0 },maxCount:2,maxBytes:10)
        XCTAssertEqual(batches,[[refs[0],refs[1]],[refs[2]],[refs[3]],[refs[4],refs[5]],[refs[6]]])
        XCTAssertEqual(batches.flatMap { $0 },refs)
        XCTAssertTrue(ClipCloudVerificationBatch.plan([]).isEmpty)
    }
}
