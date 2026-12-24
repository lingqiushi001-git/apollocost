import ApolloCostCore
import SwiftUI

struct CategoryStatisticsRoute: Identifiable {
    let id = UUID()
    let key: String
    let name: String
    let income: Bool
    let groupsParents: Bool
    let scope: LedgerSearchFilter
    let cycle: StatisticsCycle
    let date: Date
    let period: DateInterval
    let display: LedgerStatisticsDisplayOptions
}

struct CategoryStatsDetailView: View {
    private enum RowMode: String {
        case grouped = "按日分组", bills = "纯账单"
    }

    private enum AverageMode: String, CaseIterable {
        case period = "按期平均", entry = "按笔平均"
    }

    private struct Day: Identifiable {
        let id: Date
        let rows: [TransactionRow]
    }

    private struct Data {
        let document: LedgerDocument
        let category: LedgerStatisticsCategory?
        let snapshot: LedgerStatisticsSnapshot?
        let points: [StatisticsTrendPoint]
        let average: Int64?
        let rows: [TransactionRow]
        let days: [Day]
    }

    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerMoneyDisplay) private var money

    let route: CategoryStatisticsRoute
    @State private var data: Data?
    @State private var date: Date
    @State private var showsDatePicker = false
    @State private var rowMode = RowMode.grouped
    @State private var averageMode = AverageMode.period
    @State private var sort = LedgerSearchSort.newest
    @State private var foldedDays: Set<Date> = []
    @State private var selection: Double?
    @State private var requested: TransactionRow?

    private var store: LedgerStore { controller.store }
    private var color: Color { route.income ? theme.income : theme.expense }
    private var side: TransactionRow.Side { TransactionRow.Side(rawValue: route.key) ?? .record }

    init(route: CategoryStatisticsRoute) {
        self.route = route
        _date = State(initialValue: route.date)
    }

    private var period: DateInterval {
        route.cycle.isRange ? route.period :
            LedgerOverviewPeriod.interval(route.cycle, at: date, calendar: calendar, rules: store.periodRules)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if rowMode == .grouped { periodBar }
                    if let data {
                        if rowMode == .grouped {
                            metrics(data)
                            trend(data)
                        }
                        rowHeader
                        if data.rows.isEmpty {
                            StatisticsNotice(text: data.snapshot == nil ? "分类统计暂不可用" : "本期暂无该分类账单")
                                .ledgerCard()
                        } else if rowMode == .grouped {
                            ForEach(data.days) { day in daySection(day, document: data.document) }
                        } else {
                            LazyVStack(spacing: 0) {
                                let rows = sortedBills(data)
                                categoryRows(rows, document: data.document, showsDate: true)
                            }.ledgerCard()
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background)
            .navigationTitle(rowMode == .bills ? route.name + "账单" : route.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(rowMode == .bills ? "统计" : "账单") {
                        rowMode = rowMode == .bills ? .grouped : .bills
                    }
                }
            }
        }
        .modifier(StatisticsBillPresentation(requested: $requested))
        .onAppear(perform: reload)
        .onChange(of: date) {
            selection = nil
            foldedDays = []
            reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(store.objectWillChange.debounce(for: .milliseconds(80), scheduler: RunLoop.main)) { _ in reload() }
    }

    private var periodBar: some View {
        let title = StatisticsLabels.period(period, cycle: route.cycle, calendar: calendar)
        return VStack(spacing: 4) {
            if route.cycle.isRange {
                Text(title).font(.subheadline).foregroundStyle(theme.muted)
            } else {
                HStack(spacing: 4) {
                    periodArrow("chevron.left", label: "上个分类统计周期", date: period.start.addingTimeInterval(-1))
                    Button(title) { showsDatePicker = true }
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityHint("选择分类统计日期")
                    periodArrow("chevron.right", label: "下个分类统计周期", date: period.end)
                }
                if period != LedgerOverviewPeriod.interval(route.cycle, at: .now, calendar: calendar, rules: store.periodRules) {
                    Button("回到本期") { date = .now }.font(.subheadline).frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .buttonStyle(.plain)
        .foregroundStyle(theme.accentText)
        .ledgerCard()
        .sheet(isPresented: $showsDatePicker) {
            NavigationStack {
                LedgerForm {
                    DatePicker("分类统计日期", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
                }
                .navigationTitle("选择统计日期")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { showsDatePicker = false } }
                }
            }
        }
    }

    private func periodArrow(_ icon: String, label: String, date next: Date) -> some View {
        Button { date = next } label: {
            Image(systemName: icon).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }

    private func reload() {
        let document = store.searchDocument
        let showsHidden = store.showsHiddenAccountsAndBills
        func snapshot(_ period: DateInterval) -> LedgerStatisticsSnapshot? {
            LedgerStatisticsEngine.snapshot(document: document, scope: route.scope, period: period,
                                            groupsParents: route.groupsParents, showsHidden: showsHidden, calendar: calendar)
        }
        func category(_ snapshot: LedgerStatisticsSnapshot) -> LedgerStatisticsCategory? {
            (route.income ? snapshot.incomeCategories : snapshot.expenseCategories)
                .first { $0.id == route.key }
        }

        let total = snapshot(period)
        let categoryTotal = total.flatMap(category)
        let now = Date()
        let intervals = LedgerStatisticsPeriod.buckets(in: period, cycle: route.cycle, calendar: calendar)
        let amounts = intervals.map { interval in (interval == period ? total : snapshot(interval)).map { category($0)?.amount ?? 0 } }
        let divisor = route.display.categoryAverageDivisor(periodStarts: intervals.map(\.start),
                                                     categoryAmounts: amounts.map { $0 ?? 0 }, now: now)
        let average = total.map { _ in
            LedgerStatisticsDisplayOptions.roundedCategoryAverage(categoryTotal?.amount ?? 0, divisor: divisor)
        }
        let points = zip(intervals, amounts).map { interval, amount in
            StatisticsTrendPoint(axis: StatisticsLabels.bucket(interval.start, cycle: route.cycle),
                                 title: StatisticsLabels.bucket(interval.start, cycle: route.cycle, full: true),
                                 amount: amount)
        }

        let entries = categoryTotal?.entries(in: document, sort: .newest, asOf: now, showsHidden: showsHidden) ?? []
        let rows = entries.map { statisticsTransaction($0, side: side, document: document) }
        let groups = Dictionary(grouping: rows) { calendar.startOfDay(for: $0.entry.accountingDate(in: calendar)) }
        let days = groups.keys.sorted(by: >).map { Day(id: $0, rows: groups[$0, default: []]) }
        data = Data(document: document, category: categoryTotal, snapshot: total, points: points,
                    average: average, rows: rows, days: days)
    }

    private func sortedBills(_ data: Data) -> [TransactionRow] {
        if sort == .newest { return data.rows }
        return (data.category?.entries(in: data.document, sort: sort,
            showsHidden: store.showsHiddenAccountsAndBills) ?? [])
            .map { statisticsTransaction($0, side: side, document: data.document) }
    }

    private func metrics(_ data: Data) -> some View {
        let amount = data.snapshot.map { _ in data.category?.amount ?? 0 }
        let entryAverage = amount.map {
            LedgerStatisticsDisplayOptions.roundedCategoryAverage($0, divisor: data.rows.count)
        }
        let denominator = data.snapshot.map { route.income ? $0.income : $0.expense }
        let share: String = {
            guard let amount, let denominator, denominator > 0 else { return "—" }
            return (Double(amount) / Double(denominator)).formatted(.percent.precision(.fractionLength(1)))
        }()
        let breakdown = !route.income ? data.category?.netBreakdown : nil
        let showsRefundOffset = breakdown?.hasRefundOffset == true
        return VStack(alignment: .leading, spacing: 12) {
            StatisticsChoicePicker(title: "均值口径", selection: $averageMode, choices: AverageMode.allCases)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                     count: dynamicType.isAccessibilitySize ? 1 : 2), spacing: 12) {
                StatisticsMetric(label: showsRefundOffset ? "净支出（已扣退款）" : "总额",
                                 value: StatisticsLabels.money(amount, display: money), color: color)
                StatisticsMetric(label: "笔数", value: data.snapshot == nil ? "—" : data.rows.count.formatted(), color: theme.text)
                StatisticsMetric(label: averageMode == .entry ? "平均每笔" : route.cycle.averageUnit,
                                 value: StatisticsLabels.money(averageMode == .entry ? entryAverage : data.average, display: money),
                                 color: theme.text)
                StatisticsMetric(label: route.income ? "占收入" : "占支出", value: share, color: theme.text)
            }
            if let breakdown, breakdown.hasRefundOffset {
                let parts = [
                    "原支出 " + money.amount(breakdown.originalMinor),
                    breakdown.discountMinor > 0 ? "优惠 " + money.amount(breakdown.discountMinor) : nil,
                    "已退 " + money.amount(breakdown.refundedMinor)
                ].compactMap { $0 }
                Text(parts.joined(separator: " · "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.soft, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .ledgerCard()
    }

    private func trend(_ data: Data) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("分类趋势").font(.headline).accessibilityAddTraits(.isHeader)
            StatisticsTrendChart(points: data.points, color: color, bars: true,
                                 average: data.average, selection: $selection)
            if let average = data.average {
                Text("虚线 · \(route.cycle.averageUnit) \(StatisticsLabels.money(average, display: money))")
                    .font(.caption).foregroundStyle(theme.muted)
            }
        }
        .ledgerCard()
    }

    private var rowHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(rowMode == .grouped ? "每日明细" : "纯账单").font(.headline).accessibilityAddTraits(.isHeader)
            if rowMode == .bills {
                Picker("账单排序", selection: $sort) {
                    ForEach([LedgerSearchSort.newest, .oldest, .largest, .smallest], id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private func daySection(_ day: Day, document: LedgerDocument) -> some View {
        let expanded = Binding(get: { !foldedDays.contains(day.id) }, set: {
            if $0 { foldedDays.remove(day.id) } else { foldedDays.insert(day.id) }
        })
        let amount = Money.saturatedSum(day.rows.compactMap { $0.contribution(in: data?.category)?.amount })
        return DisclosureGroup(isExpanded: expanded) {
            categoryRows(day.rows, document: document)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(day.id, format: .dateTime.year().month().day().weekday()).font(.subheadline.bold())
                Text("\(day.rows.count) 笔 · " + StatisticsLabels.money(amount, display: money)).font(.caption).foregroundStyle(theme.muted)
            }
            .padding(.vertical, 3)
        }
        .ledgerCard()
    }

    @ViewBuilder private func categoryRows(_ rows: [TransactionRow], document: LedgerDocument, showsDate: Bool = false) -> some View {
        let groups = LedgerSplitGroup.projections(matching: rows.map(\.entry), in: document.entries, category: data?.category)
        ForEach(rows) { row in
            if let id = row.entry.splitGroupID, let payment = groups[id] {
                if row.entry.id == payment.members.first?.id {
                    DisclosureGroup {
                        ForEach(payment.members) { member in
                            recordRow(.init(entry: member), document: document, showsDate: showsDate)
                        }
                    } label: {
                        Text("组合付款 · \(payment.members.count) 笔 · " + money.amount(payment.net, directionRequested: "-"))
                            .font(.subheadline.bold()).padding(.vertical, 8)
                    }
                }
            } else {
                recordRow(row, document: document, showsDate: showsDate)
            }
        }
    }

    private func recordRow(_ row: TransactionRow, document: LedgerDocument, showsDate: Bool = false) -> some View {
        let category = document.categories.first { $0.id == row.entry.categoryID }
        let categoryStyle = LedgerCategoryDisplayStyle.resolve(from: store.recordPreferencesSnapshot.categoryDisplayStyle)
        let title = row.side == .record ? LedgerCategoryDisplayStyle.format(
            category: category, fallbackName: row.entry.category, categories: document.categories, style: categoryStyle
        ) : row.side.title
        let account = document.accounts.first { $0.id == row.accountID }?.name
        let book = document.books.first { $0.id == row.entry.bookID }?.name
        let value = row.contribution(in: data?.category)
        let context = [row.entry.note, book, account, showsDate ? row.entry.accountingDate.formatted(date: .abbreviated, time: .omitted) : nil]
        let display = value?.display(title: title, income: route.income, money: money, context: context.compactMap { $0 })
        let r11Subtitle = display?.subtitle
        let metaSubtitle = [book, account].compactMap { $0 }.joined(separator: " · ")
        let amount = display?.amount ?? "—"
        let amountColor = theme.billAmountColor(for: route.income ? .income : .expense)

        return Button {
            requested = row
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    recordLabels(title: title, r11Subtitle: r11Subtitle, metaSubtitle: metaSubtitle, row: row, showsDate: showsDate)
                    Spacer(minLength: 4)
                    Text(amount).font(.subheadline.bold().monospacedDigit()).foregroundStyle(amountColor)
                }
                VStack(alignment: .leading, spacing: 4) {
                    recordLabels(title: title, r11Subtitle: r11Subtitle, metaSubtitle: metaSubtitle, row: row, showsDate: showsDate)
                    Text(amount).font(.subheadline.bold().monospacedDigit()).foregroundStyle(amountColor)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display?.accessibilityLabel ?? title)
        .accessibilityValue(display?.accessibilityValue ?? amount)
        .accessibilityHint("查看账单详情")
    }

    private func recordLabels(title: String, r11Subtitle: String?, metaSubtitle: String, row: TransactionRow, showsDate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold))
            if let r11Subtitle, !r11Subtitle.isEmpty {
                Text(r11Subtitle)
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.soft, in: Capsule())
            }
            if !row.entry.note.isEmpty { Text(row.entry.note).font(.caption).foregroundStyle(theme.muted) }
            if !metaSubtitle.isEmpty { Text(metaSubtitle).font(.caption).foregroundStyle(theme.muted) }
            if showsDate { Text(row.entry.accountingDate, format: .dateTime.year().month().day()).font(.caption).foregroundStyle(theme.muted) }
        }
    }

}

