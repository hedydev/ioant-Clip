import XCTest
@testable import ClipCore

final class ClipTimestampTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return value
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testRelativeBoundariesAndAbsoluteFormatting() {
        let now = date(2026, 11, 29, 19, 5)
        func value(_ age: TimeInterval) -> ClipTimestamp {
            ClipTimestamp.value(for: now.addingTimeInterval(-age), now: now, calendar: calendar)
        }
        XCTAssertEqual(value(0), .justNow)
        XCTAssertEqual(value(4.99), .justNow)
        XCTAssertEqual(value(5), .seconds(5))
        XCTAssertEqual(value(59.99), .seconds(59))
        XCTAssertEqual(value(60), .minutes(1))
        XCTAssertEqual(value(3599.99), .minutes(59))
        XCTAssertEqual(value(3600), .absolute("11-29 18:05"))
        XCTAssertEqual(value(-60), .absolute("11-29 19:06"))
        XCTAssertEqual(ClipTimestamp.value(for: date(2025, 12, 31, 9, 7), now: now, calendar: calendar), .absolute("2025-12-31 09:07"))
    }

    func testYearAndRefreshBoundaries() {
        let captured = date(2026, 12, 31, 23, 0)
        let midnight = date(2027, 1, 1, 0, 0)
        let start = captured.addingTimeInterval(58.5)
        let timeline = ClipTimestamp.refreshDates(for: captured, from: start, calendar: calendar)
        XCTAssertEqual(timeline.first, start)
        XCTAssertEqual(timeline.dropFirst().first, captured.addingTimeInterval(59))
        XCTAssertTrue(timeline.contains(midnight))
        XCTAssertEqual(ClipTimestamp.refreshDates(for: captured, from: midnight, calendar: calendar), [midnight])
        XCTAssertEqual(ClipTimestamp.value(for: captured, now: midnight, calendar: calendar), .absolute("2026-12-31 23:00"))
        XCTAssertEqual(ClipTimestamp.value(for: captured, now: midnight.addingTimeInterval(-1), calendar: calendar), .minutes(59))
    }
}
