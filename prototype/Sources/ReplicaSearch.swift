import SwiftUI
import AppKit
import Combine

/// UI projection only: complete economic rows remain inputs to every summary.
enum ReplicaRefundReceiptDisplay {
    struct OverviewGroup: Identifiable {
        let entry: LedgerEntry
        let refundIncome: [LedgerRefundIncomePortion]
        let showsRecord: Bool
        var id: UUID { entry.id }
    }

    static func showsOrdinaryEntry(_ entry: LedgerEntry, in entries: [LedgerEntry], showsRefundReceipts: Bool) -> Bool {
        guard !showsRefundReceipts, entry.kind == .refund,
              LedgerRefundIncome.sourceExpense(for: entry, in: entries) != nil else { return true }
        return false
    }

    static func searchRows(_ rows: [LedgerSearchResultRow], in entries: [LedgerEntry], showsRefundReceipts: Bool, presentsIncomeComponents: Bool) -> [LedgerSearchResultRow] {
        guard !showsRefundReceipts, !presentsIncomeComponents else { return rows }
        return rows.filter {
            $0.refundIncomeAmount != nil || showsOrdinaryEntry($0.entry, in: entries, showsRefundReceipts: false)
        }
    }

    static func overviewGroups(_ entries: [LedgerEntry], in allEntries: [LedgerEntry], showsRefundReceipts: Bool) -> [OverviewGroup] {
        entries.compactMap { entry in
            let portions = LedgerRefundIncome.portion(forRefund: entry, in: allEntries, includesExcluded: true).map { [$0] } ?? []
            let showsRecord = showsOrdinaryEntry(entry, in: allEntries, showsRefundReceipts: showsRefundReceipts)
            guard showsRecord || !portions.isEmpty else { return nil }
            return OverviewGroup(entry: entry, refundIncome: portions, showsRecord: showsRecord)
        }
    }
}

/// Persists selectors only. Keywords remain in the existing search history.
struct ReplicaRetainedSearchFilter: Codable {
    static let maximumBytes = 128 * 1024
    let version: Int
    let originBookID: UUID
    let time: String
    let start: Date?
    let end: Date?
    let minimumMinor: Int64?
    let maximumMinor: Int64?
    let bookIDs: [UUID]
    let accountIDs: [UUID]
    let categoryIDs: [UUID]
    let tagIDs: [UUID]
    let matchesAllTags: Bool
    let kinds: [String]
    let sort: String

    init(filter: LedgerSearchFilter, originBookID: UUID) {
        version = 1; self.originBookID = originBookID
        time = filter.time.rawValue; start = filter.start; end = filter.end
        minimumMinor = filter.minimumMinor; maximumMinor = filter.maximumMinor
        let ordered: (Set<UUID>) -> [UUID] = { $0.sorted { $0.uuidString < $1.uuidString } }
        bookIDs = ordered(filter.bookIDs); accountIDs = ordered(filter.accountIDs)
        categoryIDs = ordered(filter.categoryIDs); tagIDs = ordered(filter.tagIDs)
        matchesAllTags = filter.matchesAllTags
        kinds = filter.kinds.map(\.rawValue).sorted(); sort = filter.sort.rawValue
    }

    func validated(in document: LedgerDocument, originBookID: UUID, showsHidden: Bool) -> LedgerSearchFilter? {
        guard version == 1, self.originBookID == originBookID,
              document.books.contains(where: { $0.id == originBookID && !$0.isArchived }),
              let time = LedgerSearchTime(rawValue: time), let sort = LedgerSearchSort(rawValue: sort),
              kinds.allSatisfy({ EntryKind(rawValue: $0).map(EntryKind.recordableCases.contains) == true }),
              Set(bookIDs).isSubset(of: Set(document.books.filter { !$0.isArchived }.map(\.id))),
              Set(accountIDs).isSubset(of: Set(document.accounts.filter { !$0.isArchived && (showsHidden || !$0.isHidden) }.map(\.id))),
              Set(categoryIDs).isSubset(of: Set(document.categories.filter { !$0.isArchived }.map(\.id))),
              Set(tagIDs).isSubset(of: Set(document.tags.filter { $0.isArchived != true }.map(\.id))) else { return nil }
        // Reject malformed dates before Calendar gets them, and require both custom endpoints.
        guard [start, end].compactMap({ $0 }).allSatisfy({
            $0.timeIntervalSince1970.isFinite && (-62_135_596_800...253_402_300_799).contains($0.timeIntervalSince1970)
        }), time != .custom || (start != nil && end != nil) else { return nil }
        let filter = LedgerSearchFilter(time: time, start: start, end: end,
            minimumMinor: minimumMinor, maximumMinor: maximumMinor,
            bookIDs: Set(bookIDs), accountIDs: Set(accountIDs), categoryIDs: Set(categoryIDs),
            tagIDs: Set(tagIDs), matchesAllTags: matchesAllTags,
            kinds: Set(kinds.compactMap(EntryKind.init(rawValue:))), sort: sort)
        return filter.validationMessage == nil ? filter : nil
    }

    static func restore(_ data: Data, in document: LedgerDocument, originBookID: UUID, showsHidden: Bool) -> LedgerSearchFilter? {
        guard data.count <= maximumBytes, let saved = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return saved.validated(in: document, originBookID: originBookID, showsHidden: showsHidden)
    }

    static func encode(_ filter: LedgerSearchFilter, in document: LedgerDocument, originBookID: UUID, showsHidden: Bool) -> Data? {
        guard filter.entryIDs == nil, filter.entryIdentities == nil else { return nil }
        let saved = Self(filter: filter, originBookID: originBookID)
        guard saved.validated(in: document, originBookID: originBookID, showsHidden: showsHidden) != nil else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(saved), data.count <= maximumBytes else { return nil }
        return data
    }
}

struct ReplicaLedgerDaySection: Identifiable {
    let id: LedgerSearchEntryIdentity
    let day: Date
    var entries: [LedgerEntry]
}

func replicaLedgerDaySections(_ entries: [LedgerEntry]) -> [ReplicaLedgerDaySection] {
    var sections: [ReplicaLedgerDaySection] = []
    for entry in entries {
        let day = Calendar.current.startOfDay(for: entry.date)
        if sections.last?.day == day { sections[sections.count - 1].entries.append(entry) }
        else { sections.append(ReplicaLedgerDaySection(id: LedgerSearchEntryIdentity(entry), day: day, entries: [entry])) }
    }
    return sections
}

@MainActor private final class SearchNavigation: ObservableObject {
    @Published var filter = LedgerSearchFilter()
    @Published var draft = LedgerSearchFilter()
    @Published var panel: String?
    @Published var dateField: String?
    @Published var pendingDate = ReplicaPreviewClock.now
    @Published var minimum = ""
    @Published var maximum = ""
    @Published var message: String?
    @Published var closeAfterFilterSaveFailure = false
    @Published var selectedRefundIncome = false
    @Published var selectedEntry: LedgerSearchEntryIdentity?
    @Published var detailRepeatBookID: UUID?
    @Published var foldedDays: Set<Date> = []
    @Published var includeExcludedExpense = false
    @Published var includeExcludedIncome = false
    @Published var history: [String] = []
    @Published var collapsedMore: Set<String> = []
    @Published var collapsedTagGroups: Set<String> = []
    var longPressedEntry: LedgerSearchEntryIdentity?
    var initialized = false
    var originBook: UUID?
    var discardsFilterSaveOnClose = false
    var retainedWrites = LedgerSearchRetentionSession()
}

