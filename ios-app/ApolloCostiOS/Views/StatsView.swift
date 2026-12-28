import ApolloCostCore
import Charts
import SwiftUI

enum FlowMetric: String, CaseIterable {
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

typealias AssetMetric = LedgerAssetMetric

enum CategoryComparison: String, CaseIterable {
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

struct StatisticsBucket: Identifiable {
    let period: DateInterval
    let snapshot: LedgerStatisticsSnapshot?
    var id: Date { period.start }
}

struct StatisticsData {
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

struct AssetObservation: Identifiable {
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
    enum Panel: String, Identifiable {
        case budgets, filters, reimbursements, date, bills, settings
        var id: Self { self }
    }

    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) var theme
    @Environment(\.ledgerMoneyDisplay) var moneyDisplay
    @Environment(\.dynamicTypeSize) var dynamicType
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.verticalSizeClass) var verticalSizeClass
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase

    @State var cycle = StatisticsCycle.month
    @State var date = Date()
    @State private var customStart = Calendar.current.startOfDay(for: Date())
    @State private var customEnd = Calendar.current.startOfDay(for: Date())
    @State private var scope = LedgerSearchFilter()
    @State private var data: StatisticsData?
    @State var assets: [AssetObservation] = []
    @State var pendingIdentities: Set<LedgerSearchEntryIdentity>?
    @State var panel: Panel?
    @State var categoryRoute: CategoryStatisticsRoute?
    @State var billRoute: StatisticsBillRoute?

    @State var categoryMetric = FlowMetric.expense
    @State var groupsParents = true
    @State var comparison = CategoryComparison.previous
    @State var expandedCategories: Set<String> = []
    @State var selectedCategory: String?

    @State var flowMetric = FlowMetric.expense
    @State var bars = true
    @State var flowSelection: Double?
    @State var assetMetric = AssetMetric.net
    @State var assetSelection: Double?
    @State private var initialized = false

    var store: LedgerStore { controller.store }
    var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    var asOfToday: Bool { preferences.assetsOnlyThroughToday ?? true }
    private var ownerEnabled: Bool { preferences.assetOwnerBookEnabled ?? false }
    var colorsBalance: Bool { preferences.statisticsColorsBalance ?? true }
    var display: LedgerStatisticsDisplayOptions {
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

    var allDates: DateInterval {
        let document = store.searchDocument
        let now = Date()
        let first = min(document.entries.lazy.map(\.accountingDate).min() ?? now, document.books.lazy.map(\.createdAt).min() ?? now, now)
        let last = max(document.entries.lazy.map(\.accountingDate).max() ?? now, now)
        let start = calendar.dateInterval(of: .month, for: first)?.start ?? first
        let end = calendar.dateInterval(of: .month, for: last)?.end ?? last.addingTimeInterval(1)
        return DateInterval(start: start, end: end)
    }

    var body: some View {
        if sharedLedger.activeSharedBookID != nil && !controller.isViewingRestoredCopy {
            SharedLedgerStatsView()
        } else {
            personalStatsBody
        }
    }

    private var personalStatsBody: some View {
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
            case .settings: StatisticsSettingsSheet()
            case .budgets: BudgetCenterView(date: cycle.isRange ? controller.month : date)
            case .filters: StatisticsFilterSheet(scope: $scope, document: store.searchDocument,
                                                 showsHidden: store.showsHiddenAccountsAndBills)
            case .reimbursements: ReimbursementCenterView(statisticsScope: scope, pendingIdentities: pendingIdentities)
            case .date: dateSheet
            case .bills: if let billRoute { StatisticsBillListView(route: billRoute) }
            }
        }
        .sheet(item: $categoryRoute) { route in
            CategoryStatsDetailView(route: route)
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
        .onChange(of: scope) { reloadPeriod() }
        .onChange(of: groupsParents) { expandedCategories.removeAll(); selectedCategory = nil }
        .onChange(of: comparison) { reloadStatistics() }
        .onChange(of: categoryMetric) { expandedCategories.removeAll(); selectedCategory = nil }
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
        expandedCategories.removeAll()
        selectedCategory = nil
        reloadStatistics()
        reloadAssets(for: period)
    }

    private func reloadStatistics() {
        let current = period
        let now = Date()
        let document = store.searchDocument
        let filter = scope
        let showsHidden = store.showsHiddenAccountsAndBills
        func snapshot(_ interval: DateInterval, groupsParents: Bool = true) -> LedgerStatisticsSnapshot? {
            LedgerStatisticsEngine.snapshot(document: document, scope: filter, period: interval,
                                            groupsParents: groupsParents, showsHidden: showsHidden, calendar: calendar)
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
                             totals: store.assetDisplayTotals(options: owners, asOf: cutoff, statisticsScope: scope, calendar: calendar))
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
        let count = scope.bookIDs.count + scope.accountIDs.count + scope.tagIDs.count + (scope.excludesArchivedBooks ? 1 : 0)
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
            Button { panel = .settings } label: {
                Image(systemName: "slider.horizontal.3").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("模块配置")
            .accessibilityIdentifier("stats.configure")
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
}
