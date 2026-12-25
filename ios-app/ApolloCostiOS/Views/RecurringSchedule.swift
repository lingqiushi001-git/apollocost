import ApolloCostCore
import SwiftUI

struct RecurringSchedule {
    enum Frequency: String, CaseIterable {
        case daily = "日", weekly = "周", monthly = "月"
    }

    enum QuickPreset: String, CaseIterable, Identifiable {
        case monthly = "每月"
        case quarterly = "每季"
        case semiannual = "半年"
        case yearly = "每年"

        var id: Self { self }
        var monthsInterval: Int {
            switch self {
            case .monthly: 1
            case .quarterly: 3
            case .semiannual: 6
            case .yearly: 12
            }
        }
    }

    let zoneID: String
    var frequency: Frequency = .daily
    var interval = 1
    var weekdays: Set<Int> = [1]
    var monthDays: Set<Int> = [1]
    var lastDay = false
    var start: Date
    var hasEnd: Bool
    var end: Date
    var unlimited: Bool
    var count: String

    init(plan: LedgerRecurringPlan?) {
        zoneID = plan?.timeZoneIdentifier ?? TimeZone.current.identifier
        start = plan?.startAt ?? Date()
        hasEnd = plan?.endDate != nil
        end = plan?.endDate ?? start
        unlimited = plan?.executionLimit == nil
        count = String(plan?.executionLimit ?? 12)
        switch plan?.effectiveRule ?? .daily(everyDays: 1) {
        case .daily(let days): interval = days
        case .weekly(let weeks, let selected):
            frequency = .weekly
            interval = weeks
            weekdays = Set(selected)
        case .monthly(let months, let selected, let includesLast):
            frequency = .monthly
            interval = months
            monthDays = Set(selected)
            lastDay = includesLast
        }
    }

    var rule: LedgerRecurringRule {
        switch frequency {
        case .daily: .daily(everyDays: interval)
        case .weekly: .weekly(everyWeeks: interval, isoWeekdays: weekdays.sorted())
        case .monthly: .monthly(everyMonths: interval, monthDays: monthDays.sorted(), includesLastDay: lastDay)
        }
    }

    mutating func applyPreset(_ preset: QuickPreset) {
        frequency = .monthly
        interval = preset.monthsInterval
        let day = Calendar.current.component(.day, from: start)
        monthDays = [min(31, max(1, day))]
        lastDay = false
    }

    func matchesPreset(_ preset: QuickPreset) -> Bool {
        frequency == .monthly && interval == preset.monthsInterval && monthDays.count == 1 && !lastDay
    }

    static let weekdayLabels = [1: "一", 2: "二", 3: "三", 4: "四", 5: "五", 6: "六", 7: "日"]

    static func describe(_ rule: LedgerRecurringRule) -> String {
        switch rule {
        case .daily(let days): return "每\(days)天"
        case .weekly(let weeks, let selected):
            return "每\(weeks)周 · 周" + selected.compactMap { weekdayLabels[$0] }.joined(separator: "、")
        case .monthly(let months, let selected, let last):
            let dates = selected.map { "\($0)日" } + (last ? ["最后一天"] : [])
            return "每\(months)个月 · " + dates.joined(separator: "、")
        }
    }

    static func date(_ date: Date, zoneID: String, includeTime: Bool = false) -> String {
        let zone = TimeZone(identifier: zoneID) ?? .current
        let style = Date.FormatStyle(date: .abbreviated, time: includeTime ? .shortened : .omitted,
                                     locale: Locale(identifier: "zh_CN"), calendar: Calendar(identifier: .gregorian), timeZone: zone)
        return date.formatted(style)
    }
}

struct RecurringScheduleView: View {
    @Environment(\.ledgerTheme) private var theme
    @Binding var schedule: RecurringSchedule

    var body: some View {
        LedgerForm {
            Section("快捷订阅周期") {
                HStack(spacing: 8) {
                    ForEach(RecurringSchedule.QuickPreset.allCases) { preset in
                        let selected = schedule.matchesPreset(preset)
                        Button {
                            schedule.applyPreset(preset)
                        } label: {
                            Text(preset.rawValue)
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? theme.accentForeground : theme.accentText)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(selected ? theme.accent : theme.soft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("重复规则") {
                StatisticsChoicePicker(title: "频率", selection: $schedule.frequency,
                                       choices: RecurringSchedule.Frequency.allCases) { "按" + $0.rawValue }
                Stepper("每 \(schedule.interval) \(schedule.frequency.rawValue)",
                        value: $schedule.interval, in: 1...LedgerRecurringDomain.maximumRuleInterval)
                HStack {
                    Text("输入间隔")
                    TextField("1–365", value: $schedule.interval, format: .number)
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
            }
            if schedule.frequency == .weekly {
                Section("每周执行日") {
                    chipGrid(values: [7, 1, 2, 3, 4, 5, 6], selected: schedule.weekdays, frequency: .weekly,
                             label: { "周" + (RecurringSchedule.weekdayLabels[$0] ?? "") })
                }
            }
            if schedule.frequency == .monthly {
                Section("每月执行日") {
                    chipGrid(values: Array(1...31), selected: schedule.monthDays, frequency: .monthly, label: { "\($0)" })
                    Toggle("最后一天", isOn: $schedule.lastDay)
                }
            }
            Section("起止与次数") {
                DatePicker("开始日期", selection: $schedule.start, displayedComponents: .date)
                Toggle("指定结束日期", isOn: $schedule.hasEnd)
                if schedule.hasEnd {
                    DatePicker("结束日期", selection: $schedule.end, displayedComponents: .date)
                }
                Toggle("不限次数", isOn: $schedule.unlimited)
                if !schedule.unlimited {
                    HStack {
                        Text("执行次数")
                        TextField("1–10000", text: $schedule.count).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                }
                LabeledContent("计划时区", value: schedule.zoneID)
            }
        }
        .environment(\.calendar, (try? LedgerRecurringDomain.calendar(timeZoneIdentifier: schedule.zoneID)) ?? .current)
        .environment(\.timeZone, TimeZone(identifier: schedule.zoneID) ?? .current)
        .navigationTitle("执行安排").navigationBarTitleDisplayMode(.inline)
    }

    private func chipGrid(values: [Int], selected: Set<Int>, frequency: RecurringSchedule.Frequency,
                          label: @escaping (Int) -> String) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 42))], spacing: 6) {
            ForEach(values, id: \.self) { value in
                let checked = schedule.frequency == frequency && selected.contains(value)
                Button {
                    schedule.frequency = frequency
                    switch frequency {
                    case .weekly:
                        if checked { schedule.weekdays.remove(value) } else { schedule.weekdays.insert(value) }
                    case .monthly:
                        if checked { schedule.monthDays.remove(value) } else { schedule.monthDays.insert(value) }
                    case .daily: break
                    }
                } label: {
                    Text(label(value)).font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(checked ? theme.accentForeground : theme.text)
                        .background(checked ? theme.accent : theme.background, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain).accessibilityAddTraits(checked ? .isSelected : [])
            }
        }.padding(.vertical, 4)
    }
}