struct ReplicaSearchView: View {
    @Environment(\.ledgerPeriodRules) private var periodRules
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    @ObservedObject var store: LedgerStore
    var title = "搜索账单"
    var initialFilter = LedgerSearchFilter()
    let close: () -> Void
    var initialSummary: LedgerSearchSummary? = nil
    var plainBills = false
    var plainBillsBack = false
    var plainBillsBackLabel: String? = nil
    var groupedClaimSources = false
    var presentsIncomeComponents = false
    var browsingWithoutBookSwitch = false
    @StateObject private var state = SearchNavigation()
    @StateObject private var batch = ReplicaBatchNavigation()
    @StateObject private var recordPreferences = RecordPreferences()
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searchFocused: Bool
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var secondary: Color { scheme == .dark ? Color(white: 0.53) : Color(white: 0.45) }
    private var document: LedgerDocument { store.searchDocument }
    private var selectedDetailEntry: LedgerEntry? {
        guard let identity = state.selectedEntry else { return nil }
        if browsingWithoutBookSwitch { return identity.resolveUnique(in: document.entries) }
        return store.entryInActiveBook(for: identity)
    }
    private var detailRepeatUsesActiveBook: Bool {
        state.detailRepeatBookID.map { $0 == store.activeBookID } ?? false
    }
    private var hasSelectedDetail: Bool {
        selectedDetailEntry != nil || detailRepeatUsesActiveBook
    }
    // Explicit drilldowns own their filters and may never read or replace this cache.
    private var isGeneralSearch: Bool {
        title == "搜索账单" && initialFilter == LedgerSearchFilter() && initialSummary == nil
            && !plainBills && !plainBillsBack && plainBillsBackLabel == nil
            && !groupedClaimSources && !presentsIncomeComponents
    }
    private var items: [LedgerEntry] { LedgerSearchEngine.filter(document, using: state.filter, asOf: ReplicaPreviewClock.now, showsHidden: store.showsHiddenAccountsAndBills, incomeComponents: presentsIncomeComponents, fuzzyAmountSearch: recordPreferences.values.fuzzyAmountSearch == true, periodRules: periodRules) }
    private var resultRows: [LedgerSearchResultRow] {
        presentsIncomeComponents ? items.map { LedgerSearchResultRow(entry: $0, refundIncomeAmount: nil) } : LedgerSearchEngine.resultRows(document, using: state.filter, asOf: ReplicaPreviewClock.now, showsHidden: store.showsHiddenAccountsAndBills, fuzzyAmountSearch: recordPreferences.values.fuzzyAmountSearch == true, periodRules: periodRules)
    }
    private var reimbursementDisplay: LedgerReimbursementDisplayOptions {
        LedgerReimbursementDisplayOptions(showsReceipts: recordPreferences.values.showsReimbursementReceipts,
            pendingAllDates: recordPreferences.values.pendingReimbursementAllDates)
    }
    private var visibleRows: [LedgerSearchResultRow] {
        reimbursementDisplay.searchRows(ReplicaRefundReceiptDisplay.searchRows(resultRows, in: document.entries,
            showsRefundReceipts: recordPreferences.values.showsRefundReceipts ?? true,
            presentsIncomeComponents: presentsIncomeComponents), in: document.entries,
            presentsIncomeComponents: presentsIncomeComponents)
    }
    private var summary: LedgerSearchSummary? {
        guard presentsIncomeComponents else { return state.filter == initialFilter ? initialSummary ?? LedgerSearchEngine.summary(rows: resultRows, document: document) : LedgerSearchEngine.summary(rows: resultRows, document: document) }
        return incomeSummary(items)
    }
    private func incomeSummary(_ entries: [LedgerEntry]) -> LedgerSearchSummary? {
        guard var result = LedgerSearchEngine.summary(entries, document: document) else { return nil }
        result.expense = 0; result.income = 0
        for entry in entries {
            let (value, overflow) = result.income.addingReportingOverflow(LedgerSearchEngine.incomeComponent(entry, document: document) ?? 0)
            guard !overflow else { return nil }; result.income = value
        }
        return result
    }
    private var showsResults: Bool { !state.filter.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.filter != LedgerSearchFilter() }
    private var flatGroupedAmountOrder: Bool { groupedClaimSources && [.largest, .smallest].contains(state.filter.sort) }
    private struct SearchDay: Identifiable {
        let id: String
        let day: Date
        var rows: [LedgerSearchResultRow]
        var economicRows: [LedgerSearchResultRow]
    }
    private var dayGroups: [SearchDay] {
        var groups: [SearchDay] = []
        for row in resultRows {
            let day = Calendar.current.startOfDay(for: row.entry.date)
            if groups.last?.day == day { groups[groups.count - 1].rows.append(row) }
            else { groups.append(SearchDay(id: row.id, day: day, rows: [row], economicRows: [])) }
        }
        return groups.compactMap { group in
            var visible = group
            visible.economicRows = group.rows
            visible.rows = reimbursementDisplay.searchRows(ReplicaRefundReceiptDisplay.searchRows(group.rows, in: document.entries,
                showsRefundReceipts: recordPreferences.values.showsRefundReceipts ?? true,
                presentsIncomeComponents: presentsIncomeComponents), in: document.entries,
                presentsIncomeComponents: presentsIncomeComponents)
            return visible.rows.isEmpty ? nil : visible
        }
    }
    var body: some View {
        Group {
            if let identity = state.selectedEntry, hasSelectedDetail {
                let canCommit = { store.entryInActiveBook(for: identity) != nil }
                if browsingWithoutBookSwitch, let entry = selectedDetailEntry {
                    scopedCategoryBillDetail(entry)
                } else if let entry = selectedDetailEntry,
                          (presentsIncomeComponents || state.selectedRefundIncome), entry.kind == .refund {
                    ReplicaRefundIncomeDetail(store: store, refundID: entry.id, returnsToCategory: true,
                        canCommit: canCommit, close: closeSelectedEntry)
                } else if let entry = selectedDetailEntry, presentsIncomeComponents, entry.kind == .transfer {
                    ReplicaTransferDerivedDetail(store: store, entryID: entry.id, returnsToCategory: true,
                        canCommit: canCommit, close: closeSelectedEntry)
                } else {
                    OverviewEntryDetail(store: store, entryID: identity.entryID, closeAction: closeSelectedEntry,
                        usesBackNavigation: true, comparisonCurrencyCode: "CNY",
                        canCommit: { state.selectedEntry == identity && canCommit() },
                        draftContinuation: RecordDetailDraftContinuation(
                            usesActiveBook: { state.selectedEntry == identity && detailRepeatUsesActiveBook },
                            didCommit: { bookID in
                                guard state.selectedEntry == identity else { return }
                                state.detailRepeatBookID = bookID
                            },
                            didMove: { destination in
                                guard state.selectedEntry == identity, destination.entryID == identity.entryID,
                                      store.entryInActiveBook(for: destination) != nil else { return }
                                state.selectedEntry = destination
                            }))
                }
            } else {
                VStack(spacing: 0) {
                    header
                    if plainBills { results }
                    else { searchField
                    if showsResults {
                        filterBar
                        results
                    } else { suggestions }
                    }
                }
            }
        }.frame(width: 616, height: 616).background(background).buttonStyle(.plain)
        .modifier(ReplicaBatchActions(store: store, batch: batch,
            showsToolbar: state.selectedEntry == nil,
            selectable: { batchSelectableIdentities },
            entries: { items },
            summary: { entries in
                presentsIncomeComponents ? incomeSummary(entries) : LedgerSearchEngine.summary(entries, document: document)
            }, reportError: { state.message = $0 }, didMove: { state.originBook = store.activeBookID }))
        .allowsHitTesting(state.panel == nil && state.dateField == nil)
        .accessibilityHidden(state.panel != nil || state.dateField != nil)
        .overlay {
            if state.panel != nil || state.dateField != nil {
                ZStack(alignment: state.panel == "sort" ? .topTrailing : .center) {
                    (state.panel == "sort" ? Color.black.opacity(0.001) : Color.black.opacity(0.3)).contentShape(Rectangle()).onTapGesture { dismissPanel() }
                    if state.dateField != nil {
                        ReplicaDatePanel(date: $state.pendingDate, close: { state.dateField = nil }, confirm: confirmSearchDate)
                    } else if state.panel == "time" { timePanel }
                    else if state.panel == "amount" { amountPanel }
                    else if state.panel == "sort" { sortPanel.padding(.top, 122).offset(x: 15) }
                    else if state.panel == "more" { morePanel }
                }.buttonStyle(.plain)
            }
        }
        .onAppear {
            recordPreferences.reloadFromStorage()
            guard !state.initialized else { return }
            state.originBook = store.activeBookID; state.filter = initialFilter
            if isGeneralSearch, recordPreferences.values.retainsSearchFilter == true,
               let bookID = state.originBook, let data = recordPreferences.values.retainedSearchFilter,
               let saved = ReplicaRetainedSearchFilter.restore(data, in: document, originBookID: bookID, showsHidden: store.showsHiddenAccountsAndBills) {
                state.filter = saved
            }
            if isGeneralSearch, let bookID = state.originBook {
                state.retainedWrites = LedgerSearchRetentionSession(initial: encodedRetainedFilter(for: bookID))
            }
            state.initialized = true
            state.history = LedgerPreferenceContext.active.recentSearchQueries
            DispatchQueue.main.async { if !plainBills && initialFilter == LedgerSearchFilter() { searchFocused = true } }
        }
        .onChange(of: state.filter) { _ in _ = saveRetainedFilter() }
        .onDisappear { _ = saveRetainedFilter() }
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged).receive(on: RunLoop.main)) { notification in
            guard let source = notification.object as? any LedgerPreferenceStorage,
                  (source as AnyObject) === (LedgerPreferenceContext.active as AnyObject) else { return }
            recordPreferences.reloadFromStorage()
            let recent = source.recentSearchQueries
            if state.history != recent { state.history = recent }
        }
        .onChange(of: visibleRows.map(\.id)) { _ in
            batch.retainOnly(batchSelectableIdentities)
        }
        .onChange(of: hasSelectedDetail) { available in
            if !available { state.selectedEntry = nil; state.detailRepeatBookID = nil }
        }
        .background { ReplicaModalEscapeGuard(active: state.message == nil && batch.prompt == nil && state.selectedEntry == nil) { escape() } }
        .onExitCommand { escape() }
        .alert("提示", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) {
            if state.closeAfterFilterSaveFailure {
                Button("不保留并关闭") { state.discardsFilterSaveOnClose = true; close() }
            }
            Button("好") { state.message = nil; state.closeAfterFilterSaveFailure = false }
        } message: { Text(state.message ?? "") }
    }
    private var header: some View {
        HStack {
            Button(action: closeSearch) { Image(systemName: plainBills && plainBillsBack ? "chevron.left" : "xmark").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel(plainBills ? (plainBillsBack ? plainBillsBackLabel ?? "返回分类批量编辑" : "关闭分类账单") : "关闭搜索账单")
            Spacer()
            if plainBills {
                ReplicaCategoryBillSortMenu(select: { state.filter.sort = $0 }).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)).overlay { Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).allowsHitTesting(false) }

            } else { Color.clear.frame(width: 34, height: 34) }
        }.padding(.horizontal, 8).frame(height: 50).overlay { Text(title).font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }
    }
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium))
            TextField("输入关键词", text: $state.filter.query).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).focused($searchFocused).onSubmit { rememberQuery(); searchFocused = false }.accessibilityLabel("输入搜索关键词")
            Button { state.filter.query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.primary) }.accessibilityLabel("清除搜索关键词")
        }.padding(.horizontal, 9).frame(height: 28).background(card, in: Capsule()).padding(.horizontal, 7).padding(.top, 7).padding(.bottom, 10)
    }
    private var suggestions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !state.history.isEmpty {
                    HStack { Text("搜索历史").fontWeight(.bold); Spacer(); Button {
                        if LedgerPreferenceContext.active.removeObject(forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey) {
                            state.history = []
                        }
                    } label: { Image(systemName: "trash").foregroundStyle(secondary) }.accessibilityLabel("清除搜索历史") }
                    ReplicaTagFlowLayout { ForEach(state.history, id: \.self) { query in suggestion(query) } }
                }
                Text("搜索建议").fontWeight(.bold)
                ReplicaTagFlowLayout(spacing: 6) { ForEach(LedgerSearchEngine.suggestions, id: \.self) { query in suggestion(query) } }
            }.font(.system(size: 13)).padding(.horizontal, 14).padding(.top, 2)
        }
    }
    private func suggestion(_ query: String) -> some View {
        Button { state.filter.query = query; rememberQuery(); searchFocused = false } label: { Text(query).font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.8)).padding(.horizontal, 11).frame(height: 27).background(card, in: RoundedRectangle(cornerRadius: 11)) }
    }
    private var filterBar: some View {
        HStack(spacing: 5) {
            filterButton(state.filter.time == .all ? "时间" : state.filter.time.rawValue, panel: "time")
            filterButton("金额", panel: "amount")
            filterButton("更多", panel: "more")
            filterButton("排序", panel: "sort")
        }.padding(.horizontal, 14).padding(.bottom, 7)
    }
    private func filterButton(_ label: String, panel: String) -> some View {
        Button {
            searchFocused = false; state.draft = state.filter
            state.minimum = state.filter.minimumMinor.map(Money.inputString) ?? ""; state.maximum = state.filter.maximumMinor.map(Money.inputString) ?? ""
            state.panel = panel
        } label: {
            HStack(spacing: 3) { Text(label).font(.system(size: 12, weight: .semibold)); Image(systemName: "chevron.down.circle.fill").font(.system(size: 7)).foregroundStyle(secondary) }.frame(maxWidth: .infinity).frame(height: 27).background(card, in: Capsule())
        }.accessibilityLabel("搜索" + ["time": "时间", "amount": "金额", "more": "更多", "sort": "排序"][panel, default: ""] + "筛选")
    }
    private var results: some View {
        ScrollView {
            VStack(spacing: 0) {
                if !plainBills { HStack { Text("汇总"); Spacer(); Text("共搜索出\(visibleRows.count)条明细") }.font(.system(size: 9.5)).foregroundStyle(secondary).padding(.horizontal, 14).frame(height: 19).offset(y: -2.5)
                ScrollView(.horizontal) { summaryCards }.scrollIndicators(.hidden).padding(.top, 1).padding(.bottom, 4)
                if visibleRows.isEmpty { Text("无搜索结果，换一个关键词试试吧").font(.system(size: 13)).foregroundStyle(Color(white: scheme == .dark ? 0.37 : 0.6)).padding(.top, 171.5) }
                }
                if plainBills && visibleRows.isEmpty { Text("暂无数据").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(white: scheme == .dark ? 0.35 : 0.6)).padding(.top, 220) }
                if flatGroupedAmountOrder {
                    VStack(spacing: 0) {
                        ForEach(visibleRows) { row in
                            recordRow(row.entry, refundIncomeAmount: row.refundIncomeAmount)
                            if row.id != visibleRows.last?.id { Divider().padding(.leading, 48) }
                        }
                    }.background(card, in: RoundedRectangle(cornerRadius: 20)).padding(.horizontal, 13).padding(.top, 8)
                } else {
                ForEach(dayGroups) { group in
                    VStack(spacing: 0) {
                        Button {
                            if state.foldedDays.contains(group.day) { state.foldedDays.remove(group.day) } else { state.foldedDays.insert(group.day) }
                        } label: {
                            HStack { Text(dayTitle(group.day)); Spacer(); Text(daySummary(group.economicRows)); Image(systemName: state.foldedDays.contains(group.day) ? "chevron.right" : "chevron.down").font(.system(size: 9)) }.font(.system(size: 11, weight: .semibold)).foregroundStyle(secondary).frame(height: 27).contentShape(Rectangle())
                        }.accessibilityLabel("折叠" + dayTitle(group.day))
                        if !state.foldedDays.contains(group.day) {
                            VStack(spacing: 0) {
                                ForEach(group.rows) { row in
                                    recordRow(row.entry, refundIncomeAmount: row.refundIncomeAmount)
                                    if row.id != group.rows.last?.id { Divider().padding(.leading, 48) }
                                }
                            }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        }
                    }.padding(.horizontal, 13)
                }
                }
            }.padding(.bottom, batch.isActive ? 93 : 15)
        }
    }
    private var summaryCards: some View {
        HStack(spacing: 4.5) {
            if let summary {
                summaryCard(state.includeExcludedExpense ? "支出＋不计" : "支出 ⇄", amount: combined(summary.expense, state.includeExcludedExpense ? summary.excludedExpense : 0), color: appearance.expenseColor) { state.includeExcludedExpense.toggle() }
                summaryCard(state.includeExcludedIncome ? "收入＋不计" : "收入 ⇄", amount: combined(summary.income, state.includeExcludedIncome ? summary.excludedIncome : 0), color: appearance.incomeColor) { state.includeExcludedIncome.toggle() }
                summaryCard("结余", amount: summary.income - summary.expense, color: .yellow)
                summaryCard("手续费", amount: summary.fee, color: .yellow)
                summaryCard("优惠", amount: summary.discount, color: .yellow)
                summaryCard("退款", amount: summary.refund, color: .yellow)
                summaryCard("退款收入", amount: summary.refundIncome, color: .yellow)
                summaryCard("退款入账", amount: summary.refundTransfer, color: .yellow)
                summaryCard("转账", amount: summary.transfer, color: .yellow)
                summaryCard("待报销", amount: summary.pendingReimbursement, color: .yellow)
                summaryCard("已报销", amount: summary.reimbursed, color: .yellow)
                summaryCard("报销入账", amount: summary.reimbursementIncome, color: .yellow)
            } else { Text("汇总金额超出支持范围").font(.system(size: 12)).foregroundStyle(.red) }
        }.padding(.horizontal, 14)
    }
    private func combined(_ left: Int64, _ right: Int64) -> Int64? { let (sum, overflow) = left.addingReportingOverflow(right); return overflow ? nil : sum }
    private func summaryCard(_ title: String, amount: Int64?, color: Color, action: (() -> Void)? = nil) -> some View {
        Button { action?() } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) { Capsule().fill(color).frame(width: 2, height: 9); Text(title).font(.system(size: 11, weight: .bold)).foregroundStyle(color) }.offset(y: 1.5)
                Text(amount.map { moneyDisplay.amount($0) } ?? "—").font(.system(size: 14.5, weight: .medium)).offset(y: 1.5)
            }.padding(.horizontal, 12).frame(minWidth: title == "手续费" ? 74.5 : ["退款收入", "退款入账"].contains(title) ? 85.5 : 69.5, alignment: .leading).frame(height: 50).background(card, in: RoundedRectangle(cornerRadius: 15))
        }.accessibilityLabel(title + " " + (amount.map { moneyDisplay.amount($0) } ?? "超出支持范围"))
    }
    private func closeSelectedEntry() {
        let detailBook = state.selectedEntry?.bookID
        let continued = state.detailRepeatBookID != nil
        state.selectedEntry = nil
        state.detailRepeatBookID = nil
        if !continued, !browsingWithoutBookSwitch, let detailBook, let originBook = state.originBook,
           detailBook == store.activeBookID, originBook != detailBook {
            store.selectBook(originBook)
        }
    }
    private func scopedCategoryBillDetail(_ entry: LedgerEntry) -> some View {
        let bookName = document.books.first { $0.id == entry.bookID }?.name ?? "—"
        let accountName = document.accounts.first { $0.id == entry.accountID }?.name ?? "—"
        return VStack(spacing: 0) {
            HStack {
                Button(action: closeSelectedEntry) {
                    Image(systemName: "chevron.left").font(.system(size: 18)).frame(width: 34, height: 34)
                }.accessibilityLabel("关闭账单详情")
                Spacer()
            }.padding(.horizontal, 8).frame(height: 50)
                .overlay { Text("账单详情").font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }
            ScrollView {
                VStack(spacing: 12) {
                    Text(moneyDisplay.entryAmount(entry)).font(.system(size: 30, weight: .semibold))
                    VStack(alignment: .leading, spacing: 12) {
                        LabeledContent("类型", value: entry.kind.title + " · " + entry.category)
                        LabeledContent("账本", value: bookName)
                        LabeledContent("时间", value: entry.date.formatted(date: .abbreviated, time: .omitted))
                        LabeledContent("账户", value: accountName)
                        LabeledContent("备注", value: entry.note.isEmpty ? "无" : entry.note)
                    }.padding(16).background(card, in: RoundedRectangle(cornerRadius: 20))
                }.padding(14)
            }
        }.background { ReplicaModalEscapeGuard(active: true, cancel: closeSelectedEntry) }
    }
    private func recordRow(_ entry: LedgerEntry, refundIncomeAmount: Int64? = nil) -> some View {
        let isRefundIncome = refundIncomeAmount != nil
        let identity = LedgerSearchEntryIdentity(entry)
        let selectable = !isRefundIncome && LedgerSearchEngine.isBatchSelectable(entry)
        let batchSelected = selectable && batch.selection.contains(identity)
        let iconColor = isRefundIncome ? appearance.incomeColor : recordIconColor(entry)
        let amountColor = appearance.billAmountColor(iconColor)
        let remarkTitle = isRefundIncome ? nil : preferredRemarkTitle(entry)
        let rowTitle = isRefundIncome ? "退款收入" : remarkTitle ?? searchEntryTitle(entry)
        let rowAmount = refundIncomeAmount.map { moneyDisplay.amount($0, directionRequested: "+") } ?? searchEntryAmount(entry)
        let claimBadge = entry.reimbursementBadge(in: document.entries, forSearch: true).map { moneyDisplay.amountText(in: $0) }
        let hasStatusBadge = !isRefundIncome && (ordinaryRefundSummary(entry) != nil || claimBadge != nil)
        return Button {
            if state.longPressedEntry == identity { state.longPressedEntry = nil; return }
            state.longPressedEntry = nil
            if batch.isActive {
                if selectable { batch.toggle(identity) }
                return
            }
            let canOpen = browsingWithoutBookSwitch ? identity.resolveUnique(in: document.entries) != nil : store.openEntryBook(for: identity)
            guard canOpen else {
                state.message = "无法打开该账单所在账本，请刷新后重试。"
                return
            }
            rememberQuery(); searchFocused = false; state.selectedRefundIncome = isRefundIncome
            state.detailRepeatBookID = nil
            state.selectedEntry = identity
        } label: {
            HStack(alignment: .center, spacing: 8) {
                if batch.isActive {
                    if selectable { ReplicaBatchCheck(selected: batchSelected, size: 15).frame(width: 15, height: 27) }
                    else { Circle().fill(secondary.opacity(0.3)).frame(width: 15, height: 15).frame(width: 15, height: 27) }
                }
                ReplicaIcon(name: entry.isReimbursementReceipt ? "record_claim" : entry.kind == .refund ? "退款" : entry.kind == .transfer ? "转账" : document.categories.first(where: { $0.id == entry.categoryID }).map(ReplicaAssets.categoryIcon) ?? ReplicaAssets.categoryNames[entry.category] ?? "icon_58", size: 16).foregroundStyle(.white).frame(width: 27, height: 27).background(iconColor, in: Circle()).replicaSystemIcon(entry.replicaSystemIconTitle).offset(y: hasStatusBadge ? -8 : 0)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(rowTitle).font(.system(size: 13, weight: .bold)).lineLimit(remarkTitle != nil ? 1 : nil); Spacer()
                        if !isRefundIncome, let value = ordinaryRefundSummary(entry) {
                            Text(moneyDisplay.amount(entry.amountMinor)).font(.system(size: 10)).strikethrough().foregroundStyle(secondary)
                            Text(moneyDisplay.amount(value.expense + value.excludedExpense, directionRequested: entry.isReimbursable ? "" : "-")).font(.system(size: 13, weight: .medium)).foregroundStyle(amountColor)
                        } else if !presentsIncomeComponents && !isRefundIncome && entry.kind == .expense && entry.discountMinor > 0 && !entry.isReimbursable {
                            Text(moneyDisplay.entryAmount(entry)).font(.system(size: 10)).strikethrough().foregroundStyle(secondary)
                            Text(rowAmount).font(.system(size: 13, weight: .medium)).foregroundStyle(amountColor)
                        } else { Text(rowAmount).font(.system(size: 13, weight: .medium)).foregroundStyle(amountColor) }
                    }
                    HStack(spacing: 6) { Text(recordSubtitle(entry)).lineLimit(1); Spacer(minLength: 16); Text(accountTitle(entry)).lineLimit(1).layoutPriority(1) }.font(.system(size: 11)).foregroundStyle(secondary)
                    if !presentsIncomeComponents && (entry.discountMinor > 0 || entry.feeMinor > 0 || !entry.tagIDs.isEmpty) {
                        HStack(spacing: 4) {
                            if entry.discountMinor > 0 { Text("优惠 " + moneyDisplay.entryDiscount(entry)).font(.system(size: 10)).foregroundStyle(secondary).padding(.horizontal, 3).padding(.vertical, 0.5).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3)) }
                            if entry.feeMinor > 0 { Text("手续费 " + moneyDisplay.entryFee(entry)).font(.system(size: 10)).foregroundStyle(secondary) }
                            ReplicaRecordTagLabels(ids: entry.tagIDs, tags: document.tags)
                        }
                    }
                    if let claimBadge {
                        Text(claimBadge).font(.system(size: 10)).foregroundStyle(secondary).padding(.horizontal, 3).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3))
                    }
                    if !isRefundIncome, let value = ordinaryRefundSummary(entry) { Text("退款 " + moneyDisplay.amount(value.refund)).font(.system(size: 10)).foregroundStyle(secondary).padding(.horizontal, 3).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3)) }
                    if !isRefundIncome { ReplicaBillImageThumbnails(store: store, entry: entry) }
                }
            }.padding(.leading, batch.isActive ? 11 : 13).padding(.trailing, 13).padding(.vertical, 7.5).frame(minHeight: 50).contentShape(Rectangle())
        }.accessibilityLabel((isRefundIncome ? "退款收入 " : "") + (batch.isActive ? "选择批量账单" : "查看搜索账单") + entry.note).accessibilityValue(rowTitle + (remarkTitle == nil ? "" : "，分类：" + searchEntryTitle(entry)) + " " + rowAmount)
            .accessibilityAddTraits(batch.isActive && batchSelected ? .isSelected : [])
            .accessibilityActions {
                if !browsingWithoutBookSwitch && !batch.isActive {
                    Button("批量编辑") { beginBatchSelection(at: identity, selectable: selectable) }
                }
            }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.25).onEnded { _ in
                guard !browsingWithoutBookSwitch else { return }
                state.longPressedEntry = identity
                beginBatchSelection(at: identity, selectable: selectable)
            })
    }
    private func beginBatchSelection(at identity: LedgerSearchEntryIdentity, selectable: Bool) {
        searchFocused = false
        batch.begin(at: selectable ? identity : nil)
    }
    private func preferredRemarkTitle(_ entry: LedgerEntry) -> String? {
        guard recordPreferences.values.prefersRemarks == true, !presentsIncomeComponents,
              [.expense, .income].contains(entry.kind), !entry.isReimbursementReceipt,
              !entry.isReimbursementAdjustment else { return nil }
        let remark = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return remark.isEmpty ? nil : remark
    }
    private func recordSubtitle(_ entry: LedgerEntry) -> String {
        let note = preferredRemarkTitle(entry) != nil ? searchEntryTitle(entry) : entry.groupedReimbursementSubtitle(in: document.entries) ?? (entry.kind == .refund || entry.isReimbursementReceipt ? (LedgerRefundIncome.sourceExpense(for: entry, in: document.entries)?.category ?? "") + " · " + entry.note : entry.note)
        guard flatGroupedAmountOrder else { return note }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: entry.date) + (note.isEmpty ? "" : " · " + note)
    }
    private func searchEntryTitle(_ entry: LedgerEntry) -> String {
        if presentsIncomeComponents && entry.kind == .refund { return "退款收入" }
        if presentsIncomeComponents && entry.kind == .transfer { return "转账优惠" }
        if entry.kind == .transfer { return store.transferDisplayTitle(entry) }
        guard entry.kind == .expense || entry.kind == .income else { return store.entryTitle(entry) }
        if let category = document.categories.first(where: { $0.id == entry.categoryID }), let parentID = category.parentID,
           let parent = document.categories.first(where: { $0.id == parentID }) { return parent.name + "-" + category.name }
        return store.entryTitle(entry)
    }
    private func ordinaryRefundSummary(_ entry: LedgerEntry) -> LedgerSearchSummary? {
        guard !presentsIncomeComponents, entry.kind == .expense, entry.currencyCode == "CNY", entry.originalAmountMinor == nil else { return nil }
        // A reimbursable expense is excluded from spending totals, but its visible
        // refund-adjusted amount must still reflect the original cash payment.
        var cashExpense = entry; cashExpense.isReimbursable = false
        guard let result = LedgerSearchEngine.summary([cashExpense], document: document), result.refund > 0 else { return nil }
        return result
    }
    private func searchEntryAmount(_ entry: LedgerEntry) -> String {
        if let value = ordinaryRefundSummary(entry) { return moneyDisplay.amount(value.expense + value.excludedExpense, directionRequested: entry.isReimbursable ? "" : "-") }
        if entry.kind == .refund && !presentsIncomeComponents { return moneyDisplay.amount(entry.amountMinor) }
        if presentsIncomeComponents { return moneyDisplay.amount(LedgerSearchEngine.incomeComponent(entry, document: document) ?? 0, directionRequested: "+") }
        if entry.kind == .expense && entry.discountMinor > 0 && !entry.isReimbursable { return moneyDisplay.entryPaid(entry, directionRequested: "-") }
        let amount = moneyDisplay.entryAmount(entry)
        if entry.kind == .expense && entry.isReimbursable || entry.isReimbursementReceipt { return amount }
        return moneyDisplay.direction(entry.kind == .expense ? "-" : entry.kind == .income || entry.kind == .refund ? "+" : "", amount: amount)
    }
    private func daySummary(_ rows: [LedgerSearchResultRow]) -> String {
        guard let value = presentsIncomeComponents ? incomeSummary(rows.map(\.entry)) : LedgerSearchEngine.summary(rows: rows, document: document) else { return "" }
        return [value.expense == 0 ? nil : "支出: " + moneyDisplay.amount(value.expense), value.income == 0 ? nil : "收入: " + moneyDisplay.amount(value.income)].compactMap { $0 }.joined(separator: "  ")
    }
    private var batchSelectableIdentities: Set<LedgerSearchEntryIdentity> {
        LedgerReimbursementDisplayOptions.batchSelectableIdentities(in: visibleRows)
    }
    private func escape() {
        if batch.panel != nil { batch.panel = nil }
        else if state.panel != nil || state.dateField != nil { dismissPanel() }
        else if state.selectedEntry != nil { closeSelectedEntry() }
        else if batch.isActive { batch.end() }
        else { closeSearch() }
    }
    private func closeSearch() {
        if saveRetainedFilter() { close() }
        else { state.closeAfterFilterSaveFailure = true }
    }
    private func encodedRetainedFilter(for bookID: UUID) -> Data? {
        ReplicaRetainedSearchFilter.encode(state.filter, in: document, originBookID: bookID,
                                           showsHidden: store.showsHiddenAccountsAndBills)
    }
    @discardableResult private func saveRetainedFilter() -> Bool {
        guard state.initialized, isGeneralSearch, !state.discardsFilterSaveOnClose else { return true }
        // Merge fresh preferences, so a search update cannot overwrite a settings change.
        recordPreferences.reloadFromStorage()
        guard let bookID = state.originBook, bookID == store.activeBookID,
              let data = encodedRetainedFilter(for: bookID) else { return true }
        guard recordPreferences.values.retainsSearchFilter == true else {
            state.retainedWrites.resolve(data)
            return true
        }
        switch state.retainedWrites.prepareSave(data, stored: recordPreferences.values.retainedSearchFilter) {
        case .unchanged: return true
        case .conflict:
            state.message = "另一个窗口已更新保存的搜索条件。可以不保留并关闭，或调整当前条件后再保存。"
            return false
        case .write: break
        }
        recordPreferences.values.retainedSearchFilter = data
        guard recordPreferences.values.retainedSearchFilter == data else {
            state.message = "搜索筛选条件未能保存。你可以重试；本次未保存的条件不会替换上次保存的条件。"
            return false
        }
        state.retainedWrites.resolve(data)
        return true
    }
    private func accountTitle(_ entry: LedgerEntry) -> String {
        let name: (UUID?) -> String = { id in id.flatMap { id in document.accounts.first { $0.id == id }?.name } ?? "外部账户" }
        if entry.kind == .expense && !entry.splitLines.isEmpty { return "包含\(entry.splitLines.count)个账户" }
        if presentsIncomeComponents && entry.kind == .transfer { return name(entry.discountAccountID) }
        return entry.kind == .transfer ? name(entry.fromAccountID) + " ➜ " + name(entry.toAccountID) : entry.accountID.map { name($0) } ?? ""
    }
    private func recordIconColor(_ entry: LedgerEntry) -> Color { presentsIncomeComponents ? appearance.incomeColor : entry.reimbursementBadge(in: document.entries) != nil || entry.isReimbursementReceipt || entry.kind == .transfer || entry.kind == .refund ? Color(red: 1, green: 0.75, blue: 0.08) : entry.kind == .income || entry.kind == .refund ? appearance.incomeColor : appearance.expenseColor }
    private func dayTitle(_ date: Date) -> String { let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hans_CN"); f.dateFormat = "MM/dd EEEE"; return f.string(from: date) }
    private func rememberQuery() {
        if let updated = LedgerPreferenceContext.active.rememberSearchQuery(state.filter.query) {
            state.history = updated
        }
    }
    private func dismissPanel() { if state.dateField != nil { state.dateField = nil } else { state.panel = nil } }
    private func panelHeader(_ title: String, alignedToFilterCard: Bool = false, commit: @escaping () -> Void) -> some View {
        HStack {
            Button { state.panel = nil } label: { ReplicaIcon(name: "filter_record_close", size: 20) }
                .frame(width: 28, alignment: .leading)
                .offset(x: alignedToFilterCard ? 1.5 : 0, y: alignedToFilterCard ? 1 : 0)
                .accessibilityLabel("取消" + title)
            Spacer(); Text(title).font(.system(size: 14, weight: .semibold)); Spacer()
            Button("完成", action: commit)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.blue)
                .offset(x: alignedToFilterCard ? -1.5 : 0, y: alignedToFilterCard ? 0.5 : 0)
        }.frame(height: 40).offset(y: 3)
    }
    private func commitDraft() {
        if let error = state.draft.validationMessage { state.message = error; return }
        state.filter = state.draft; state.panel = nil
    }
    private var timePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            panelHeader("选择时间", alignedToFilterCard: true, commit: commitDraft)
            ReplicaTagFlowLayout(spacing: 6) {
                ForEach(LedgerSearchTime.allCases.filter { $0 != .custom }, id: \.self) { time in
                    Button { state.draft.time = time } label: {
                        Text(time.rawValue)
                            .font(.system(size: 13))
                            .padding(.horizontal, 12.125)
                            .frame(height: 31)
                            .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            Text("自定义时间").font(.system(size: 11)).foregroundStyle(secondary).padding(.top, 5)
            HStack(spacing: 8) {
                dateButton("start"); Text("至").font(.system(size: 11, weight: .semibold)); dateButton("end"); Spacer(minLength: 2)
                Button {
                    state.draft.time = .all
                    state.draft.start = nil
                    state.draft.end = nil
                } label: { resetLabel(iconWidth: 12) }
                    .padding(.trailing, 4)
                    .accessibilityLabel("重置搜索时间")
            }.offset(y: -2)
        }.padding(.horizontal, 14).padding(.bottom, 8).frame(width: 346).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private var defaultSearchStart: Date { document.entries.map(\.date).min() ?? ReplicaPreviewClock.now }
    private var defaultSearchEnd: Date {
        let now = ReplicaPreviewClock.now
        let calendar = Calendar.current
        guard let month = calendar.dateInterval(of: .month, for: now) else { return now }
        return calendar.date(byAdding: .day, value: -1, to: month.end) ?? now
    }
    private func confirmSearchDate() {
        let selected = Calendar.current.startOfDay(for: state.pendingDate)
        if state.dateField == "start" {
            state.draft.start = selected
            state.draft.end = state.draft.end ?? defaultSearchEnd
        } else {
            state.draft.start = state.draft.start ?? defaultSearchStart
            state.draft.end = selected
        }
        state.draft.time = .custom
        state.dateField = nil
    }
    private func dateButton(_ field: String) -> some View {
        let value = field == "start" ? state.draft.start ?? defaultSearchStart : state.draft.end ?? defaultSearchEnd
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return Button {
            state.pendingDate = value; state.dateField = field
        } label: {
            Text(f.string(from: value))
                .font(.system(size: 13))
                .frame(width: 95, height: 31)
                .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityLabel(field == "start" ? "搜索开始日期" : "搜索结束日期")
    }
    private var amountPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            panelHeader("金额筛选", alignedToFilterCard: true) {
                let minText = state.minimum.trimmingCharacters(in: .whitespacesAndNewlines), maxText = state.maximum.trimmingCharacters(in: .whitespacesAndNewlines)
                guard minText.isEmpty || Money.parseMinorUnits(minText) != nil, maxText.isEmpty || Money.parseMinorUnits(maxText) != nil else { state.message = "请输入有效金额，最多两位小数。"; return }
                state.draft.minimumMinor = minText.isEmpty ? nil : Money.parseMinorUnits(minText); state.draft.maximumMinor = maxText.isEmpty ? nil : Money.parseMinorUnits(maxText); commitDraft()
            }
            ReplicaTagFlowLayout(spacing: 6) {
                ForEach(Array(["全部", "100以下", "100-1千", "1千-1万", "1万-10万", "10万以上"].enumerated()), id: \.offset) { index, title in
                    Button { selectAmountPreset(index) } label: {
                        Text(title)
                            .font(.system(size: 13))
                            .padding(.horizontal, 11.75)
                            .frame(height: 31)
                            .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            Text("自定义金额").font(.system(size: 11)).foregroundStyle(secondary).padding(.top, 5)
            HStack(spacing: 8) {
                TextField("最小", text: $state.minimum).accessibilityLabel("搜索最小金额"); Text("至").font(.system(size: 11, weight: .semibold)); TextField("最大", text: $state.maximum).accessibilityLabel("搜索最大金额"); Spacer(minLength: 10)
                Button { selectAmountPreset(0) } label: { resetLabel(iconWidth: 12) }
                    .padding(.trailing, 4)
                    .accessibilityLabel("重置搜索金额")
            }.textFieldStyle(SearchAmountFieldStyle()).offset(y: -2.5)
        }.padding(.horizontal, 14).padding(.bottom, 8).frame(width: 385).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func selectAmountPreset(_ index: Int) {
        let values = [("", ""), ("", "100"), ("100", "1000"), ("1000", "10000"), ("10000", "100000"), ("100000", "")]
        (state.minimum, state.maximum) = values[index]
    }
    private func resetLabel(iconWidth: CGFloat) -> some View {
        HStack(spacing: 2) {
            Image(systemName: "arrow.clockwise").resizable().scaledToFit().frame(width: iconWidth, height: 9.5)
            Text("重置").font(.system(size: 12))
        }.foregroundStyle(.blue)
    }
    private var sortPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(LedgerSearchSort.allCases, id: \.self) { sort in
                Button { state.filter.sort = sort; state.panel = nil } label: {
                    Text(sort.rawValue)
                        .font(.system(size: 13))
                        .offset(y: -0.75)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14.25)
                        .frame(height: 37)
                        .contentShape(Rectangle())
                }
                if sort != LedgerSearchSort.allCases.last {
                    Rectangle().fill(Color.primary.opacity(0.20)).frame(height: 0.5)
                }
            }
        }
        .frame(width: 180)
        .background(card, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 10)
    }
    private var morePanel: some View {
        let tagRule = state.draft.matchesAllTags ? "所有标签" : "任一标签"
        return VStack(spacing: 0) {
            panelHeader("更多筛选", alignedToFilterCard: true, commit: commitDraft).padding(.horizontal, 14)
            ScrollView {
                VStack(spacing: 0) {
                    moreSectionHeader("筛选标签", key: "tags", reset: { state.draft.tagIDs = [] }) {
                        Button { state.draft.matchesAllTags.toggle() } label: {
                            Text("匹配规则：" + tagRule + "⇄")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(secondary)
                                .padding(.horizontal, 5)
                                .frame(height: 20)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .accessibilityLabel("切换标签匹配规则")
                        .accessibilityValue(tagRule)
                    }
                    if !state.collapsedMore.contains("tags") { moreTags }
                    moreSectionHeader("筛选账本", key: "books", reset: { state.draft.bookIDs = [] }) { EmptyView() }
                    if !state.collapsedMore.contains("books") {
                        VStack(spacing: 0) {
                            ForEach(document.books.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }) { book in
                                Button { toggle(book.id, in: &state.draft.bookIDs) } label: {
                                    HStack(spacing: 8) {
                                        ReplicaBookIcon(symbol: book.symbolName, size: 19).foregroundStyle(.white).frame(width: 28, height: 28).background(searchHex(book.colorHex), in: Circle())
                                        Text(book.name).font(.system(size: 13, weight: .semibold)); Spacer()
                                        filterCheck(state.draft.bookIDs.contains(book.id))
                                    }.padding(.horizontal, 11).frame(height: 46).contentShape(Rectangle())
                                }.accessibilityLabel("筛选账本" + book.name).accessibilityValue(state.draft.bookIDs.contains(book.id) ? "已选择" : "未选择")
                                if book.id != document.books.filter({ !$0.isArchived }).sorted(by: { $0.sortOrder < $1.sortOrder }).last?.id { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 11) }
                            }
                        }.background(card, in: RoundedRectangle(cornerRadius: 19))
                    }
                    moreSectionHeader("筛选账户", key: "accounts", reset: { state.draft.accountIDs = [] }) { EmptyView() }
                    if !state.collapsedMore.contains("accounts") {
                        VStack(spacing: 0) {
                            ForEach(moreAccounts) { account in
                                Button { toggle(account.id, in: &state.draft.accountIDs) } label: {
                                    HStack(spacing: 8) {
                                        if account.kind == .cash { ReplicaIcon(name: "account_现金钱包", size: 18, template: false).frame(width: 28, height: 28).background(Color(red: 1, green: 0.77, blue: 0.18), in: Circle()) }
                                        else if account.bankName != nil || account.customIconName != nil { ReplicaAccountGlyph(account: account, size: 28) }
                                        else { Image(systemName: account.kind == .credit ? "creditcard.fill" : "building.columns.fill").font(.system(size: 17)).foregroundStyle(.white).frame(width: 28, height: 28).background(Color.blue, in: Circle()) }
                                        VStack(alignment: .leading, spacing: 2) { Text(account.name).font(.system(size: 13, weight: .semibold)); Text(account.displayType.title).font(.system(size: 11)).foregroundStyle(secondary) }
                                        Spacer(); filterCheck(state.draft.accountIDs.contains(account.id))
                                    }.padding(.horizontal, 11).frame(height: 46).contentShape(Rectangle())
                                }.accessibilityLabel("筛选账户" + account.name).accessibilityValue(state.draft.accountIDs.contains(account.id) ? "已选择" : "未选择")
                                if account.id != moreAccounts.last?.id { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 11) }
                            }
                        }.background(card, in: RoundedRectangle(cornerRadius: 19))
                    }
                }.padding(.horizontal, 9).padding(.bottom, 10)
            }.scrollIndicators(.hidden)
        }.frame(width: 385, height: 426).background(background, in: RoundedRectangle(cornerRadius: 20)).clipShape(RoundedRectangle(cornerRadius: 20))
    }
    private var moreAccounts: [LedgerAccount] { document.accounts.filter { !$0.isArchived && (store.showsHiddenAccountsAndBills || !$0.isHidden) }.sorted { $0.sortOrder < $1.sortOrder } }
    private var moreTagGroups: [String] {
        var groups: [String] = []
        for tag in document.tags.filter({ $0.isArchived != true }).sorted(by: { $0.sortOrder < $1.sortOrder }) { let group = tag.groupName ?? ""; if !groups.contains(group) { groups.append(group) } }
        return groups
    }
    private var moreTags: some View {
        VStack(spacing: 8) {
            ForEach(moreTagGroups, id: \.self) { group in
                let collapsed = state.collapsedTagGroups.contains(group)
                VStack(alignment: .leading, spacing: 7) {
                    Button {
                        if collapsed { state.collapsedTagGroups.remove(group) }
                        else { state.collapsedTagGroups.insert(group) }
                    } label: {
                        HStack {
                            Text(group.isEmpty ? "未分组" : group).font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 10))
                                .foregroundStyle(secondary)
                                .offset(x: 3, y: -0.5)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("筛选标签分组" + (group.isEmpty ? "未分组" : group))
                    .accessibilityValue(collapsed ? "已折叠" : "已展开")
                    if !collapsed {
                        ReplicaTagFlowLayout(spacing: 7) {
                            ForEach(document.tags.filter { $0.isArchived != true && ($0.groupName ?? "") == group }.sorted { $0.sortOrder < $1.sortOrder }) { tag in
                                let selected = state.draft.tagIDs.contains(tag.id)
                                Button { toggle(tag.id, in: &state.draft.tagIDs) } label: {
                                    Text(tag.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(selected ? Color.blue : secondary)
                                        .padding(.horizontal, 8)
                                        .frame(height: 24)
                                        .background(selected ? Color.blue.opacity(0.12) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                                }
                                .accessibilityLabel("筛选标签" + tag.name)
                                .accessibilityValue(selected ? "已选择" : "未选择")
                            }
                        }.padding(.leading, -6)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 7.5)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(card, in: RoundedRectangle(cornerRadius: 19))
            }
        }
    }
    private func moreSectionHeader<Extra: View>(_ title: String, key: String, reset: @escaping () -> Void, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 7) {
            Button { if state.collapsedMore.contains(key) { state.collapsedMore.remove(key) } else { state.collapsedMore.insert(key) } } label: { HStack(spacing: 4) { Text(title).font(.system(size: 13.5, weight: .semibold)); Image(systemName: state.collapsedMore.contains(key) ? "chevron.right" : "chevron.down").font(.system(size: 9)) }.foregroundStyle(secondary) }.accessibilityLabel("展开或折叠" + title)
            Spacer(minLength: 1); extra()
            Button(action: reset) { Text("重置筛选").font(.system(size: 10, weight: .semibold)).foregroundStyle(secondary).padding(.horizontal, 5).frame(height: 20).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7)) }.accessibilityLabel("重置" + title)
        }
        .padding(.horizontal, 3)
        .padding(.trailing, key == "tags" ? 2 : 0)
        .frame(height: key == "tags" ? 29 : 37.5)
        .offset(y: key == "tags" ? -3 : 2)
    }
    private func filterCheck(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 16, weight: .light)).foregroundStyle(selected ? Color.blue : secondary)
    }
    private func toggle<ID: Hashable>(_ id: ID, in selection: inout Set<ID>) { if selection.contains(id) { selection.remove(id) } else { selection.insert(id) } }
    private func searchHex(_ value: String) -> Color { let n = UInt64(value.dropFirst(), radix: 16) ?? 0x808080; return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255) }

    private func choiceLabel(_ title: String, selected: Bool) -> some View { Text(title).font(.system(size: 12)).foregroundStyle(selected ? Color.blue : .primary).padding(.horizontal, 9).padding(.vertical, 5).background(selected ? Color.blue.opacity(0.12) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9)) }
}

