import ApolloCostCore
import Charts
import SwiftUI
import UIKit

struct StatisticsFilterSheet: View {
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Binding var scope: LedgerSearchFilter
    let document: LedgerDocument
    let showsHidden: Bool
    @State private var draft = LedgerSearchFilter()

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section {
                    StatisticsChoicePicker(title: "标签匹配", selection: $draft.matchesAllTags, choices: [false, true]) {
                        $0 ? "全部匹配" : "任意匹配"
                    }
                    .padding(.vertical, 2)
                    let tags = document.tags.filter { $0.isArchived != true }.sorted { $0.sortOrder < $1.sortOrder }
                    if tags.isEmpty {
                        Text("暂无可筛选标签").foregroundStyle(theme.muted)
                            .padding(.vertical, 2)
                    }
                    ForEach(tags) { tag in
                        option(tag.name, subtitle: bookName(tag.bookID), id: tag.id, selection: $draft.tagIDs)
                    }
                } header: { Text("标签") }
                Section("账本") {
                    Toggle("排除已归档账本", isOn: $draft.excludesArchivedBooks)
                        .padding(.vertical, 2)
                    ForEach(document.books.sorted { $0.sortOrder < $1.sortOrder }) { book in
                        option(book.name + (book.isArchived ? "（已归档）" : ""), id: book.id, selection: $draft.bookIDs)
                            .disabled(book.isArchived && draft.excludesArchivedBooks && !draft.bookIDs.contains(book.id))
                    }
                }
                Section("账户") {
                    ForEach(document.accounts.filter { !$0.isArchived && (showsHidden || !$0.isHidden) }
                        .sorted { $0.sortOrder < $1.sortOrder }) { account in
                        option(account.name, subtitle: bookName(account.bookID), id: account.id, selection: $draft.accountIDs)
                    }
                }
                Section {
                    Button("重置筛选") { scope = LedgerSearchFilter(); dismiss() }
                        .padding(.vertical, 2)
                        .disabled(draft == LedgerSearchFilter() && scope == LedgerSearchFilter())
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle("筛选统计")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { scope = draft; dismiss() }
                }
            }
        }
        .onAppear { draft = scope }
    }

    private func bookName(_ id: UUID?) -> String? {
        document.books.count > 1 ? document.books.first { $0.id == id }?.name : nil
    }

    private func option(_ name: String, subtitle: String? = nil, id: UUID, selection: Binding<Set<UUID>>) -> some View {
        Toggle(isOn: Binding(get: { selection.wrappedValue.contains(id) }, set: { isOn in
            if isOn { selection.wrappedValue.insert(id) } else { selection.wrappedValue.remove(id) }
        })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(theme.muted) }
            }
        }
        .toggleStyle(StatisticsCheckmarkStyle())
    }
}

