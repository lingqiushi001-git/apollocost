import ApolloCostCore
import SwiftUI
import UIKit

extension RecordDatePanelStyle {
    func title(locale: Locale) -> String {
        switch self {
        case .calendar: ledgerLocalized(locale, "月历", "Calendar")
        case .dateWheel: ledgerLocalized(locale, "日期滚轮", "Date wheels")
        case .preciseTimeline: ledgerLocalized(locale, "24 小时精确时间轴", "24-hour timeline")
        case .flexibleTimeline: ledgerLocalized(locale, "12 小时灵活时间轴", "12-hour timeline")
        }
    }
}

struct RecordDatePanels: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @Binding private var date: Date
    @State private var configuration: Configuration
    @State private var pending: Date
    @State private var validTime = true

    private struct Configuration {
        let style: RecordDatePanelStyle
        let uses24Hours: Bool
        let calendar: Calendar
        let now: Date
    }

    init(date: Binding<Date>, preferences: LedgerLocalPreferenceSnapshot.RecordValues,
         calendar: Calendar = .current, now: Date = .now) {
        _date = date
        _pending = State(initialValue: date.wrappedValue)
        _configuration = State(initialValue: Configuration(style: .init(preferences: preferences),
            uses24Hours: preferences.uses24HourTime ?? true, calendar: calendar, now: now))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    switch configuration.style {
                    case .calendar:
                        RecordCalendarPanel(date: $pending, validTime: $validTime, calendar: configuration.calendar,
                                            uses24Hours: configuration.uses24Hours, now: configuration.now)
                    case .dateWheel:
                        RecordDateWheelPanel(date: $pending, calendar: configuration.calendar, uses24Hours: configuration.uses24Hours)
                    case .preciseTimeline, .flexibleTimeline:
                        RecordTimelineWheels(date: $pending, calendar: configuration.calendar, now: configuration.now,
                                             uses24Hours: configuration.style == .preciseTimeline)
                    }
                }
                .frame(maxWidth: 480)
                .padding(14)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(configuration.style.title(locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ledgerLocalized(locale, "取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ledgerLocalized(locale, "完成", "Done")) {
                        date = pending
                        dismiss()
                    }.disabled(!validTime)
                }
            }
        }
    }
}

private struct RecordCalendarPanel: View {
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicType
    @FocusState private var editingTime: Bool
    @Binding var date: Date
    @Binding var validTime: Bool
    let calendar: Calendar
    let uses24Hours: Bool
    let now: Date

    @State private var month: Date
    @State private var timeReference: Date
    @State private var timeInput = ""
    @State private var isPMAtFocus = false
    @State private var showMonthPicker = false
    @ScaledMetric(relativeTo: .body) private var dayHeight = 39

