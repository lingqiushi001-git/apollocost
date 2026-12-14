import SwiftUI
import Charts

struct ReplicaCategoryStatisticsRoute: Identifiable {
    let id = UUID()
    let categoryKey: String
    let name: String
    let income: Bool
    let groupsParents: Bool
    let scope: LedgerSearchFilter
    let cycle: StatisticsCycle
    let date: Date
    let customStart: Date
    let customEnd: Date
}

@MainActor private final class CategoryStatisticsNavigation: ObservableObject {
    @Published var date = ReplicaPreviewClock.now
    @Published var bills = false
    @Published var selectedEntry: LedgerSearchEntryIdentity?
    @Published var message: String?
    @Published var selectedBucket: Int?
    @Published var foldedDays: Set<Date> = []
    @Published var showsDate = false
    @Published var sort: LedgerSearchSort = .newest
    var initialized = false
    var originBook: UUID?
}

struct ReplicaCategoryStatisticsView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerPeriodRules) private var periodRules
    @Environment(\.ledgerAppearance) private var appearance
    @Environment(\.ledgerStatisticsDisplay) private var statisticsDisplay
    @ObservedObject var store: LedgerStore
    let route: ReplicaCategoryStatisticsRoute
    let close: () -> Void
    @StateObject private var state = CategoryStatisticsNavigation()
    @Environment(\.colorScheme) private var scheme
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var secondary: Color { Color.primary.opacity(0.47) }
    private var accent: Color { route.income ? appearance.incomeColor : appearance.expenseColor }
    private var document: LedgerDocument { store.searchDocument }
    private var selectedDetailEntry: LedgerEntry? {
        state.selectedEntry.flatMap { store.entryInActiveBook(for: $0) }
    }
    private var isRefundIncome: Bool { route.categoryKey == "refund-excess" }
    private var isDerived: Bool { isTransferDerived || isRefundIncome }
    private var isTransferDerived: Bool { ["transfer-discount", "transfer-fee"].contains(route.categoryKey) }
    private func refundPortion(_ entry: LedgerEntry) -> LedgerRefundIncomePortion? {
        LedgerRefundIncome.portion(forRefund: entry, in: document.entries)
    }
    private func derivedAccount(_ entry: LedgerEntry) -> UUID? { isRefundIncome ? entry.accountID : route.categoryKey == "transfer-fee" ? entry.feeAccountID ?? entry.fromAccountID : entry.discountAccountID }
    private var period: DateInterval {
        if route.cycle.isRange { return LedgerStatisticsPeriod.range(start: route.customStart, end: route.customEnd) }
        return LedgerOverviewPeriod.interval(route.cycle, at: state.date, rules: periodRules)
    }
    private func category(in interval: DateInterval) -> LedgerStatisticsCategory? {
        guard let snapshot = LedgerStatisticsEngine.snapshot(document: document, scope: route.scope, period: interval, groupsParents: route.groupsParents, showsHidden: store.showsHiddenAccountsAndBills) else { return nil }
        return (route.income ? snapshot.incomeCategories : snapshot.expenseCategories).first { $0.id == route.categoryKey }
    }
    private var total: LedgerStatisticsCategory? { category(in: period) }
    private var entries: [LedgerEntry] {
        total?.entries(in: document, sort: state.sort, asOf: ReplicaPreviewClock.now,
                       showsHidden: store.showsHiddenAccountsAndBills) ?? []
    }
    private var intervals: [DateInterval] { LedgerStatisticsPeriod.buckets(in: period, cycle: route.cycle) }
    private var divisor: Int {
        let categoryIntervals = intervals
        return statisticsDisplay.categoryAverageDivisor(
            periodStarts: categoryIntervals.map(\.start),
            categoryAmounts: categoryIntervals.map { category(in: $0)?.amount ?? 0 },
            now: ReplicaPreviewClock.now)
    }
    private var average: Int64 { LedgerStatisticsDisplayOptions.roundedCategoryAverage(total?.amount ?? 0, divisor: divisor) }
    private func rounded(_ value: Int64, by divisor: Int) -> Int64 {
        var decimal = Decimal(value) / Decimal(max(1, divisor)), result = Decimal()
        NSDecimalRound(&result, &decimal, 0, .plain)
        return NSDecimalNumber(decimal: result).int64Value
    }
    private var periodTitle: String {
        if route.cycle.isRange { return route.customStart.formatted(.dateTime.year().month().day()) + " ~ " + route.customEnd.formatted(.dateTime.year().month().day()) }
        if route.cycle == .year { return String(Calendar.current.component(.year, from: state.date)) + "年" }
        if route.cycle == .week { return LedgerStatisticsPeriod.weekTitle(period) }
        return period.start.formatted(.dateTime.year().month())
    }
    var body: some View {
        Group {
            if let identity = state.selectedEntry, let entry = selectedDetailEntry {
                let canCommit = { store.entryInActiveBook(for: identity) != nil }
                if isRefundIncome {
                    ReplicaRefundIncomeDetail(store: store, refundID: entry.id, returnsToCategory: true,
                        canCommit: canCommit, close: closeSelectedEntry)
                } else if isTransferDerived {
                    ReplicaTransferDerivedDetail(store: store, entryID: entry.id,
                        kind: route.categoryKey == "transfer-fee" ? .fee : .discount, returnsToCategory: true,
                        canCommit: canCommit, close: closeSelectedEntry)
                } else {
                    OverviewEntryDetail(store: store, entryID: entry.id, closeAction: closeSelectedEntry, canCommit: canCommit)
                }
            } else {
                VStack(spacing: 0) {
                    header
                    if !state.bills { periodBar }
                    ScrollView {
                        VStack(spacing: 8) {
                            if !state.bills { metrics; trend }
                            rows
                        }.padding(.horizontal, 14).padding(.bottom, 15)
                    }.scrollIndicators(.hidden)
                }
            }
        }.frame(width: 616, height: 616).background(background).buttonStyle(.plain)
            .onAppear { if !state.initialized { state.initialized = true; state.date = route.date; state.originBook = store.activeBookID } }
            .onChange(of: selectedDetailEntry != nil) { available in
                if !available { state.selectedEntry = nil }
            }
            .allowsHitTesting(!state.showsDate).accessibilityHidden(state.showsDate)
            .overlay {
                if state.showsDate {
                    ZStack {
                        Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.showsDate = false }
                        if route.cycle == .year { BudgetYearPanel(selected: state.date, close: { state.showsDate = false }, select: { state.date = $0; state.selectedBucket = nil; state.showsDate = false }) }
                        else if route.cycle == .month { ReplicaMonthPanel(selected: period.start, close: { state.showsDate = false }, select: { state.date = periodRules.startOfNamedMonth($0) ?? $0; state.selectedBucket = nil; state.showsDate = false }) }
                        else { BudgetCalendarPanel(selected: state.date, firstWeekday: periodRules.firstWeekday, close: { state.showsDate = false }, select: { state.date = $0; state.selectedBucket = nil; state.showsDate = false }) }
                    }.background { ReplicaModalEscapeGuard(active: true) { state.showsDate = false } }
                }
            }
            .background { ReplicaModalEscapeGuard(active: !state.showsDate && state.selectedEntry == nil && state.message == nil) { if state.bills { state.bills = false } else { close() } } }
            .alert("提示", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) {
                Button("好") { state.message = nil }
            } message: { Text(state.message ?? "") }
    }
    private func closeSelectedEntry() {
        let detailBook = state.selectedEntry?.bookID
        state.selectedEntry = nil
        if let detailBook, let origin = state.originBook, detailBook == store.activeBookID, origin != detailBook {
            store.selectBook(origin)
        }
    }
    private var header: some View {
        HStack {
            Button { if state.bills { state.bills = false } else { close() } } label: {
                Image(systemName: state.bills ? "chevron.left" : "xmark").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            }.accessibilityLabel(state.bills ? "返回分类统计" : "关闭分类统计")
            Spacer()
            if !state.bills { Button("账单") { state.bills = true }.font(.system(size: 12)).frame(width: 48, height: 34).background(card, in: Capsule()).accessibilityLabel("查看分类全部账单") }
            else {
                Menu {
                    Menu("按时间排序") { Button("降序排序") { state.sort = .newest };Button("升序排序") { state.sort = .oldest } }
                    Menu("按金额排序") { Button("降序排序") { state.sort = .largest };Button("升序排序") { state.sort = .smallest } }
                } label: { Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).frame(width: 34, height: 34).background(card, in: Circle()) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多分类账单操作")
            }
        }.padding(.horizontal, 8).frame(height: 50).overlay { Text(route.name).font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }
    }
    private var periodBar: some View {
        HStack {
            if !route.cycle.isRange { periodArrow(-1) }
            Spacer()
            Button(periodTitle) { if !route.cycle.isRange { state.showsDate = true } }.font(.system(size: route.cycle == .month ? 10 : 11, weight: route.cycle == .month ? .semibold : .bold)).foregroundStyle(secondary).accessibilityLabel("选择分类统计时间")
            Spacer()
            if !route.cycle.isRange { periodArrow(1) }
        }.padding(.horizontal, 16).frame(height: 40).padding(.bottom, 10).offset(y: route.cycle == .month ? -3 : 0)
    }
    private func periodArrow(_ offset: Int) -> some View {
        Button { if let date = Calendar.current.date(byAdding: route.cycle.component, value: offset, to: period.start) { state.date = date; state.selectedBucket = nil } } label: { ReplicaIcon(name: offset < 0 ? "chart_arrow_left" : "chart_arrow_right", size: 34, template: false).frame(width: 24, height: 24) }.accessibilityLabel(offset < 0 ? "上个分类统计周期" : "下个分类统计周期")
    }
    private var metrics: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 8) {
            metric("总金额", moneyDisplay.amount(total?.amount ?? 0)); metric("账单数", String(entries.count))
            metric("平均每笔", moneyDisplay.amount(rounded(total?.amount ?? 0, by: entries.count))); metric("平均每" + (route.cycle.averageUnit == "月均" ? "月" : route.cycle.averageUnit == "年均" ? "年" : "日"), moneyDisplay.amount(average))
        }
    }
    private func metric(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(name).font(.system(size: 11)).foregroundStyle(secondary);Text(value).font(.system(size: 13, weight: .semibold)) }.padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading).frame(height: 50).background(card, in: RoundedRectangle(cornerRadius: 17))
            .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value)
    }
    private var trend: some View {
        let buckets = intervals.map { category(in: $0)?.amount ?? 0 }
        let maximum = max(1, buckets.max() ?? 0)
        let index = min(state.selectedBucket ?? buckets.firstIndex(where: { $0 != 0 }) ?? 0, max(0, buckets.count - 1))
        return VStack(spacing: 6) {
            HStack { Text("收支趋势").font(.system(size: 11, weight: .semibold));Spacer();Text("平均值: " + moneyDisplay.amount(average)).font(.system(size: 9)) }.foregroundStyle(secondary)
            GeometryReader { geometry in
                if intervals.indices.contains(index), buckets[index] != 0 {
                    let title = bucketTitle(intervals[index].start) + " " + moneyDisplay.amount(buckets[index]) + " ›"
                    let half = min(geometry.size.width / 2, (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width / 2 + 7)
                    Text(title).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 7).frame(height: 20).background(Color.primary.opacity(0.02), in: Capsule()).fixedSize()
                        .position(x: min(max((Double(index) + 0.5) / Double(max(1, intervals.count)) * geometry.size.width, half), geometry.size.width - half), y: 10)
                }
            }.frame(height: 20)
            Chart {
                ForEach(intervals.indices, id: \.self) { i in
                    RectangleMark(xStart: .value("起", Double(i) - 0.38), xEnd: .value("止", Double(i) + 0.38), yStart: .value("零", 0), yEnd: .value("占位", Double(maximum) / 100)).foregroundStyle(Color.primary.opacity(0.18)).cornerRadius(4)
                    if buckets[i] != 0 { RectangleMark(xStart: .value("起", Double(i) - 0.38), xEnd: .value("止", Double(i) + 0.38), yStart: .value("零", 0), yEnd: .value("金额", Double(buckets[i]) / 100)).foregroundStyle(accent).cornerRadius(4) }
                }
                RuleMark(y: .value("平均", Double(average) / 100)).foregroundStyle(accent.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
            }.chartYScale(domain: 0...max(0.01, Double(maximum) / 100)).chartXScale(domain: -0.5...max(0.5, Double(intervals.count) - 0.5), range: .plotDimension(startPadding: route.cycle == .month ? 4 : 0, endPadding: route.cycle == .month ? 3 : 0))
                .chartYAxis(.hidden).chartXAxis(.hidden)
                .chartOverlay { proxy in GeometryReader { geometry in
                    let frame = geometry[proxy.plotAreaFrame]
                    ForEach(axisIndexes, id: \.self) { i in
                        if let x = proxy.position(forX: Double(i)) {
                            Text(shortBucket(intervals[i].start)).font(.system(size: 9)).foregroundStyle(secondary)
                                .position(x: frame.minX + x + (route.cycle == .month ? (i == 0 ? 3 : i == intervals.count - 1 ? -2 : -6) : 0), y: frame.maxY + 9).allowsHitTesting(false)
                        }
                    }
                    Rectangle().fill(.clear).contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { point in
                        if let raw: Double = proxy.value(atX: point.location.x - frame.minX) {
                            let i = Int(raw.rounded());if intervals.indices.contains(i) { state.selectedBucket = i }
                        }
                    })
                } }.padding(.bottom, 15).frame(height: 132)
        }.padding(12).frame(height: 200).background(card, in: RoundedRectangle(cornerRadius: 17))
    }
    private func bucketTitle(_ date: Date) -> String { route.cycle == .year ? date.formatted(.dateTime.year().month()) : route.cycle.isRange ? String(Calendar.current.component(.year, from: date)) : date.formatted(.dateTime.month().day()) }
    private var axisIndexes: [Int] { intervals.count > 14 ? Array(Set([0, (intervals.count - 1) / 2, intervals.count - 1])).sorted() : Array(intervals.indices) }
    private func shortBucket(_ date: Date) -> String { route.cycle == .year ? "\(Calendar.current.component(.month, from: date))月" : route.cycle.isRange ? String(Calendar.current.component(.year, from: date)) : "\(Calendar.current.component(.month, from: date))-\(Calendar.current.component(.day, from: date))" }
    private var rows: some View {
        let category = total
        let contributions = category?.contributions ?? [:]
        let payments = LedgerSplitGroup.projections(matching: entries, in: document.entries, category: category)
        let groups = replicaLedgerDaySections(entries)
        return VStack(spacing: 0) {
            if groups.isEmpty && state.bills { Text("暂无数据").font(.system(size: 13)).foregroundStyle(secondary).padding(.top, 230) }
            ForEach(groups) { section in
                let day = section.day, records = section.entries
                Button { if state.foldedDays.contains(day) { state.foldedDays.remove(day) } else { state.foldedDays.insert(day) } } label: {
                    HStack { Text(categoryDayTitle(day));Spacer();Text((route.income ? "收入: " : "支出: ") + moneyDisplay.amount(records.reduce(0) { $0 + (contributions[LedgerSearchEntryIdentity($1)]?.amount ?? 0) }));Image(systemName: state.foldedDays.contains(day) ? "chevron.right" : "chevron.down").font(.system(size: 9)) }.font(.system(size: 11, weight: .semibold)).foregroundStyle(secondary).frame(height: state.bills ? 27 : 33)
                }.accessibilityLabel("折叠分类日期" + day.formatted(.dateTime.month().day()))
                if !state.foldedDays.contains(day) {
                    VStack(spacing: 0) {
                        ForEach(records.map { LedgerSearchResultRow(entry: $0, refundIncomeAmount: nil) }) { row in
                            if let id = row.entry.splitGroupID, let payment = payments[id] {
                                if payment.members.first?.id == row.entry.id {
                                    DisclosureGroup {
                                        ForEach(payment.members) { member in
                                            if let value = contributions[LedgerSearchEntryIdentity(member)] { recordRow(member, value: value) }
                                        }
                                    } label: {
                                        Text("组合付款 · \(payment.members.count) 笔 · " + moneyDisplay.amount(payment.net, directionRequested: "-"))
                                            .font(.headline)
                                    }.padding(10)
                                }
                            } else if let value = contributions[row.identity] {
                                recordRow(row.entry, value: value)
                                if row.identity != records.last.map(LedgerSearchEntryIdentity.init) { Divider().padding(.leading, 48) }
                            }
                        }
                    }.background(card, in: RoundedRectangle(cornerRadius: 20))
                }
            }
        }.padding(.top, state.bills ? 0 : 1)
    }
    private func categoryDayTitle(_ day: Date) -> String {
        let formatter = DateFormatter();formatter.locale = Locale(identifier: "zh_CN");formatter.dateFormat = "MM/dd EEEE"
        return formatter.string(from: day)
    }
    private func refundSubtitle(_ entry: LedgerEntry) -> String {
        guard let source = refundPortion(entry) else { return entry.note }
        let note = entry.note.isEmpty ? source.expense.note : entry.note
        return source.expense.category + (note.isEmpty ? "" : " · " + note)
    }
    private func recordRow(_ entry: LedgerEntry, value: LedgerCategoryContribution) -> some View {
        let sourceCategoryID = isRefundIncome ? refundPortion(entry)?.expense.categoryID : entry.categoryID
        let category = document.categories.first { $0.id == sourceCategoryID }
        let parent = category?.parentID.flatMap { id in document.categories.first { $0.id == id } }
        let title = isDerived ? route.name : parent.map { $0.name + "-" + (category?.name ?? entry.category) } ?? category?.name ?? entry.category
        let detail = isRefundIncome ? refundSubtitle(entry) : isTransferDerived ? "转账" : entry.note
        let account = document.accounts.first { $0.id == (isDerived ? derivedAccount(entry) : entry.accountID) }?.name ?? "无"
        let display = value.display(title: title, income: route.income, money: moneyDisplay, context: [detail, account])
        return Button {
            let identity = LedgerSearchEntryIdentity(entry)
            if store.openEntryBook(for: identity) {
                state.selectedEntry = identity
            } else {
                state.message = "无法打开该账单所在账本，请刷新后重试。"
            }
        } label: {
            HStack(spacing: 8) {
                ReplicaIcon(name: isRefundIncome ? "退款" : isTransferDerived ? "转账" : category.map(ReplicaAssets.categoryIcon) ?? "icon_58", size: 16).foregroundStyle(.white).frame(width: 27, height: 27).background(accent, in: Circle())
                VStack(spacing: 3) {
                    HStack { Text(title).font(.system(size: 13, weight: .bold));Spacer();Text(display.amount).font(.system(size: 13, weight: .medium)).foregroundStyle(appearance.billAmountColor(accent)) }
                    if let subtitle = display.subtitle { Text(subtitle).font(.caption).foregroundStyle(secondary).frame(maxWidth: .infinity, alignment: .leading) }
                    HStack { Text(detail).lineLimit(1);Spacer();Text(account).lineLimit(1) }.font(.system(size: 11)).foregroundStyle(secondary)
                }
            }.padding(.horizontal, 13).padding(.vertical, 7.5).frame(minHeight: 50)
        }.accessibilityElement(children: .ignore).accessibilityLabel(display.accessibilityLabel).accessibilityValue(display.accessibilityValue)
    }
}

