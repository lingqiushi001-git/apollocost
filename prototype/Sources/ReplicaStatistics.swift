import SwiftUI
import Charts

@MainActor final class StatisticsNavigation: ObservableObject {
    @Published var cycle: StatisticsCycle = .year
    @Published var date = ReplicaPreviewClock.now
    @Published var customStart = Calendar.current.dateInterval(of: .month, for: ReplicaPreviewClock.now)!.start
    @Published var customEnd = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.dateInterval(of: .month, for: ReplicaPreviewClock.now)!.end)!
    @Published var pendingDate = ReplicaPreviewClock.now
    @Published var dateField = "start"
    @Published var scope = LedgerSearchFilter()
    @Published var draft = LedgerSearchFilter()
    @Published var panel: String?
    @Published var expandedScopes: Set<String> = ["books"]
    @Published var flowKind = 0
    @Published var categoryKind = 0
    @Published var assetKind = 0
    @Published var parentCategories = true
    @Published var comparison = true
    @Published var balanceColors = true
    @Published var bars = true
    @Published var flowIndex: Int?
    @Published var assetIndex: Int?
    @Published var billsIncomeComponents = false
    @Published var billsSummary: LedgerSearchSummary?
    @Published var billsTitle = "统计账单"
    @Published var bills: LedgerSearchFilter?
    @Published var collapsedCategories: Set<String> = []
    @Published var categoryRoute: ReplicaCategoryStatisticsRoute?
}

private struct StatisticsWaterfall: Layout {
    var spacing: CGFloat = 8
    private func positions(_ width: CGFloat, subviews: Subviews) -> (CGSize, [CGRect]) {
        let count = width >= 880 ? 3 : width >= 590 ? 2 : 1
        let columnWidth = (width - CGFloat(count - 1) * spacing) / CGFloat(count)
        var bottoms = Array(repeating: CGFloat(0), count: count), frames: [CGRect] = []
        for item in subviews {
            let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] }!
            let size = item.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
            frames.append(CGRect(x: CGFloat(column) * (columnWidth + spacing), y: bottoms[column], width: columnWidth, height: size.height))
            bottoms[column] += size.height + spacing
        }
        return (CGSize(width: width, height: max(0, (bottoms.max() ?? 0) - spacing)), frames)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { positions(proposal.width ?? 1200, subviews: subviews).0 }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = positions(bounds.width, subviews: subviews).1
        for (i, item) in subviews.enumerated() { item.place(at: CGPoint(x: bounds.minX + frames[i].minX, y: bounds.minY + frames[i].minY), proposal: ProposedViewSize(frames[i].size)) }
    }
}

