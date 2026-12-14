import SwiftUI
import Charts
import Combine
import AppKit

struct ReplicaDonutCalloutLayout {
    struct Item: Identifiable {
        let id: Int
        let angle: Double
        let side: CGFloat
        var bend: CGPoint
        var end: CGPoint
    }
    let items: [Item]
    let extraPadding: CGFloat

    init(amounts: [Int64], total: Int64) {
        guard total > 0 else { items = []; extraPadding = 0; return }
        var before = 0.0
        var placed: [Item] = []
        for (index, amount) in amounts.enumerated() {
            defer { before += Double(amount) }
            guard amount > 0 else { continue }
            let angle = (before + Double(amount) / 2) / Double(total) * .pi * 2 - .pi / 2
            let side: CGFloat = cos(angle) > 0.001 ? 1 : -1
            let bend = CGPoint(x: 62 + 84 * cos(angle), y: 62 + 84 * sin(angle))
            placed.append(Item(id: index, angle: angle, side: side, bend: bend,
                               end: CGPoint(x: bend.x + side * 10, y: bend.y)))
        }
        let busiestSide = max(placed.filter { $0.side < 0 }.count, placed.filter { $0.side > 0 }.count)
        let extra = max(0, CGFloat(max(0, busiestSide - 1)) * 16 - 168) / 2
        for side in [CGFloat(-1), CGFloat(1)] {
            let indices = placed.indices.filter { placed[$0].side == side }.sorted { placed[$0].end.y < placed[$1].end.y }
            guard indices.count > 1 else { continue }
            let crowded = zip(indices, indices.dropFirst()).contains { pair in placed[pair.1].end.y - placed[pair.0].end.y < 16 }
            guard crowded else { continue }
            var y = indices.map { placed[$0].end.y }
            y[0] = max(y[0], -22 - extra)
            for i in 1..<y.count { y[i] = max(y[i], y[i - 1] + 16) }
            y[y.count - 1] = min(y[y.count - 1], 146 + extra)
            for i in stride(from: y.count - 2, through: 0, by: -1) { y[i] = min(y[i], y[i + 1] - 16) }
            for (offset, index) in indices.enumerated() {
                // Keep crowded labels outside the ring; only callout geometry moves.
                placed[index].bend = CGPoint(x: 62 + side * 84, y: y[offset])
                placed[index].end = CGPoint(x: 62 + side * 94, y: y[offset])
            }
        }
        items = placed; extraPadding = extra
    }
}

enum ReplicaMacLayout {
    // iCost 4.7.1 arm64 layout IMPs and raw UIKit constants are retained in
    // stage2-work/static-layout-DQ. The .77 scale is inferred from both saved
    // Mac viewport captures; it is not a recovered binary constant.
    static let sourceScale: CGFloat = 0.77
    static let railWidth: CGFloat = 80 * sourceScale
    static let overviewLeading: CGFloat = 18 * sourceScale
    static let overviewTop: CGFloat = 12 * sourceScale
    static let calendarInset: CGFloat = 15 * sourceScale
    static let overviewColumnGap: CGFloat = (15 - 7.5) * sourceScale
    static let chartColumnGap: CGFloat = 10 * sourceScale
    static func calendarCardWidth(contentWidth: CGFloat) -> CGFloat {
        max(286, contentWidth * (1.05 / 3) - 2 * calendarInset)
    }
    static func emptyRecordsCenter(viewportHeight: CGFloat, cycle: StatisticsCycle) -> CGFloat {
        // ICCalendarViewController centers its empty view in the full table,
        // then adds headerH / 2 - 50 UIKit points. Mac date navigation is outside
        // that table; its top follows the navigation bottom by 10 UIKit points.
        let headerHeight: CGFloat = cycle == .month ? 385 : cycle == .week ? 110 : 135
        let tableTop: CGFloat = overviewTop + 35 + 10 * sourceScale
        return (viewportHeight + tableTop + headerHeight * sourceScale) / 2 - 50 * sourceScale
    }
}

struct ReplicaDerivedCategoryView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    @ObservedObject var store: LedgerStore
    let summaryID: String
    let month: Date
    let onSelectEntry: (LedgerEntry) -> Void
    private var title: String { summaryID == "transfer-fee" ? "转账手续费" : summaryID == "transfer-discount" ? "转账优惠" : "退款收入" }
    private var items: [CategorySourceSummary] {
        guard let period = Calendar.current.dateInterval(of: .month, for: month) else { return [] }
        return store.sourcesForDerivedCategory(summaryID, from: period.start, to: period.end)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title3.weight(.semibold))
                Text(month.formatted(.dateTime.year().month())).foregroundStyle(.secondary)
                Spacer()
                Text("\(items.count) 笔 · \(moneyDisplay.aggregateAmount(items.reduce(Decimal(0)) { $0 + Decimal($1.amount) }))")
            }.padding(.horizontal, 24).padding(.top, 18)
            List(items) { item in
                Button { onSelectEntry(item.entry) } label: {
                    HStack(spacing: 12) {
                        ReplicaIcon(name: "transfer_switch_v2", size: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.system(size: 13, weight: .semibold))
                            Text(item.entry.accountingDate.formatted(.dateTime.year().month().day()) + " · " + (item.entry.note.isEmpty ? "原始账单" : item.entry.note)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(moneyDisplay.amount(item.amount, directionRequested: summaryID == "transfer-fee" ? "−" : "+")).font(.system(size: 13, weight: .medium)).foregroundStyle(appearance.billAmountColor(summaryID == "transfer-fee" ? appearance.expenseColor : appearance.incomeColor))
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }.padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.listStyle(.inset)
        }
    }
}

@MainActor final class ReplicaOverviewState: ObservableObject {
    private let preferences: any LedgerPreferenceStorage
    private var isRestoringCycle = false
    @Published var cycle: StatisticsCycle {
        didSet {
            guard !isRestoringCycle else { return }
            preferences.set(cycle.rawValue, forKey: "ReplicaOverviewCycle.v1")
            if preferences.lastErrorMessage != nil {
                isRestoringCycle = true
                cycle = oldValue
                isRestoringCycle = false
            }
        }
    }
    @Published var month = ReplicaPreviewClock.now
    @Published var selectedDay = ReplicaPreviewClock.now
    @Published var assetDay = ReplicaPreviewClock.now
    @Published var flowKind = 0
    @Published var flowDay: Date?
    @Published var showsFlowBars = true
    @Published var categoryKind = 0
    @Published var assetKind = 0
    @Published var hideAssets = false
    @Published var groupParents = true
    @Published var showsComparison = true
    @Published var showsTemplates = false
    @Published var showsMonthPicker = false
    @Published var foldedDays: Set<Date> = []

    init(preferences: (any LedgerPreferenceStorage)? = nil) {
        let preferences = preferences ?? LedgerPreferenceContext.active
        self.preferences = preferences
        let saved = preferences.string(forKey: "ReplicaOverviewCycle.v1")
        cycle = [StatisticsCycle.week, .month, .year].first { $0.rawValue == saved } ?? .month
        selectMonth(ReplicaPreviewClock.now)
    }

    func selectMonth(_ date: Date, asOf: Date = ReplicaPreviewClock.now, calendar: Calendar = .current) {
        let values = preferences.data(forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            .flatMap { try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: $0) }
        let rules = LedgerPeriodRules(firstWeekday: values?.periodFirstWeekday, monthStartDay: values?.periodMonthStartDay)
        let period = LedgerOverviewPeriod.interval(cycle, at: date, calendar: calendar, rules: rules)
        month = cycle == .year ? calendar.dateInterval(of: .month, for: date)?.start ?? date : period.start
        selectedDay = ReplicaDate.preservingDay(of: asOf, inMonth: date, calendar: calendar)
        if selectedDay < period.start || selectedDay >= period.end { selectedDay = date }
        assetDay = selectedDay
        flowDay = nil
    }

    func selectCycle(_ value: StatisticsCycle) {
        guard [.week, .month, .year].contains(value) else { return }
        cycle = value
        guard preferences.lastErrorMessage == nil else { return }
        selectMonth(ReplicaPreviewClock.now)
    }

    func recordDates(in store: LedgerStore, display: LedgerReimbursementDisplayOptions) -> [Date] {
        guard cycle == .year else { return [selectedDay] }
        let month = Calendar.current.dateInterval(of: .month, for: selectedDay)!
        let entryDates = store.overviewEntries
            .filter { $0.accountingDate >= month.start && $0.accountingDate < month.end }
            .map { Calendar.current.startOfDay(for: $0.accountingDate) }
        return Set(entryDates).sorted(by: >).filter { !visibleDayGroups(on: $0, in: store, display: display).isEmpty }
    }

    func visibleDayGroups(on date: Date, in store: LedgerStore,
                          display: LedgerReimbursementDisplayOptions) -> [ReplicaRefundReceiptDisplay.OverviewGroup] {
        let entries = store.overviewEntries
        let recordValues = preferences.data(forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            .flatMap { try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: $0) }
        return ReplicaRefundReceiptDisplay.overviewGroups(store.entriesForCalendarDay(date), in: entries,
            showsRefundReceipts: recordValues?.showsRefundReceipts ?? true)
            .filter { !$0.refundIncome.isEmpty || display.showsOrdinaryEntry($0.entry, in: entries) }
    }