private struct SearchAmountFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View { configuration.textFieldStyle(.plain).font(.system(size: 14)).multilineTextAlignment(.center).frame(width: 84, height: 31).background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10)) }
}

private struct ReplicaCategoryBillSortMenu: NSViewRepresentable {
    let select: (LedgerSearchSort) -> Void
    final class Coordinator: NSObject {
        var select: ((LedgerSearchSort) -> Void)?
        @objc func choose(_ sender: NSMenuItem) { let values: [LedgerSearchSort] = [.newest,.oldest,.largest,.smallest];if values.indices.contains(sender.tag) { select?(values[sender.tag]) } }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true);button.isBordered = false
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow;button.setAccessibilityLabel("账单更多排序");return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.select = select
        let menu = NSMenu();let hidden = NSMenuItem(title: "", action: nil, keyEquivalent: "");hidden.isHidden = true;menu.addItem(hidden)
        for (group, title) in ["按时间排序", "按金额排序"].enumerated() {
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: ""), child = NSMenu()
            for (position, label) in ["降序排序", "升序排序"].enumerated() {
                let item = NSMenuItem(title: label, action: #selector(Coordinator.choose(_:)), keyEquivalent: "");item.tag = group * 2 + position;item.target = context.coordinator;child.addItem(item)
            }
            parent.submenu = child;menu.addItem(parent)
        }
        button.menu = menu;button.selectItem(at: 0)
    }
}