private func statisticsTransaction(_ entry: LedgerEntry, side: TransactionRow.Side, document: LedgerDocument) -> TransactionRow {
    switch side {
    case .record: return TransactionRow(entry: entry)
    case .fee, .discount:
        return TransactionRow.transferComponents(entry).first { $0.side == side } ?? TransactionRow(entry: entry)
    case .excess:
        guard let amount = LedgerRefundIncome.portion(forRefund: entry, in: document.entries)?.amount else {
            return TransactionRow(entry: entry)
        }
        return TransactionRow(entry: entry, side: .excess, excess: amount)
    }
}

private struct StatisticsBillPresentation: ViewModifier {
    private struct BookReturn {
        let origin: UUID
        let target: UUID
    }

    @EnvironmentObject private var controller: AppLedgerController
    @Binding var requested: TransactionRow?
    @State private var detail: TransactionRow?
    @State private var bookReturn: BookReturn?
    @State private var error: String?

    private var store: LedgerStore { controller.store }

    func body(content: Content) -> some View {
        content
            .onChange(of: requested?.id) {
                guard let requested else { return }
                self.requested = nil
                open(requested)
            }
            .sheet(item: $detail, onDismiss: restoreBook) { row in
                TransactionDestination(row: row)
            }
            .onDisappear {
                if detail == nil { restoreBook() }
            }
            .alert("账单详情", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                if bookReturn != nil { Button("重试恢复", action: restoreBook) }
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
    }

    private func open(_ row: TransactionRow) {
        guard detail == nil else { return }
        restoreBook()
        guard bookReturn == nil else { return }
        let identity = LedgerSearchEntryIdentity(row.entry)
        guard let origin = store.activeBookID, let target = identity.bookID else {
            error = "无法识别该账单所在账本。"
            return
        }
        if origin != target { bookReturn = .init(origin: origin, target: target) }
        guard store.openEntryBook(for: identity), let entry = store.entryInActiveBook(for: identity) else {
            restoreBook()
            if bookReturn == nil { error = "无法打开该账单，请刷新后重试。" }
            return
        }
        detail = TransactionRow(entry: entry, side: row.side, excess: row.excess)
    }

    private func restoreBook() {
        guard let pending = bookReturn else { return }
        if store.activeBookID == pending.target {
            store.selectBook(pending.origin)
            guard store.activeBookID == pending.origin else {
                error = store.storageMessage ?? "暂时无法切回原账本，请重试。"
                return
            }
        }
        bookReturn = nil
        error = nil
    }
}

struct StatisticsBillRoute {
    let title: String
    let period: DateInterval
    let scope: LedgerSearchFilter
    let identities: Set<LedgerSearchEntryIdentity>?
    let side: TransactionRow.Side
}

struct StatisticsBillListView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let route: StatisticsBillRoute
    @State private var requested: TransactionRow?

