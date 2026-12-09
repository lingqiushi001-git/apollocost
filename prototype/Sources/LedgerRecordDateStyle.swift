import Foundation

/// Presentation only. The optional default follows this Mac process's source
/// availability inference; explicit source values remain calendar=0/timeline=1.
public enum LedgerRecordDateStyle: Int, CaseIterable, Sendable {
    case timeline = 1
    case calendar = 0

    public static func resolved(_ stored: Int?) -> Self {
        Self(rawValue: stored ?? 0) ?? .calendar
    }

    public static func acceptsStoredValue(_ stored: Int?) -> Bool {
        stored == nil || stored == 0 || stored == 1
    }

    public var title: String {
        self == .timeline ? "时间轴样式" : "日历样式"
    }
}

public enum RecordDatePanelStyle: CaseIterable, Identifiable {
    case calendar, dateWheel, preciseTimeline, flexibleTimeline

    public var id: Self { self }

    public init(preferences: LedgerLocalPreferenceSnapshot.RecordValues) {
        if LedgerRecordDateStyle.resolved(preferences.recordTimeSelectionStyle) == .calendar {
            self = .calendar
        } else if !preferences.preciseTime {
            self = .dateWheel
        } else {
            self = (preferences.uses24HourTime ?? true) ? .preciseTimeline : .flexibleTimeline
        }
    }

    public func apply(to preferences: inout LedgerLocalPreferenceSnapshot.RecordValues) {
        preferences.recordTimeSelectionStyle = (self == .calendar ? LedgerRecordDateStyle.calendar : .timeline).rawValue
        switch self {
        case .calendar: break
        case .dateWheel: preferences.preciseTime = false
        case .preciseTimeline, .flexibleTimeline:
            preferences.preciseTime = true
            preferences.uses24HourTime = self == .preciseTimeline
        }
    }

}

/// Pure date rendering and draft-selection policy. No ledger or preference I/O.
public enum LedgerCalendarDateSelection {
    public static func monthStart(containing date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    /// Source reference uses Monday first and leaves adjacent months blank.
    /// Six rows match the captured November reference; other-month geometry is
    /// still a local candidate until paired with additional source references.
    public static func days(in month: Date, calendar: Calendar = .current) -> [Date?] {
        let start = monthStart(containing: month, calendar: calendar)
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        return (0..<42).map { index in
            let dayOffset = index - offset
            guard dayOffset >= 0, dayOffset < count else { return nil }
            return calendar.date(byAdding: .day, value: dayOffset, to: start)
        }
    }

    public static func movedMonth(_ offset: Int, from month: Date, calendar: Calendar = .current) -> Date {
        let start = monthStart(containing: month, calendar: calendar)
        return calendar.date(byAdding: .month, value: offset, to: start) ?? start
    }

    public static func month(year: Int, month: Int, fallback: Date, calendar: Calendar = .current) -> Date {
        guard (1...12).contains(month) else { return fallback }
        var components = calendar.dateComponents([.era], from: fallback)
        components.year = year
        components.month = month
        components.day = 1
        return calendar.date(from: components) ?? fallback
    }

    /// Source-captured direct entry accepts 1234 as 12:34. Other formatting is a
    /// bounded local policy; no displayed clock string is parsed into a ledger.
    public static func hourAndMinute(from input: String) -> (hour: Int, minute: Int)? {
        let pieces = input.split(separator: ":", omittingEmptySubsequences: false)
        let hourText: String
        let minuteText: String
        if pieces.count == 2, (1...2).contains(pieces[0].utf8.count), pieces[1].utf8.count == 2 {
            hourText = String(pieces[0]); minuteText = String(pieces[1])
        } else if pieces.count == 1, input.utf8.count == 4 {
            hourText = String(input.prefix(2)); minuteText = String(input.suffix(2))
        } else { return nil }
        guard (hourText + minuteText).utf8.allSatisfy({ (48...57).contains($0) }),
              let hour = Int(hourText), let minute = Int(minuteText),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }

    public static func settingTime(hour: Int, minute: Int, on selected: Date, calendar: Calendar = .current) -> Date {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return selected }
        if calendar.component(.hour, from: selected) == hour,
           calendar.component(.minute, from: selected) == minute { return selected }
        var components = calendar.dateComponents([.era, .year, .month, .day, .second, .nanosecond], from: selected)
        components.hour = hour; components.minute = minute
        return calendar.date(from: components) ?? selected
    }

    /// Local safety policy: select a calendar day while retaining the original
    /// draft's time. Source non-separated confirmation returns UIDatePicker.date;
    /// its internal time preservation is not proven by the static call chain.
    public static func selecting(day: Date, preservingTimeOf original: Date, calendar: Calendar = .current) -> Date {
        // Retain the exact instant for an unchanged day, including the second
        // occurrence of a local time during a DST fall-back overlap.
        if calendar.isDate(day, inSameDayAs: original) { return original }
        var result = calendar.dateComponents([.era, .year, .month, .day], from: day)
        let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: original)
        result.hour = time.hour
        result.minute = time.minute
        result.second = time.second
        result.nanosecond = time.nanosecond
        // Foundation resolves local DST gaps; never change the stored time zone.
        return calendar.date(from: result) ?? original
    }
}
