import Foundation

/// Bounded local UI data, never ledger storage. Source AX indices near 5000 are
/// not reproduced: only 367 labels are held, with an adaptive absolute-day window.
public struct LedgerPreciseTimelineSelection: Equatable {
    static let radius = 183
    static let recenterMargin = 32
    let calendar: Calendar
    let originDay: Date
    public private(set) var selectedDate: Date
    private(set) var timeReferenceDate: Date
    private(set) var today: Date
    private(set) var windowCenter = 0
    public private(set) var generation: UInt = 0

    public init(date: Date, previewNow: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        originDay = calendar.startOfDay(for: date)
        selectedDate = date
        timeReferenceDate = date
        today = previewNow
    }
    public var selectedDayOffset: Int {
        calendar.dateComponents([.day], from: originDay, to: calendar.startOfDay(for: selectedDate)).day ?? 0
    }
    public var hour: Int { calendar.component(.hour, from: selectedDate) }
    public var minute: Int { calendar.component(.minute, from: selectedDate) }
    public var windowOffsets: [Int] {
        let lower = windowCenter.subtractingReportingOverflow(Self.radius)
        let upper = windowCenter.addingReportingOverflow(Self.radius)
        guard !lower.overflow, !upper.overflow else { return [selectedDayOffset] }
        return Array(lower.partialValue...upper.partialValue)
    }
    func day(at offset: Int) -> Date? { calendar.date(byAdding: .day, value: offset, to: originDay) }
    func label(for offset: Int) -> String {
        guard let date = day(at: offset) else { return "—" }
        if calendar.isDate(date, inSameDayAs: today) { return "今天" }
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][max(0, min(6, (c.weekday ?? 1) - 1))]
        if c.year != calendar.component(.year, from: today) {
            // Local disambiguation for other years; source shape not paired.
            return "\(c.year ?? 0)/\(c.month ?? 0)/\(c.day ?? 0) 周\(weekday)"
        }
        return "\(c.month ?? 0)月\(c.day ?? 0)日 周\(weekday)"
    }
    public func labels() -> [Int: String] { Dictionary(uniqueKeysWithValues: windowOffsets.map { ($0, label(for: $0)) }) }

    @discardableResult public mutating func selectDay(_ offset: Int, expectedGeneration: UInt) -> Bool {
        guard expectedGeneration == generation, windowOffsets.contains(offset), let nextDay = day(at: offset) else { return false }
        selectedDate = LedgerCalendarDateSelection.selecting(day: nextDay, preservingTimeOf: timeReferenceDate, calendar: calendar)
        if offset < windowCenter - Self.radius + Self.recenterMargin || offset > windowCenter + Self.radius - Self.recenterMargin {
            windowCenter = offset
            generation &+= 1
        }
        return true
    }
    @discardableResult public mutating func selectTime(hour: Int, minute: Int, expectedGeneration: UInt) -> Bool {
        guard expectedGeneration == generation, (0...23).contains(hour), (0...59).contains(minute) else { return false }
        let next = LedgerCalendarDateSelection.settingTime(hour: hour, minute: minute, on: selectedDate, calendar: calendar)
        if next != selectedDate { selectedDate = next; timeReferenceDate = next }
        return true
    }
    public mutating func returnToToday(_ previewNow: Date) {
        selectedDate = previewNow
        timeReferenceDate = previewNow
        today = previewNow
        windowCenter = selectedDayOffset
        generation &+= 1
    }
}