    init(date: Binding<Date>, validTime: Binding<Bool>, calendar: Calendar, uses24Hours: Bool, now: Date) {
        _date = date
        _validTime = validTime
        self.calendar = calendar
        self.uses24Hours = uses24Hours
        self.now = now
        _month = State(initialValue: LedgerCalendarDateSelection.monthStart(containing: date.wrappedValue, calendar: calendar))
        _timeReference = State(initialValue: date.wrappedValue)
    }

    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private var year: Int { calendar.component(.year, from: month) }
    private var monthNumber: Int { calendar.component(.month, from: month) }
    private var dateFormat: Date.FormatStyle {
        .init(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
    private var clockText: String {
        if uses24Hours || english {
            return LedgerClockDisplay.clock(date, uses24Hours: uses24Hours, timeZone: calendar.timeZone, english: english)
        }
        return LedgerCalendarTwelveHourDisplay.clock(date, calendar: calendar)
    }
    private var currentPeriod: LedgerFlexibleDayPeriod? {
        LedgerFlexibleDayPeriod.containing(hour: calendar.component(.hour, from: date))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    showMonthPicker.toggle()
                } label: {
                    Label(month.formatted(dateFormat.year().month(.wide)),
                          systemImage: showMonthPicker ? "chevron.up" : "chevron.down")
                        .font(.headline)
                }
                Spacer()
                monthButton(-1, symbol: "chevron.left", title: ledgerLocalized(locale, "上个月", "Previous month"))
                monthButton(1, symbol: "chevron.right", title: ledgerLocalized(locale, "下个月", "Next month"))
            }
            if showMonthPicker { monthPicker }
            calendarGrid
            Divider()
            timeRow
        }
        .ledgerCard()
        .onChange(of: editingTime) { _, focused in
            if focused {
                isPMAtFocus = calendar.component(.hour, from: date) >= 12
            } else if validTime {
                timeInput = ""
            }
        }
        .onChange(of: timeInput) { _, input in
            if editingTime { updateTime(input) }
        }
    }

    private var monthPicker: some View {
        HStack {
            Picker(ledgerLocalized(locale, "年份", "Year"), selection: Binding(get: { year }, set: { selectMonth(year: $0, month: monthNumber) })) {
                ForEach(min(1900, year)...max(2100, year), id: \.self) { Text(String($0)).tag($0) }
            }
            Picker(ledgerLocalized(locale, "月份", "Month"), selection: Binding(get: { monthNumber }, set: { selectMonth(year: year, month: $0) })) {
                ForEach(1...12, id: \.self) { number in
                    Text(english ? Calendar(identifier: .gregorian).shortMonthSymbols[number - 1] : "\(number)月").tag(number)
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private var calendarGrid: some View {
        let weekdays = english ? ["M", "T", "W", "T", "F", "S", "S"] : ["一", "二", "三", "四", "五", "六", "日"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 2), count: 7), spacing: 4) {
            ForEach(weekdays.indices, id: \.self) { Text(weekdays[$0]).font(.caption.weight(.medium)).foregroundStyle(theme.muted) }
            ForEach(Array(LedgerCalendarDateSelection.days(in: month, calendar: calendar).enumerated()), id: \.offset) { _, day in
                if let day {
                    let selected = calendar.isDate(day, inSameDayAs: date)
                    let today = calendar.isDate(day, inSameDayAs: now)
                    Button {
                        date = LedgerCalendarDateSelection.selecting(day: day, preservingTimeOf: timeReference, calendar: calendar)
                        editingTime = false
                    } label: {
                        Text(String(calendar.component(.day, from: day)))
                            .font(.body.weight(selected || today ? .semibold : .regular))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(selected ? theme.accentForeground : today ? theme.accentText : theme.text)
                            .frame(maxWidth: .infinity, minHeight: dayHeight)
                            .background(selected ? theme.accent : today ? theme.soft : .clear, in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.formatted(dateFormat.year().month().day()))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                } else {
                    Color.clear.frame(height: dayHeight).accessibilityHidden(true)
                }
            }
        }
    }

    private var timeRow: some View {
        let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                Text(ledgerLocalized(locale, "时间", "Time")).font(.subheadline.weight(.semibold))
                if !dynamicType.isAccessibilitySize { Spacer() }
                timeControls
            }
            if !validTime {
                Text(ledgerLocalized(locale, "请输入有效的小时和分钟。", "Enter a valid hour and minute."))
                    .font(.footnote).foregroundStyle(theme.expense)
            }
        }
    }

    private var timeControls: some View {
        HStack {
            if !uses24Hours { periodMenu }
            TextField(clockText, text: $timeInput)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .focused($editingTime)
                .onSubmit { if validTime { editingTime = false } }
                .multilineTextAlignment(.center)
                .font(.body.monospacedDigit())
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .frame(minWidth: 82, idealWidth: 116, maxWidth: 200)
                .background(theme.soft, in: Capsule())
                .accessibilityLabel(ledgerLocalized(locale, "输入时间", "Enter time"))
                .accessibilityHint(ledgerLocalized(locale, "输入时分，例如 1234 表示 12:34。", "Enter hours and minutes, for example 1234 for 12:34."))
            if !validTime {
                Button {
                    validTime = true
                    timeInput = ""
                    editingTime = false
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(ledgerLocalized(locale, "恢复上一次有效时间", "Restore last valid time"))
            }
        }
    }

    private var periodMenu: some View {
        Menu {
            ForEach(LedgerFlexibleDayPeriod.allCases, id: \.self) { period in
                Button(period.title) {
                    let hour = period.clampedHour(calendar.component(.hour, from: date))
                    setTime(hour: hour, minute: calendar.component(.minute, from: date))
                    isPMAtFocus = hour >= 12
                    validTime = true
                    timeInput = ""
                    editingTime = false
                }
            }
        } label: {
            Image(systemName: "clock")
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(ledgerLocalized(locale, "切换时段", "Choose time of day"))
                .accessibilityValue(currentPeriod?.title ?? "")
        }
    }

    private func monthButton(_ offset: Int, symbol: String, title: String) -> some View {
        Button {
            month = LedgerCalendarDateSelection.movedMonth(offset, from: month, calendar: calendar)
        } label: {
            Image(systemName: symbol).frame(minWidth: 36, minHeight: 44)
        }.accessibilityLabel(title)
    }

    private func selectMonth(year: Int, month: Int) {
        self.month = LedgerCalendarDateSelection.month(year: year, month: month, fallback: self.month, calendar: calendar)
    }

    private func updateTime(_ input: String) {
        guard !input.isEmpty else { return }
        if uses24Hours {
            if let time = LedgerCalendarDateSelection.hourAndMinute(from: input) {
                setTime(hour: time.hour, minute: time.minute)
                validTime = true
                timeInput = clockText
            } else if input.count >= (input.contains(":") ? 5 : 4) {
                validTime = true
                timeInput = clockText
            } else {
                validTime = false
            }
        } else {
            switch LedgerTwelveHourTextInput.parse(input, isPMAtFocus: isPMAtFocus) {
            case .accepted(let hour, let minute):
                setTime(hour: hour, minute: minute)
                validTime = true
                timeInput = english ? "\(LedgerFlexibleDayPeriod.hour12(hour)):\(String(format: "%02d", minute))" : clockText
            case .incomplete, .unsupported:
                validTime = false
            }
        }
    }

    private func setTime(hour: Int, minute: Int) {
        date = LedgerCalendarDateSelection.settingTime(hour: hour, minute: minute, on: date, calendar: calendar)
        timeReference = date
    }
}

private struct RecordDateWheelPanel: View {
    @Environment(\.locale) private var locale
    @Binding var date: Date
    let calendar: Calendar
    let uses24Hours: Bool
    @State private var reference: Date?

    var body: some View {
        VStack(spacing: 4) {
            DatePicker(ledgerLocalized(locale, "年月日", "Year, month and day"), selection: Binding(
                get: { date },
                set: { selected in
                    if reference == nil { reference = date }
                    date = LedgerCalendarDateSelection.selecting(day: selected, preservingTimeOf: reference ?? date, calendar: calendar)
                }
            ), displayedComponents: .date)
            .datePickerStyle(.wheel)
            .labelsHidden()
            Divider()
            RecordTimeWheels(hour: calendar.component(.hour, from: date), minute: calendar.component(.minute, from: date),
                             uses24Hours: uses24Hours) { hour, minute in
                date = LedgerCalendarDateSelection.settingTime(hour: hour, minute: minute, on: date, calendar: calendar)
                reference = date
            }.frame(height: 136)
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .ledgerCard()
    }
}

private struct RecordTimeWheels: View {
    @Environment(\.locale) private var locale
    let hour: Int
    let minute: Int
    let uses24Hours: Bool
    let select: (Int, Int) -> Void

    var body: some View {
        RecordWheel(columns: RecordWheelColumn.time(locale: locale, uses24Hours: uses24Hours, hour: hour, minute: minute,
            selectPeriod: { period in select(period.clampedHour(hour), minute) },
            selectHour: { select($0, minute) }, selectMinute: { select(hour, $0) }))
    }
}

private struct RecordTimelineWheels: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerTheme) private var theme
    @Binding var date: Date
    let calendar: Calendar
    let uses24Hours: Bool
    @State private var precise: LedgerPreciseTimelineSelection
    @State private var flexible: LedgerTwelveHourTimelineSelection
    @State private var dayLabels: [Int: String]

    init(date: Binding<Date>, calendar: Calendar, now: Date, uses24Hours: Bool) {
        _date = date
        self.calendar = calendar
        self.uses24Hours = uses24Hours
        let precise = LedgerPreciseTimelineSelection(date: date.wrappedValue, previewNow: now, calendar: calendar)
        let flexible = LedgerTwelveHourTimelineSelection(date: date.wrappedValue, previewNow: now, calendar: calendar)
        _precise = State(initialValue: precise)
        _flexible = State(initialValue: flexible)
        _dayLabels = State(initialValue: precise.labels())
    }

    private var offsets: [Int] { uses24Hours ? precise.windowOffsets : flexible.windowOffsets }
    private var activeDate: Date { uses24Hours ? precise.selectedDate : flexible.selectedDate }

    var body: some View {
        let english = locale.language.languageCode?.identifier == "en"
        VStack(spacing: 10) {
            Text(LedgerClockDisplay.dated(date, pattern: "yyyy/MM/dd", uses24Hours: uses24Hours,
                                          timeZone: calendar.timeZone, english: english))
                .font(.headline.monospacedDigit())
                .accessibilityHidden(true)
            RecordWheel(columns: columns)
                // Replacing the wheel on a window shift drops callbacks carrying old row indices.
                .id(offsets.first)
                .frame(height: 182)
            Button(ledgerLocalized(locale, "回到今天", "Return to today")) {
                let now = Date()
                if uses24Hours { precise.returnToToday(now) } else { flexible.returnToToday(now) }
                updateDate(refreshLabels: true)
            }.buttonStyle(.bordered).tint(theme.accentText)
        }.ledgerCard()
    }

    private var columns: [RecordWheelColumn] {
        let generation = uses24Hours ? precise.generation : flexible.generation
        let hour = uses24Hours ? precise.hour : flexible.hour
        let minute = uses24Hours ? precise.minute : flexible.minute
        let day = uses24Hours ? precise.selectedDayOffset : flexible.selectedDayOffset
        let window = offsets
        let dayColumn = RecordWheelColumn(title: ledgerLocalized(locale, "日期", "Date"), values: window,
                                          labels: dayLabels, selection: day, weight: 2.6) { offset in
            let moved = uses24Hours ? precise.selectDay(offset, expectedGeneration: generation)
                                    : flexible.selectDay(offset, expectedGeneration: generation)
            if moved { updateDate(refreshLabels: offsets.first != window.first) }
        }
        return [dayColumn] + RecordWheelColumn.time(locale: locale, uses24Hours: uses24Hours, hour: hour, minute: minute,
            selectPeriod: { period in
                if flexible.selectPeriod(period.rawValue, expectedGeneration: generation) { updateDate() }
            },
            selectHour: { selected in
                selectTime(hour: selected, minute: uses24Hours ? precise.minute : flexible.minute, generation: generation)
            },
            selectMinute: { selected in
                selectTime(hour: uses24Hours ? precise.hour : flexible.hour, minute: selected, generation: generation)
            })
    }

    private func selectTime(hour: Int, minute: Int, generation: UInt) {
        let moved = uses24Hours ? precise.selectTime(hour: hour, minute: minute, expectedGeneration: generation)
                                : flexible.selectTime(hour: hour, minute: minute, expectedGeneration: generation)
        if moved { updateDate() }
    }

    private func updateDate(refreshLabels: Bool = false) {
        if refreshLabels { dayLabels = uses24Hours ? precise.labels() : flexible.labels() }
        date = activeDate
    }
}

