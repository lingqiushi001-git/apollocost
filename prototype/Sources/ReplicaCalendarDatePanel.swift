import AppKit
import SwiftUI

@MainActor private final class ReplicaCalendarDatePanelState: ObservableObject {
    let originalDate: Date
    var timeReferenceDate: Date
    @Published var selectedDate: Date
    @Published var visibleMonth: Date
    @Published var timeInputValid = true

    init(_ date: Date, calendar: Calendar) {
        originalDate = date
        timeReferenceDate = date
        selectedDate = date
        visibleMonth = LedgerCalendarDateSelection.monthStart(containing: date, calendar: calendar)
    }
}

/// Candidate matched to the safe source calendar capture: 530×616 physical pixels
/// within a 1232-wide entry window -> 265×308 local points. Native validation is
/// still required; the month/year submenu shape is a local functional fallback.
@MainActor struct ReplicaCalendarDatePanel: View {
    @Environment(\.colorScheme) private var scheme
    @Binding private var date: Date
    private let close: () -> Void
    private let confirm: () -> Void
    private let calendar: Calendar
    private let showsTime: Bool
    private let uses24Hours: Bool
    @StateObject private var state: ReplicaCalendarDatePanelState

    init(date: Binding<Date>, showsTime: Bool = false, uses24Hours: Bool = true, calendar: Calendar = .current,
         close: @escaping () -> Void, confirm: @escaping () -> Void) {
        _date = date
        self.calendar = calendar
        self.showsTime = showsTime
        self.uses24Hours = uses24Hours
        self.close = close
        self.confirm = confirm
        _state = StateObject(wrappedValue: ReplicaCalendarDatePanelState(date.wrappedValue, calendar: calendar))
    }

    private var year: Int { calendar.component(.year, from: state.visibleMonth) }
    private var month: Int { calendar.component(.month, from: state.visibleMonth) }
    private var monthTitle: String { "\(String(year))年\(month)月" }
    private var selectableYears: ClosedRange<Int> { min(1900, year)...max(2100, year) }
    // First local target from four source screenshot ROI samples; JPEG/ICC
    // conversion remains approximate. This role belongs only to confirmation.
    private var confirmButtonBlue: Color { Color(red: 26.0/255, green: 111.0/255, blue: 244.0/255) }