struct ReplicaStatisticsView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerPeriodRules) private var periodRules
    @Environment(\.ledgerAppearance) private var appearance
    @Environment(\.ledgerStatisticsDisplay) private var statisticsDisplay
    @Environment(\.ledgerReimbursementDisplay) private var reimbursementDisplay
    @ObservedObject var store: LedgerStore
    @ObservedObject var state: StatisticsNavigation
    var overlayOnly = false
    var chartOrder: [String] = ReplicaStatisticsSection.defaultOrder
    var onSelectReimbursements: ((Set<UUID>, Bool) -> Bool)? = nil
    var assetDisplayCutoff: Date?
    @Environment(\.colorScheme) private var scheme
    private let blue = Color(red: 0.125, green: 0.592, blue: 0.952), gold = Color(red: 0.96, green: 0.73, blue: 0.18)
    private var expenseColor: Color { appearance.expenseColor }
    private var incomeColor: Color { appearance.incomeColor }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var secondary: Color { Color.primary.opacity(0.47) }
    private var document: LedgerDocument { store.searchDocument }
    private var period: DateInterval {
        if state.cycle.isRange { return LedgerStatisticsPeriod.range(start: state.customStart, end: state.customEnd) }
        return LedgerOverviewPeriod.interval(state.cycle, at: state.date, rules: periodRules)
    }
    private func snapshot(_ interval: DateInterval) -> LedgerStatisticsSnapshot? { LedgerStatisticsEngine.snapshot(document: document, scope: state.scope, period: interval, groupsParents: state.parentCategories, showsHidden: store.showsHiddenAccountsAndBills) }
    private var totals: LedgerStatisticsSnapshot? { snapshot(period) }
    private var pendingReimbursementTotal: Int64? {
        guard reimbursementDisplay.pendingAllDates else { return totals?.pending }
        return reimbursementDisplay.statisticsPending(document: document, scope: state.scope, period: period,
            showsHidden: store.showsHiddenAccountsAndBills)
    }
    private var categories: [LedgerStatisticsCategory] { state.categoryKind == 0 ? totals?.expenseCategories ?? [] : totals?.incomeCategories ?? [] }
    private var intervals: [DateInterval] { LedgerStatisticsPeriod.buckets(in: period, cycle: state.cycle) }
    private var buckets: [LedgerStatisticsSnapshot?] { intervals.map(snapshot) }
    private var averageDivisor: Int64 { Int64(max(1, intervals.filter { $0.start <= ReplicaPreviewClock.now }.count)) }
    private func roundedAverage(_ value: Int64?) -> Int64? {
        guard let value else { return nil };var d = Decimal(value) / Decimal(averageDivisor), result = Decimal();NSDecimalRound(&result, &d, 0, .plain);return NSDecimalNumber(decimal: result).int64Value
    }
    private var title: String {
        switch state.cycle {
        case .year: return String(Calendar.current.component(.year, from: state.date)) + "年"
        case .month: return period.start.formatted(.dateTime.year().month(.twoDigits))
        case .week: return LedgerStatisticsPeriod.weekTitle(period)
        case .custom: return "范围统计"
        case .all: return "全部时间"
        }
    }
    var body: some View {
        Group {
            if overlayOnly { modalOverlay }
            else { statisticsContent }
        }
    }
    private var statisticsContent: some View {
        ScrollView {
            VStack(spacing: 8) {
                periodBar
                StatisticsWaterfall {
                    ForEach(visibleChartOrder, id: \.self) { id in
                        statisticsSection(id)
                    }
                }
            }.padding(.horizontal, 15).padding(.top, 9).padding(.bottom, 25)
        }.scrollIndicators(.hidden).background(background).buttonStyle(.plain)
        .onChange(of: periodRules) { _ in
            state.flowIndex = nil
            state.assetIndex = nil
        }
        .allowsHitTesting(state.panel == nil).accessibilityHidden(state.panel != nil)
        .sheet(isPresented: Binding(get: { state.bills != nil }, set: { if !$0 { state.bills = nil } })) { if let bills = state.bills { ReplicaSearchView(store: store, title: state.billsTitle, initialFilter: bills, close: { state.bills = nil }, initialSummary: state.billsSummary, presentsIncomeComponents: state.billsIncomeComponents) } }
        .sheet(item: $state.categoryRoute) { route in ReplicaCategoryStatisticsView(store: store, route: route, close: { state.categoryRoute = nil }) }
    }
    private var visibleChartOrder: [String] {
        ReplicaStatisticsSection.normalized(chartOrder).filter { id in
            !state.cycle.isRange || (id != ReplicaStatisticsSection.flowTrend.rawValue && id != ReplicaStatisticsSection.assetTrend.rawValue)
        }
    }
    @ViewBuilder private func statisticsSection(_ id: String) -> some View {
        switch ReplicaStatisticsSection(rawValue: id) {
        case .incomeExpense:
            metrics("收支统计", icon: "main_money", values: [("支出", totals?.expense), ("收入", totals?.income), ("结余", totals.map { $0.income - $0.expense }), (state.cycle.averageUnit + "支出", roundedAverage(totals?.expense)), ("退款", totals?.refund), ("退款收入", totals?.refundIncome), ("优惠", totals?.discount), ("手续费", totals?.fee)])
        case .categories: categoryCard
        case .billSummary: annualTable
        case .flowTrend: if !state.cycle.isRange { flowChart }
        case .assetTrend: if !state.cycle.isRange { assetChart }
        case .transfers:
            metrics("流转统计", icon: "chart_transfer", values: [("还款", totals?.repayments), ("收款", totals?.collections), ("转账", totals?.transfer), ("充值", totals?.recharge), ("借入", totals?.borrowed), ("借出", totals?.lent)])
        case .reimbursements:
            metrics("报销统计", icon: "main_claim", values: [("待报销", pendingReimbursementTotal), ("已报销", totals?.reimbursed), ("报销入账", totals?.reimbursementIncome), ("报销收入", totals?.reimbursementIncome)])
        case nil: EmptyView()
        }
    }
    @ViewBuilder var modalOverlay: some View {
        if let panel = state.panel {
            GeometryReader { geometry in ZStack {
                Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.panel = nil }
                if panel == "scope" { scopePanel(maxHeight: min(815, geometry.size.height - 40)) }
                else if panel == "custom" { ReplicaDatePanel(date: $state.pendingDate, close: { state.panel = nil }, confirm: commitRangeDate) }
                else if state.cycle == .year { BudgetYearPanel(selected: state.date, close: { state.panel = nil }, select: { state.date = $0; state.panel = nil }) }
                else if state.cycle == .month { ReplicaMonthPanel(selected: period.start, close: { state.panel = nil }, select: { state.date = periodRules.startOfNamedMonth($0) ?? $0; state.panel = nil }) }
                else { BudgetCalendarPanel(selected: state.date, firstWeekday: periodRules.firstWeekday, close: { state.panel = nil }, select: { state.date = $0; state.panel = nil }) }
            }.frame(width: geometry.size.width, height: geometry.size.height) }.buttonStyle(.plain).background { ReplicaModalEscapeGuard(active: true) { state.panel = nil } }
        }
    }
    private var periodBar: some View {
        HStack {
            Menu {
                ForEach(StatisticsCycle.allCases.filter { statisticsDisplay.allowsRangeChoice($0.isRange) }, id: \.self) { cycle in Button(interface[cycle.rawValue]) { if cycle == .all { resetAllDates() };state.cycle = cycle; state.flowIndex = nil; state.assetIndex = nil } }
            } label: { Text(interface[state.cycle.rawValue]) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().font(.system(size: 12, weight: .semibold)).foregroundColor(blue).tint(blue)
                .padding(.horizontal, 7).frame(height: 25).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 0.6)).accessibilityLabel("选择统计周期")
            Spacer()
            if state.cycle.isRange {
                rangeDateButton("start");Text("~").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 13);rangeDateButton("end")
            } else {
                arrow(-1)
                Button(title) { state.panel = "date" }.font(.system(size: 12, weight: .semibold)).foregroundStyle(secondary).frame(minWidth: 180).accessibilityLabel("选择统计时间")
                arrow(1)
            }
            Spacer()
            Button { state.draft = state.scope; state.panel = "scope" } label: { ReplicaIcon(name: "chart_filter", size: 11).foregroundStyle(blue).frame(width: 25, height: 25).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.06), lineWidth: 0.6)) }.accessibilityLabel("筛选统计")
        }.padding(.horizontal, 12).frame(height: 38).background(card, in: RoundedRectangle(cornerRadius: 14))
    }
    private func arrow(_ offset: Int) -> some View {
        Button { if let date = Calendar.current.date(byAdding: state.cycle.component, value: offset, to: period.start) { state.date = date; state.flowIndex = nil; state.assetIndex = nil } } label: { ReplicaIcon(name: offset < 0 ? "chart_arrow_left" : "chart_arrow_right", size: 34, template: false).frame(width: 20, height: 20) }.accessibilityLabel(offset < 0 ? "上个统计周期" : "下个统计周期")
    }
    private func heading(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) {
            if ["main_money", "main_claim", "tabbar_asset_management"].contains(icon) { ReplicaIcon(name: icon, size: 10).foregroundStyle(.white).frame(width: 13, height: 13).background(Color(red: 1, green: 0.81, blue: 0.20), in: RoundedRectangle(cornerRadius: 4)) }
            else { ReplicaIcon(name: icon, size: 13, template: false) }
            Text(interface[title]).font(.system(size: 13, weight: .semibold))
        }
    }
    private func metrics(_ title: String, icon: String, values: [(String, Int64?)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            heading(title, icon: icon).frame(height: 16)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6.5), GridItem(.flexible(), spacing: 6.5)], spacing: 6.5) {
                ForEach(values.indices, id: \.self) { i in
                    Button { showBills(label: values[i].0) } label: {
                        VStack(alignment: .leading, spacing: 3) { Text(interface[values[i].0] + " ›").font(.system(size: 12)).foregroundStyle(secondary);Text(values[i].1.map { moneyDisplay.amount($0) } ?? "—").font(.system(size: 14, weight: .semibold)) }.padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: 42.5).background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 10))
                    }.disabled(values[i].1 == nil).accessibilityLabel("统计" + values[i].0)
                }
            }
        }.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 7).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func flowValue(_ snapshot: LedgerStatisticsSnapshot?) -> Double {
        guard let snapshot else { return 0 };return Double(state.flowKind == 0 ? snapshot.expense : state.flowKind == 1 ? snapshot.income : snapshot.income - snapshot.expense) / 100
    }
    private var flowChart: some View {
        let snapshots = buckets, maximum = max(0.01, snapshots.map(flowValue).max() ?? 0), index = min(state.flowIndex ?? snapshots.firstIndex(where: { flowValue($0) != 0 }) ?? 0, max(0, snapshots.count - 1))
        return VStack(spacing: 7) {
            HStack { heading(["支出统计图", "收入统计图", "结余统计图"][state.flowKind], icon: "chart_trend");Text(interface["平均值"] + ": " + (roundedAverage(state.flowKind == 0 ? totals?.expense : state.flowKind == 1 ? totals?.income : totals.map { $0.income - $0.expense }).map { moneyDisplay.amount($0) } ?? "—")).font(.system(size: 9)).foregroundStyle(secondary);Spacer();Button { state.bars.toggle() } label: { ReplicaIcon(name: "tabbar_chart", size: 16).foregroundStyle(secondary).frame(width: 25, height: 20).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6)) }.accessibilityLabel("切换统计图样式") }
            HStack { if !intervals.isEmpty && (snapshots.contains(where: { flowValue($0) != 0 }) || !state.bars) { Button { showBills(interval: intervals[index]) } label: { Text(bucketLabel(intervals[index].start) + " " + moneyDisplay.amount(Int64((flowValue(snapshots[index]) * 100).rounded())) + " ›").font(.system(size: 11)).padding(.horizontal, 7).frame(height: 20).background(Color.primary.opacity(0.02), in: Capsule()) } };Spacer() }.frame(height: 20)
            Chart {
                ForEach(intervals.indices, id: \.self) { i in
                    if state.bars {
                        RectangleMark(xStart: .value("起", Double(i) - 0.33), xEnd: .value("止", Double(i) + 0.33), yStart: .value("基线", 0.0), yEnd: .value("背景", maximum)).foregroundStyle(Color.primary.opacity(0.15)).cornerRadius(5)
                        if flowValue(snapshots[i]) != 0 { RectangleMark(xStart: .value("起", Double(i) - 0.33), xEnd: .value("止", Double(i) + 0.33), yStart: .value("基线", 0.0), yEnd: .value("金额", flowValue(snapshots[i]))).foregroundStyle(state.flowKind == 1 ? incomeColor : expenseColor).cornerRadius(5) }
                    } else {
                        RuleMark(x: .value("网格", Double(i))).foregroundStyle(Color.primary.opacity(scheme == .dark ? 0.16 : 0.08)).lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3]))
                        LineMark(x: .value("序号", Double(i)), y: .value("金额", flowValue(snapshots[i]))).foregroundStyle(state.flowKind == 1 ? incomeColor : expenseColor).lineStyle(StrokeStyle(lineWidth: 1.5))
                        if i == index { PointMark(x: .value("序号", Double(i)), y: .value("金额", flowValue(snapshots[i]))).symbol { Circle().fill(card).frame(width: 6, height: 6).overlay(Circle().stroke(state.flowKind == 1 ? incomeColor : expenseColor, lineWidth: 1)) } }
                    }
                }
            }.chartYScale(domain: min(0, snapshots.map(flowValue).min() ?? 0)...maximum)
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 6)) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])).foregroundStyle(Color.primary.opacity(scheme == .dark ? 0.16 : 0.08));AxisValueLabel { if let amount = value.as(Double.self) { Text(amount == 0 ? "0" : String(format: "%.2f", amount)).font(.system(size: 9)) } } } }
                .chartYAxis(state.bars ? .hidden : .visible).chartXAxis(.hidden).padding(.bottom, 15)
                .frame(height: 143).chartOverlay { proxy in GeometryReader { geometry in
                    let frame = geometry[proxy.plotAreaFrame]
                    chartDateLabels(proxy, frame: frame)
                    Rectangle().fill(.clear).contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { event in if let raw: Double = proxy.value(atX: event.location.x - frame.minX) { let i = Int(raw.rounded());if intervals.indices.contains(i) { state.flowIndex = i } } })
                } }
            segmented(["支出", "收入", "结余"], selection: $state.flowKind)
        }.padding(12).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private var categoryCard: some View {
        let total = categories.reduce(Int64(0)) { $0 + $1.amount }
        let callouts = ReplicaDonutCalloutLayout(amounts: categories.map(\.amount), total: total)
        return VStack(spacing: 8) {
            HStack {
                heading(state.categoryKind == 0 ? "支出分类详情" : "收入分类详情", icon: "chart_classfication");Spacer(minLength: 0)
                if !state.cycle.isRange { Button(state.comparison ? "显示环比金额⇄" : "隐藏环比金额⇄") { state.comparison.toggle() }.font(.system(size: 10, weight: .semibold)).foregroundStyle(secondary) }
                Button(state.parentCategories ? "一级分类⇄" : "全部分类⇄") { state.parentCategories.toggle() }.font(.system(size: 10, weight: .semibold)).foregroundStyle(secondary)
            }
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 30.5).frame(width: 123.5, height: 123.5)
                ForEach(Array(categories.enumerated()), id: \.element.id) { i, item in
                    let before = categories.prefix(i).reduce(Int64(0)) { $0 + $1.amount }
                    Circle().trim(from: total > 0 ? Double(before) / Double(total) : 0, to: total > 0 ? Double(before + item.amount) / Double(total) : 0).stroke(categoryColor(i), lineWidth: 30.5).frame(width: 123.5, height: 123.5).rotationEffect(.degrees(-90))
                }
                Circle().stroke(Color.black.opacity(0.3), lineWidth: 1).frame(width: 95, height: 95)
                VStack(spacing: 4) { Text(state.categoryKind == 0 ? "总支出⇄" : "总收入⇄").font(.system(size: 10)).foregroundStyle(secondary);Text(totals == nil ? "—" : moneyDisplay.amount(total)).font(.system(size: 14, weight: .semibold)) }
            }.frame(width: 124, height: 124).overlay { donutLabels(total: total, layout: callouts) }.frame(maxWidth: .infinity).frame(height: 190 + callouts.extraPadding * 2)
            segmented(["支出", "收入"], selection: $state.categoryKind)
            ForEach(Array(categories.enumerated()), id: \.element.id) { i, item in
                Button {
                    if item.categoryID != nil || ["transfer-discount", "transfer-fee", "refund-excess"].contains(item.id) {
                        state.categoryRoute = ReplicaCategoryStatisticsRoute(categoryKey: item.id, name: item.name, income: state.categoryKind == 1, groupsParents: state.parentCategories, scope: state.scope, cycle: state.cycle, date: state.date, customStart: state.customStart, customEnd: state.customEnd)
                    } else {
                        var filter = baseBills()
                        filter.entryIdentities = item.entryIdentities
                        state.billsTitle = item.name
                        state.billsIncomeComponents = false
                        var summary = LedgerSearchEngine.summary(document.entries.filter { item.entryIdentities.contains(LedgerSearchEntryIdentity($0)) }, document: document)
                        if state.categoryKind == 0 { summary?.expense = item.amount; summary?.income = 0 }
                        else { summary?.income = item.amount; summary?.expense = 0 }
                        state.billsSummary = summary
                        state.bills = filter
                    }
                } label: {
                    HStack(spacing: 8) {
                        ReplicaIcon(name: ReplicaAssets.categoryNames[item.name] ?? "转账", size: 19).foregroundStyle(.white).frame(width: 27, height: 27).background(appearance.categoryIconColor(categoryID: item.categoryID, categories: document.categories, fallback: categoryColor(i)), in: Circle())
                        VStack(spacing: 4) {
                            HStack(spacing: 4) { Text(item.name).font(.system(size: 12, weight: .semibold));Text(total > 0 ? String(format: "%.2f%%", Double(item.amount) * 100 / Double(total)) : "0.00%").font(.system(size: 10)).foregroundStyle(secondary);Spacer(minLength: 0);if state.comparison && !state.cycle.isRange { Text(categoryChange(item)).font(.system(size: 8)).foregroundStyle(categoryColor(i)) };Text(moneyDisplay.amount(item.amount)).font(.system(size: 11)) }
                            HStack { GeometryReader { g in Capsule().fill(categoryColor(i)).frame(width: total > 0 ? g.size.width * Double(item.amount) / Double(total) : 0) }.frame(height: 4);Text("\(categoryRecordCount(item))笔").font(.system(size: 9)).foregroundStyle(secondary).frame(width: 40, alignment: .trailing) }
                        }
                    }.frame(height: 35).contentShape(Rectangle())
                }.accessibilityLabel("统计分类" + item.name)
            }
        }.padding(12).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func categoryColor(_ index: Int) -> Color { [state.categoryKind == 0 ? expenseColor : incomeColor, gold, .green, .purple, .pink, .cyan][index % 6] }
    private func categoryChange(_ item: LedgerStatisticsCategory) -> String {
        let previous = Calendar.current.date(byAdding: state.cycle.component, value: -1, to: period.start)!
        let old = snapshot(DateInterval(start: previous, end: period.start))
        let values = state.categoryKind == 0 ? old?.expenseCategories : old?.incomeCategories
        let difference = item.amount - (values?.first { $0.id == item.id }?.amount ?? 0)
        return (difference >= 0 ? "▲" : "▼") + moneyDisplay.amount(abs(difference))
    }
    private var annualTable: some View {
        let tableIntervals = intervals
        let tableBuckets = tableIntervals.map(snapshot)
        let capturedNow = ReplicaPreviewClock.now
        let indexes = tableIntervals.indices.filter { index in
            let hasIncomeOrExpense = tableBuckets[index].map {
                !($0.sourceIdentities["income"] ?? []).isEmpty || !($0.sourceIdentities["expense"] ?? []).isEmpty
            }
            return statisticsDisplay.showsSummaryPeriod(begin: tableIntervals[index].start,
                                                        hasIncomeOrExpense: hasIncomeOrExpense,
                                                        now: capturedNow)
        }.reversed()
        return VStack(spacing: 10) {
            HStack { heading(state.cycle.tablePrefix + "账单汇总 (CNY)", icon: "tabbar_asset_management");Spacer();Button(state.balanceColors ? "显示结余颜色⇄" : "隐藏结余颜色⇄") { state.balanceColors.toggle() }.font(.system(size: 10, weight: .semibold)).foregroundStyle(secondary) }
            VStack(spacing: 0) {
                HStack { Text(interface["日期"]);Spacer();Text(interface["支出"]);Spacer();Text(interface["收入"]);Spacer();Text(interface["结余"]) }.font(.system(size: 13, weight: .bold)).padding(.horizontal, 18).frame(height: 27)
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                tableRow("总计", income: totals?.income, expense: totals?.expense)
                tableRow(state.cycle.averageUnit, income: roundedAverage(totals?.income), expense: roundedAverage(totals?.expense))
                ForEach(Array(indexes), id: \.self) { index in Button { showBills(interval: tableIntervals[index]) } label: { tableRow(tableDateLabel(tableIntervals[index].start), income: tableBuckets[index]?.income, expense: tableBuckets[index]?.expense) } }
            }.background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 16))
        }.padding(12).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func tableRow(_ label: String, income: Int64?, expense: Int64?) -> some View {
        HStack(spacing: 4) { Text(label).frame(maxWidth: .infinity, alignment: .leading);Text(expense.map { moneyDisplay.amount($0) } ?? "—").frame(maxWidth: .infinity, alignment: .trailing);Text(income.map { moneyDisplay.amount($0) } ?? "—").frame(maxWidth: .infinity, alignment: .trailing);Text(income.flatMap { i in expense.map { moneyDisplay.amount(i - $0) } } ?? "—").foregroundStyle(state.balanceColors ? (income ?? 0) >= (expense ?? 0) ? incomeColor : expenseColor : .primary).frame(maxWidth: .infinity, alignment: .trailing) }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 18).frame(height: 27)
    }
    private func categoryRecordCount(_ item: LedgerStatisticsCategory) -> Int { item.entryIdentities.count }
    private var assetChart: some View {
        let amounts = intervals.map { interval -> Int64? in
            guard let cutoff = LedgerAssetsUIPolicy.trendCutoff(for: interval, displayCutoff: assetDisplayCutoff),
                  let totals = store.assetDisplayTotals(options: .init(isMultiBookEnabled: true), asOf: cutoff, statisticsScope: state.scope) else { return nil }
            return state.assetKind == 0 ? totals.net : state.assetKind == 1 ? totals.assets : totals.liabilities
        }
        let values = amounts.map { $0.map { Double($0) / 100 } }
        let segments: [Int] = {
            var segment = 0
            return amounts.map { amount in
                if amount == nil { segment += 1 }
                return segment
            }
        }()
        let index = min(state.assetIndex ?? intervals.firstIndex(where: { $0.start <= ReplicaPreviewClock.now && $0.end > ReplicaPreviewClock.now }) ?? max(0, values.count - 1), max(0, values.count - 1))
        return VStack(spacing: 8) {
            HStack { heading(LedgerAssetMetric.allCases[state.assetKind].chartTitle, icon: "chart_trend").accessibilityElement(children: .ignore).accessibilityLabel(LedgerAssetMetric.allCases[state.assetKind].chartTitle);Spacer() }
            Chart {
                if assetDisplayCutoff != nil {
                    ForEach(intervals.indices, id: \.self) { index in
                        RuleMark(x: .value("序号", Double(index))).foregroundStyle(.clear)
                    }
                }
                ForEach(intervals.indices, id: \.self) { i in
                    if let value = values[i] {
                        AreaMark(x: .value("序号", Double(i)), y: .value("资产", value), series: .value("连续区间", segments[i])).foregroundStyle(gold.opacity(0.18))
                        LineMark(x: .value("序号", Double(i)), y: .value("资产", value), series: .value("连续区间", segments[i])).foregroundStyle(gold).lineStyle(StrokeStyle(lineWidth: 1.5))
                        if i == index { PointMark(x: .value("序号", Double(i)), y: .value("资产", value)).foregroundStyle(gold).symbolSize(16) }
                    }
                }
            }.chartYScale(domain: assetAxisDomain(values.compactMap { $0 }))
                .chartPlotStyle { plot in plot.clipped() }
                .chartXAxis { AxisMarks(values: axisIndexes) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])); } }.chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3]));AxisValueLabel { if let amount = value.as(Double.self) { Text(amount == 0 ? "0" : abs(amount) >= 10000 ? String(format: "%.2fw", amount / 10000) : String(format: "%.2f", amount)).font(.system(size: 9)) } } } }.chartXAxis(.hidden).padding(.bottom, 15).frame(height: 145)
                .chartOverlay { proxy in GeometryReader { geometry in
                    let frame = geometry[proxy.plotAreaFrame]
                    chartDateLabels(proxy, frame: frame, clampsEdges: false)
                    if intervals.indices.contains(index), let x = proxy.position(forX: Double(index)) {
                        Text(bucketLabel(intervals[index].start) + " " + (amounts[index].map { moneyDisplay.amount($0) } ?? "—"))
                            .font(.system(size: 11, weight: .semibold)).padding(.horizontal, 7).frame(height: 20)
                            .background(card, in: Capsule())
                            .position(x: min(max(frame.minX + x, 65), max(65, geometry.size.width - 65)), y: frame.minY - 14)
                            .allowsHitTesting(false)
                    }
                    Rectangle().fill(.clear).contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { event in
                        if let raw: Double = proxy.value(atX: event.location.x - frame.minX) { let i = Int(raw.rounded());if intervals.indices.contains(i) { state.assetIndex = i } }
                    })
                } }.padding(.top, 14)
            segmented(["净资产", "总资产", "总负债"], selection: $state.assetKind, compact: true)
        }.padding(12).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func segmented(_ titles: [String], selection: Binding<Int>, compact: Bool = false) -> some View {
        HStack(spacing: 0) { ForEach(titles.indices, id: \.self) { i in Button { selection.wrappedValue = i } label: { Text(interface[titles[i]]).font(.system(size: compact ? 10 : 11, weight: selection.wrappedValue == i ? .semibold : .regular)).padding(.horizontal, compact ? 5 : 8).frame(height: 20).background(selection.wrappedValue == i ? Color.primary.opacity(0.09) : .clear, in: Capsule()) } } }.padding(1.5).background(Color.primary.opacity(0.1), in: Capsule()).frame(height: 26)
    }
    private func bucketLabel(_ date: Date) -> String {
        if state.cycle.isRange { return String(Calendar.current.component(.year, from: date)) }
        let formatter = DateFormatter();formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = state.cycle == .year ? "yyyy年MM月" : "MM月dd日"
        return formatter.string(from: date)
    }
    private func assetAxisDomain(_ values: [Double]) -> ClosedRange<Double> {
        guard let low = values.min(), let high = values.max(), low.isFinite, high.isFinite else { return 0...1 }
        let span = high - low
        let padding = span > 0 ? span * 0.12 : max(1, abs(low) * 0.1)
        let lower = low >= 0 ? max(0, low - padding) : low - padding
        return lower...max(lower + 0.01, high + padding)
    }
    private func chartDateLabels(_ proxy: ChartProxy, frame: CGRect, clampsEdges: Bool = true) -> some View {
        ZStack {
            ForEach(axisIndexes, id: \.self) { i in
                if let x = proxy.position(forX: Double(i)), intervals.indices.contains(i) {
                    Text(shortLabel(intervals[i].start)).font(.system(size: 9)).foregroundStyle(secondary).frame(width: 35).position(x: frame.minX + (clampsEdges ? min(max(17.5, x), max(17.5, frame.width - 17.5)) : x), y: frame.maxY + 8)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private var axisIndexes: [Int] { intervals.count > 15 ? [0, max(0, intervals.count / 2 - 1), max(0, intervals.count - 1)] : Array(intervals.indices) }
    private func shortLabel(_ date: Date) -> String { state.cycle == .year || state.cycle == .all ? String(Calendar.current.component(.month, from: date)) + "月" : String(Calendar.current.component(.month, from: date)) + "-" + String(Calendar.current.component(.day, from: date)) }
    private func tableDateLabel(_ date: Date) -> String { state.cycle.isRange ? String(Calendar.current.component(.year, from: date)) : shortLabel(date) }
    private func donutLabels(total: Int64, layout: ReplicaDonutCalloutLayout) -> some View {
        ZStack {
            if total > 0 {
                ForEach(layout.items) { callout in
                    let index = callout.id, item = categories[index]
                    let angle = callout.angle, side = callout.side
                    let bend = callout.bend, end = callout.end
                    Path { path in path.move(to: CGPoint(x: 62 + 77 * cos(angle), y: 62 + 77 * sin(angle)));path.addLine(to: bend);path.addLine(to: end) }.stroke(categoryColor(index), lineWidth: 0.8)
                    VStack(spacing: 0) { Text(String(format: "%.2f%%", Double(item.amount) * 100 / Double(total)));Text(item.name).lineLimit(1) }.font(.system(size: 7)).frame(width: 40).position(x: end.x + side * 20, y: end.y + 3)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func baseBills(interval: DateInterval? = nil) -> LedgerSearchFilter { var filter = state.scope;filter.time = .custom;let selected = interval ?? period;filter.start = selected.start;filter.end = Calendar.current.date(byAdding: .day, value: -1, to: selected.end);return filter }
    private func showBills(interval: DateInterval) { state.billsTitle = "统计账单";state.billsIncomeComponents = false;state.billsSummary = nil;state.bills = baseBills(interval: interval) }
    private func showBills(label: String) {
        if label == "待报销" || label == "已报销" {
            let books = state.scope.scopedBookIDs(in: document)
            guard !books.isEmpty else { return }
            if onSelectReimbursements?(books, label == "已报销") == true { return }
        }
        var filter = baseBills()
        let keys = ["支出": "expense", "月均支出": "expense", "日均支出": "expense", "年均支出": "expense", "收入": "income", "退款": "refund", "退款收入": "refundIncome", "优惠": "discount", "手续费": "fee", "转账": "transfer", "还款": "repayments", "充值": "recharge", "收款": "collections", "借入": "borrowed", "借出": "lent", "待报销": "pending", "已报销": "reimbursed", "报销入账": "reimbursementIncome", "报销收入": "reimbursementIncome"]
        if let key = keys[label] { filter.entryIdentities = totals?.sourceIdentities[key] ?? [] }
        var summary = LedgerSearchEngine.summary(document.entries.filter { filter.entryIdentities?.contains(LedgerSearchEntryIdentity($0)) ?? true }, document: document)
        if label == "收入" { summary?.income = totals?.income ?? 0;summary?.expense = 0 }
        if ["支出", "月均支出", "日均支出", "年均支出"].contains(label) { summary?.expense = totals?.expense ?? 0;summary?.income = 0 }
        state.billsIncomeComponents = ["收入", "退款收入"].contains(label)
        state.billsSummary = summary;state.billsTitle = label + "账单";state.bills = filter
    }
    private func resetAllDates() {
        let first = (document.entries.map(\.accountingDate) + document.books.map(\.createdAt)).min() ?? ReplicaPreviewClock.now
        let last = max(document.entries.map(\.accountingDate).max() ?? ReplicaPreviewClock.now, ReplicaPreviewClock.now)
        state.customStart = Calendar.current.dateInterval(of: .month, for: first)!.start
        state.customEnd = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.dateInterval(of: .month, for: last)!.end)!
    }
    private func rangeDateButton(_ field: String) -> some View {
        let value = field == "start" ? state.customStart : state.customEnd
        let f = DateFormatter();f.dateFormat = "yyyy/MM/dd"
        return Button { state.dateField = field;state.pendingDate = value;state.panel = "custom" } label: {
            HStack(spacing: 3) { Text(f.string(from: value)).foregroundStyle(secondary);Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(blue) }.font(.system(size: 12, weight: .semibold))
        }.accessibilityLabel(field == "start" ? "统计开始日期" : "统计结束日期")
    }
    private func commitRangeDate() {
        let chosen = Calendar.current.startOfDay(for: state.pendingDate)
        if state.dateField == "start" { state.customStart = chosen;if state.customEnd < chosen { state.customEnd = chosen } }
        else { state.customEnd = chosen;if state.customStart > chosen { state.customStart = chosen } }
        state.cycle = .custom;state.flowIndex = nil;state.assetIndex = nil;state.panel = nil
    }
    private var scopeContentHeight: CGFloat {
        var height: CGFloat = 154
        if state.expandedScopes.contains("books") {
            height += max(0, CGFloat(document.books.count) * 46 - 1)
        }
        if state.expandedScopes.contains("accounts") {
            height += max(0, CGFloat(document.accounts.filter { !$0.isArchived }.count) * 46 - 1)
        }
        if state.expandedScopes.contains("tags") {
            let tags = document.tags.filter { $0.isArchived != true }
            if !tags.isEmpty {
                var lines = 1, used: CGFloat = 0
                for tag in tags {
                    let width = (tag.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + 10
                    if used > 0 && used + 8 + width > 347 { lines += 1; used = width }
                    else { used += (used > 0 ? 8 : 0) + width }
                }
                height += CGFloat(lines) * 25 + CGFloat(lines - 1) * 8 + 20
            } else { height += 20 }
        }
        return height
    }
    private func scopePanel(maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack { Button { state.panel = nil } label: { ReplicaIcon(name: "filter_record_close", size: 16) }.accessibilityLabel("取消统计筛选");Spacer();Text(interface["筛选"]).font(.system(size: 13, weight: .bold));Spacer();Button(interface["完成"]) { state.scope = state.draft;state.panel = nil }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue) }.padding(.horizontal, 16).frame(height: 39)
            ScrollView {
                VStack(spacing: 0) {
                    scopeHeader("筛选标签", key: "tags") { state.draft.tagIDs = [] }
                    if state.expandedScopes.contains("tags") {
                        ReplicaTagFlowLayout(spacing: 8) { ForEach(document.tags.filter { $0.isArchived != true }) { tag in Button(tag.name) { if state.draft.tagIDs.contains(tag.id) { state.draft.tagIDs.remove(tag.id) } else { state.draft.tagIDs.insert(tag.id) } }.font(.system(size: 12)).padding(5).background(state.draft.tagIDs.contains(tag.id) ? blue.opacity(0.25) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6)) } }.padding(10).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
                    }
                    scopeHeader("筛选账本", key: "books") { state.draft.bookIDs = []; state.draft.excludesArchivedBooks = false }
                    Toggle("排除已归档账本", isOn: $state.draft.excludesArchivedBooks).toggleStyle(.switch)
                    if state.expandedScopes.contains("books") { VStack(spacing: 0) { ForEach(document.books.sorted { $0.sortOrder < $1.sortOrder }) { book in
                        Button { if state.draft.bookIDs.contains(book.id) { state.draft.bookIDs.remove(book.id) } else { state.draft.bookIDs.insert(book.id) } } label: { HStack(spacing: 8) { scopeBookIcon(book);Text(book.name + (book.isArchived ? "（已归档）" : ""));Spacer();Image(systemName: state.draft.bookIDs.contains(book.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(state.draft.bookIDs.contains(book.id) ? blue : secondary) }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).frame(height: 45) };if book.id != document.books.sorted(by: { $0.sortOrder < $1.sortOrder }).last?.id { Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1).padding(.leading, 10) }
                    } }.background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18)) }
                    scopeHeader("筛选账户", key: "accounts") { state.draft.accountIDs = [] }
                    if state.expandedScopes.contains("accounts") {
                        VStack(spacing: 0) {
                            ForEach(document.accounts.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }) { account in
                                scopeAccountRow(account)
                                if account.id != document.accounts.filter({ !$0.isArchived }).sorted(by: { $0.sortOrder < $1.sortOrder }).last?.id {
                                    Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1).padding(.leading, 10)
                                }
                            }
                        }.background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
                    }
                }.padding(.horizontal, 9).padding(.bottom, 26)
            }.scrollIndicators(.hidden).frame(height: min(maxHeight - 39, scopeContentHeight))
        }.frame(width: 385).background(background, in: RoundedRectangle(cornerRadius: 20)).buttonStyle(.plain)
    }
    private func scopeAccountRow(_ account: LedgerAccount) -> some View {
        Button {
            if state.draft.accountIDs.contains(account.id) { state.draft.accountIDs.remove(account.id) }
            else { state.draft.accountIDs.insert(account.id) }
        } label: {
            HStack(spacing: 8) {
                ReplicaAccountGlyph(account: account, size: 27)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name).font(.system(size: 13, weight: .semibold))
                    Text(account.note.flatMap { $0.isEmpty ? nil : "[" + account.displayType.title + "] " + $0 } ?? account.displayType.title)
                        .font(.system(size: 11)).foregroundStyle(secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: state.draft.accountIDs.contains(account.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(state.draft.accountIDs.contains(account.id) ? blue : secondary)
            }.padding(.horizontal, 10).frame(height: 45)
        }.accessibilityLabel(account.name).accessibilityValue(state.draft.accountIDs.contains(account.id) ? "已选择" : "未选择")
    }
    private func scopeBookIcon(_ book: LedgerBook) -> some View {
        let n = UInt64(book.colorHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFFCA45
        let color = Color(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
        return ReplicaBookIcon(symbol: book.symbolName, size: book.symbolName.hasPrefix("emoji_") || book.symbolName.hasPrefix("color_") ? 24 : 18)
            .foregroundStyle(.white).frame(width: 27, height: 27).background(color, in: Circle())
    }
    private func scopeHeader(_ title: String, key: String, reset: @escaping () -> Void) -> some View {
        HStack { Button { if state.expandedScopes.contains(key) { state.expandedScopes.remove(key) } else { state.expandedScopes.insert(key) } } label: { Text(title + (state.expandedScopes.contains(key) ? " ﹀" : " ›")) };Spacer();if key == "tags" { Button(state.draft.matchesAllTags ? "匹配规则：所有标签⇄" : "匹配规则：任意标签⇄") { state.draft.matchesAllTags.toggle() }.font(.system(size: 10.5, weight: .semibold)).padding(4).background(Color.primary.opacity(0.04), in: Capsule()) };Button("重置筛选", action: reset).accessibilityLabel("重置" + title).font(.system(size: 10.5, weight: .semibold)).padding(4).background(Color.primary.opacity(0.04), in: Capsule()) }.font(.system(size: 13.5, weight: .semibold)).foregroundStyle(secondary).frame(height: 30)
    }
}