    func visibleBatchEntries(in store: LedgerStore, display: LedgerReimbursementDisplayOptions) -> [LedgerEntry] {
        recordDates(in: store, display: display).flatMap { date -> [LedgerEntry] in
            guard !foldedDays.contains(Calendar.current.startOfDay(for: date)) else { return [] }
            return visibleDayGroups(on: date, in: store, display: display).filter(\.showsRecord).map(\.entry)
        }
    }

}


struct ReplicaOverviewView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    @Environment(\.ledgerPeriodRules) private var periodRules
    @ObservedObject var store: LedgerStore
    @ObservedObject var state: ReplicaOverviewState
    @StateObject private var recordPreferences = RecordPreferences()
    @ObservedObject var batch: ReplicaBatchNavigation
    @Environment(\.colorScheme) private var colorScheme
    var onSelectEntry: (LedgerEntry) -> Void
    var onSelectCategory: (CategoryExpenseSummary, EntryKind, Date) -> Void
    var onAddEntry: (Date) -> Void
    var onSelectBudget: () -> Void
    var onSelectReimbursements: () -> Void
    var onSelectTemplate: (UUID, Date) -> Void
    var onTemplateReturnHome: () -> Void = {}
    var onShowTemplates: () -> Void = {}
    var onCopyEntry: (UUID) -> Void = { _ in }
    var copyUnavailableReason: (LedgerEntry) -> String? = { _ in "此页面暂未连接账单复制。" }
    var assetDisplayCutoff: Date?
    var showsFloatingEntry = true
    private var assetOwnerOptions: LedgerAssetOwnerOptions {
        LedgerAssetOwnerOptions(isMultiBookEnabled: true, ownerSelectionEnabled: recordPreferences.values.assetOwnerBookEnabled)
    }
    private var period: DateInterval { LedgerOverviewPeriod.interval(state.cycle, at: state.month, rules: periodRules) }
    private var days: [DailyIncomeExpenseSummary] {
        LedgerOverviewPeriod.buckets(state.cycle, at: state.month, rules: periodRules).map { interval in
            let totals = store.incomeExpenseStatistics(from: interval.start, to: interval.end)
            return DailyIncomeExpenseSummary(start: interval.start, end: interval.end, income: totals.income, expense: totals.expense)
        }
    }
    private var budgetCycle: LedgerBudgetCycle { state.cycle == .year ? .year : state.cycle == .week ? .week : .month }
    private var remainingBudgetPerDay: Int64? {
        guard store.budgetAmount(cycle: budgetCycle, for: state.month) != nil,
              let amount = store.availableBudgetMinor(cycle: budgetCycle, for: state.month) else { return nil }
        let start = max(period.start, Calendar.current.startOfDay(for: ReplicaPreviewClock.now))
        let count = Calendar.current.dateComponents([.day], from: start, to: period.end).day ?? 0
        return count > 0 ? max(0, amount) / Int64(count) : nil
    }
    private var reimbursementDisplay: LedgerReimbursementDisplayOptions {
        LedgerReimbursementDisplayOptions(showsReceipts: recordPreferences.values.showsReimbursementReceipts,
            pendingAllDates: recordPreferences.values.pendingReimbursementAllDates)
    }
    private var pendingReimbursementTotal: Int64? {
        let pendingIDs = Set(store.pendingReimbursementExpenses.map(\.id))
        return reimbursementDisplay.pendingTotal(store.overviewEntries.filter { pendingIDs.contains($0.id) }, period: period) {
            store.remainingReimbursementMinor(for: $0.id)
        }
    }
    private var categories: [CategoryExpenseSummary] {
        if state.categoryKind == 0 { return state.groupParents ? store.expenseByParentCategory(from: period.start, to: period.end, includesTransferFees: true) : store.expenseByCategory(from: period.start, to: period.end, includesTransferFees: true) }
        return state.groupParents ? store.incomeByParentCategory(from: period.start, to: period.end) : store.incomeByCategory(from: period.start, to: period.end)
    }
    private var orange: Color { appearance.expenseColor }
    private var blue: Color { appearance.incomeColor }
    private let gold = Color(red: 0.96, green: 0.73, blue: 0.18)
    private var panelColor: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                let rightWidth = ReplicaMacLayout.calendarCardWidth(contentWidth: geometry.size.width)
                let periodTotals = store.exactIncomeExpenseStatistics(from: period.start, to: period.end)
                let chartLimit = Decimal(Int64.max)
                let expenseFitsChart = periodTotals.expense <= chartLimit
                let incomeFitsChart = periodTotals.income <= chartLimit
                let flowFitsChart = [expenseFitsChart, incomeFitsChart, expenseFitsChart && incomeFitsChart]
                let categoryFitsChart = [expenseFitsChart, incomeFitsChart]
                let summaryWidth = geometry.size.width - rightWidth - ReplicaMacLayout.overviewColumnGap
                    - ReplicaMacLayout.overviewLeading - ReplicaMacLayout.calendarInset
                HStack(alignment: .top, spacing: ReplicaMacLayout.overviewColumnGap) {
                    VStack(spacing: 8) {
                        overviewSummaries(income: periodTotals.income, expense: periodTotals.expense, width: summaryWidth)
                        HStack(alignment: .top, spacing: ReplicaMacLayout.chartColumnGap) {
                            VStack(spacing: 8) {
                                if flowFitsChart[state.flowKind] {
                                    flowChart
                                } else {
                                    overflowChart(["支出", "收入", "结余"], selection: $state.flowKind)
                                }
                                assetChart
                            }.frame(maxWidth: .infinity)
                            if categoryFitsChart[state.categoryKind] {
                                categoryChart.frame(maxWidth: .infinity)
                            } else {
                                overflowChart(["支出", "收入"], selection: $state.categoryKind)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    VStack(spacing: 12) {
                        monthHeader
                        if state.cycle == .year { annualCalendar } else { calendar }
                        recordList.padding(.top, -10)
                    }.frame(width: rightWidth)
                }.padding(.leading, ReplicaMacLayout.overviewLeading).padding(.trailing, ReplicaMacLayout.calendarInset).padding(.top, ReplicaMacLayout.overviewTop).padding(.bottom, batch.isActive ? 99 : 24)
                    .frame(minHeight: geometry.size.height, alignment: .top)
                    .overlay(alignment: .topTrailing) {
                        if recordsAreEmpty {
                            Text(interface["暂无数据"]).font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.quaternary)
                                .position(x: rightWidth / 2, y: ReplicaMacLayout.emptyRecordsCenter(viewportHeight: geometry.size.height, cycle: state.cycle))
                                .frame(width: rightWidth)
                                .padding(.trailing, ReplicaMacLayout.calendarInset)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .background(colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957))
            .overlay(alignment: .bottomTrailing) {
                if showsFloatingEntry { floatingEntryButton }
            }
        }
        .sheet(isPresented: $state.showsTemplates) {
            // Keep this parent list mounted while a selected template is applied.
            ReplicaTemplatePanel(store: store, appliesSelectionInline: true, initialEntryDate: state.selectedDay,
                close: { state.showsTemplates = false }, returnHome: onTemplateReturnHome)
        }
        .onAppear { recordPreferences.reloadFromStorage() }
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged).receive(on: RunLoop.main)) { notification in
            guard let source = notification.object as? any LedgerPreferenceStorage,
                  (source as AnyObject) === (LedgerPreferenceContext.active as AnyObject) else { return }
            recordPreferences.reloadFromStorage()
        }
    }
    private struct SummaryCard {
        let title: String
        let value: String
        let color: Color
        let icon: String
        let details: [(String, String)]
        var action: (() -> Void)? = nil
    }
    private var floatingEntryButton: some View {
        Button { onAddEntry(state.selectedDay) } label: {
            ReplicaIcon(name: "main_add", size: 18.5).foregroundStyle(.white).offset(x: 1, y: 1.5)
                .frame(width: 48, height: 48).background(Color(red: 1, green: 0.75, blue: 0), in: Circle())
                .overlay(Circle().strokeBorder(Color.gray.opacity(0.3), lineWidth: 0.5))
        }.buttonStyle(.plain).padding(16).accessibilityLabel(interface["记一笔"])
            .highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                recordPreferences.reloadFromStorage()
                guard LedgerTemplateUIPolicy.allowsShortcut(templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled) else { return }
                onShowTemplates()
            })
            .contextMenu {
                // HG: source off appearance is not yet paired; retain geometry, guard actions.
                Button(interface["选择模板"]) {
                    recordPreferences.reloadFromStorage()
                    guard LedgerTemplateUIPolicy.allowsShortcut(templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled) else { return }
                    onShowTemplates()
                }
                ForEach(store.currentBookTemplates) { template in Button(template.name) {
                    recordPreferences.reloadFromStorage()
                    guard LedgerTemplateUIPolicy.allowsShortcut(templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled) else { return }
                    onSelectTemplate(template.id, state.selectedDay)
                } }
            }
        .allowsHitTesting(!batch.isActive)
        .accessibilityHidden(batch.isActive)
    }

    private func overviewSummaries(income: Decimal, expense: Decimal, width: CGFloat) -> some View {
        var cards = [
            SummaryCard(title: "总支出", value: moneyDisplay.aggregateAmount(expense), color: orange, icon: "main_money",
                details: [("总收入", moneyDisplay.aggregateAmount(income)), ("结余", moneyDisplay.aggregateAmount(income - expense))])
        ]
        if recordPreferences.values.budgetEnabled ?? true {
            let budget = store.budgetAmount(cycle: budgetCycle, for: state.month)
            let available = budget.flatMap { _ in store.availableBudgetMinor(cycle: budgetCycle, for: state.month) }
            cards.append(SummaryCard(title: "剩余预算", value: budget == nil ? moneyDisplay.amount(0) : available.map { moneyDisplay.amount($0) } ?? "—",
                color: .green, icon: "main_budget",
                details: [("总预算", budget.map { moneyDisplay.amount($0) } ?? "¥0"),
                    ("剩余日均", remainingBudgetPerDay.map { moneyDisplay.amount($0) } ?? moneyDisplay.amount(0))],
                action: onSelectBudget))
        }
        if recordPreferences.values.reimbursementEnabled ?? true {
            let totals = store.reimbursementOverviewTotals
            cards.append(SummaryCard(title: "待报销", value: pendingReimbursementTotal.map { moneyDisplay.amount($0) } ?? "—",
                color: .blue, icon: "main_claim", details: [("已报销", moneyDisplay.amount(totals.reimbursed)),
                    ("报销入账", moneyDisplay.amount(totals.income))], action: onSelectReimbursements))
        }
        let assets = store.assetDisplayTotals(options: assetOwnerOptions, asOf: assetDisplayCutoff)
        func visible(_ amount: Int64?) -> String {
            state.hideAssets ? "••••" : amount.map { moneyDisplay.amount($0) } ?? "—"
        }
        cards.append(SummaryCard(title: "净资产", value: visible(assets?.net), color: gold, icon: "account_现金钱包",
            details: [("总资产", visible(assets?.assets)), ("总负债", visible(assets?.liabilities))],
            action: { store.activeSheet = .accounts }))
        let gap = ReplicaMacLayout.chartColumnGap
        let amountWidth = (width - gap * CGFloat(cards.count - 1)) / CGFloat(cards.count) - 24
        let minimumAmountFont = NSFont.systemFont(ofSize: 10, weight: .medium)
        let needsTwoColumns = cards.count > 2 && cards.contains { card in
            (card.value as NSString).size(withAttributes: [.font: minimumAmountFont]).width > amountWidth
        }
        let views = ForEach(cards, id: \.title) { card in
            summary(card.title, value: card.value, color: card.color, icon: card.icon, details: card.details, action: card.action)
        }
        return Group {
            if needsTwoColumns {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: gap), GridItem(.flexible())], spacing: 8) { views }
            } else {
                HStack(spacing: gap) { views }
            }
        }
    }
    private func summary(_ title: String, value: String, color: Color, icon: String, details: [(String,String)], action: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                ReplicaIcon(name: icon, size: 10).foregroundStyle(.white).frame(width: 13, height: 13).background(color, in: Circle())
                Text(interface[title]).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(color)
                if title == "净资产" {
                    Button { state.hideAssets.toggle() } label: { ReplicaIcon(name: state.hideAssets ? "money_eye_close" : "money_eye_open", size: 15) }.buttonStyle(.plain).foregroundStyle(color).accessibilityLabel("显示或隐藏资产金额")
                }
                Spacer(minLength: 0)
                if let action { Button(action: action) { Image(systemName: "chevron.right.circle.fill").foregroundStyle(color) }.buttonStyle(.plain).offset(x: 4).accessibilityLabel(interface[title]) }
            }
            Text(value).font(.system(size: 19.5, weight: .medium)).offset(y: 1.5).lineLimit(1).minimumScaleFactor(0.46)
                .fixedSize(horizontal: false, vertical: true).help(value)
            Spacer(minLength: 0)
            ForEach(Array(details.enumerated()), id: \.offset) { _, item in
                summaryDetail(interface[item.0], value: item.1)
            }
        }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8).frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
            .background(panelColor, in: RoundedRectangle(cornerRadius: 17))
    }
    private func summaryDetail(_ title: String, value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(title)
                Text(value).fontWeight(.medium)
            }.font(.system(size: 10.5)).fixedSize()

            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 9)).lineLimit(1)
                Text(value).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .foregroundStyle(Color.primary.opacity(0.38))
        .help(value)
    }
    private func heading(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) { ReplicaIcon(name: icon, size: 13, template: false); Text(interface[title]).font(.system(size: 13, weight: .semibold)) }
    }
    private func overflowChart(_ titles: [String], selection: Binding<Int>) -> some View {
        VStack(spacing: 10) {
            Text(interface["金额超出图表范围"])
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(minHeight: 56)
            segmented(titles, selection: selection)
        }.padding(8).frame(maxWidth: .infinity)
            .background(panelColor, in: RoundedRectangle(cornerRadius: 17))
    }

    private var flowChart: some View {
        let days = self.days
        let average = flowAverage(days)
        let domain = flowDomain(days)
        let focused = focusedFlowDay(days)
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                heading(["支出统计图", "收入统计图", "结余统计图"][state.flowKind], icon: "chart_trend")
                Text(interface["平均值"] + ": " + moneyDisplay.amount(average)).font(.system(size: 9)).foregroundStyle(Color.primary.opacity(0.5))
                Spacer(minLength: 0)
                Button { state.showsFlowBars.toggle() } label: {
                    ReplicaIcon(name: "tabbar_chart", size: 16).foregroundStyle(Color.primary.opacity(0.55)).padding(.horizontal, 4).padding(.vertical, 2).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityLabel(state.showsFlowBars ? "切换为折线图" : "切换为柱状图")
            }.offset(y: -7)
            if !state.showsFlowBars {
                let selected = days.first { sameBucket($0.start, state.flowDay ?? state.selectedDay) }
                Text(bucketTitle(state.flowDay ?? state.selectedDay) + " " + moneyDisplay.amount(selected.map(flowValue) ?? 0))
                    .font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 3).background(Color.primary.opacity(0.025), in: Capsule())
            }
            Chart {
              if !state.showsFlowBars {
                  ForEach(days) { day in
                      RuleMark(x: .value("网格日期", bucketIndex(day.start))).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08)).lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3]))
                  }
              }
              ForEach(days) { day in
                if state.showsFlowBars {
                    if flowValue(day) != 0 {
                        RectangleMark(xStart: .value("日期起", Double(bucketIndex(day.start)) - barHalfWidth), xEnd: .value("日期止", Double(bucketIndex(day.start)) + barHalfWidth), yStart: .value("基线", 0.0), yEnd: .value("金额", Double(flowValue(day)) / 100)).foregroundStyle(state.flowKind == 1 ? blue : orange).cornerRadius(3)
                    }
                } else {
                    LineMark(x: .value("日期", bucketIndex(day.start)), y: .value("金额", Double(flowValue(day)) / 100)).foregroundStyle(state.flowKind == 1 ? blue : orange).lineStyle(StrokeStyle(lineWidth: 1))
                    if sameBucket(day.start, state.flowDay ?? state.selectedDay) {
                        PointMark(x: .value("日期", bucketIndex(day.start)), y: .value("金额", Double(flowValue(day)) / 100))
                            .symbol { Circle().fill(panelColor).frame(width: 6, height: 6).overlay(Circle().stroke(state.flowKind == 1 ? blue : orange, lineWidth: 1)) }
                    }
                }
              }
              if state.showsFlowBars && days.contains(where: { flowValue($0) != 0 }) {
                  RuleMark(xStart: .value("均值起", 0.5), xEnd: .value("均值止", min(Double(days.count) + 0.5, Double(averageBucketCount) + 0.5)), y: .value("均值", Double(average) / 100))
                      .foregroundStyle((state.flowKind == 1 ? blue : orange).opacity(0.65)).lineStyle(StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
              }
            }.chartXAxis(.hidden).padding(.bottom, 13)
                .chartXScale(domain: 0.5...(Double(days.count) + 0.5), range: .plotDimension(padding: 4))
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 6)) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08)); AxisValueLabel { if let amount = value.as(Double.self) { Text(chartAxisAmount(amount)).font(.system(size: 8.5)) } } } }
                .chartYAxis(state.showsFlowBars ? .hidden : .visible).chartYScale(domain: domain).padding(.top, state.showsFlowBars ? 14.5 : 0).frame(height: state.showsFlowBars ? 153 : 124)
                .background(alignment: .bottom) {
                    if state.showsFlowBars {
                        HStack(spacing: state.cycle == .month ? 5 : 0) {
                            ForEach(days) { _ in
                                RoundedRectangle(cornerRadius: state.cycle == .month ? 20 : 5).fill(Color.primary.opacity(colorScheme == .dark ? 0.15 : 0.03))
                                    .frame(width: state.cycle == .week ? 23.5 : nil)
                                    .padding(.horizontal, state.cycle == .year ? 6 : 0)
                                    .frame(maxWidth: .infinity)
                            }
                        }.padding(.horizontal, 5).padding(.bottom, 13).padding(.top, 14.5)
                    }
                }
                .chartOverlay { proxy in GeometryReader { geometry in
                    let frame = geometry[proxy.plotAreaFrame]
                    chartDateLabels(proxy: proxy, frame: frame)
                    Rectangle().fill(.clear).contentShape(Rectangle()).frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
                        .gesture(SpatialTapGesture().onEnded { event in
                            if let day: Double = proxy.value(atX: event.location.x - frame.minX) { state.flowDay = days.first(where: { bucketIndex($0.start) == Int(day.rounded()) })?.start }
                        })
                        .simultaneousGesture(DragGesture(minimumDistance: 3).onChanged { event in
                            if let day: Double = proxy.value(atX: event.location.x - frame.minX) { state.flowDay = days.first(where: { bucketIndex($0.start) == Int(day.rounded()) })?.start }
                        })
                    if state.showsFlowBars, let day = focused,
                       let x = proxy.position(forX: bucketIndex(day.start)) {
                        let title = bucketTitle(day.start) + " " + moneyDisplay.amount(flowValue(day))
                        let width = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width + 28
                        Button { state.selectedDay = day.start } label: {
                            HStack(spacing: 4) { Text(interface[title]); Image(systemName: "chevron.right").font(.system(size: 8)) }.font(.system(size: 11)).padding(.horizontal, 8).frame(height: 19).background(Color.primary.opacity(0.025), in: Capsule()).fixedSize()
                        }.buttonStyle(.plain)
                            .position(x: min(max(frame.minX + x, width / 2), geometry.size.width - width / 2), y: frame.minY - 16.5)
                    }
                } }
            segmented(["支出", "收入", "结余"], selection: $state.flowKind)
        }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8).background(panelColor, in: RoundedRectangle(cornerRadius: 17))
    }
    private func focusedFlowDay(_ days: [DailyIncomeExpenseSummary]) -> DailyIncomeExpenseSummary? {
        if let selected = state.flowDay.flatMap({ date in days.first { sameBucket($0.start, date) } }) { return selected }
        return days.first { flowValue($0) != 0 }
    }
    private var averageBucketCount: Int { LedgerOverviewPeriod.averageCount(state.cycle, at: state.month, asOf: ReplicaPreviewClock.now, rules: periodRules) }
    private func flowAverage(_ days: [DailyIncomeExpenseSummary]) -> Int64 {
        guard averageBucketCount > 0 else { return 0 }
        let eligible = days.filter { $0.start <= ReplicaPreviewClock.now }
        let amount = eligible.reduce(Decimal(0)) { $0 + Decimal(flowValue($1)) }
        var value = amount / Decimal(averageBucketCount), rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return Money.boundedMinor(rounded)
    }
    private func sameBucket(_ lhs: Date, _ rhs: Date) -> Bool {
        Calendar.current.isDate(lhs, equalTo: rhs, toGranularity: state.cycle == .year ? .month : .day)
    }
    private func bucketIndex(_ date: Date) -> Int {
        (LedgerOverviewPeriod.buckets(state.cycle, at: state.month, rules: periodRules)
            .firstIndex { sameBucket($0.start, date) } ?? 0) + 1
    }
    private func bucketTitle(_ date: Date) -> String {
        state.cycle == .year ? date.formatted(.dateTime.year().month()) : date.formatted(.dateTime.month().day())
    }
    private var barHalfWidth: Double { state.cycle == .year ? 0.35 : state.cycle == .week ? 0.20 : 0.275 }
    private func flowDomain(_ days: [DailyIncomeExpenseSummary]) -> ClosedRange<Double> {
        let values = days.map { Double(flowValue($0)) / 100 }
        let low = min(0, values.min() ?? 0), high = max(0, values.max() ?? 0)
        return low == high ? 0...1 : low...high
    }
    private func flowValue(_ day: DailyIncomeExpenseSummary) -> Int64 { state.flowKind == 0 ? day.expense : state.flowKind == 1 ? day.income : day.income-day.expense }
    // Source assetType uses theme / income / expense roles; only the two flow
    // roles follow the local palette setting. Net-asset calibration stays fixed.
    private var assetTrendColor: Color {
        switch state.assetKind {
        case 1: return blue
        case 2: return orange
        default: return Color(red: 1, green: 189.0 / 255, blue: 29.0 / 255)
        }
    }
    // Calibrate the net-assets stroke for Swift Charts' coverage in each appearance.
    // Keep the reference palette for markers and the other asset series.
    private var assetLineColor: Color {
        guard state.assetKind == 0 else { return assetTrendColor }
        return colorScheme == .dark
            ? Color(red: 232.0 / 255, green: 180.0 / 255, blue: 55.0 / 255)
            : Color(red: 241.0 / 255, green: 182.0 / 255, blue: 40.0 / 255)
    }