@MainActor final class ReplicaBatchNavigation: ObservableObject {
    @Published var isActive = false
    @Published var selection: Set<LedgerSearchEntryIdentity> = []
    @Published var allSelected = false
    @Published var panel: String?
    @Published var prompt: String?
    @Published var message: String?
    @Published var note = ""
    @Published var date = ReplicaPreviewClock.now
    @Published var excludeBudget = false
    @Published var excludeIncomeExpense = false
    @Published var pendingClaim = false
    var writeSelection: LedgerSearchBatchSelection?

    func begin(at identity: LedgerSearchEntryIdentity?) {
        isActive = true
        allSelected = false
        if let identity { selection.insert(identity) }
    }

    func toggle(_ identity: LedgerSearchEntryIdentity) {
        if selection.remove(identity) == nil { selection.insert(identity) }
        allSelected = false
    }

    func retainOnly(_ identities: Set<LedgerSearchEntryIdentity>) {
        selection.formIntersection(identities)
        allSelected = false
    }

    func end() {
        isActive = false
        selection = []
        allSelected = false
        panel = nil
        prompt = nil
        writeSelection = nil
    }
}

struct ReplicaBatchCheck: View {
    let selected: Bool
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if selected {
            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color(red: 0.05, green: 0.5, blue: 0.96)).font(.system(size: size))
        } else {
            Image(systemName: "circle").foregroundStyle(Color(white: scheme == .dark ? 0.53 : 0.45)).font(.system(size: size))
        }
    }
}

