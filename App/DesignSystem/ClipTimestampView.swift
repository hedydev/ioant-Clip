import SwiftUI

/// Finite per-row timeline; old items do not wake every second or minute.
struct ClipTimestampView: View {
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    let date: Date

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = timeZone
        return value
    }

    var body: some View {
        TimelineView(ClipTimestampSchedule(date: date, calendar: calendar)) { context in
            label(ClipTimestamp.value(for: date, now: context.date, calendar: calendar))
        }
        .lineLimit(1)
        .monospacedDigit()
    }

    private func label(_ value: ClipTimestamp) -> Text {
        switch value {
        case .justNow: return Text("library.time.justNow")
        case .seconds(let count):
            return Text(verbatim: relative(DateComponents(second: -count)))
        case .minutes(let count):
            return Text(verbatim: relative(DateComponents(minute: -count)))
        case .absolute(let date): return Text(verbatim: date)
        }
    }

    private func relative(_ components: DateComponents) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(from: components)
    }
}

private struct ClipTimestampSchedule: TimelineSchedule {
    let date: Date
    let calendar: Calendar

    func entries(from startDate: Date, mode: Mode) -> [Date] {
        ClipTimestamp.refreshDates(for: date, from: startDate, calendar: calendar)
    }
}