private struct RecordWheelColumn {
    let title: String
    let values: [Int]
    let labels: [Int: String]
    let selection: Int
    let weight: CGFloat
    var cyclic = false
    let select: (Int) -> Void

    static func time(locale: Locale, uses24Hours: Bool, hour: Int, minute: Int,
                     selectPeriod: @escaping (LedgerFlexibleDayPeriod) -> Void,
                     selectHour: @escaping (Int) -> Void, selectMinute: @escaping (Int) -> Void) -> [Self] {
        var columns: [Self] = []
        if !uses24Hours {
            let periods = LedgerFlexibleDayPeriod.allCases
            let labels = Dictionary(uniqueKeysWithValues: periods.map { ($0.rawValue, $0.title) })
            columns.append(.init(title: ledgerLocalized(locale, "时段", "Time of day"), values: periods.map(\.rawValue),
                                 labels: labels, selection: LedgerFlexibleDayPeriod.containing(hour: hour)?.rawValue ?? 0,
                                 weight: 1.15) { if let period = LedgerFlexibleDayPeriod(rawValue: $0) { selectPeriod(period) } })
        }
        let hours = Array(0...23)
        let minutes = Array(0...59)
        let hourLabels = Dictionary(uniqueKeysWithValues: hours.map {
            ($0, uses24Hours ? String(format: "%02d", $0) : String(LedgerFlexibleDayPeriod.hour12($0)))
        })
        columns.append(.init(title: ledgerLocalized(locale, "小时", "Hour"), values: hours,
                             labels: hourLabels, selection: hour, weight: 0.8, cyclic: true, select: selectHour))
        columns.append(.init(title: ledgerLocalized(locale, "分钟", "Minute"), values: minutes,
                             labels: Dictionary(uniqueKeysWithValues: minutes.map { ($0, String(format: "%02d", $0)) }),
                             selection: minute, weight: 0.8, cyclic: true, select: selectMinute))
        return columns
    }
}

