import ApolloCostCore
import Charts
import SwiftUI

private enum FlowMetric: String, CaseIterable {
    case expense = "支出", income = "收入", balance = "结余"

    func amount(_ snapshot: LedgerStatisticsSnapshot) -> Int64? {
        switch self {
        case .expense: snapshot.expense
        case .income: snapshot.income
        case .balance: StatisticsLabels.balance(income: snapshot.income, expense: snapshot.expense)
        }
    }

    func color(_ theme: LedgerTheme) -> Color {
        switch self {
        case .expense: theme.expense
        case .income: theme.income
        case .balance: theme.accentText
        }
    }
}

private enum AssetMetric: String, CaseIterable {
    case net = "净资产", assets = "总资产", debt = "总负债"
}

private enum CategoryComparison: String, CaseIterable {
    case off = "关闭", previous = "环比", year = "同比"

    func period(before current: DateInterval, cycle: StatisticsCycle, rules: LedgerPeriodRules,
                calendar: Calendar) -> DateInterval? {
        let anchor: Date?
        switch self {
        case .off: return nil
        case .previous: anchor = calendar.date(byAdding: .day, value: -1, to: current.start)
        case .year:
            if cycle == .week {
                let weeks = rules.weekCalendar(calendar)
                var components = weeks.dateComponents([.yearForWeekOfYear, .weekOfYear, .weekday], from: current.start)
                if let year = components.yearForWeekOfYear {
                    components.yearForWeekOfYear = year - 1
                }
                if let previous = weeks.date(from: components),
                   weeks.component(.yearForWeekOfYear, from: previous) == components.yearForWeekOfYear {
                    anchor = previous
                } else {
                    components.weekOfYear = 52
                    anchor = weeks.date(from: components)
                }
            } else {
                anchor = calendar.date(byAdding: .year, value: -1, to: current.start)
            }
        }
        return anchor.map { LedgerOverviewPeriod.interval(cycle, at: $0, calendar: calendar, rules: rules) }
    }
}

private struct StatisticsBucket: Identifiable {
    let period: DateInterval
    let snapshot: LedgerStatisticsSnapshot?
    var id: Date { period.start }
}

private struct StatisticsData {
    let period: DateInterval
    let scope: LedgerSearchFilter
    let totals: LedgerStatisticsSnapshot?
    let leaves: LedgerStatisticsSnapshot?
    let comparison: LedgerStatisticsSnapshot?
    let leafComparison: LedgerStatisticsSnapshot?
    let buckets: [StatisticsBucket]
    let pendingReimbursement: Int64?
    let now: Date

    var averageDivisor: Int { max(1, buckets.filter { $0.id <= now }.count) }

    func average(_ metric: FlowMetric) -> Int64? {
        totals.flatMap(metric.amount).map {
            LedgerStatisticsDisplayOptions.roundedCategoryAverage($0, divisor: averageDivisor)
        }
    }
}

private struct AssetObservation: Identifiable {
    let id: Date
    let projected: Bool
    let totals: (net: Int64, assets: Int64, liabilities: Int64)?

    func amount(_ metric: AssetMetric) -> Int64? {
        switch metric {
        case .net: totals?.net
        case .assets: totals?.assets
        case .debt: totals?.liabilities
        }
    }
}

