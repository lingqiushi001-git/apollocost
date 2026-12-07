import SwiftUI

@MainActor private final class ReplicaTwelveHourTimelineState: ObservableObject {
    @Published private(set) var selection: LedgerTwelveHourTimelineSelection
    private(set) var dayLabels: [Int: String]
    init(date: Date, now: Date, calendar: Calendar) {
        let value = LedgerTwelveHourTimelineSelection(date: date, previewNow: now, calendar: calendar)
        selection = value; dayLabels = value.labels()
    }
    func update(_ change: (inout LedgerTwelveHourTimelineSelection) -> Void) {
        var next = selection
        change(&next)
        guard next != selection else { return }
        if next.generation != selection.generation { dayLabels = next.labels() }
        selection = next
    }
}

/// Source four-column candidate. Hour values retain a 24-hour logical ring while
/// displaying 1...12, so selecting a real hour recomputes its flexible period.
/// That cross-period hour-scroll behavior remains a local policy until paired.
@MainActor struct ReplicaTwelveHourTimelinePanel: View {
    @Environment(\.colorScheme) private var scheme
    @Binding private var date: Date
    private let close: () -> Void
    private let confirm: () -> Void
    @StateObject private var state: ReplicaTwelveHourTimelineState
    private let periods = Dictionary(uniqueKeysWithValues: LedgerFlexibleDayPeriod.allCases.map { ($0.rawValue, $0.title) })
    private let hours = Dictionary(uniqueKeysWithValues: (0...23).map { ($0, String(LedgerFlexibleDayPeriod.hour12($0))) })
    private let minutes = Dictionary(uniqueKeysWithValues: (0...59).map { ($0, String(format: "%02d", $0)) })

    init(date: Binding<Date>, calendar: Calendar = .current, close: @escaping () -> Void, confirm: @escaping () -> Void) {
        _date = date
        self.close = close; self.confirm = confirm
        _state = StateObject(wrappedValue: ReplicaTwelveHourTimelineState(date: date.wrappedValue, now: ReplicaPreviewClock.now, calendar: calendar))
    }
    private var daySelection: Binding<Int> {
        let generation = state.selection.generation
        return Binding(get: { state.selection.selectedDayOffset }, set: { value in
            state.update { $0.selectDay(value, expectedGeneration: generation) }
        })
    }
    private var periodSelection: Binding<Int> {
        let generation = state.selection.generation
        return Binding(get: { state.selection.flexibleDayPeriod.rawValue }, set: { value in
            state.update { $0.selectPeriod(value, expectedGeneration: generation) }
        })
    }
    private var hourSelection: Binding<Int> {
        let generation = state.selection.generation
        return Binding(get: { state.selection.hour }, set: { value in
            state.update { $0.selectTime(hour: value, minute: $0.minute, expectedGeneration: generation) }
        })
    }
    private var minuteSelection: Binding<Int> {
        let generation = state.selection.generation
        return Binding(get: { state.selection.minute }, set: { value in
            state.update { $0.selectTime(hour: $0.hour, minute: value, expectedGeneration: generation) }
        })
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }
                    .accessibilityLabel("取消选择时间").frame(width: 32, alignment: .leading)
                Spacer()
                Text("选择时间").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("完成") { date = state.selection.selectedDate; confirm() }
                    .foregroundStyle(.blue).font(.system(size: 14, weight: .semibold)).frame(width: 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            HStack(spacing: 0) {
                ReplicaWheel(selection: daySelection, values: state.selection.windowOffsets, suffix: "", labels: state.dayLabels,
                    resetToken: state.selection.generation, accessibilityTitle: "日期", textAlignment: .right).frame(width: 130).offset(x: 2)
                ReplicaWheel(selection: periodSelection, values: Array(0...5), suffix: "", labels: periods,
                    resetToken: state.selection.generation, accessibilityTitle: "时段").frame(width: 60).offset(x: 7)
                ReplicaWheel(selection: hourSelection, values: Array(0...23), suffix: "", cyclic: true, labels: hours,
                    resetToken: state.selection.generation, accessibilityTitle: "小时（12小时制）", accessibilityValueSuffix: "点").frame(width: 44).offset(x: -1)
                ReplicaWheel(selection: minuteSelection, values: Array(0...59), suffix: "", cyclic: true, labels: minutes,
                    resetToken: state.selection.generation, accessibilityTitle: "分钟", accessibilityValueSuffix: "分钟").frame(width: 44).offset(x: -5)
            }.offset(x: -8).frame(maxWidth: .infinity).frame(height: 180)
                .background { Capsule().fill(scheme == .dark ? Color(.sRGB, red: 0.197, green: 0.193, blue: 0.212, opacity: 1) : Color.primary.opacity(0.08)).frame(height: 26).padding(.horizontal, 12.5).offset(x: -1.5) }
                .offset(y: 3)
            Button("回到今天") { state.update { $0.returnToToday(ReplicaPreviewClock.now) } }
                .font(.system(size: 11, weight: .semibold)).buttonStyle(.plain)
                .padding(.horizontal, 16.5).padding(.vertical, 5)
                .background(scheme == .dark ? Color(white: 0.067) : Color.primary.opacity(0.04), in: Capsule())
                .frame(height: 36).offset(y: 2.5)
        }.padding(.bottom, 8).frame(width: 347, height: 270)
            .background(scheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }.onExitCommand(perform: close)
    }
}