struct StatisticsCheckmarkStyle: ToggleStyle {
    @Environment(\.ledgerTheme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer()
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(configuration.isOn ? theme.accentText : theme.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "已选择" : "未选择")
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

struct StatisticsNotice: View {
    @Environment(\.ledgerTheme) private var theme
    let text: String
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(theme.muted).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StatisticsMetric: View {
    @Environment(\.ledgerTheme) private var theme
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(theme.muted)
            Text(value).ledgerHero(22).monospacedDigit().foregroundStyle(color)
                .minimumScaleFactor(0.72)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

struct StatisticsMetricRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.ledgerTheme) private var theme
    let label: String
    let value: String
    let color: Color

    var body: some View {
        let large = dynamicType.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                           : AnyLayout(HStackLayout(spacing: 4))
        layout {
            Text(label).font(.caption).foregroundStyle(theme.muted)
            if !large { Spacer(minLength: 0) }
            Text(value).font(.subheadline.bold()).monospacedDigit().foregroundStyle(color)
                .layoutPriority(1)
        }
        .lineLimit(large ? nil : 1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

struct StatisticsMetrics: View {
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let title: String
    let metrics: [(String, Int64?, Color)]
    var usesCard = true
    let open: (String) -> Void

    var body: some View {
        if usesCard { content.ledgerCard() } else { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                     count: dynamicType.isAccessibilitySize ? 1 : 2), spacing: 12) {
                ForEach(metrics.indices, id: \.self) { index in
                    let metric = metrics[index]
                    Button { open(metric.0) } label: {
                        StatisticsMetricRow(label: metric.0, value: StatisticsLabels.money(metric.1, display: moneyDisplay), color: metric.2)
                    }.buttonStyle(.plain).disabled(metric.1 == nil)
                }
            }
        }
    }
}

struct StatisticsChoicePicker<Value: Hashable>: View {
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.ledgerTheme) private var theme
    let title: String
    @Binding var selection: Value
    let choices: [Value]
    let label: (Value) -> String

    var body: some View {
        if dynamicType.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            HStack(spacing: 0) {
                ForEach(choices, id: \.self) { option in
                    let isSelected = selection == option
                    Button {
                        if selection != option {
                            withAnimation(.easeOut(duration: 0.18)) { selection = option }
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    } label: {
                        Text(label(option))
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? theme.accentText : theme.muted)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background {
                                if isSelected { selectedBackground }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(theme.background.opacity(theme.dark ? 0.95 : 0.85), in: Capsule())
            .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 0.7).allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
    }

    @ViewBuilder private var selectedBackground: some View {
        if theme.dark {
            Capsule().fill(theme.soft)
                .overlay(Capsule().strokeBorder(theme.accent.opacity(0.35), lineWidth: 0.7))
        } else {
            Capsule().fill(theme.card)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
        }
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(choices, id: \.self) { option in Text(label(option)).tag(option) }
        }
    }
}

extension StatisticsChoicePicker where Value: RawRepresentable, Value.RawValue == String {
    init(title: String, selection: Binding<Value>, choices: [Value]) {
        self.init(title: title, selection: selection, choices: choices, label: { $0.rawValue })
    }
}

enum StatisticsLabels {
    static func cycle(_ value: StatisticsCycle) -> String {
        switch value {
        case .week: "周"
        case .month: "月"
        case .year: "年"
        case .all: "全部"
        case .custom: "自定义范围"
        }
    }

    static func period(_ interval: DateInterval, cycle: StatisticsCycle, calendar: Calendar) -> String {
        switch cycle {
        case .week: LedgerStatisticsPeriod.weekTitle(interval, calendar: calendar)
        case .month: interval.start.formatted(.dateTime.year().month())
        case .year: interval.start.formatted(.dateTime.year())
        case .all, .custom: range(interval, calendar: calendar)
        }
    }

    static func range(_ interval: DateInterval, calendar: Calendar) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let format = Date.FormatStyle.dateTime.year().month().day()
        return interval.start.formatted(format) + " – " + last.formatted(format)
    }

    static func bucket(_ date: Date, cycle: StatisticsCycle, full: Bool = false) -> String {
        if cycle.isRange { return date.formatted(.dateTime.year()) }
        if cycle == .year {
            return full ? date.formatted(.dateTime.year().month()) : date.formatted(.dateTime.month())
        }
        return full ? date.formatted(.dateTime.year().month().day()) : date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
    }

    static func money(_ amount: Int64?, display: LedgerMoneyDisplayOptions = .init()) -> String {
        amount.map { display.amount($0) } ?? "—"
    }

    static func balance(income: Int64?, expense: Int64?) -> Int64? {
        guard let income, let expense else { return nil }
        let difference = income.subtractingReportingOverflow(expense)
        return difference.overflow ? nil : difference.partialValue
    }

    static func axis(_ amount: Double) -> String {
        if abs(amount) >= 10_000 {
            return (amount / 10_000).formatted(.number.precision(.fractionLength(0...2))) + "万元"
        }
        return amount.formatted(.number.precision(.fractionLength(0...2)))
    }
}

struct StatisticsTrendPoint {
    let axis: String
    let title: String
    let amount: Int64?
    var projected = false
}

struct StatisticsTrendChart: View {
    private struct LinePoint: Identifiable {
        let index: Int
        let amount: Int64
        let segment: Int
        let projected: Bool
        var id: String { "\(index)-\(segment)" }
    }

    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ScaledMetric(relativeTo: .caption) private var bubbleSpace = 42
    let points: [StatisticsTrendPoint]
    let color: Color
    let bars: Bool
    var average: Int64? = nil
    @Binding var selection: Double?

    private var selectedIndex: Int? {
        guard let selection, selection.isFinite, selection >= -0.5, selection < Double(points.count) - 0.5 else { return nil }
        return max(0, Int(selection.rounded()))
    }

    private var linePoints: [LinePoint] {
        var segment = 0
        var result: [LinePoint] = []
        for (index, point) in points.enumerated() {
            guard let amount = point.amount else { segment += 1; continue }
            if point.projected, index > 0, !points[index - 1].projected, let last = points[index - 1].amount {
                segment += 1
                result.append(LinePoint(index: index - 1, amount: last, segment: segment, projected: true))
            }
            result.append(LinePoint(index: index, amount: amount, segment: segment, projected: point.projected))
        }
        return result
    }

    private var axisIndexes: [Int] {
        let last = points.count - 1
        return last <= 3 ? Array(points.indices) : [0, last / 2, last]
    }

    var body: some View {
        if points.contains(where: { $0.amount != nil }) {
            plot
        } else {
            StatisticsNotice(text: "趋势数据暂不可用")
        }
    }

    private var plot: some View {
        Chart {
            if bars {
                ForEach(points.indices, id: \.self) { index in
                    if let amount = points[index].amount {
                        BarMark(x: .value("期间", Double(index)), y: .value("金额", Double(amount) / 100))
                            .cornerRadius(3)
                            .foregroundStyle(color.opacity(selectedIndex == nil || selectedIndex == index ? 1 : 0.45))
                            .accessibilityLabel(points[index].title)
                            .accessibilityValue(StatisticsLabels.money(amount, display: moneyDisplay))
                    }
                }
            } else {
                ForEach(linePoints) { point in
                    LineMark(x: .value("期间", Double(point.index)), y: .value("金额", Double(point.amount) / 100),
                             series: .value("连续区间", point.segment))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: point.projected ? [5, 4] : []))
                        .foregroundStyle(color)
                        .accessibilityLabel(points[point.index].title)
                        .accessibilityValue(StatisticsLabels.money(point.amount, display: moneyDisplay))
                    PointMark(x: .value("期间", Double(point.index)), y: .value("金额", Double(point.amount) / 100))
                        .symbolSize(12).foregroundStyle(color).accessibilityHidden(true)
                }
            }
            if let average {
                RuleMark(y: .value("均值", Double(average) / 100))
                    .foregroundStyle(theme.muted)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if let selectedIndex {
                let point = points[selectedIndex]
                RuleMark(x: .value("选中期间", Double(selectedIndex)))
                    .foregroundStyle(color.opacity(0.4))
                    .annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(spacing: 2) {
                            Text(point.title)
                            Text(StatisticsLabels.money(point.amount, display: moneyDisplay)).fontWeight(.semibold).monospacedDigit()
                        }
                        .font(.caption2)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(theme.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.hairline) }
                        .allowsHitTesting(false)
                    }
            }
        }
        .chartXScale(domain: -0.5...max(0.5, Double(points.count) - 0.5))
        .chartXSelection(value: Binding(get: { selection }, set: { if let value = $0 { selection = value } }))
        .chartGesture { proxy in
            SpatialTapGesture().onEnded { event in
                proxy.selectXValue(at: event.location.x)
            }
            .simultaneously(with: DragGesture(minimumDistance: 8).onChanged { event in
                if abs(event.translation.width) >= abs(event.translation.height) {
                    proxy.selectXValue(at: event.location.x)
                }
            })
        }
        .chartXAxis {
            AxisMarks(values: axisIndexes.map(Double.init)) { value in
                AxisValueLabel {
                    if let index = value.as(Double.self).map(Int.init), points.indices.contains(index) {
                        Text(points[index].axis).font(.caption2).monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3])).foregroundStyle(theme.hairline)
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(StatisticsLabels.axis(amount)).font(.caption2).monospacedDigit()
                    }
                }
            }
        }
        .frame(height: 158)
        .padding(.top, bubbleSpace)
    }
}