    private var rows: [TransactionRow] {
        let store = controller.store
        let document = store.searchDocument
        var filter = route.scope
        if let identities = route.identities { filter.entryIdentities = identities }
        filter.time = .custom
        filter.start = route.period.start
        filter.end = route.period.end.addingTimeInterval(-1)
        filter.sort = .newest
        let entries = LedgerSearchEngine.filter(document, using: filter, asOf: .now, showsHidden: store.showsHiddenAccountsAndBills)
        return entries.map { entry in
            let side = route.side == .discount && entry.kind == .refund ? .excess : route.side
            return statisticsTransaction(entry, side: side, document: document)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let rows = rows
                if rows.isEmpty {
                    ContentUnavailableView("该期间暂无匹配账单", systemImage: "list.bullet.rectangle")
                        .listRowBackground(theme.card)
                }
                ForEach(rows) { row in
                    Button { requested = row } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            TransactionLine(row: row, showDate: true)
                            if row.entry.bookID != controller.store.activeBookID,
                               let book = controller.store.books.first(where: { $0.id == row.entry.bookID }) {
                                Text(book.name).font(.caption).foregroundStyle(theme.muted)
                                    .padding(.leading, 48).padding(.bottom, 8)
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle(route.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        .modifier(StatisticsBillPresentation(requested: $requested))
    }
}
