import Foundation

/// Display-only policy. Stored dates and their sorting never change.
public enum ClipTimestamp: Equatable, Sendable {
    case justNow
    case seconds(Int)
    case minutes(Int)
    case absolute(String)

    public static func value(for date: Date, now: Date, calendar: Calendar) -> Self {
        let age = now.timeIntervalSince(date)
        if age >= 0 && age < 5 { return .justNow }
        if age >= 5 && age < 60 { return .seconds(Int(age)) }
        if age >= 60 && age < 3600 { return .minutes(Int(age / 60)) }

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let time = String(format: "%02d-%02d %02d:%02d", components.month ?? 0,
                          components.day ?? 0, components.hour ?? 0, components.minute ?? 0)
        if components.year == calendar.component(.year, from: now) { return .absolute(time) }
        return .absolute(String(format: "%04d-", components.year ?? 0) + time)
    }

    /// Schedule only moments that can change the displayed value. A static
    /// old clip has no repeating timer; a recent one stops at one hour.
    public static func refreshDates(for date: Date, from start: Date, calendar: Calendar) -> [Date] {
        var result = [start]
        if date > start { result.append(date) }
        for second in 5...59 {
            let boundary = date.addingTimeInterval(Double(second))
            if boundary > start { result.append(boundary) }
        }
        for minute in 1...60 {
            let boundary = date.addingTimeInterval(Double(minute * 60))
            if boundary > start { result.append(boundary) }
        }
        if let year = calendar.dateInterval(of: .year, for: date) {
            if year.start > start { result.append(year.start) }
            if year.end > start { result.append(year.end) }
        }
        return Array(Set(result)).sorted()
    }
}
