import ApolloCostCore
import Charts
import SwiftUI

private enum FlowMetric: String, CaseIterable {
    case expense = "支出", income = "收入", balance = "结余"
    func amount(_ snapshot: LedgerStatisticsSnapshot) -> Int64 {
        switch self {
        case .expense: snapshot.expense
        case .income: snapshot.income
        case .balance: snapshot.income - snapshot.expense
        }
    }
}

private enum AssetMetric: String, CaseIterable {
    case net = "净资产", assets = "总资产", debt = "总负债"
}

private struct FlowPoint: Identifiable {
    let id: Date
    let snapshot: LedgerStatisticsSnapshot
}

private struct AssetPoint: Identifiable {
    let id: Date
    let projected: Bool
    let net, assets, debt: Int64
    func value(_ metric: AssetMetric) -> Double {
        let minor = switch metric { case .net: net; case .assets: assets; case .debt: debt }
        return Double(minor) / 100
    }
}

private struct StatisticsData {
    var flows: [FlowPoint] = []
    var assets: [AssetPoint] = []
    var assetNotice: String?
    var summary: LedgerStatisticsSnapshot?
    var detailed: LedgerStatisticsSnapshot?

    @MainActor
    init(store: LedgerStore, month: Date, asOfToday: Bool, ownerEnabled: Bool) {
        guard let bookID = store.activeBookID, let period = store.periodRules.monthInterval(containing: month) else { return }
        let document = store.searchDocument
        let scope = LedgerSearchFilter(bookIDs: [bookID])
        func snapshot(_ interval: DateInterval, parents: Bool) -> LedgerStatisticsSnapshot? {
            LedgerStatisticsEngine.snapshot(document: document, scope: scope, period: interval,
                                            groupsParents: parents, showsHidden: store.showsHiddenAccountsAndBills)
        }
        let calendar = Calendar.current
        for offset in -5...0 {
            guard let anchor = calendar.date(byAdding: .month, value: offset, to: period.start),
                  let interval = store.periodRules.monthInterval(containing: anchor),
                  let values = snapshot(interval, parents: true) else { continue }
            flows.append(.init(id: interval.start, snapshot: values))
            if offset == 0 { summary = values }
        }
        detailed = snapshot(period, parents: false)
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let cutoff = LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: asOfToday, now: now, calendar: calendar)
        guard let trendEnd = LedgerAssetsUIPolicy.trendCutoff(for: period, displayCutoff: cutoff) else {
            assetNotice = "此期间在今日之后。"
            return
        }
        let owners = AssetPreferences.ownerOptions(store: store, enabled: ownerEnabled)
        var day = period.start
        while day < trendEnd {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            guard let totals = store.assetDisplayTotals(options: owners, asOf: min(next, trendEnd)) else {
                assets.removeAll()
                assetNotice = "部分日期的资产估值暂不可用，无法绘制完整趋势。"
                return
            }
            assets.append(.init(id: day, projected: day > today, net: totals.net, assets: totals.assets, debt: totals.liabilities))
            day = next
        }
    }
}