    var body: some View {
        VStack(spacing: 0) {
            monthHeader.frame(height: 30).padding(.top, 15).padding(.horizontal, 16)
            HStack(spacing: 0) {
                ForEach(["周一", "周二", "周三", "周四", "周五", "周六", "周日"], id: \.self) { title in
                    Text(title).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.6)).frame(maxWidth: .infinity)
                }
            }.frame(height: 16).padding(.top, 9).padding(.horizontal, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(Array(LedgerCalendarDateSelection.days(in: state.visibleMonth, calendar: calendar).enumerated()), id: \.offset) { _, day in
                    if let day { dayButton(day) }
                    else { Color.clear.frame(height: 30).accessibilityHidden(true) }
                }
            }.frame(height: 180).padding(.horizontal, 8)
            if showsTime { timeRow.frame(height: 32).padding(.horizontal, 15) }
            HStack(spacing: 0) {
                Button("取消", action: close)
                    .frame(width: 100, height: 32.5)
                    .background(scheme == .dark ? Color(white: 0.19) : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                Spacer(minLength: 0)
                Button {
                    date = state.selectedDate
                    confirm()
                } label: { Text("确定").frame(width: 100, height: 32.5) }
                    .foregroundStyle(.white).background(confirmButtonBlue, in: RoundedRectangle(cornerRadius: 12))
                    .disabled(!state.timeInputValid)
                    .accessibilityHint(state.timeInputValid ? "" : "时间输入尚未有效，请更正后确定")
            }.font(.system(size: 14, weight: .bold)).padding(.horizontal, 15).padding(.top, 13.5)
        }.buttonStyle(.plain).padding(.bottom, 12)
            .frame(width: 265, height: showsTime ? 340 : 308)
            .background(scheme == .dark ? Color(white: 0.118) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 25))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
            .onExitCommand(perform: close)
    }

    private var timeRow: some View {
        HStack {
            Text("时间").font(.system(size: 14, weight: .semibold))
            Spacer()
            ReplicaCalendarTimeField(date: Binding(get: { state.selectedDate }, set: { value in
                guard value != state.selectedDate else { return }
                state.timeReferenceDate = value
                state.selectedDate = value
            }), inputIsValid: $state.timeInputValid, calendar: calendar, uses24Hours: uses24Hours)
                .frame(width: uses24Hours ? 55 : 82, height: 20).frame(height: 28)
                .background(scheme == .dark ? Color(white: 0.22) : Color.primary.opacity(0.08), in: Capsule())
        }.accessibilityElement(children: .contain).accessibilityLabel("时间选择器")
    }

    private var monthHeader: some View {
        HStack(spacing: 0) {
            RecordSettingsMenu { _ in
                Picker("年份", selection: Binding(get: { year }, set: { newYear in
                    state.visibleMonth = LedgerCalendarDateSelection.month(year: newYear, month: month, fallback: state.visibleMonth, calendar: calendar)
                })) {
                    ForEach(Array(selectableYears), id: \.self) { Text(String($0) + "年").tag($0) }
                }
                Picker("月份", selection: Binding(get: { month }, set: { newMonth in
                    state.visibleMonth = LedgerCalendarDateSelection.month(year: year, month: newMonth, fallback: state.visibleMonth, calendar: calendar)
                })) {
                    ForEach(1...12, id: \.self) { Text("\($0)月").tag($0) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(monthTitle).font(.system(size: 14.5, weight: .bold)).foregroundStyle(Color.primary)
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.blue)
                }
            }.fixedSize()
                .accessibilityLabel("月").accessibilityValue(monthTitle).accessibilityHint("更改月份和年份")
            Spacer(minLength: 0)
            Button { state.visibleMonth = LedgerCalendarDateSelection.movedMonth(-1, from: state.visibleMonth, calendar: calendar) } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 22, height: 30)
            }.accessibilityLabel("上个月")
            Button { state.visibleMonth = LedgerCalendarDateSelection.movedMonth(1, from: state.visibleMonth, calendar: calendar) } label: {
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).frame(width: 22, height: 30)
            }.padding(.leading, 13).accessibilityLabel("下个月")
        }.foregroundStyle(.blue)
    }

    private func dayButton(_ day: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: state.selectedDate)
        return Button {
            state.selectedDate = LedgerCalendarDateSelection.selecting(day: day, preservingTimeOf: state.timeReferenceDate, calendar: calendar)
        } label: {
            Text(String(calendar.component(.day, from: day))).font(.system(size: 15.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .frame(width: 29, height: 29).background(selected ? Color.blue : Color.clear, in: Circle())
                .frame(maxWidth: .infinity).frame(height: 30)
        }.accessibilityLabel(day.formatted(date: .complete, time: .omitted))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A source style is captured once for this open presentation. Preference
/// changes in another window must not replace an in-progress picker subtree.
@MainActor final class ReplicaRecordDatePanelState: ObservableObject {
    let style: LedgerRecordDateStyle
    let showsTime: Bool
    let uses24Hours: Bool
    init(style: LedgerRecordDateStyle, showsTime: Bool = false, uses24Hours: Bool = true) {
        self.style = style; self.showsTime = showsTime; self.uses24Hours = uses24Hours
    }
}

@MainActor struct ReplicaRecordDatePanel: View {
    @Binding private var date: Date
    private let close: () -> Void
    private let confirm: () -> Void
    private let calendar: Calendar
    @StateObject private var state: ReplicaRecordDatePanelState

    init(style: LedgerRecordDateStyle, showsTime: Bool = false, uses24Hours: Bool = true,
         date: Binding<Date>, calendar: Calendar = .current, close: @escaping () -> Void, confirm: @escaping () -> Void) {
        _date = date
        self.calendar = calendar
        self.close = close
        self.confirm = confirm
        _state = StateObject(wrappedValue: ReplicaRecordDatePanelState(style: style, showsTime: showsTime, uses24Hours: uses24Hours))
    }

    var body: some View {
        Group {
            if state.style == .calendar {
                ReplicaCalendarDatePanel(date: $date, showsTime: state.showsTime, uses24Hours: state.uses24Hours,
                    calendar: calendar, close: close, confirm: confirm)
            } else if state.showsTime {
                if state.uses24Hours {
                    ReplicaPreciseTimelinePanel(date: $date,
                        calendar: calendar, close: close, confirm: confirm)
                } else {
                    ReplicaTwelveHourTimelinePanel(date: $date,
                        calendar: calendar, close: close, confirm: confirm)
                }
            } else {
                ReplicaDatePanel(date: $date, close: close, confirm: confirm, calendar: calendar)
            }
        }
    }
}

/// Matches the captured focus-and-type interaction without a new time popup.
/// At rest the 12-hour chip alone uses source-paired Bh:mm. Numeric input keeps
/// the focused half-day; unsupported input remains visible and blocks confirm.
private struct ReplicaCalendarTimeField: NSViewRepresentable {
    @Binding var date: Date
    @Binding var inputIsValid: Bool
    let calendar: Calendar
    let uses24Hours: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false; field.drawsBackground = false
        field.isEditable = true; field.isSelectable = true
        field.alignment = .center; field.focusRingType = .none
        field.font = .monospacedDigitSystemFont(ofSize: 14.5, weight: .semibold)
        field.textColor = .labelColor
        field.delegate = context.coordinator
        field.setAccessibilityLabel("时间")
        field.setAccessibilityHelp(uses24Hours ? "输入24小时制时分或四位数字，例如1234表示12:34" : "输入1至12点和00至59分，保留开始编辑时的上午或下午")
        field.stringValue = displayText
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.editing {
            field.stringValue = context.coordinator.unresolvedTwelveHourText ?? displayText
        }
    }
    private var displayText: String {
        if uses24Hours { return LedgerClockDisplay.clock(date, uses24Hours: true, timeZone: calendar.timeZone) }
        return LedgerCalendarTwelveHourDisplay.clock(date, calendar: calendar)
    }
    private var inputText: String {
        if !uses24Hours { return displayText }
        return String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ReplicaCalendarTimeField
        var editing = false
        var isPMAtFocus = false
        var unresolvedTwelveHourText: String?
        init(_ parent: ReplicaCalendarTimeField) { self.parent = parent }
        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            editing = true
            if !parent.uses24Hours { isPMAtFocus = parent.calendar.component(.hour, from: parent.date) >= 12 }
            field.stringValue = unresolvedTwelveHourText ?? parent.inputText
            field.currentEditor()?.string = field.stringValue
            if let editor = field.currentEditor() as? NSTextView {
                editor.setSelectedRange(NSRange(location: 0, length: field.stringValue.utf16.count))
            }
        }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if !parent.uses24Hours { changeTwelveHour(field); return }
            if let time = LedgerCalendarDateSelection.hourAndMinute(from: field.stringValue) {
                parent.date = LedgerCalendarDateSelection.settingTime(hour: time.hour, minute: time.minute,
                    on: parent.date, calendar: parent.calendar)
                field.stringValue = parent.inputText
                field.currentEditor()?.string = field.stringValue
                if let editor = field.currentEditor() as? NSTextView {
                    editor.setSelectedRange(NSRange(location: field.stringValue.utf16.count, length: 0))
                }
            } else if (!field.stringValue.contains(":") && field.stringValue.utf8.count >= 4)
                        || (field.stringValue.contains(":") && field.stringValue.utf8.count >= 5) {
                // Complete invalid values cannot replace the last valid pending time.
                field.stringValue = parent.inputText
                field.currentEditor()?.string = field.stringValue
            }
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            editing = false
            field.stringValue = unresolvedTwelveHourText ?? parent.displayText
        }
        private func changeTwelveHour(_ field: NSTextField) {
            let raw = field.stringValue
            switch LedgerTwelveHourTextInput.parse(raw, isPMAtFocus: isPMAtFocus) {
            case .accepted(let hour, let minute):
                parent.date = LedgerCalendarDateSelection.settingTime(hour: hour, minute: minute,
                    on: parent.date, calendar: parent.calendar)
                unresolvedTwelveHourText = nil
                parent.inputIsValid = true
                field.stringValue = parent.displayText
                field.currentEditor()?.string = field.stringValue
                if let editor = field.currentEditor() as? NSTextView {
                    editor.setSelectedRange(NSRange(location: field.stringValue.utf16.count, length: 0))
                }
            case .incomplete, .unsupported:
                unresolvedTwelveHourText = raw
                parent.inputIsValid = false
            }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            if command == #selector(NSResponder.insertNewline(_:)) {
                control.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}