struct StatsView: View {
    private enum Panel: String, Identifiable {
        case budgets, filters, order, reimbursements, date, bills
        var id: Self { self }
    }

    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AssetPreferences.cutoffKey) private var asOfToday = true
    @AppStorage(AssetPreferences.ownerKey) private var ownerEnabled = false
    @AppStorage("ios.statistics.colorsBalance") private var colorsBalance = true

    @State private var cycle = StatisticsCycle.month
    @State private var date = Date()
    @State private var customStart = Calendar.current.startOfDay(for: Date())
    @State private var customEnd = Calendar.current.startOfDay(for: Date())
    @State private var scope = LedgerSearchFilter()
    @State private var data: StatisticsData?
    @State private var assets: [AssetObservation] = []
    @State private var panel: Panel?
    @State private var categoryRoute: CategoryStatisticsRoute?
    @State private var billRoute: StatisticsBillRoute?

    @State private var categoryMetric = FlowMetric.expense
    @State private var groupsParents = true
    @State private var comparison = CategoryComparison.previous
    @State private var expandedCategory: String?
    @State private var selectedCategory: String?

    @State private var flowMetric = FlowMetric.expense
    @State private var bars = true
    @State private var flowSelection: Double?
    @State private var assetMetric = AssetMetric.net
    @State private var assetSelection: Double?
    @State private var initialized = false
    @State private var error: String?

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var display: LedgerStatisticsDisplayOptions {
        LedgerStatisticsDisplayOptions(allowsCustomStatisticsRange: preferences.allowsCustomStatisticsRange ?? true,
                                       showsNonConsumptionPeriods: preferences.showsNonConsumptionPeriods ?? false)
    }
    private var period: DateInterval {
        switch cycle {
        case .all:
            return allDates
        case .custom:
            return LedgerStatisticsPeriod.range(start: customStart, end: customEnd, calendar: calendar)
        case .week, .month, .year:
            return LedgerOverviewPeriod.interval(cycle, at: date, calendar: calendar, rules: store.periodRules)
        }
    }

    private var allDates: DateInterval {
        let document = store.searchDocument
        let now = Date()
        let first = min(document.entries.lazy.map(\.date).min() ?? now, document.books.lazy.map(\.createdAt).min() ?? now, now)
        let last = max(document.entries.lazy.map(\.date).max() ?? now, now)
        let start = calendar.dateInterval(of: .month, for: first)?.start ?? first
        let end = calendar.dateInterval(of: .month, for: last)?.end ?? last.addingTimeInterval(1)
        return DateInterval(start: start, end: end)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    toolbar
                    periodCard
                    if let data {
                        cards(data, width: geometry.size.width)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
        }
        .background(theme.background)
        .sheet(item: $panel) { panel in
            switch panel {
            case .budgets: BudgetCenterView(date: cycle.isRange ? controller.month : date)
            case .filters: StatisticsFilterSheet(scope: $scope, document: store.searchDocument,
                                                 showsHidden: store.showsHiddenAccountsAndBills)
            case .order: StatisticsSettingsSheet(colorsBalance: $colorsBalance)
            case .reimbursements: ReimbursementCenterView()
            case .date: dateSheet
            case .bills: if let billRoute { StatisticsBillListView(route: billRoute) }
            }
        }
        .sheet(item: $categoryRoute) { route in
            CategoryStatsDetailView(route: route)
        }
        .alert("统计偏好未保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
        .onAppear {
            if !initialized {
                date = controller.month
                let month = LedgerOverviewPeriod.interval(.month, at: date, calendar: calendar, rules: store.periodRules)
                customStart = month.start
                customEnd = previousDay(month.end)
                initialized = true
            }
            reloadPeriod()
        }
        .onChange(of: cycle) { reloadPeriod() }
        .onChange(of: date) {
            if cycle == .month, controller.month != date { controller.month = date }
            reloadPeriod()
        }
        .onChange(of: controller.month) { if cycle == .month, controller.month != date { date = controller.month } }
        .onChange(of: customStart) { if cycle == .custom { reloadPeriod() } }
        .onChange(of: customEnd) { if cycle == .custom { reloadPeriod() } }
        .onChange(of: scope) { expandedCategory = nil; reloadStatistics() }
        .onChange(of: groupsParents) { expandedCategory = nil; selectedCategory = nil }
        .onChange(of: comparison) { reloadStatistics() }
        .onChange(of: categoryMetric) { expandedCategory = nil; selectedCategory = nil }
        .onChange(of: expandedCategory) { selectedCategory = nil }
        .onChange(of: asOfToday) { reloadAssets(for: period) }
        .onChange(of: ownerEnabled) { reloadAssets(for: period) }
        .onChange(of: scenePhase) { if scenePhase == .active { reloadPeriod() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reloadPeriod() }
        .onReceive(store.objectWillChange.debounce(for: .milliseconds(80), scheduler: RunLoop.main)) { _ in
            reloadStatistics()
            reloadAssets(for: period)
        }
    }

    private func reloadPeriod() {
        expandedCategory = nil
        reloadStatistics()
        reloadAssets(for: period)
    }

    private func reloadStatistics() {
        let current = period
        let now = Date()
        let document = store.searchDocument
        let openBooks = Set(document.books.filter { !$0.isArchived }.map(\.id))
        var filter = scope
        filter.bookIDs = scope.bookIDs.isEmpty ? openBooks : scope.bookIDs.intersection(openBooks)
        if filter.bookIDs.isEmpty { filter.entryIdentities = [] }
        let showsHidden = store.showsHiddenAccountsAndBills
        func snapshot(_ interval: DateInterval, groupsParents: Bool = true) -> LedgerStatisticsSnapshot? {
            LedgerStatisticsEngine.snapshot(document: document, scope: filter, period: interval,
                                            groupsParents: groupsParents, showsHidden: showsHidden)
        }
        let totals = snapshot(current)
        let comparisonPeriod = cycle.isRange ? nil : comparison.period(before: current, cycle: cycle,
                                                                          rules: store.periodRules, calendar: calendar)
        let pending = LedgerReimbursementDisplayOptions(pendingAllDates: store.pendingReimbursementAllDates)
        data = StatisticsData(period: current, scope: filter, totals: totals,
                              leaves: snapshot(current, groupsParents: false),
                              comparison: comparisonPeriod.flatMap { snapshot($0) },
                              leafComparison: comparisonPeriod.flatMap { snapshot($0, groupsParents: false) },
                              buckets: LedgerStatisticsPeriod.buckets(in: current, cycle: cycle, calendar: calendar)
                                .map { StatisticsBucket(period: $0, snapshot: $0 == current ? totals : snapshot($0)) },
                              pendingReimbursement: pending.pendingAllDates
                                ? pending.statisticsPending(document: document, scope: filter, period: current, showsHidden: showsHidden)
                                : totals?.pending,
                              now: now)
        flowSelection = nil
        selectedCategory = nil
    }

    private func reloadAssets(for period: DateInterval) {
        assetSelection = nil
        guard !cycle.isRange else { assets = []; return }
        let now = Date()
        let tomorrow = LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: true, now: now, calendar: calendar)
        let owners = AssetPreferences.ownerOptions(store: store, enabled: ownerEnabled)
        func observation(at cutoff: Date, projected: Bool) -> AssetObservation {
            AssetObservation(id: previousDay(cutoff), projected: projected,
                             totals: store.assetDisplayTotals(options: owners, asOf: cutoff))
        }

        assets = LedgerStatisticsPeriod.buckets(in: period, cycle: cycle, calendar: calendar).flatMap { bucket -> [AssetObservation] in
            guard let cutoff = LedgerAssetsUIPolicy.trendCutoff(for: bucket, displayCutoff: asOfToday ? tomorrow : nil)
            else { return [] }
            let isFuture = tomorrow.map { cutoff > $0 } ?? false
            if isFuture, let tomorrow, bucket.start < tomorrow {
                return [observation(at: tomorrow, projected: false), observation(at: cutoff, projected: true)]
            }
            return [observation(at: cutoff, projected: isFuture)]
        }
    }

    private var toolbar: some View {
        let count = scope.bookIDs.count + scope.accountIDs.count + scope.tagIDs.count
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text("统计").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                toolbarActions(count: count)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("统计").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                toolbarActions(count: count)
            }
        }
    }

    private func toolbarActions(count: Int) -> some View {
        HStack(spacing: 12) {
            Button { panel = .budgets } label: {
                Label("预算中心", systemImage: "chart.bar").font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            Button { panel = .filters } label: {
                HStack(spacing: 4) {
                    Image(systemName: count > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    if count > 0 { Text(count, format: .number).font(.caption.bold().monospacedDigit()) }
                }
                .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("筛选")
            .accessibilityValue(count > 0 ? "已选 \(count) 项" : "未筛选")
            if scope != LedgerSearchFilter() {
                Button { scope = .init() } label: {
                    Image(systemName: "arrow.counterclockwise").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("重置统计筛选")
            }
            Button { panel = .order } label: {
                Image(systemName: "slider.horizontal.3").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("卡片排序与设置")
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accentText)
    }

    private var periodCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { cycleMenu; Spacer(minLength: 8); if !cycle.isRange { periodStepper } }
                VStack(alignment: .leading) { cycleMenu; if !cycle.isRange { periodStepper } }
            }
            if cycle == .custom {
                DatePicker("开始日期", selection: Binding(get: { customStart }, set: {
                    customStart = calendar.startOfDay(for: $0)
                    if customEnd < customStart { customEnd = customStart }
                }), displayedComponents: .date)
                DatePicker("结束日期", selection: Binding(get: { customEnd }, set: {
                    customEnd = calendar.startOfDay(for: $0)
                    if customStart > customEnd { customStart = customEnd }
                }), displayedComponents: .date)
            } else if cycle == .all {
                Text(StatisticsLabels.range(period, calendar: calendar)).font(.subheadline)
            }
            if cycle.isRange {
                Text("按年汇总。收支与资产趋势图可在周、月、年周期查看。")
                    .font(.caption).foregroundStyle(theme.muted)
            }
            if !cycle.isRange && period != LedgerOverviewPeriod.interval(cycle, at: .now, calendar: calendar, rules: store.periodRules) {
                Button("回到本期") { date = .now }.font(.subheadline).frame(minHeight: 44)
            }
        }
        .ledgerCard()
    }

    private var cycleMenu: some View {
        Menu {
            ForEach(StatisticsCycle.allCases.filter { display.allowsRangeChoice($0.isRange) }, id: \.self) { option in
                Button { cycle = option } label: {
                    if option == cycle {
                        Label(StatisticsLabels.cycle(option), systemImage: "checkmark")
                    } else {
                        Text(StatisticsLabels.cycle(option))
                    }
                }
            }
        } label: {
            Label(StatisticsLabels.cycle(cycle), systemImage: "calendar")
                .font(.subheadline.bold())
                .frame(minHeight: 44)
        }
        .accessibilityLabel("统计周期")
        .accessibilityValue(StatisticsLabels.cycle(cycle))
    }

    private var periodStepper: some View {
        HStack(spacing: 4) {
            periodArrow(-1, label: "上一期", icon: "chevron.left")
            Button { panel = .date } label: {
                Text(StatisticsLabels.period(period, cycle: cycle, calendar: calendar))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            }
            .accessibilityHint("选择统计日期")
            periodArrow(1, label: "下一期", icon: "chevron.right")
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accentText)
    }

    private func periodArrow(_ step: Int, label: String, icon: String) -> some View {
        Button {
            let current = period
            date = step < 0 ? previousDay(current.start) : current.end
        } label: {
            Image(systemName: icon).frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }

    private var dateSheet: some View {
        NavigationStack {
            LedgerForm { DatePicker("统计日期", selection: $date, displayedComponents: .date).datePickerStyle(.graphical) }
                .navigationTitle("选择统计日期")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { panel = nil } } }
        }
    }

    private func previousDay(_ exclusiveEnd: Date) -> Date {
        calendar.date(byAdding: .day, value: -1, to: exclusiveEnd) ?? exclusiveEnd
    }

    private func cards(_ data: StatisticsData, width: CGFloat) -> some View {
        let wide = horizontalSizeClass == .regular && verticalSizeClass != .compact && width >= 700
        let count = wide && !dynamicType.isAccessibilitySize ? 2 : 1
        let order = LedgerStatisticsSection.normalized(preferences.statisticsChartOrder ?? [])
        let visible = order.compactMap(LedgerStatisticsSection.init(rawValue:)).filter {
            !cycle.isRange || ($0 != .flowTrend && $0 != .assetTrend)
        }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count), spacing: 14) {
            ForEach(visible) { section in
                card(section, data: data)
            }
        }
    }

    @ViewBuilder private func card(_ section: LedgerStatisticsSection, data: StatisticsData) -> some View {
        let totals = data.totals
        switch section {
        case .incomeExpense:
            StatisticsMetrics(title: section.title, metrics: [
                ("支出", totals?.expense, theme.expense), ("收入", totals?.income, theme.income),
                ("结余", totals.flatMap(FlowMetric.balance.amount), theme.text),
                (cycle.averageUnit + "支出", data.average(.expense), theme.text),
                ("退款", totals?.refund, theme.text), ("退款收入", totals?.refundIncome, theme.text),
                ("优惠", totals?.discount, theme.text), ("手续费", totals?.fee, theme.text)
            ]) { openMetric($0, data: data) }
        case .categories: categoryCard(data)
        case .billSummary: billSummary(data)
        case .flowTrend: flowTrend(data)
        case .assetTrend: assetTrend
        case .transfers:
            StatisticsMetrics(title: section.title, metrics: [
                ("还款", totals?.repayments, theme.text), ("收款", totals?.collections, theme.text),
                ("转账", totals?.transfer, theme.text), ("充值", totals?.recharge, theme.text),
                ("借入", totals?.borrowed, theme.text), ("借出", totals?.lent, theme.text)
            ]) { openMetric($0, data: data) }
        case .reimbursements:
            VStack(alignment: .leading, spacing: 12) {
                StatisticsMetrics(title: section.title, metrics: [
                    (store.pendingReimbursementAllDates ? "待报销（全部日期）" : "待报销", data.pendingReimbursement, theme.text),
                    ("已报销", totals?.reimbursed, theme.text),
                    ("报销入账", totals?.reimbursementIncome, theme.text),
                    ("报销收入", totals?.reimbursementIncome, theme.text)
                ], usesCard: false) { openMetric($0, data: data) }
                Divider()
                Button { panel = .reimbursements } label: {
                    HStack {
                        Label("报销中心", systemImage: "doc.text")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.accentText)
            }
            .ledgerCard()
        }
    }

    private func categoryCard(_ data: StatisticsData) -> some View {
        let parents = categories(in: data.totals)
        let leaves = categories(in: data.leaves)
        let parent = groupsParents ? parents.first { $0.id == expandedCategory && !children(of: $0, in: leaves).isEmpty } : nil
        let grouped = groupsParents && parent == nil
        let categories = parent.map { children(of: $0, in: leaves) } ?? (grouped ? parents : leaves)
        let previous = grouped ? data.comparison : data.leafComparison
        let comparisonAmounts = Dictionary(uniqueKeysWithValues: self.categories(in: previous).map { ($0.id, $0.amount) })
        let total = categories.reduce(Decimal.zero) { $0 + Decimal($1.amount) }
        return VStack(alignment: .leading, spacing: 12) {
            Text("分类详情").font(.headline).accessibilityAddTraits(.isHeader)
            StatisticsChoicePicker(title: "分类收支", selection: $categoryMetric, choices: [.expense, .income])
            ViewThatFits(in: .horizontal) {
                HStack { groupingMenu; Spacer(); if !cycle.isRange { comparisonMenu } }
                VStack(alignment: .leading) { groupingMenu; if !cycle.isRange { comparisonMenu } }
            }
            if let parent {
                HStack {
                    Button("返回一级", systemImage: "chevron.left") { expandedCategory = nil }
                    Spacer(minLength: 4)
                    Button(parent.name) { openCategory(parent, grouped: true, data: data) }
                        .accessibilityLabel("查看" + parent.name + "分类统计")
                }.font(.subheadline)
            }
            if categories.isEmpty {
                StatisticsNotice(text: data.totals == nil ? "分类统计暂不可用" : "本期暂无该类收支")
            } else {
                categoryDonut(categories, total: total, title: parent?.name ?? categoryMetric.rawValue + "合计",
                              grouped: grouped, data: data)
                ForEach(Array(categories.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 4) {
                        categoryRow(item, index: index, total: NSDecimalNumber(decimal: total).doubleValue,
                                    previousAmount: previous.map { _ in comparisonAmounts[item.id] ?? 0 },
                                    grouped: grouped, data: data)
                        if grouped && !children(of: item, in: leaves).isEmpty {
                            Button { expandedCategory = item.id } label: {
                                Image(systemName: "list.bullet.indent").font(.subheadline)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(theme.accentText)
                            .accessibilityLabel("展开" + item.name + "下级分类")
                        }
                    }
                }
            }
        }
        .ledgerCard()
    }

    private var groupingMenu: some View {
        Menu {
            Picker("分类层级", selection: $groupsParents) {
                Text("一级分类").tag(true)
                Text("全部分类").tag(false)
            }
        } label: {
            Label(groupsParents ? "一级分类" : "全部分类", systemImage: "chevron.up.chevron.down")
                .font(.subheadline).frame(minHeight: 44)
        }
        .accessibilityLabel("分类层级")
        .accessibilityValue(groupsParents ? "一级分类" : "全部分类")
    }

    private var comparisonMenu: some View {
        Menu {
            Picker("分类增减", selection: $comparison) {
                ForEach(CategoryComparison.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
        } label: {
            Label(comparison == .off ? "同比／环比" : comparison.rawValue, systemImage: "arrow.up.arrow.down")
                .font(.subheadline).frame(minHeight: 44)
        }
        .accessibilityLabel("分类增减对照")
        .accessibilityValue(comparison.rawValue)
    }

    private func categories(in snapshot: LedgerStatisticsSnapshot?) -> [LedgerStatisticsCategory] {
        (categoryMetric == .income ? snapshot?.incomeCategories : snapshot?.expenseCategories) ?? []
    }

    private func children(of parent: LedgerStatisticsCategory, in leaves: [LedgerStatisticsCategory]) -> [LedgerStatisticsCategory] {
        guard parent.categoryID != nil else { return [] }
        let contributing = leaves.filter { !$0.entryIdentities.isDisjoint(with: parent.entryIdentities) }
        return contributing.contains { $0.categoryID != parent.categoryID } ? contributing : []
    }

    private func categoryDonut(_ categories: [LedgerStatisticsCategory], total: Decimal, title: String,
                              grouped: Bool, data: StatisticsData) -> some View {
        let selected = categories.first { $0.id == selectedCategory }
        let caption = selected?.name ?? title
        let value = selected.map { StatisticsLabels.money($0.amount) } ?? (total / 100).formatted(.currency(code: "CNY"))
        return VStack(spacing: 4) {
            Chart(Array(categories.enumerated()), id: \.element.id) { index, item in
                SectorMark(angle: .value("金额", Double(item.amount)), innerRadius: .ratio(0.70))
                    .foregroundStyle(categoryColor(index).opacity(selected == nil || selected?.id == item.id ? 1 : 0.35))
                    .accessibilityLabel(item.name)
                    .accessibilityValue(StatisticsLabels.money(item.amount))
            }
            .chartAngleSelection(value: Binding<Double?>(get: { nil }, set: { angle in
                guard let angle else { return }
                var upper = 0.0
                selectedCategory = categories.first { item in
                    upper += Double(item.amount)
                    return angle < upper
                }?.id ?? categories.last?.id
            }))
            .chartGesture { proxy in
                SpatialTapGesture().onEnded { point in
                    let size = proxy.plotSize
                    let radius = min(size.width, size.height) / 2
                    let distance = hypot(point.location.x - size.width / 2, point.location.y - size.height / 2)
                    if distance >= radius * 0.70 && distance <= radius {
                        proxy.selectAngleValue(at: proxy.angle(at: point.location))
                    }
                }
            }
            .overlay {
                if !dynamicType.isAccessibilitySize {
                    VStack(spacing: 2) {
                        Text(caption).font(.caption).foregroundStyle(theme.muted)
                        Text(value).font(.ledgerHero(20)).monospacedDigit().minimumScaleFactor(0.55)
                            .foregroundStyle(categoryMetric.color(theme))
                    }
                    .lineLimit(1)
                    .frame(maxWidth: 100)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(caption)
                    .accessibilityValue(value)
                }
            }
            .frame(height: 168)
            if let selected {
                Button { openCategory(selected, grouped: grouped, data: data) } label: {
                    Label("查看" + selected.name + "明细", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            } else if dynamicType.isAccessibilitySize {
                StatisticsMetric(label: caption, value: value, color: categoryMetric.color(theme))
            }
        }
    }

    private func categoryRow(_ item: LedgerStatisticsCategory, index: Int, total: Double, previousAmount: Int64?,
                             grouped: Bool, data: StatisticsData) -> some View {
        let percent = total > 0 ? Double(item.amount) / total : 0
        let change: String? = {
            guard comparison != .off, !cycle.isRange else { return nil }
            guard let previousAmount else { return comparison.rawValue + " —" }
            let delta = item.amount - previousAmount
            guard previousAmount > 0 else { return comparison.rawValue + " ▲ 新增" }
            let direction = delta < 0 ? "▼" : "▲"
            let change = abs(Double(delta) / Double(previousAmount))
            return comparison.rawValue + " " + direction + change.formatted(.percent.precision(.fractionLength(1)))
        }()
        return Button {
            openCategory(item, grouped: grouped, data: data)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        categoryLabel(item, index: index)
                        Spacer()
                        Text(StatisticsLabels.money(item.amount)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.muted)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        categoryLabel(item, index: index)
                        Text(StatisticsLabels.money(item.amount)).monospacedDigit()
                    }
                }
                Text([percent.formatted(.percent.precision(.fractionLength(1))), "\(item.entryIdentities.count) 笔", change]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(theme.muted)
                ProgressView(value: min(1, percent)).tint(categoryColor(index)).accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func categoryLabel(_ item: LedgerStatisticsCategory, index: Int) -> some View {
        Label {
            Text(item.name).font(.subheadline.weight(.semibold))
        } icon: {
            Circle().fill(categoryColor(index)).frame(width: 9, height: 9)
        }
    }

    private func categoryColor(_ index: Int) -> Color {
        let colors = [categoryMetric.color(theme), theme.transfer, Color(ledgerRGB: 0xDC9753),
                      Color(ledgerRGB: 0xA087C2), theme.accent, Color(ledgerRGB: 0xC57E82)]
        return colors[index % colors.count]
    }

    private func openCategory(_ item: LedgerStatisticsCategory, grouped: Bool, data: StatisticsData) {
        categoryRoute = CategoryStatisticsRoute(key: item.id, name: item.name,
            income: categoryMetric == .income, groupsParents: grouped, scope: data.scope,
            cycle: cycle, date: date, period: data.period, display: display)
    }

    private func openMetric(_ title: String, data: StatisticsData) {
        let mapping: [String: (String, TransactionRow.Side)] = [
            "支出": ("expense", .fee), "收入": ("income", .discount), "退款": ("refund", .record),
            "退款收入": ("refundIncome", .excess), "优惠": ("discount", .discount), "手续费": ("fee", .fee),
            "还款": ("repayments", .record), "收款": ("collections", .record), "转账": ("transfer", .record),
            "充值": ("recharge", .record), "借入": ("borrowed", .record), "借出": ("lent", .record),
            "待报销": ("pending", .record), "待报销（全部日期）": ("pending", .record),
            "已报销": ("reimbursed", .record), "报销入账": ("reimbursementIncome", .record),
            "报销收入": ("reimbursementIncome", .record)
        ]
        let metric = title == cycle.averageUnit + "支出" ? mapping["支出"] : mapping[title]
        let allPending = title == "待报销（全部日期）"
        let interval = allPending ? allDates : data.period
        let snapshot = allPending ? LedgerStatisticsEngine.snapshot(document: store.searchDocument, scope: data.scope,
            period: interval, groupsParents: false, showsHidden: store.showsHiddenAccountsAndBills) : data.totals
        let identities = metric.map { snapshot?.sourceIdentities[$0.0] ?? [] }
        openBills(title: title + "账单", period: interval, scope: data.scope, identities: identities, side: metric?.1 ?? .record)
    }

    private func openBills(title: String, period: DateInterval, scope: LedgerSearchFilter,
                           identities: Set<LedgerSearchEntryIdentity>? = nil, side: TransactionRow.Side = .record) {
        billRoute = StatisticsBillRoute(title: title, period: period, scope: scope, identities: identities, side: side)
        panel = .bills
    }

    private func billSummary(_ data: StatisticsData) -> some View {
        let visible = data.buckets.filter { bucket in
            display.showsSummaryPeriod(begin: bucket.id, hasIncomeOrExpense: bucket.snapshot.map {
                !$0.sourceIdentities["income", default: []].isEmpty || !$0.sourceIdentities["expense", default: []].isEmpty
            }, now: data.now)
        }.reversed()
        return VStack(alignment: .leading, spacing: 10) {
            Text("账单汇总表").font(.headline).accessibilityAddTraits(.isHeader)
            Toggle("隐藏无消费期", isOn: Binding(get: { !display.showsNonConsumptionPeriods }, set: { hides in
                error = store.updateRecordPreferences { $0.showsNonConsumptionPeriods = !hides }
            }))
            .font(.subheadline)
            Toggle("结余染色", isOn: $colorsBalance).font(.subheadline)
            ScrollView(.horizontal) {
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text(cycle == .year ? "月份" : cycle.isRange ? "年份" : "日期").gridColumnAlignment(.leading)
                        Text("支出")
                        Text("收入")
                        Text("结余")
                    }
                    .fontWeight(.semibold)
                    Divider()
                    tableRow("总计", income: data.totals?.income, expense: data.totals?.expense,
                             balance: data.totals.flatMap(FlowMetric.balance.amount))
                    tableRow(cycle.averageUnit, income: data.average(.income), expense: data.average(.expense),
                             balance: StatisticsLabels.balance(income: data.average(.income), expense: data.average(.expense)))
                    ForEach(Array(visible)) { bucket in
                        tableRow(StatisticsLabels.bucket(bucket.id, cycle: cycle), income: bucket.snapshot?.income,
                                 expense: bucket.snapshot?.expense, balance: bucket.snapshot.flatMap(FlowMetric.balance.amount)) {
                            openBills(title: StatisticsLabels.bucket(bucket.id, cycle: cycle, full: true) + "账单",
                                      period: bucket.period, scope: data.scope)
                        }
                    }
                }
                .font(.caption.monospacedDigit())
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            if visible.isEmpty { StatisticsNotice(text: "所选期间暂无汇总明细") }
        }
        .ledgerCard()
    }

    private func tableRow(_ label: String, income: Int64?, expense: Int64?, balance: Int64?,
                          action: (() -> Void)? = nil) -> some View {
        GridRow {
            if let action {
                Button(action: action) {
                    Text(label).foregroundStyle(theme.accentText)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("查看" + label + "账单")
            } else {
                Text(label)
            }
            Text(StatisticsLabels.money(expense))
            Text(StatisticsLabels.money(income))
            Text(StatisticsLabels.money(balance))
                .foregroundStyle(colorsBalance ? balance.map { $0 >= 0 ? theme.income : theme.expense } ?? theme.muted : theme.text)
        }
    }

    private func flowTrend(_ data: StatisticsData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("收支趋势图").font(.headline).accessibilityAddTraits(.isHeader)
            StatisticsChoicePicker(title: "收支指标", selection: $flowMetric, choices: FlowMetric.allCases)
            StatisticsChoicePicker(title: "图形", selection: $bars, choices: [true, false]) {
                $0 ? "柱状" : "折线"
            }
            StatisticsTrendChart(
                points: data.buckets.map { bucket in
                    StatisticsTrendPoint(axis: StatisticsLabels.bucket(bucket.id, cycle: cycle),
                                         title: StatisticsLabels.bucket(bucket.id, cycle: cycle, full: true),
                                         amount: bucket.snapshot.flatMap(flowMetric.amount))
                },
                color: flowMetric.color(theme), bars: bars, average: data.average(flowMetric),
                selection: $flowSelection
            )
            HStack {
                if let average = data.average(flowMetric) {
                    Text("均值 " + StatisticsLabels.money(average)).foregroundStyle(theme.muted)
                }
                Spacer()
                if let selection = flowSelection, data.buckets.indices.contains(Int(selection.rounded())) {
                    let bucket = data.buckets[Int(selection.rounded())]
                    Button("查看账单") {
                        openBills(title: StatisticsLabels.bucket(bucket.id, cycle: cycle, full: true) + "账单",
                                  period: bucket.period, scope: data.scope)
                    }
                }
            }.font(.caption.monospacedDigit())
        }
        .ledgerCard()
    }

    private var assetTrend: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("资产趋势图").font(.headline).accessibilityAddTraits(.isHeader)
            Toggle("仅统计至今日", isOn: $asOfToday).font(.subheadline)
            StatisticsChoicePicker(title: "资产指标", selection: $assetMetric, choices: AssetMetric.allCases)
            if assets.isEmpty {
                StatisticsNotice(text: "此期间在今日之后。取消「仅统计至今日」可查看已录入的未来流水。")
            } else {
                StatisticsTrendChart(points: assets.map {
                    StatisticsTrendPoint(axis: StatisticsLabels.bucket($0.id, cycle: .month),
                                         title: $0.id.formatted(.dateTime.year().month().day()),
                                         amount: $0.amount(assetMetric), projected: $0.projected)
                }, color: theme.accentText, bars: false, selection: $assetSelection)
                if assets.contains(where: { $0.totals == nil }) && assets.contains(where: { $0.totals != nil }) {
                    StatisticsNotice(text: "部分日期的资产估值暂不可用，缺失处留空。")
                }
                if assets.contains(where: { $0.projected && $0.totals != nil }) {
                    Text("虚线按已录入的未来流水计算。").font(.caption).foregroundStyle(theme.muted)
                }
            }
            Text("资产按当前账本和资产归属设置估值。").font(.caption).foregroundStyle(theme.muted)
        }
        .ledgerCard()
    }
}

private struct StatisticsFilterSheet: View {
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
                    let tags = document.tags.filter { $0.isArchived != true }.sorted { $0.sortOrder < $1.sortOrder }
                    if tags.isEmpty { Text("暂无可筛选标签").foregroundStyle(.secondary) }
                    ForEach(tags) { tag in
                        option(tag.name, subtitle: bookName(tag.bookID), id: tag.id, selection: $draft.tagIDs)
                    }
                } header: { Text("标签") }
                Section("账本") {
                    ForEach(document.books.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }) { book in
                        option(book.name, id: book.id, selection: $draft.bookIDs)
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
                        .disabled(draft == LedgerSearchFilter() && scope == LedgerSearchFilter())
                }
            }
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
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .toggleStyle(.checkboxCompatible)
    }
}