struct ReplicaBatchActions: ViewModifier {
    @ObservedObject var store: LedgerStore
    @ObservedObject var batch: ReplicaBatchNavigation
    var showsToolbar = true
    var showsEmptySummary = true
    var usesStandardDivider = true
    let selectable: () -> Set<LedgerSearchEntryIdentity>
    let entries: () -> [LedgerEntry]
    let summary: ([LedgerEntry]) -> LedgerSearchSummary?
    let reportError: (String) -> Void
    var didMove: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var secondary: Color { Color(white: scheme == .dark ? 0.53 : 0.45) }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if batch.isActive && showsToolbar { batchToolbar }
            }
            .disabled(batch.panel != nil)
            .allowsHitTesting(batch.panel == nil)
            .accessibilityHidden(batch.panel != nil)
            .overlay {
                if batch.panel != nil {
                    ZStack {
                        Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { batch.panel = nil }
                        batchPanel
                    }
                }
            }
            .alert(batch.prompt == "delete" ? "确定执行此批量删除？" : "", isPresented: Binding(get: { batch.prompt != nil }, set: { if !$0 { batch.prompt = nil } })) {
                if batch.prompt == "note" {
                    Button("添加备注") { batch.note = ""; batch.panel = "note"; batch.prompt = nil }
                    Button("移除备注", role: .destructive) {
                        batch.prompt = nil
                        submitBatch { store.batchUpdateNotes(entryIDs: $0, note: "") }
                    }
                } else if batch.prompt == "tags" {
                    Button("添加标签") { batch.panel = "addTags"; batch.prompt = nil }
                    Button("移除标签") { batch.panel = "removeTags"; batch.prompt = nil }
                } else {
                    Button("确定删除", role: .destructive) {
                        batch.prompt = nil
                        submitBatch { store.batchDeleteRecords(entryIDs: $0) }
                    }
                }
                Button("取消", role: .cancel) { batch.prompt = nil }
            } message: { if batch.prompt == "delete" { Text("该操作为不可逆操作，共包含\(batch.writeSelection?.count ?? 0)条数据") } }
    }

    private var selectedBatchIdentities: Set<LedgerSearchEntryIdentity> {
        batch.selection.intersection(selectable())
    }
    private var batchEntries: [LedgerEntry] {
        let selected = selectedBatchIdentities
        return entries().filter { selected.contains(LedgerSearchEntryIdentity($0)) }
    }
    private var batchSummaryText: String? {
        guard let totals = summary(batchEntries) else { return "金额超出范围" }
        var parts: [String] = []
        if totals.expense != 0 { parts.append("支出 ¥" + Money.inputString(totals.expense)) }
        if totals.income != 0 { parts.append("收入 ¥" + Money.inputString(totals.income)) }
        if parts.isEmpty { return showsEmptySummary ? "¥0" : nil }
        return parts.joined(separator: " ")
    }
    private var batchToolbar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                VStack(spacing: 2) {
                    Text("\(selectedBatchIdentities.count)个项目").font(.system(size: 12.5, weight: .bold))
                    if let batchSummaryText { Text(batchSummaryText).font(.system(size: 11)).foregroundStyle(secondary) }
                }
                Button { batch.end() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(secondary) }.accessibilityLabel("退出批量编辑")
            }.padding(.horizontal, 8.5).padding(.vertical, 6).background(card, in: RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 13) {
                Button { batch.allSelected.toggle(); batch.selection = batch.allSelected ? selectable() : [] } label: {
                    HStack(spacing: 1) { ReplicaBatchCheck(selected: batch.allSelected, size: 15); Text("全选").font(.system(size: 12)) }.foregroundStyle(secondary)
                }.accessibilityLabel("批量全选")
                Spacer()
                ReplicaNativePopup(label: "批量操作编辑", choices: ["更多", "货币", "标签", "时间", "备注", "分类", "账本", "账户"].map { action in (action, { beginBatchAction(action) }) })
                    .frame(width: 53, height: 38.5).overlay { Text("操作编辑").font(.system(size: 12.5, weight: .bold)).foregroundStyle(Color(.sRGB, red: 0.56, green: 0.56, blue: 0.56, opacity: 1)).allowsHitTesting(false) }
                Button("删除") { if prepareBatchWrite() { batch.prompt = "delete" } }.font(.system(size: 12, weight: .bold)).foregroundStyle(.red).accessibilityLabel("批量删除")
            }.padding(.horizontal, 15).frame(height: 38.5).frame(maxWidth: .infinity).background(card)
                .overlay(alignment: .top) {
                    if usesStandardDivider {
                        Divider()
                    } else {
                        Rectangle().fill(Color.primary.opacity(0.05)).frame(height: 0.5)
                    }
                }
        }.buttonStyle(.plain)
    }
    private func prepareBatchWrite(includesRelated: Bool = false) -> Bool {
        let identities = selectedBatchIdentities
        guard !identities.isEmpty else { reportError("请先选择流水。"); return false }
        guard LedgerSearchEngine.batchWriteIDs(identities, activeBookID: store.activeBookID) != nil else {
            reportError("跨账本批量修改尚未开放，请切换到对应账本后操作。")
            return false
        }
        guard let selection = LedgerSearchBatchSelection(
            identities: identities, activeBookID: store.activeBookID, entries: store.entries, includesRelated: includesRelated
        ) else {
            reportError("所选流水或关联记录无法确认，请重新核对。")
            return false
        }
        batch.writeSelection = selection
        return true
    }
    private func beginBatchAction(_ action: String) {
        guard prepareBatchWrite(includesRelated: action == "账本") else { return }
        switch action {
        case "备注": batch.prompt = "note"
        case "标签": batch.prompt = "tags"
        case "时间": batch.date = ReplicaPreviewClock.now; batch.panel = "date"
        case "分类": batch.panel = "category"
        case "账户": batch.panel = "account"
        case "货币": batch.panel = "currency"
        case "账本": batch.panel = "book"
        default: batch.excludeBudget = false; batch.excludeIncomeExpense = false; batch.pendingClaim = false; batch.panel = "flags"
        }
    }
    private func commitBatch(_ write: (Set<UUID>) -> String?) -> String? {
        guard let ids = batch.writeSelection?.writeIDs(
            visibleSelection: selectedBatchIdentities, activeBookID: store.activeBookID, entries: store.entries
        ) else { return "所选流水已变化，请返回并重新核对后提交。" }
        if let error = write(ids) { return error }
        batch.end()
        return nil
    }
    private func submitBatch(_ write: (Set<UUID>) -> String?) {
        if let error = commitBatch(write) { reportError(error) }
    }
    @ViewBuilder private var batchPanel: some View {
        switch batch.panel {
        case "note": batchNotePanel
        case "flags": batchFlagsPanel
        case "date": ReplicaDatePanel(date: $batch.date, close: { batch.panel = nil }, confirm: {
            submitBatch { store.batchUpdateDate(entryIDs: $0, date: batch.date) }
        })
        case "category":
            ReplicaCategoryPanel(store: store, kind: batchEntries.first?.kind == .income ? .income : .expense, selectedID: batchEntries.first?.categoryID, selectedName: batchEntries.first?.category ?? "", allowsManage: false, presentsParentCategory: true, categoryLabelSize: 10.5, close: { batch.panel = nil }, manage: { batch.panel = "categoryManager" }, confirm: { category in
                commitBatch { store.batchUpdateCategory(entryIDs: $0, categoryID: category.id) }
            })
        case "addTags", "removeTags":
            ReplicaTagPanel(store: store, selectedIDs: [], close: { batch.panel = nil }, manage: { batch.panel = "tagManager" }, confirm: { ids in
                commitBatch { store.batchUpdateTags(entryIDs: $0, tagIDs: ids, adding: batch.panel == "addTags") }
            })
        case "account":
            ReplicaAccountPanel(store: store, selectedID: nil, close: { batch.panel = nil }, add: { reportError("请先在资产页面添加账户。") }, select: { id in
                guard let id else { return "请选择账户。" }
                return commitBatch { store.batchUpdateAccount(entryIDs: $0, accountID: id) }
            })
        case "currency":
            ReplicaCurrencyPanel(selectedCode: batchEntries.first?.currencyCode ?? "CNY", showsSelection: false, rate: { store.cachedCurrencyRate($0) }, close: { batch.panel = nil }, select: { code in
                submitBatch { ids in
                    if batchEntries.allSatisfy({ $0.currencyCode == code }) { return store.confirmCurrentLedgerRevision() }
                    return store.batchUpdateCurrency(entryIDs: ids, currencyCode: code, rate: store.cachedCurrencyRate(code))
                }
            })
        case "book":
            ReplicaBookPanel(books: store.books, title: "选择账本", maximumVisibleRows: 6, close: { batch.panel = nil }, select: { id in
                commitBatch { ids in
                    if let error = store.batchMoveRecords(entryIDs: ids, to: id) { return error }
                    didMove()
                    if let warning = store.committedBookSelectionWarning { reportError(warning) }
                    return nil
                }
            })
        case "categoryManager": ReplicaCategoryManager(store: store, close: { batch.panel = "category" })
        case "tagManager": ReplicaTagManager(store: store, close: { batch.panel = "addTags" })
        default: EmptyView()
        }
    }
    private func batchHeader(_ title: String, confirm: @escaping () -> Void) -> some View {
        HStack {
            Button { batch.panel = nil } label: { ReplicaIcon(name: "filter_record_close", size: 16) }.frame(width: 28, alignment: .leading).accessibilityLabel("取消批量" + title)
            Spacer(); Text(title).font(.system(size: 14, weight: .semibold)); Spacer()
            Button("完成", action: confirm).font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).frame(width: 32, alignment: .trailing)
        }.padding(.horizontal, 16).frame(height: 46)
    }
    private var batchNotePanel: some View {
        VStack(spacing: 4) {
            batchHeader("修改备注") { submitBatch { store.batchUpdateNotes(entryIDs: $0, note: batch.note) } }
            TextEditor(text: $batch.note).font(.system(size: 13)).scrollContentBackground(.hidden).padding(8).frame(height: 61.5).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .topLeading) { if batch.note.isEmpty { Text("请输入备注").font(.system(size: 13)).foregroundStyle(secondary).padding(12).allowsHitTesting(false) } }.accessibilityLabel("批量备注内容").padding(.horizontal, 11)
        }.padding(.bottom, 15).frame(width: 308).background(card, in: RoundedRectangle(cornerRadius: 20)).buttonStyle(.plain)
    }
    private var batchFlagsPanel: some View {
        VStack(spacing: 0) {
            batchHeader("更多设置") { submitBatch {
                store.batchMarkRecords(entryIDs: $0, excludeIncomeExpense: batch.excludeIncomeExpense,
                    excludeBudget: batch.excludeBudget, pendingReimbursement: batch.pendingClaim)
            } }
            VStack(spacing: 11.5) {
                batchFlag("标记为不计入预算", value: $batch.excludeBudget)
                batchFlag("标记为不计入收支", value: $batch.excludeIncomeExpense)
                batchFlag("标记为待报销", value: $batch.pendingClaim)
            }.padding(.horizontal, 11).padding(.bottom, 10)
        }.frame(width: 308).background(card, in: RoundedRectangle(cornerRadius: 20)).buttonStyle(.plain)
    }
    private func batchFlag(_ title: String, value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack(spacing: 8) { Image(systemName: value.wrappedValue ? "checkmark.circle.fill" : "circle").font(.system(size: 14)).foregroundStyle(value.wrappedValue ? Color.blue : secondary); Text(title).font(.system(size: 14)); Spacer() }.padding(.horizontal, 12).frame(height: 34).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
        }.accessibilityLabel(title).accessibilityValue(value.wrappedValue ? "已选择" : "未选择")
    }
}
