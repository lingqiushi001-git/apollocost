import Foundation

/// Local Foundation zh_Hans_CN `B` ranges, bounded by matching source upper-edge
/// samples. Every source lower boundary has not been independently observed.
public enum LedgerFlexibleDayPeriod: Int, CaseIterable, Sendable {
    case dawn, earlyMorning, morning, noon, afternoon, evening
    public var title: String { ["凌晨", "早上", "上午", "中午", "下午", "晚上"][rawValue] }
    public var hours: ClosedRange<Int> {
        switch self {
        case .dawn: return 0...4
        case .earlyMorning: return 5...7
        case .morning: return 8...11
        case .noon: return 12...12
        case .afternoon: return 13...18
        case .evening: return 19...23
        }
    }
    public static func containing(hour: Int) -> Self? { allCases.first { $0.hours.contains(hour) } }
    public func clampedHour(_ currentHour: Int) -> Int { min(max(currentHour, hours.lowerBound), hours.upperBound) }
    public static func hour12(_ hour: Int) -> Int { hour % 12 == 0 ? 12 : hour % 12 }
}

public enum LedgerCalendarTwelveHourDisplay {
    /// Only the calendar chip uses `Bh:mm`; GU's global `ahh:mm` contract stays.
    public static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "Bh:mm"
        return formatter.string(from: date)
    }
}

extension LedgerPreciseTimelineSelection {
    var flexibleDayPeriod: LedgerFlexibleDayPeriod { LedgerFlexibleDayPeriod.containing(hour: hour) ?? .dawn }
    @discardableResult mutating func selectPeriod(_ raw: Int, expectedGeneration: UInt) -> Bool {
        guard let period = LedgerFlexibleDayPeriod(rawValue: raw) else { return false }
        return selectTime(hour: period.clampedHour(hour), minute: minute, expectedGeneration: expectedGeneration)
    }
}

/// Twelve-hour-only input revision cancels other wheel callbacks when a period
/// clamp changes the logical hour. The frozen 24-hour model remains unchanged.
public struct LedgerTwelveHourTimelineSelection: Equatable {
    private(set) var timeline: LedgerPreciseTimelineSelection
    public private(set) var generation: UInt = 0
    public init(date: Date, previewNow: Date, calendar: Calendar = .current) {
        timeline = LedgerPreciseTimelineSelection(date: date, previewNow: previewNow, calendar: calendar)
    }
    public var selectedDate: Date { timeline.selectedDate }
    public var selectedDayOffset: Int { timeline.selectedDayOffset }
    public var hour: Int { timeline.hour }
    public var minute: Int { timeline.minute }
    public var windowOffsets: [Int] { timeline.windowOffsets }
    public var flexibleDayPeriod: LedgerFlexibleDayPeriod { timeline.flexibleDayPeriod }
    public func labels() -> [Int: String] { timeline.labels() }
    @discardableResult public mutating func selectDay(_ offset: Int, expectedGeneration: UInt) -> Bool {
        guard generation == expectedGeneration else { return false }
        let before = timeline.generation
        guard timeline.selectDay(offset, expectedGeneration: before) else { return false }
        if timeline.generation != before { generation &+= 1 }
        return true
    }
    @discardableResult public mutating func selectTime(hour: Int, minute: Int, expectedGeneration: UInt) -> Bool {
        guard generation == expectedGeneration else { return false }
        let before = flexibleDayPeriod
        guard timeline.selectTime(hour: hour, minute: minute, expectedGeneration: timeline.generation) else { return false }
        if flexibleDayPeriod != before { generation &+= 1 }
        return true
    }
    @discardableResult public mutating func selectPeriod(_ raw: Int, expectedGeneration: UInt) -> Bool {
        guard generation == expectedGeneration, let target = LedgerFlexibleDayPeriod(rawValue: raw) else { return false }
        return selectTime(hour: target.clampedHour(hour), minute: minute, expectedGeneration: expectedGeneration)
    }
    public mutating func returnToToday(_ now: Date) { timeline.returnToToday(now); generation &+= 1 }
}

public enum LedgerTwelveHourTextInput {
    public enum Result: Equatable {
        case accepted(hour24: Int, minute: Int)
        case incomplete
        case unsupported
    }
    /// Numeric input keeps the half-day captured at focus, not one of the six
    /// flexible labels. Hour-field 13 -> 3 is the observed segmented fallback;
    /// other invalid hour fields are retained/rejected rather than guessed away.
    public static func parse(_ raw: String, isPMAtFocus: Bool) -> Result {
        var input = raw
        if let prefix = LedgerFlexibleDayPeriod.allCases.first(where: { input.hasPrefix($0.title) }) {
            guard (prefix.hours.lowerBound >= 12) == isPMAtFocus else { return .unsupported }
            input.removeFirst(prefix.title.count)
        }
        let pieces = input.split(separator: ":", omittingEmptySubsequences: false)
        let hourText: String, minuteText: String
        if pieces.count == 2, (1...2).contains(pieces[0].utf8.count), pieces[1].utf8.count == 2 {
            hourText = String(pieces[0]); minuteText = String(pieces[1])
        } else if pieces.count == 1, input.utf8.count == 4 {
            hourText = String(input.prefix(2)); minuteText = String(input.suffix(2))
        } else if input.isEmpty || (input.utf8.count < 4 && input.utf8.allSatisfy({ (48...57).contains($0) }))
                    || (pieces.count == 2 && input.utf8.count < 5 && input.utf8.allSatisfy({ (48...58).contains($0) })) {
            return .incomplete
        } else { return .unsupported }
        guard (hourText + minuteText).utf8.allSatisfy({ (48...57).contains($0) }),
              var hour = Int(hourText), let minute = Int(minuteText), (0...59).contains(minute) else { return .unsupported }
        if hour == 13 { hour = 3 }
        guard (1...12).contains(hour) else { return .unsupported }
        return .accepted(hour24: (hour % 12) + (isPMAtFocus ? 12 : 0), minute: minute)
    }
}