private extension ToggleStyle where Self == StatisticsCheckmarkStyle {
    static var checkboxCompatible: Self { StatisticsCheckmarkStyle() }
}

private struct StatisticsCheckmarkStyle: ToggleStyle {
    @Environment(\.ledgerTheme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack {
                configuration.label
                Spacer()
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(configuration.isOn ? theme.accentText : theme.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 33)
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
            Text(value).font(.ledgerHero(22)).monospacedDigit().foregroundStyle(color)
                .minimumScaleFactor(0.72)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

private struct StatisticsMetrics: View {
    @Environment(\.dynamicTypeSize) private var dynamicType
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
                        StatisticsMetric(label: metric.0, value: StatisticsLabels.money(metric.1), color: metric.2)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(metric.1 == nil)
                }
            }
        }
    }
}

struct StatisticsChoicePicker<Value: Hashable>: View {
    @Environment(\.dynamicTypeSize) private var dynamicType
    let title: String
    @Binding var selection: Value
    let choices: [Value]
    let label: (Value) -> String

    var body: some View {
        if dynamicType.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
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

    static func money(_ amount: Int64?) -> String {
        amount.map { LedgerCurrency.display($0, code: "CNY") } ?? "—"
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
                            .accessibilityValue(StatisticsLabels.money(amount))
                    }
                }
            } else {
                ForEach(linePoints) { point in
                    LineMark(x: .value("期间", Double(point.index)), y: .value("金额", Double(point.amount) / 100),
                             series: .value("连续区间", point.segment))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: point.projected ? [5, 4] : []))
                        .foregroundStyle(color)
                        .accessibilityLabel(points[point.index].title)
                        .accessibilityValue(StatisticsLabels.money(point.amount))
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
                            Text(StatisticsLabels.money(point.amount)).fontWeight(.semibold).monospacedDigit()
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