private var assetChart: some View {
        let days = self.days
        let amounts = days.map { assetValue(at: $0.start) }
        let values = amounts.compactMap { $0.map { Double($0) / 100 } }
        let low = min(0, values.min() ?? 0), high = max(0, values.max() ?? 0)
        let domain: ClosedRange<Double> = low == high ? 0...1 : low...high
        let segments: [Int] = {
            var segment = 0
            return amounts.map { amount in
                if amount == nil { segment += 1 }
                return segment
            }
        }()
        return VStack(spacing: 0) {
            HStack { heading(LedgerAssetMetric.allCases[state.assetKind].chartTitle, icon: "chart_trend").accessibilityElement(children: .ignore).accessibilityLabel(LedgerAssetMetric.allCases[state.assetKind].chartTitle); Spacer() }.offset(y: -4)
            Color.clear.frame(height: 17).padding(.top, 4.5)
            Chart {
                ForEach(days) { day in
                    RuleMark(x: .value("网格日期", bucketIndex(day.start))).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08)).lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3]))
                }
                ForEach(Array(days.enumerated()).filter { $0.element.start <= Calendar.current.startOfDay(for: ReplicaPreviewClock.now) }, id: \.element.id) { index, day in
                    if let amount = amounts[index] {
                        LineMark(x: .value("日期", bucketIndex(day.start)), y: .value("金额", Double(amount) / 100), series: .value("区间", "截至今天-\(segments[index])")).foregroundStyle(assetLineColor).lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
                ForEach(Array(days.enumerated()).filter { $0.element.end > Calendar.current.startOfDay(for: ReplicaPreviewClock.now) }, id: \.element.id) { index, day in
                    if let amount = amounts[index] {
                        LineMark(x: .value("日期", bucketIndex(day.start)), y: .value("金额", Double(amount) / 100), series: .value("区间", "以后-\(segments[index])")).foregroundStyle(assetLineColor).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                }
            }.chartXScale(domain: state.cycle == .year ? 1...Double(max(2, days.count)) : 0.5...(Double(days.count) + 0.5), range: .plotDimension(startPadding: state.cycle == .year ? 4 : 2.5, endPadding: state.cycle == .year ? 6 : 2.5)).chartYScale(domain: domain)
                // The reference clips data to its plot, then draws selection markers
                // after restoring that clip. Keep a baseline stroke inside the plot.
                .chartPlotStyle { plot in plot.clipped() }
                .chartXAxis(.hidden).padding(.bottom, 15)
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 6)) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3])).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08)); AxisValueLabel { if let amount = value.as(Double.self) { Text(chartAxisAmount(amount)).font(.system(size: state.cycle == .year ? 9.5 : 8.5)) } } } }
                .frame(height: 141).padding(.top, 8).opacity(state.hideAssets ? 0 : 1)
                .chartOverlay { proxy in GeometryReader { geometry in
                    let frame = geometry[proxy.plotAreaFrame]
                    chartDateLabels(proxy: proxy, frame: frame)
                    Rectangle().fill(.clear).contentShape(Rectangle()).frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
                        .gesture(SpatialTapGesture().onEnded { event in
                            if let day: Double = proxy.value(atX: event.location.x - frame.minX),
                               let date = days.first(where: { bucketIndex($0.start) == Int(day.rounded()) })?.start { state.assetDay = date }
                        })
                        .simultaneousGesture(DragGesture(minimumDistance: 3).onChanged { event in
                            if let day: Double = proxy.value(atX: event.location.x - frame.minX),
                               let date = days.first(where: { bucketIndex($0.start) == Int(day.rounded()) })?.start { state.assetDay = date }
                        })
                    if !state.hideAssets, let selectedIndex = days.firstIndex(where: { sameBucket($0.start, state.assetDay) }),
                       let amount = amounts[selectedIndex],
                       let point = proxy.position(for: (x: bucketIndex(days[selectedIndex].start), y: Double(amount) / 100)) {
                        Circle().fill(panelColor).frame(width: 7, height: 7)
                            .overlay(Circle().stroke(assetTrendColor, lineWidth: 1))
                            .position(x: frame.minX + point.x, y: frame.minY + point.y)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    if let x = proxy.position(forX: bucketIndex(state.assetDay)) {
                        let label = "\(bucketTitle(state.assetDay)) \(state.hideAssets ? "••••" : (assetValue(at: state.assetDay).map { moneyDisplay.amount($0) } ?? "—"))"
                        let width = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width + 16
                        Text(label)
                            .font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 2).background(Color.primary.opacity(0.025), in: Capsule()).fixedSize()
                            .position(x: min(max(frame.minX + x, width / 2), geometry.size.width - width / 2), y: frame.minY - 16.5)
                    }
                } }
            segmented(["净资产", "总资产", "总负债"], selection: $state.assetKind).padding(.top, 5.5)
        }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8.5).background(panelColor, in: RoundedRectangle(cornerRadius: 17))
    }
    private func chartDateLabels(proxy: ChartProxy, frame: CGRect) -> some View {
        let buckets = LedgerOverviewPeriod.buckets(state.cycle, at: state.month, rules: periodRules)
        let dayCount = buckets.count
        let indexes: [Int]
        if state.cycle == .month {
            indexes = Array(Set([1, (dayCount + 1) / 2, dayCount])).sorted()
        } else if state.cycle == .year, dayCount > 1,
                  let first = proxy.position(forX: 1), let last = proxy.position(forX: dayCount),
                  (last - first) / CGFloat(dayCount - 1) < 18 {
            indexes = Array(stride(from: 1, to: dayCount - 1, by: 2)) + [dayCount]
        } else {
            indexes = Array(1...max(1, dayCount))
        }
        return ForEach(indexes, id: \.self) { index in
            if let x = proxy.position(forX: index), index <= dayCount {
                let date = buckets[index - 1].start
                let label = state.cycle == .year ? "\(index)月" : state.cycle == .week ? weekdayLabels[index - 1] : "\(Calendar.current.component(.month, from: date))-\(Calendar.current.component(.day, from: date))"
                Text(label).font(.system(size: 9)).foregroundStyle(Color.primary.opacity(0.55)).fixedSize()
                    .position(x: frame.minX + x, y: frame.maxY + 9)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func abbreviatedMajorAmount(_ amount: Double) -> String {
        amount.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))
            .locale(Locale(identifier: interface.usesEnglish ? "en_US" : "zh_CN")))
    }
    private func chartAxisAmount(_ amount: Double) -> String {
        if amount == 0 { return "0" }
        return abs(amount) >= 1_000_000 ? abbreviatedMajorAmount(amount) : String(format: "%.2f", amount)
    }
    private func assetValue(at day: Date) -> Int64? {
        let calendar = Calendar.current
        let cutoff: Date
        if state.cycle == .year {
            // Keep the current month at today's balance; future buckets use
            // their dated display projection; invalid cutoffs remain gaps.
            cutoff = calendar.isDate(day, equalTo: ReplicaPreviewClock.now, toGranularity: .month)
                ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: ReplicaPreviewClock.now))!
                : calendar.dateInterval(of: .month, for: day)!.end
        } else { cutoff = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))! }
        let bucket = DateInterval(start: day, end: cutoff)
        guard let trendCutoff = LedgerAssetsUIPolicy.trendCutoff(for: bucket, displayCutoff: assetDisplayCutoff),
              let totals = store.assetDisplayTotals(options: assetOwnerOptions, asOf: trendCutoff) else { return nil }
        switch state.assetKind { case 1: return totals.assets; case 2: return totals.liabilities; default: return totals.net }
    }
    private var categoryChart: some View {
        VStack(spacing: 12) {
            HStack {
                heading(state.categoryKind == 0 ? "支出分类详情" : "收入分类详情", icon: "chart_classfication")
                Spacer(minLength: 0)
                Button(state.showsComparison ? "显示环比金额 ⇄" : "隐藏环比金额 ⇄") { state.showsComparison.toggle() }.font(.system(size: 10, weight: .semibold)).buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.6)).padding(.horizontal, 4).padding(.vertical, 2).background(Color.primary.opacity(0.035), in: Capsule())
                Button(state.groupParents ? "一级分类 ⇄" : "全部分类 ⇄") { state.groupParents.toggle() }.font(.system(size: 10, weight: .semibold)).buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.6)).padding(.horizontal, 4).padding(.vertical, 2).background(Color.primary.opacity(0.035), in: Capsule())
            }.offset(y: -6)
            let total = categories.reduce(Int64(0)) { $0 + $1.amount }
            let totalText = moneyDisplay.amount(total)
            let totalFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
            let showsTotalInsideRing = (totalText as NSString).size(withAttributes: [.font: totalFont]).width <= 92
            let callouts = ReplicaDonutCalloutLayout(amounts: categories.map(\.amount), total: total)
            ZStack {
                Circle().stroke(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07), lineWidth: 30.5).frame(width: 123.5, height: 123.5)
                ForEach(Array(categories.enumerated()), id: \.element.id) { index, item in
                    let before = categories.prefix(index).reduce(Int64(0)) { $0+$1.amount }
                    Circle().trim(from: total > 0 ? Double(before)/Double(total) : 0, to: total > 0 ? Double(before+item.amount)/Double(total) : 0)
                        .stroke(categoryColor(index), style: StrokeStyle(lineWidth: 30.5, lineCap: .butt)).frame(width: 123.5, height: 123.5).rotationEffect(.degrees(-90))
                }
                Circle().stroke(Color.black.opacity(colorScheme == .dark ? 0.30 : 0.16), lineWidth: 1).frame(width: 95, height: 95)
                VStack(spacing: 4) {
                    Text(state.categoryKind == 0 ? "总支出 ⇄" : "总收入 ⇄").font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.35))
                    if showsTotalInsideRing { Text(totalText).font(.system(size: 14, weight: .semibold)).fixedSize() }
                }
            }.frame(width: 124, height: 124).overlay { donutLabels(total: total, layout: callouts) }.padding(.top, 26 + callouts.extraPadding).padding(.bottom, 29.5 + callouts.extraPadding)
            if !showsTotalInsideRing {
                Text(totalText).font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .accessibilityLabel((state.categoryKind == 0 ? "总支出 " : "总收入 ") + totalText)
            }
            segmented(["支出", "收入"], selection: $state.categoryKind).padding(.bottom, 2)
            ForEach(Array(categories.enumerated()), id: \.element.id) { index, item in
                Button { onSelectCategory(item, state.categoryKind == 0 ? .expense : .income, state.month) } label: {
                    HStack(spacing: 8) {
                        ReplicaIcon(name: item.id == "transfer-discount" ? "转账" : ReplicaAssets.categoryNames[item.name] ?? "转账", size: item.id == "transfer-discount" ? 17 : 20).foregroundStyle(.white).frame(width: 26, height: 26).background(appearance.categoryIconColor(categoryID: item.categoryID, categories: store.categories, fallback: categoryColor(index)), in: Circle()).frame(width: 28, height: 28, alignment: .trailing)
                        VStack(spacing: 4) {
                            categoryRowHeadline(item, total: total, color: categoryColor(index))
                            HStack(spacing: 6) {
                                GeometryReader { geo in Capsule().fill(categoryColor(index)).frame(width: total > 0 ? geo.size.width * Double(item.amount)/Double(total) : 0) }.frame(height: 4)
                                Text("\(categoryRecordCount(item))笔").font(.system(size: 9)).foregroundStyle(Color.primary.opacity(0.4)).frame(width: 61, alignment: .trailing)
                            }
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.top, index == 0 ? -2 : 0)
            }
        }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, categories.isEmpty ? 5 : 12).frame(maxWidth: .infinity).background(panelColor, in: RoundedRectangle(cornerRadius: 17))
    }
    private func categoryRowHeadline(_ item: CategoryExpenseSummary, total: Int64, color: Color) -> some View {
        let name = Text(item.name).font(.system(size: 12, weight: .semibold))
        let share = total > 0 ? String(format: "%.2f%%", Double(item.amount) * 100 / Double(total)) : "0.00%"
        let percent = Text(share).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.5))
        let amount = Text(moneyDisplay.amount(item.amount)).font(.system(size: 11)).lineLimit(1)
        let change = Group {
            if state.showsComparison {
                Text(comparison(item)).font(.system(size: 8)).lineLimit(1)
                    .foregroundStyle(color).padding(.horizontal, 2).padding(.vertical, 1)
                    .background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        let chevron = Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 3) {
                name.fixedSize(horizontal: true, vertical: false)
                percent.fixedSize()
                Spacer(minLength: 2)
                change.fixedSize()
                amount.fixedSize()
                chevron
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    name.lineLimit(1)
                    percent.fixedSize()
                    Spacer(minLength: 2)
                    chevron
                }
                amount.minimumScaleFactor(0.75)
                change.minimumScaleFactor(0.75)
            }
        }
    }
    private func categoryRecordCount(_ item: CategoryExpenseSummary) -> Int {
        if item.id == "refund-excess" {
            return LedgerRefundIncome.portions(in: store.overviewEntries, from: period.start, to: period.end).count
        }
        if ["transfer-fee", "transfer-discount", "refund-excess"].contains(item.id) {
            return store.sourcesForDerivedCategory(item.id, from: period.start, to: period.end).count
        }
        let kind: EntryKind = state.categoryKind == 0 ? .expense : .income
        var ids = Set(item.categoryID.map { [$0] } ?? [])
        if state.groupParents, let parent = item.categoryID { ids.formUnion(store.categories.filter { $0.parentID == parent }.map(\.id)) }
        return store.overviewEntries.filter { entry in
            entry.kind == kind && !entry.isReimbursable && !(entry.kind == .income && entry.sourceExpenseID != nil) && !entry.excludeFromIncomeExpense && entry.accountingDate >= period.start && entry.accountingDate < period.end
                && (entry.categoryID.map(ids.contains) ?? (entry.category == item.name))
        }.count
    }
    private func donutLabels(total: Int64, layout: ReplicaDonutCalloutLayout) -> some View {
        ZStack {
            if total > 0 {
                ForEach(layout.items) { callout in
                        let index = callout.id, item = categories[index]
                        let angle = callout.angle, side = callout.side
                        let bend = callout.bend, end = callout.end
                        Path { path in
                            path.move(to: CGPoint(x: 62 + 77 * cos(angle), y: 62 + 77 * sin(angle)))
                            path.addLine(to: bend); path.addLine(to: end)
                        }.stroke(categoryColor(index), lineWidth: 0.8)
                        VStack(spacing: 0) {
                            Text(String(format: "%.0f%%", Double(item.amount) * 100 / Double(total)))
                            Text(item.name).lineLimit(1).minimumScaleFactor(0.65)
                        }.font(.system(size: 7)).frame(width: 32).position(x: end.x + side * 16, y: end.y + 3)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func categoryColor(_ index: Int) -> Color { [state.categoryKind == 0 ? orange : blue, .green, gold, .purple, .pink, .cyan][index % 6] }
    private func comparison(_ item: CategoryExpenseSummary) -> String {
        let previous = Calendar.current.date(byAdding: state.cycle.component, value: -1, to: period.start)!
        let old: [CategoryExpenseSummary]
        if state.categoryKind == 0 { old = state.groupParents ? store.expenseByParentCategory(from: previous, to: period.start, includesTransferFees: true) : store.expenseByCategory(from: previous, to: period.start, includesTransferFees: true) }
        else { old = state.groupParents ? store.incomeByParentCategory(from: previous, to: period.start) : store.incomeByCategory(from: previous, to: period.start) }
        let delta = item.amount - (old.first { $0.id == item.id }?.amount ?? 0)
        return "\(delta >= 0 ? "▲" : "▼")\(moneyDisplay.amount(abs(delta)))"
    }
    private var monthHeader: some View {
        HStack {
            Button { moveMonth(-1) } label: { ReplicaIcon(name: "chart_arrow_left", size: 34, template: false).frame(width: 20, height: 20) }.accessibilityLabel("上一" + budgetCycle.title)
            Spacer()
            Button { state.showsMonthPicker = true } label: {
                Text(state.cycle == .year ? "\(Calendar.current.component(.year, from: state.month))年" : state.cycle == .week ? LedgerStatisticsPeriod.weekTitle(period) : state.month.formatted(.dateTime.year().month(.wide))).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.65))
            }.accessibilityLabel(state.cycle == .week ? "选择周日期" : "选择" + budgetCycle.title + "份")
            Spacer()
            Button { moveMonth(1) } label: { ReplicaIcon(name: "chart_arrow_right", size: 34, template: false).frame(width: 20, height: 20) }.accessibilityLabel("下一" + budgetCycle.title)
        }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 35).background(panelColor, in: RoundedRectangle(cornerRadius: 12))
    }
    private var calendarDates: [Date] {
        if state.cycle == .week { return days.map(\.start) }
        let offset = (Calendar.current.component(.weekday, from: period.start) - periodRules.firstWeekday + 7) % 7
        let count = 42
        return (0..<count).compactMap { Calendar.current.date(byAdding: .day, value: $0-offset, to: period.start) }
    }
    private var annualCalendar: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
            ForEach(days) { month in
                let totals = exactCalendarAmounts(month)
                let amountDescription = calendarAmountDescription(income: totals.income, expense: totals.expense)
                Button { state.selectedDay = month.start } label: {
                    VStack(spacing: 1) {
                        Text("\(Calendar.current.component(.month, from: month.start))月").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(sameBucket(month.start, state.selectedDay) ? gold : Color.primary)
                        if totals.income > 0 || totals.expense > 0 {
                            calendarAmount(totals.expense, sign: "-", color: orange)
                            calendarAmount(totals.income, sign: "+", color: blue)
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity).padding(.top, 3).frame(height: 41)
                        .background(calendarCellBackground(expenseMinor: month.expense, incomeMinor: month.income,
                            isSelected: sameBucket(month.start, state.selectedDay)), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(Calendar.current.component(.month, from: month.start))月账单")
                    .accessibilityValue(amountDescription).help(amountDescription)
            }
        }.padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 4).background(panelColor, in: RoundedRectangle(cornerRadius: 17))
    }
    private var weekdayLabels: [String] {
        let labels = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return (0..<7).map { labels[($0 + periodRules.firstWeekday - 1) % 7] }
    }
    private var calendar: some View {
        let summaries = days
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(weekdayLabels, id: \.self) { Text($0).font(.system(size: 10.5)).foregroundStyle(Color.primary.opacity(0.55)).frame(height: 24) }
            ForEach(calendarDates, id: \.self) { date in
                let sameMonth = date >= period.start && date < period.end
                let day = summaries.first { sameBucket($0.start, date) }
                let totals = exactCalendarAmounts(day)
                let amountDescription = calendarAmountDescription(income: totals.income, expense: totals.expense)
                Button { state.selectedDay = date } label: {
                    VStack(spacing: 1) {
                        Text(String(Calendar.current.component(.day, from: date))).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Calendar.current.isDate(date, inSameDayAs: state.selectedDay) ? gold : Color.primary.opacity(sameMonth ? 1 : (colorScheme == .dark ? 0.4 : 0.2)))
                        if totals.income > 0 || totals.expense > 0 {
                            calendarAmount(totals.expense, sign: "-", color: orange)
                            calendarAmount(totals.income, sign: "+", color: blue)
                        } else { Text(lunarDay(date)).font(.system(size: 8, weight: .semibold)).foregroundStyle(Color.primary.opacity(sameMonth ? 0.35 : (colorScheme == .dark ? 0.4 : 0.18))) }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity).padding(.top, 2.5).frame(height: 38)
                        .background(calendarCellBackground(expenseMinor: day?.expense ?? 0, incomeMinor: day?.income ?? 0,
                            isSelected: Calendar.current.isDate(date, inSameDayAs: state.selectedDay),
                            isOutsideMonth: state.cycle == .month && !sameMonth), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                    .accessibilityValue(amountDescription).help(amountDescription)
            }
        }.padding(.horizontal, 6).padding(.top, 4).padding(.bottom, 8).background(panelColor, in: RoundedRectangle(cornerRadius: 17))
    }
    private func exactCalendarAmounts(_ day: DailyIncomeExpenseSummary?) -> (income: Decimal, expense: Decimal) {
        guard let day else { return (0, 0) }
        if day.income == Int64.max || day.expense == Int64.max {
            return store.exactIncomeExpenseStatistics(from: day.start, to: day.end)
        }
        return (Decimal(day.income), Decimal(day.expense))
    }
    private func calendarAmountDescription(income: Decimal, expense: Decimal) -> String {
        guard income != 0 || expense != 0 else { return "" }
        return interface["支出"] + " " + moneyDisplay.aggregateAmount(expense) + "，"
            + interface["收入"] + " " + moneyDisplay.aggregateAmount(income)
    }
    private func calendarAmount(_ minor: Decimal, sign: String, color: Color) -> some View {
        let sign = minor == 0 ? "" : sign
        let major = NSDecimalNumber(decimal: minor / 100)
        return ViewThatFits(in: .horizontal) {
            Text(sign + major.stringValue).fixedSize()
            Text(sign + abbreviatedMajorAmount(major.doubleValue)).lineLimit(1).minimumScaleFactor(0.7)
        }.foregroundStyle(color).font(.system(size: 9, weight: .semibold))
    }
    private func calendarCellBackground(expenseMinor: Int64, incomeMinor: Int64,
                                        isSelected: Bool, isOutsideMonth: Bool = false) -> Color {
        let display = LedgerCalendarCellDisplay(expenseMinor: expenseMinor, incomeMinor: incomeMinor,
            usesHeatmap: recordPreferences.values.usesHeatmapCalendar ?? false,
            isSelected: isSelected, isOutsideMonth: isOutsideMonth)
        switch display.backgroundRole {
        case .base: return Color.primary.opacity(0.025)
        case .theme: return gold.opacity(display.alpha)
        case .expense: return appearance.expenseColor.opacity(display.alpha)
        case .income: return appearance.incomeColor.opacity(display.alpha)
        }
    }
    private var recordDates: [Date] {
        state.recordDates(in: store, display: reimbursementDisplay)
    }
    private var recordList: some View {
        VStack(spacing: 10) {
            ForEach(recordDates, id: \.self) { date in dayEntries(on: date) }
        }
    }
    private var recordsAreEmpty: Bool {
        state.cycle == .year ? recordDates.isEmpty : visibleDayGroups(on: state.selectedDay).isEmpty
    }
    private func visibleDayGroups(on date: Date) -> [ReplicaRefundReceiptDisplay.OverviewGroup] {
        state.visibleDayGroups(on: date, in: store, display: reimbursementDisplay)
    }
    private func beginBatch(at identity: LedgerSearchEntryIdentity) {
        guard !batch.isActive, store.entryInActiveBook(for: identity) != nil else { return }
        batch.begin(at: identity)
    }
    private func dayEntries(on date: Date) -> some View {
        let groups = visibleDayGroups(on: date)
        let payments = LedgerSplitGroup.projections(matching: groups.filter(\.showsRecord).map(\.entry), in: store.entries)
        return VStack(alignment: .leading, spacing: 0) {
            if !groups.isEmpty {
                let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date))!
                let summary = store.exactIncomeExpenseStatistics(from: Calendar.current.startOfDay(for: date), to: end)
                let incomeText = summary.income == 0 ? nil : "收入: " + moneyDisplay.aggregateAmount(summary.income)
                let expenseText = summary.expense == 0 ? nil : "支出: " + moneyDisplay.aggregateAmount(summary.expense)
                let amountLabels = [incomeText, expenseText].compactMap { $0 }
                let dateLabel = date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)) + " " + date.formatted(.dateTime.weekday(.wide))
                let isFolded = state.foldedDays.contains(Calendar.current.startOfDay(for: date))
                Button {
                    if state.foldedDays.remove(Calendar.current.startOfDay(for: date)) == nil { state.foldedDays.insert(Calendar.current.startOfDay(for: date)) }
                } label: {
                    dateSummaryLabel(dateLabel, amounts: amountLabels, isFolded: isFolded).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel((isFolded ? "展开日期" : "折叠日期") + date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                    .accessibilityValue(amountLabels.joined(separator: "，"))
                    .font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.4)).padding(.vertical, 8)
                if !state.foldedDays.contains(Calendar.current.startOfDay(for: date)) {
                VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    let entry = group.entry
                    ForEach(Array(group.refundIncome.enumerated()), id: \.element.id) { incomeIndex, source in
                        ReplicaRefundIncomeRow(store: store, source: source, grouped: true)
                            .disabled(batch.isActive)
                        if incomeIndex < group.refundIncome.count - 1 || group.showsRecord { dayRowSeparator }
                    }
                    if entry.kind == .transfer && entry.feeMinor > 0 {
                        TransferDiscountRow(entry: entry, store: store, replicaStyle: true, kind: .fee, grouped: true)
                            .disabled(batch.isActive)
                        dayRowSeparator
                    }
                    if entry.kind == .transfer && entry.discountMinor > 0 {
                        TransferDiscountRow(entry: entry, store: store, replicaStyle: true, grouped: true)
                            .disabled(batch.isActive)
                        dayRowSeparator
                    }
                    if let id = entry.splitGroupID, let payment = payments[id] {
                        if entry.id == payment.members.first?.id {
                            ReplicaPaymentCard(store: store, payment: payment) { member in dayRow(member) }
                            if index < groups.count - 1 { dayRowSeparator }
                        }
                    } else {
                        if group.showsRecord { dayRow(entry) }
                        if index < groups.count - 1 { dayRowSeparator }
                    }
                }
                }.background(panelColor, in: RoundedRectangle(cornerRadius: 20)).clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal, state.cycle == .year ? -1.5 : 0)
                }
            }
        }
    }
    private func dateSummaryLabel(_ date: String, amounts: [String], isFolded: Bool) -> some View {
        let chevron = Image(systemName: isFolded ? "chevron.right" : "chevron.down").font(.system(size: 9))
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(date).fixedSize()
                Spacer(minLength: 8)
                ForEach(amounts, id: \.self) { Text($0).fixedSize() }
                chevron
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(date)
                    Spacer()
                    chevron
                }
                ForEach(amounts, id: \.self) { Text($0).lineLimit(1).minimumScaleFactor(0.75) }
            }
        }
    }
    private var dayRowSeparator: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15)
    }
    private func dayRow(_ entry: LedgerEntry, discount: Bool = false) -> some View {
        let copyReason = discount ? "派生金额行暂不支持复制。" : copyUnavailableReason(entry)
        let installmentContext = discount ? nil : store.installmentDisplayContext(for: entry)
        let displayNote = store.installmentDisplayNote(for: entry)
        let visibleEntries = store.overviewEntries
        let claimBadge = entry.reimbursementBadge(in: visibleEntries).map { moneyDisplay.amountText(in: $0) }
        let claimColor = entry.isReimbursementReceipt || claimBadge != nil
        let tint = claimColor || entry.kind == .transfer ? gold : discount || entry.kind == .income ? blue : orange
        let amount: String
        if discount {
            amount = moneyDisplay.entryDiscount(entry)
        } else if [EntryKind.expense, .income, .transfer].contains(entry.kind),
                  !entry.isReimbursable && !entry.isReimbursementReceipt && !entry.isReimbursementAdjustment {
            amount = moneyDisplay.entryAmount(entry)
        } else {
            amount = moneyDisplay.amount(entry.amountMinor)
        }
        let note: String
        if let groupedSubtitle = entry.groupedReimbursementSubtitle(in: visibleEntries) {
            note = groupedSubtitle
        } else if entry.kind == .refund || entry.isReimbursementReceipt,
                  let parent = LedgerRefundIncome.sourceExpense(for: entry, in: visibleEntries) {
            let remark = entry.note.isEmpty ? parent.note : entry.note
            note = [parent.category, remark].filter { !$0.isEmpty }.joined(separator: " · ")
        } else if entry.kind == .income, let receiptID = entry.reimbursementAdjustmentReceiptID,
                  let receipt = visibleEntries.first(where: { $0.id == receiptID && $0.isSingleSourceReimbursementReceipt }),
                  let parent = LedgerRefundIncome.sourceExpense(for: receipt, in: visibleEntries) {
            note = [parent.category, entry.note].filter { !$0.isEmpty }.joined(separator: " · ")
        } else if entry.isReimbursementAdjustment && entry.claimSourceIDs.isEmpty && entry.category != store.entryTitle(entry) {
            note = entry.category + " · " + entry.note
        } else {
            note = displayNote
        }
        let categoryTitle = discount ? "转账优惠" : entry.kind == .transfer ? store.transferDisplayTitle(entry) : store.entryTitle(entry)
        let remark = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let usesRemarkTitle = recordPreferences.values.prefersRemarks == true && !discount
            && [.expense, .income].contains(entry.kind) && !entry.isReimbursementReceipt
            && !entry.isReimbursementAdjustment && !remark.isEmpty
        let rowTitle = usesRemarkTitle ? remark : categoryTitle
        let subtitle = usesRemarkTitle ? categoryTitle : note
        let showsTransferFee = !discount && entry.kind == .transfer && entry.feeMinor > 0
        let showsExtras = entry.kind == .transfer && (entry.discountMinor > 0 || showsTransferFee)
        let alignsAtTop = claimBadge != nil && !entry.note.isEmpty || showsExtras
        let accountText = entry.kind == .transfer && !discount ? store.accountName(entry.fromAccountID) + " ➜ " + store.accountName(entry.toAccountID) : store.accountName(discount ? entry.discountAccountID : entry.accountID ?? entry.fromAccountID)
        let direction = entry.isReimbursementReceipt ? "" : discount || entry.kind == .income || entry.kind == .refund ? "+" : entry.kind == .expense && !entry.isReimbursable ? "-" : ""
        let displayedAmount = moneyDisplay.direction(direction, amount: amount)
        let ordinaryExpense = !discount && entry.kind == .expense && !entry.isReimbursable
        let settledExpense = !discount && entry.kind == .expense && entry.reimbursementSettled == true
            && visibleEntries.contains { $0.isSingleSourceReimbursementReceipt && $0.isClaimIncome(for: entry.id) }
        let refunds = (ordinaryExpense || settledExpense) && entry.currencyCode == "CNY" && entry.originalAmountMinor == nil
            ? LedgerRefundIncome.linkedRefunds(for: entry, in: visibleEntries) : []
        let refundedMinor = Money.boundedMinor(refunds.reduce(Decimal(0)) { $0 + Decimal(max(0, $1.amountMinor)) })
        let showsPaidAmount = refundedMinor > 0 || (ordinaryExpense && entry.discountMinor > 0)
        let paidAmount: String
        if refundedMinor > 0 {
            let paidMinor = entry.expensePaidMinor
            paidAmount = moneyDisplay.amount(paidMinor - min(paidMinor, refundedMinor), directionRequested: ordinaryExpense ? "-" : "")
        } else {
            paidAmount = showsPaidAmount ? moneyDisplay.entryPaid(entry, directionRequested: "-") : displayedAmount
        }
        let amountLabel = Text(paidAmount)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(appearance.billAmountColor(tint))
        let grossAmountLabel = Text(amount).font(.system(size: 9)).strikethrough().foregroundStyle(Color.secondary)
        let regularAmountWidth = (paidAmount as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
        let grossAmountWidth = showsPaidAmount
            ? (amount as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 9)]).width + 5 : 0
        let usesAdaptiveRow = showsExtras || regularAmountWidth + grossAmountWidth > 120
        let accountLabel = Text(accountText).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.4))
        let icon = ReplicaIcon(name: entry.isReimbursementReceipt ? "record_claim" : discount || entry.kind == .transfer ? "转账" : store.categories.first(where: { $0.id == entry.categoryID }).map(ReplicaAssets.categoryIcon) ?? ReplicaAssets.categoryNames[entry.category] ?? "icon_2", size: 20)
            .foregroundStyle(.white).frame(width: 26, height: 26)
            .background(entry.kind == .transfer ? Color(red: 1, green: 0.75, blue: 0) : tint, in: Circle())
            .replicaSystemIcon(discount ? "优惠" : entry.replicaSystemIconTitle)
        let title = Text(rowTitle).font(.system(size: 12, weight: .semibold)).lineLimit(usesRemarkTitle ? 1 : nil)
        let subtitleLabel = Text(subtitle).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.4)).lineLimit(1)
        let installmentBadge = Group {
            if let context = installmentContext {
                Text("分期 \(context.sequence)/\(context.termCount)")
                    .font(.system(size: 9.5)).foregroundStyle(Color.primary.opacity(0.4))
                    .padding(.horizontal, 3)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        let badges = Group {
            if showsTransferFee { dayRowAmountBadge("手续费 " + moneyDisplay.entryFee(entry)) }
            if entry.discountMinor > 0 { dayRowAmountBadge("优惠 " + moneyDisplay.entryDiscount(entry)) }
            if !entry.tagIDs.isEmpty { ReplicaRecordTagLabels(ids: entry.tagIDs, tags: store.tags) }
        }
        let accessoryRows = Group {
            if let claimBadge {
                Text(claimBadge).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.4))
                    .padding(.horizontal, 3).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3))
            }
            if !discount { ReplicaBillImageThumbnails(store: store, entry: entry) }
        }
        let horizontal = HStack(spacing: 9) {
            icon.offset(y: alignsAtTop ? -7 : 0)
            VStack(alignment: .leading, spacing: 3) {
                title
                if !subtitle.isEmpty { subtitleLabel }
                installmentBadge
                if !discount && (showsExtras || entry.discountMinor > 0 || !entry.tagIDs.isEmpty) {
                    HStack(spacing: 4) { badges }.fixedSize(horizontal: showsExtras, vertical: false)
                }
                accessoryRows
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                if showsPaidAmount {
                    HStack(spacing: 5) {
                        grossAmountLabel
                        amountLabel
                    }.fixedSize(horizontal: usesAdaptiveRow, vertical: false)
                } else {
                    amountLabel.fixedSize(horizontal: usesAdaptiveRow, vertical: false)
                }
                accountLabel.lineLimit(1)
            }.offset(y: alignsAtTop ? -7 : 0)
        }
        let identity = LedgerSearchEntryIdentity(entry)
        let selectable = !discount && LedgerSearchEngine.isBatchSelectable(entry)
        let isSelected = selectable && batch.isActive && batch.selection.contains(identity)
        let row = Button {
            if batch.isActive {
                if selectable { batch.toggle(identity) }
            } else {
                onSelectEntry(entry)
            }
        } label: {
            HStack(spacing: 8) {
                if batch.isActive {
                    ReplicaBatchCheck(selected: isSelected, size: 15)
                        .frame(width: 15).opacity(selectable ? 1 : 0.45).accessibilityHidden(true)
                }
                Group {
                    if usesAdaptiveRow {
                        ViewThatFits(in: .horizontal) {
                            horizontal
                            HStack(alignment: .top, spacing: 9) {
                                icon.padding(.top, 2)
                                VStack(alignment: .leading, spacing: 3) {
                                    title
                                    if !subtitle.isEmpty { subtitleLabel }
                                    if showsPaidAmount { grossAmountLabel.lineLimit(1).minimumScaleFactor(0.65) }
                                    amountLabel.lineLimit(1).minimumScaleFactor(0.65)
                                    accountLabel.fixedSize(horizontal: false, vertical: true)
                                    installmentBadge
                                    if !discount { badges }
                                    accessoryRows
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    } else { horizontal }
                }
            }.padding(.leading, 14).padding(.trailing, 9).padding(.vertical, entry.kind == .transfer && entry.discountMinor > 0 ? 10 : 9.5).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .disabled(batch.isActive && !selectable)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            beginBatch(at: identity)
        }, including: selectable && !batch.isActive ? .all : .none)
        .accessibilityActions {
            if selectable && !batch.isActive {
                Button("批量编辑") { beginBatch(at: identity) }
            }
        }
        .contextMenu {
            if !batch.isActive {
                if selectable { Button("批量编辑") { beginBatch(at: identity) } }
                Button { onCopyEntry(entry.id) } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .disabled(copyReason != nil)
                .help(copyReason ?? "基于这笔账单新建记账草稿")
                .accessibilityHint(copyReason ?? "打开复制账单草稿，保存后才会新增账单")
            }
        }
        return Group {
            if let context = installmentContext {
                row.accessibilityValue("分期 \(context.sequence)/\(context.termCount)，备注：" + note)
            } else { row }
        }
    }
    private func dayRowAmountBadge(_ text: String) -> some View {
        Text(text).font(.system(size: 9.5)).foregroundStyle(Color.primary.opacity(0.4))
            .padding(.horizontal, 2).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 2))
    }
    private func lunarDay(_ date: Date) -> String { let chinese = Calendar(identifier: .chinese); if chinese.component(.day, from: date) == 1 { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.calendar = chinese; f.dateFormat = "MMMM"; return f.string(from: date) }; let formatter=DateFormatter(); formatter.locale=Locale(identifier:"zh_CN");formatter.calendar=Calendar(identifier:.chinese);formatter.dateFormat="d";let day=formatter.calendar.component(.day,from:date);return ["初一","初二","初三","初四","初五","初六","初七","初八","初九","初十","十一","十二","十三","十四","十五","十六","十七","十八","十九","二十","廿一","廿二","廿三","廿四","廿五","廿六","廿七","廿八","廿九","三十"][max(0,min(29,day-1))] }
    private func moveMonth(_ offset: Int) { if let next = Calendar.current.date(byAdding: state.cycle.component, value: offset, to: state.month) { state.selectMonth(next) } }
    private func segmented(_ titles: [String], selection: Binding<Int>) -> some View {
        let horizontal: CGFloat = titles.first == "净资产" ? 4 : titles.count == 2 ? 5.5 : 8
        return HStack(spacing: 0) { ForEach(titles.indices, id: \.self) { index in Button { selection.wrappedValue = index } label: { Text(interface[titles[index]]).font(.system(size: 11, weight: selection.wrappedValue == index ? .semibold : .regular)).padding(.horizontal, horizontal).frame(height: 20).background(selection.wrappedValue == index ? (colorScheme == .dark ? Color(white: 0.24) : panelColor) : .clear, in: Capsule()) }.buttonStyle(.plain) } }.padding(1.5).background(colorScheme == .dark ? Color(white: 0.19) : Color.primary.opacity(0.1), in: Capsule()).frame(height: 26)
    }
}

struct ReplicaPaymentCard<Content: View>: View {
    let store: LedgerStore
    let payment: LedgerSplitGroup
    var search = false
    @ViewBuilder let leaf: (LedgerEntry) -> Content

    var body: some View {
        DisclosureGroup {
            ForEach(payment.members) { member in
                VStack(alignment: .leading, spacing: 0) {
                    leaf(member)
                    Text(store.splitLineDescription(member)).font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.bottom, 6)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text((payment.members.first?.category ?? "") + " · " +
                     (search ? payment.hitLabel : "组合付款 \(payment.members.count) 户")).font(.headline)
                Text(payment.summary).font(.caption).monospacedDigit()
            }.padding(.vertical, 9)
        }.padding(.horizontal, 12)
    }
}