private struct RecordWheel: View {
    let columns: [RecordWheelColumn]

    var body: some View {
        GeometryReader { proxy in
            NativeRecordWheel(columns: columns, width: proxy.size.width)
        }
    }
}

private struct NativeRecordWheel: UIViewRepresentable {
    @Environment(\.ledgerTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 34
    let columns: [RecordWheelColumn]
    let width: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIView(_ picker: UIPickerView, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.columns
        let color = UIColor(theme.text)
        let reload = previous.map(\.labels) != columns.map(\.labels)
            || coordinator.color != color || coordinator.rowHeight != rowHeight || coordinator.width != width
        coordinator.columns = columns
        coordinator.color = color
        coordinator.rowHeight = rowHeight
        coordinator.width = width
        if reload { picker.reloadAllComponents() }

        for (index, column) in columns.enumerated() {
            guard let item = column.values.firstIndex(of: column.selection) else { continue }
            let count = column.values.count
            let current = picker.selectedRow(inComponent: index)
            if !reload, current >= 0, current % count == item,
               !column.cyclic || (count..<(100 * count)).contains(current) { continue }
            let row = column.cyclic ? 50 * count + item : item
            picker.selectRow(row, inComponent: index, animated: false)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPickerView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 280, height: proposal.height ?? 160)
    }

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewAccessibilityDelegate {
        var columns: [RecordWheelColumn] = []
        var color = UIColor.label
        var rowHeight: CGFloat = 34
        var width: CGFloat = 280

        func numberOfComponents(in pickerView: UIPickerView) -> Int { columns.count }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            let column = columns[component]
            return column.values.count * (column.cyclic ? 101 : 1)
        }

        func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat { rowHeight }

        func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat {
            let available = max(1, width - 12)
            return floor(available * columns[component].weight / columns.reduce(0) { $0 + $1.weight })
        }

        func pickerView(_ pickerView: UIPickerView, accessibilityLabelForComponent component: Int) -> String? {
            columns[component].title
        }

        func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int,
                        reusing view: UIView?) -> UIView {
            let column = columns[component]
            let label = view as? UILabel ?? UILabel()
            label.text = column.labels[column.values[row % column.values.count]]
            label.textColor = color
            label.font = UIFont.monospacedDigitSystemFont(ofSize: rowHeight * 0.48, weight: .medium)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.65
            return label
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            guard columns.indices.contains(component), row >= 0 else { return }
            let column = columns[component]
            guard !column.values.isEmpty else { return }
            column.select(column.values[row % column.values.count])
            if column.cyclic && !(column.values.count..<(100 * column.values.count)).contains(row) {
                pickerView.selectRow(50 * column.values.count + row % column.values.count, inComponent: component, animated: false)
            }
        }
    }
}
