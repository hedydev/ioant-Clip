import Foundation
import XCTest
@testable import ClipCore
final class CloudAccountHistoryTests: XCTestCase {
    func testScopedHistoryAndUsage() throws {
        let a = SyncAccount(provider:"icloud",namespace:"Development",accountID:"fixture-a")
        let b = SyncAccount(provider:"icloud",namespace:"Development",accountID:"fixture-b")
        let prod = SyncAccount(provider:"icloud",namespace:"Production",accountID:"fixture-a")
        var history = CloudAccountHistory()
        history.remember(a); history.rename(a,alias:"Personal")
        history.recordUsage(a,bytes:123,count:3)
        history.remember(b); history.rename(b,alias:"Work")
        history.remember(a)
        XCTAssertEqual(history.entries.count,2)
        XCTAssertEqual(history.entries.first?.alias,"Personal")
        XCTAssertEqual(history.entries.first?.estimatedBytes,123)
        XCTAssertEqual(history.entries.first?.clipCount,3)
        XCTAssertNotEqual(CloudAccountHistory.key(a),CloudAccountHistory.key(prod))
        XCTAssertNotEqual(CloudAccountHistory.key(a),CloudAccountHistory.key(b))
        let data = try JSONEncoder().encode(history)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("fixture-a"))
        XCTAssertEqual(try JSONDecoder().decode(CloudAccountHistory.self,from:data),history)
    }
}