struct StatsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @State private var data: StatisticsData?
    @State private var metric = FlowMetric.expense
    @State private var lineChart = false
    @State private var focus: Date?
    @AppStorage(AssetPreferences.cutoffKey) private var asOfToday = true
    @AppStorage(AssetPreferences.ownerKey) private var ownerEnabled = false
    @State private var assetMetric = AssetMetric.net
    @State private var expenseBreakdown = true
    @State private var parent: LedgerStatisticsCategory?

    @State private var showsBudgets = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Text("收支统计").font(.title2.bold())
                    Spacer()
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("上个月")
                    Text(controller.month, format: .dateTime.year().month()).font(.subheadline.bold())
                    Button { move(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("下个月")
                }
                VStack(spacing: 0) {
                    Button { showsBudgets = true } label: {
                        HStack {
                            Label("预算中心", systemImage: "chart.bar")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(theme.accentText)
                    Divider()
                    ReimbursementPendingMetric()
                }.ledgerCard()
                if let data {
                    trend(data)
                    breakdown(data)
                    assetTrend(data)
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .sheet(isPresented: $showsBudgets) { BudgetCenterView(date: controller.month) }
        .onAppear(perform: reload)
        .onChange(of: controller.month) { reload() }
        .onChange(of: asOfToday) { reload() }
        .onChange(of: ownerEnabled) { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(controller.store.objectWillChange.debounce(for: .milliseconds(80), scheduler: RunLoop.main)) { _ in reload() }
    }

    private func reload() {
        data = StatisticsData(store: controller.store, month: controller.month, asOfToday: asOfToday, ownerEnabled: ownerEnabled)
        focus = nil
        parent = nil
    }

    private func move(_ months: Int) {
        if let date = Calendar.current.date(byAdding: .month, value: months, to: controller.month) {
            controller.month = date
        }
    }

    private func trend(_ data: StatisticsData) -> some View {
        let color = metric == .expense ? theme.expense : metric == .income ? theme.income : theme.accent
        let selected = focus.flatMap { date in data.flows.min { abs($0.id.timeIntervalSince(date)) < abs($1.id.timeIntervalSince(date)) } }
            ?? data.flows.last
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("收支趋势").font(.headline)
                Spacer()
                Picker("图表类型", selection: $lineChart) {
                    Text("柱状").tag(false)
                    Text("折线").tag(true)
                }.pickerStyle(.segmented).frame(width: 108)
            }
            Picker("收支指标", selection: $metric) {
                ForEach(FlowMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if let selected {
                HStack {
                    Text(selected.id, format: .dateTime.month()).foregroundStyle(theme.muted)
                    Text(LedgerCurrency.display(metric.amount(selected.snapshot), code: "CNY")).bold().foregroundStyle(color)
                }.font(.caption).monospacedDigit()
            }
            Chart {
                ForEach(data.flows) { point in
                    let value = Double(metric.amount(point.snapshot)) / 100
                    if lineChart {
                        LineMark(x: .value("月", point.id), y: .value("元", value)).foregroundStyle(color).symbol(.circle)
                    } else {
                        BarMark(x: .value("月", point.id), y: .value("元", value), width: 16)
                            .foregroundStyle(color.opacity(point.id == selected?.id ? 1 : 0.55)).cornerRadius(4)
                    }
                }
                if !data.flows.isEmpty {
                    let mean = data.flows.reduce(0.0) { $0 + Double(metric.amount($1.snapshot)) / 100 } / Double(data.flows.count)
                    RuleMark(y: .value("均值", mean)).foregroundStyle(theme.muted.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .leading) { Text("均值").font(.caption2).foregroundStyle(theme.muted) }
                }
            }
            .chartXSelection(value: $focus)
            .chartXAxis { AxisMarks(values: data.flows.map(\.id)) { AxisValueLabel(format: .dateTime.month()) } }
            .frame(height: 145).monospacedDigit()
        }.ledgerCard()
    }

    private func breakdown(_ data: StatisticsData) -> some View {
        let all = expenseBreakdown ? data.summary?.expenseCategories : data.summary?.incomeCategories
        let leaves = expenseBreakdown ? data.detailed?.expenseCategories : data.detailed?.incomeCategories
        let categories = controller.store.categories
        func children(of root: LedgerStatisticsCategory) -> [LedgerStatisticsCategory] {
            guard let rootID = root.categoryID else { return [] }
            let ids = Set(categories.filter { $0.parentID == rootID }.map(\.id))
            guard !ids.isEmpty else { return [] }
            return (leaves ?? []).filter { row in
                row.categoryID.map { $0 == rootID || ids.contains($0) } ?? false
            }
        }
        let rows = parent.map { children(of: $0) } ?? all ?? []
        let total = rows.reduce(Decimal(0)) { $0 + Decimal($1.amount) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(parent?.name ?? "分类占比").font(.headline)
                Spacer()
                if parent != nil {
                    Button("返回一级") { parent = nil }.font(.caption)
                }
                Picker("分类口径", selection: $expenseBreakdown) {
                    Text("支出").tag(true)
                    Text("收入").tag(false)
                }.pickerStyle(.segmented).frame(width: 104).onChange(of: expenseBreakdown) { parent = nil }
            }
            if rows.isEmpty {
                Text(data.summary == nil ? "统计暂不可用" : "本月暂无该类收支").font(.subheadline).foregroundStyle(theme.muted).padding(.vertical)
            } else {
                ZStack {
                    Chart(Array(rows.enumerated()), id: \.element.id) { index, row in
                        SectorMark(angle: .value("金额", Double(row.amount)), innerRadius: .ratio(0.71), angularInset: 1)
                            .foregroundStyle(chartColor(index))
                            .accessibilityLabel(row.name)
                            .accessibilityValue(LedgerCurrency.display(row.amount, code: "CNY"))
                    }.chartAngleSelection(value: Binding<Double?>(get: { nil }, set: { angle in
                        guard parent == nil, let angle else { return }
                        var edge = 0.0
                        for row in rows {
                            edge += Double(row.amount)
                            if angle <= edge {
                                if !children(of: row).isEmpty { parent = row }
                                break
                            }
                        }
                    }))
                    VStack(spacing: 2) {
                        Text(expenseBreakdown ? "支出" : "收入").font(.caption).foregroundStyle(theme.muted)
                        Text(LedgerCurrency.display(NSDecimalNumber(decimal: total).int64Value, code: "CNY"))
                            .font(.ledgerHero(20)).minimumScaleFactor(0.55).lineLimit(1).frame(maxWidth: 104)
                    }.allowsHitTesting(false)
                }.frame(height: 158)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    let canExpand = parent == nil && !children(of: row).isEmpty
                    let fraction = Double(row.amount) / max(1, NSDecimalNumber(decimal: total).doubleValue)
                    Button {
                        if canExpand { parent = row }
                    } label: {
                        HStack {
                            Circle().fill(chartColor(index)).frame(width: 9, height: 9)
                            Text(row.name)
                            Spacer()
                            Text(fraction, format: .percent.precision(.fractionLength(1)))
                                .font(.caption).monospacedDigit().foregroundStyle(theme.muted)
                            Text(LedgerCurrency.display(row.amount, code: "CNY")).monospacedDigit()
                            if canExpand { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.muted) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.subheadline)
                }
            }
        }.ledgerCard()
    }

    private func chartColor(_ index: Int) -> Color {
        let accents = [theme.accent, Color(ledgerRGB: 0x5C94CF), Color(ledgerRGB: 0xDC9753),
                       Color(ledgerRGB: 0xA087C2), Color(ledgerRGB: 0x4AA698), Color(ledgerRGB: 0xC57E82)]
        return accents[index % accents.count]
    }

    private func assetTrend(_ data: StatisticsData) -> some View {
        let history = data.assets.filter { !$0.projected }
        let upcoming = data.assets.filter(\.projected)
        let projection = upcoming.isEmpty ? [] : Array(history.suffix(1)) + upcoming
        return VStack(alignment: .leading, spacing: 10) {
            Text("资产趋势").font(.headline)
            Toggle("仅统计至今日", isOn: $asOfToday).font(.subheadline)
            Picker("资产口径", selection: $assetMetric) {
                ForEach(AssetMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if let notice = data.assetNotice {
                Text(notice).font(.subheadline).foregroundStyle(theme.muted).padding(.vertical)
            } else {
                Chart {
                    ForEach(history) { point in
                        AreaMark(x: .value("日期", point.id), y: .value("元", point.value(assetMetric)))
                            .foregroundStyle(theme.accent.opacity(0.12))
                        LineMark(x: .value("日期", point.id), y: .value("元", point.value(assetMetric)), series: .value("区间", "历史"))
                            .foregroundStyle(theme.accent)
                    }
                    ForEach(projection) { point in
                        LineMark(x: .value("日期", point.id), y: .value("元", point.value(assetMetric)), series: .value("区间", "已录入"))
                            .foregroundStyle(theme.accent).lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    }
                }.frame(height: 126).monospacedDigit()
            }
            if !upcoming.isEmpty {
                Text("虚线按已录入的未来流水计算").font(.caption).foregroundStyle(theme.muted)
            }
        }.ledgerCard()
    }
}
