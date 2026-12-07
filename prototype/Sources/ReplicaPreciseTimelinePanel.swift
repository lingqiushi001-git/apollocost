import SwiftUI

@MainActor private final class ReplicaPreciseTimelineState: ObservableObject {
    @Published private(set) var selection: LedgerPreciseTimelineSelection
    private(set) var dayLabels: [Int: String]
    init(date: Date, now: Date, calendar: Calendar) {
        let value = LedgerPreciseTimelineSelection(date: date, previewNow: now, calendar: calendar)
        selection = value
        dayLabels = value.labels()
    }
    func update(_ change: (inout LedgerPreciseTimelineSelection) -> Void) {
        var next = selection
        change(&next)
        guard next != selection else { return }
        if next.generation != selection.generation { dayLabels = next.labels() }
        selection = next
    }
}

/// Source-paired 24-hour three-column layout candidate only. The source 12-hour
/// four-column period picker is a separate outstanding implementation.
@MainActor struct ReplicaPreciseTimelinePanel: View {
    @Environment(\.colorScheme) private var scheme
    @Binding private var date: Date
    private let close: () -> Void
    private let confirm: () -> Void
    @StateObject private var state: ReplicaPreciseTimelineState
    private let hourLabels = Dictionary(uniqueKeysWithValues: (0...23).map { ($0, String(format: "%02d", $0)) })
    private let minuteLabels = Dictionary(uniqueKeysWithValues: (0...59).map { ($0, String(format: "%02d", $0)) })

    init(date: Binding<Date>, calendar: Calendar = .current,
         close: @escaping () -> Void, confirm: @escaping () -> Void) {
        _date = date
        self.close = close; self.confirm = confirm
        _state = StateObject(wrappedValue: ReplicaPreciseTimelineState(date: date.wrappedValue, now: ReplicaPreviewClock.now, calendar: calendar))
    }
    private var daySelection: Binding<Int> {
        let generation = state.selection.generation
        return Binding(get: { state.selection.selectedDayOffset }, set: { value in
            state.update { $0.selectDay(value, expectedGeneration: generation) }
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
                    resetToken: state.selection.generation, accessibilityTitle: "日期", textAlignment: .right).frame(width: 140)
                ReplicaWheel(selection: hourSelection, values: Array(0...23), suffix: "", cyclic: true, labels: hourLabels,
                    resetToken: state.selection.generation, accessibilityTitle: "小时（24小时制）", accessibilityValueSuffix: "点").frame(width: 50)
                ReplicaWheel(selection: minuteSelection, values: Array(0...59), suffix: "", cyclic: true, labels: minuteLabels,
                    resetToken: state.selection.generation, accessibilityTitle: "分钟", accessibilityValueSuffix: "分钟").frame(width: 50)
            }.offset(x: -14).frame(maxWidth: .infinity).frame(height: 180)
                .background { Capsule().fill(scheme == .dark ? Color(.sRGB, red: 0.197, green: 0.193, blue: 0.212, opacity: 1) : Color.primary.opacity(0.08)).frame(height: 26).padding(.horizontal, 12.5).offset(x: -1.5) }
                .offset(y: 3)
                .accessibilityHint("日期、24小时制小时和分钟分别选择")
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
