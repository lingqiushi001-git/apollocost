import ApolloCostCore
import SwiftUI

struct LedgerSearchView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dismiss) private var dismiss
    @State private var filter = LedgerSearchFilter()
    @State private var filtersOpen = false
    @State private var appliedFilters = false
    @State private var confirmsClearHistory = false
    @State private var history: [String] = []
    @State private var shortcutsOpen = true
    @State private var batchSelection: Set<LedgerSearchEntryIdentity>?
    @State private var detail: TransactionRow?
    @State private var bookReturn: BookReturn?
    @State private var error: String?
    @State private var includeExcludedExpense = false
    @State private var includeExcludedIncome = false
    @State private var originBookID: UUID?
    @State private var initialized = false
    @State private var retainedBaseline: Data?
    @State private var retainedWrites = LedgerSearchRetentionSession()

    private struct BookReturn {
        let origin: UUID
        let target: UUID
        var entries: [LedgerEntry]?
        var templates: [LedgerRecordTemplate] = []
        var stay = false
    }

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var query: String { filter.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let document = store.searchDocument
        let now = Date()
        let availableBooks = Set(document.books.filter { !$0.isArchived }.map(\.id))
        var scope = filter
        scope.bookIDs = filter.bookIDs.isEmpty ? availableBooks : filter.bookIDs.intersection(availableBooks)
        let matches = scope.bookIDs.isEmpty ? [] : LedgerSearchEngine.resultRows(document, using: scope, asOf: now,
            showsHidden: store.showsHiddenAccountsAndBills, fuzzyAmountSearch: preferences.fuzzyAmountSearch == true,
            periodRules: store.periodRules)
        let rows = scope.bookIDs.isEmpty ? [] : visibleRows(matches, in: document, scope: scope, now: now)
        let selectable = BatchEditSupport.selectableIdentities(in: rows, activeBookID: store.activeBookID)
        return NavigationStack {
            VStack(spacing: 12) {
                controls
                if query.isEmpty && batchSelection == nil { shortcuts }
                summaryStrip(LedgerSearchEngine.summary(rows: matches, document: document), count: rows.count)
                if rows.isEmpty {
                    ContentUnavailableView("没有匹配的账单", systemImage: "magnifyingglass",
                                           description: Text("试试其他关键词或调整筛选条件。"))
                } else {
                    List {
                        PaymentRows(rows: rows, entries: document.entries, selection: $batchSelection,
                                    selectable: selectable, search: true,
                                    onLongPressEnterBatch: { identity in
                                        if batchSelection == nil, selectable.contains(identity) {
                                            batchSelection = [identity]
                                        }
                                    }, open: open)
                    }
                    .listStyle(.plain)
                    .contentMargins(.bottom, 12, for: .scrollContent)
                    .scrollContentBackground(.hidden)
                    .background(theme.background)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .background(theme.background)
            .searchable(text: $filter.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜索分类、备注、账户或金额")
            .onSubmit(of: .search) { remember(filter.query) }
            .navigationTitle("搜索账单").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if batchSelection != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("退出") { batchSelection = nil }
                    }
                }
            }
            .modifier(BatchEditSupport(selection: $batchSelection, selectable: selectable))
        }
        .tint(theme.accentText)
        .confirmationDialog("清空全部搜索历史？", isPresented: $confirmsClearHistory, titleVisibility: .visible) {
            Button("清空历史", role: .destructive) { deleteHistory(nil) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后无法恢复历史搜索关键词。")
        }
        .onAppear(perform: initialize)
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged,
                                                        object: store.preferences as AnyObject).receive(on: RunLoop.main)) { _ in
            history = store.preferences.recentSearchQueries
        }
        .onReceive(store.$activeBookID) { bookID in
            if bookReturn != nil {
                if bookID != bookReturn?.target { bookReturn?.stay = true }
            } else if initialized, bookID != originBookID {
                originBookID = bookID
                retainedBaseline = preferences.retainedSearchFilter
                retainedWrites = LedgerSearchRetentionSession(initial: encodedFilter(for: bookID))
            }
        }
        .sheet(isPresented: $filtersOpen, onDismiss: {
            if appliedFilters {
                appliedFilters = false
                persistSelectors()
            }
        }) {
            LedgerSearchFilterSheet(filter: filter, document: document, showsHidden: store.showsHiddenAccountsAndBills) { updated in
                var applied = updated
                applied.query = filter.query
                filter = applied
                appliedFilters = true
            }
        }
        .sheet(item: $detail, onDismiss: restoreBook) { row in
            TransactionDestination(row: row)
                .safeAreaInset(edge: .bottom) {
                    if bookReturn != nil {
                        Button("留在此账本") {
                            bookReturn?.stay = true
                            detail = nil
                        }.buttonStyle(.bordered).padding(8)
                            .frame(maxWidth: .infinity).background(.regularMaterial)
                    }
                }
        }
        .alert("搜索账单", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private var controls: some View {
        HStack {
            Button {
                filtersOpen = true
            } label: {
                Label("筛选", systemImage: "line.3.horizontal.decrease.circle")
                    .padding(.horizontal, 14).frame(minHeight: 38)
                    .foregroundStyle(hasSelectors ? theme.accentText : theme.text)
                    .background(hasSelectors ? theme.soft : theme.card, in: Capsule())
                    .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 4, y: 1)
            }.accessibilityValue(hasSelectors ? "已设置条件" : "全部账单")
            Spacer()
            Menu {
                Picker("排序", selection: Binding(get: { filter.sort }, set: { sort in
                    filter.sort = sort
                    persistSelectors()
                })) {
                    ForEach(LedgerSearchSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Label("排序", systemImage: "arrow.up.arrow.down")
                    .padding(.horizontal, 14).frame(minHeight: 38)
                    .foregroundStyle(theme.text)
                    .background(theme.card, in: Capsule())
                    .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 4, y: 1)
            }
            .accessibilityValue(filter.sort.rawValue)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.top, 4).padding(.horizontal, 16)
    }

    private var hasSelectors: Bool {
        var selectors = filter
        selectors.query = ""
        selectors.sort = .standard
        return selectors != LedgerSearchFilter()
    }

    private var shortcuts: some View {
        DisclosureGroup(isExpanded: $shortcutsOpen) {
            VStack(alignment: .leading, spacing: 10) {
                if !history.isEmpty {
                    HStack(spacing: 8) {
                        Text("搜索历史").font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
                        Spacer()
                        Button("清空历史", role: .destructive) { confirmsClearHistory = true }
                            .font(.caption).foregroundStyle(theme.destructive)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(history, id: \.self) { keyword in
                                HStack(spacing: 4) {
                                    shortcut(keyword)
                                    Button { deleteHistory(keyword) } label: {
                                        Image(systemName: "xmark.circle").frame(width: 32, height: 36)
                                    }.accessibilityLabel("删除历史「\(keyword)」")
                                }
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(LedgerSearchEngine.suggestions, id: \.self, content: shortcut)
                    }
                }.scrollIndicators(.hidden)
            }.padding(.top, 4)
        } label: {
            Text("快捷搜索").font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
        .padding(.horizontal, 16)
    }

    private func shortcut(_ keyword: String) -> some View {
        Button {
            filter.query = keyword
            remember(keyword)
        } label: {
            Text(keyword).font(.caption.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background(theme.soft, in: Capsule())
        }.buttonStyle(.plain)
    }

    private func remember(_ keyword: String) {
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let updated = store.preferences.rememberSearchQuery(keyword) {
            history = updated
        } else {
            error = store.preferences.lastErrorMessage
        }
    }

    private func deleteHistory(_ keyword: String?) {
        let storage = store.preferences
        let saved: Bool
        if let keyword {
            let updated = storage.recentSearchQueries.filter { $0 != keyword }
            saved = storage.set(updated, forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey)
        } else {
            saved = storage.clearSearchHistory()
        }
        if saved { history = storage.recentSearchQueries }
        else { error = storage.lastErrorMessage ?? "搜索历史未能更新。" }
    }

    private func initialize() {
        guard !initialized else { return }
        let bookID = store.activeBookID
        originBookID = bookID
        retainedBaseline = preferences.retainedSearchFilter
        if preferences.retainsSearchFilter == true, let bookID, let data = retainedBaseline,
           let restored = LedgerRetainedSearchFilter.restore(data, in: store.searchDocument, originBookID: bookID,
                                                           showsHidden: store.showsHiddenAccountsAndBills) {
            filter = restored
        }
        retainedWrites = LedgerSearchRetentionSession(initial: encodedFilter(for: bookID))
        history = store.preferences.recentSearchQueries
        initialized = true
    }

    private func encodedFilter(for bookID: UUID?) -> Data? {
        guard let bookID else { return nil }
        return LedgerRetainedSearchFilter.encode(filter, in: store.searchDocument, originBookID: bookID,
                                                 showsHidden: store.showsHiddenAccountsAndBills)
    }

    private func persistSelectors() {
        guard initialized, originBookID == store.activeBookID, preferences.retainsSearchFilter == true else { return }
        guard let encoded = encodedFilter(for: originBookID) else {
            error = "筛选项已变化，请重新选择后再保留。"
            return
        }
        let stored = preferences.retainedSearchFilter
        switch retainedWrites.prepareSave(encoded, stored: stored) {
        case .unchanged:
            if stored == encoded { retainedBaseline = stored }
        case .conflict:
            error = "另一个窗口已更新保留的搜索条件，请重新打开搜索。"
        case .write:
            // A separate Store is checked again by the file-backed preference revision.
            guard stored == retainedBaseline else {
                error = "另一个窗口已更新保留的搜索条件。当前筛选仍可使用，重新打开搜索后可读取已保存条件。"
                return
            }
            if let message = store.updateRecordPreferences({ $0.retainedSearchFilter = encoded }) {
                error = "搜索筛选条件未能保存。\n" + message
            } else {
                retainedBaseline = encoded
                retainedWrites.resolve(encoded)
            }
        }
    }

    private func open(_ row: TransactionRow) {
        let identity = LedgerSearchEntryIdentity(row.entry)
        guard let origin = store.activeBookID, let target = identity.bookID else {
            error = "无法识别账单所在账本。"
            return
        }
        if origin != target { bookReturn = .init(origin: origin, target: target) }
        guard store.openEntryBook(for: identity), let entry = store.entryInActiveBook(for: identity) else {
            if origin != store.activeBookID { store.selectBook(origin) }
            bookReturn = nil
            error = store.storageMessage ?? "账单已变化或所属账本无法打开。"
            return
        }
        // Capture the destination after selection, when its derived entries are published.
        if origin != target {
            bookReturn?.entries = store.entries
            bookReturn?.templates = store.currentBookTemplates
        }
        remember(filter.query)
        detail = TransactionRow(entry: entry, side: row.side, excess: row.excess)
    }

    private func restoreBook() {
        guard let pending = bookReturn else { return }
        if !pending.stay, store.activeBookID == pending.target,
           pending.entries == store.entries, store.currentBookTemplates == pending.templates {
            store.selectBook(pending.origin)
            if store.activeBookID != pending.origin {
                error = store.storageMessage ?? "无法切回原账本。"
            }
        }
        bookReturn = nil
        if store.activeBookID != originBookID {
            originBookID = store.activeBookID
            retainedBaseline = preferences.retainedSearchFilter
            retainedWrites = LedgerSearchRetentionSession(initial: encodedFilter(for: originBookID))
        }
    }

    private func visibleRows(_ matches: [LedgerSearchResultRow], in document: LedgerDocument,
                             scope: LedgerSearchFilter, now: Date) -> [TransactionRow] {
        let visibility = TransactionRow.ReceiptVisibility(store: store)
        var rows = matches.compactMap { match -> TransactionRow? in
            if let amount = match.refundIncomeAmount {
                return .init(entry: match.entry, side: .excess, excess: amount)
            }
            return visibility.shows(match.entry, in: document.entries) ? .init(entry: match.entry) : nil
        }
        // The economic rows above already carry the fee and discount totals.
        // Components remain searchable by their own displayed direction and amount.
        var transfers = scope
        transfers.kinds = [.transfer]
        transfers.query = ""
        transfers.minimumMinor = nil
        transfers.maximumMinor = nil
        let priceQuery = LedgerPriceSearchPolicy.query(query)
        let fuzzy = preferences.fuzzyAmountSearch == true
        for entry in LedgerSearchEngine.filter(document, using: transfers, asOf: now,
            showsHidden: store.showsHiddenAccountsAndBills, periodRules: store.periodRules) {
            for row in TransactionRow.transferComponents(entry) {
                let direction: EntryKind = row.side == .fee ? .expense : .income
                let amount = rowAmount(row)
                guard scope.kinds.isEmpty || scope.kinds.contains(direction),
                      amount >= (scope.minimumMinor ?? 0), amount <= (scope.maximumMinor ?? Int64.max) else { continue }
                if matchesTransferComponent(row, direction: direction, priceQuery: priceQuery, fuzzy: fuzzy) {
                    rows.append(row)
                }
            }
        }
        return rows.enumerated().sorted { left, right in
            let a = left.element, b = right.element
            if scope.sort == .largest || scope.sort == .smallest {
                let first = rowAmount(a), second = rowAmount(b)
                if first != second { return scope.sort == .largest ? first > second : first < second }
            }
            if a.entry.accountingDate != b.entry.accountingDate {
                return scope.sort == .oldest ? a.entry.accountingDate < b.entry.accountingDate : a.entry.accountingDate > b.entry.accountingDate
            }
            if a.entry.createdAt != b.entry.createdAt { return a.entry.createdAt > b.entry.createdAt }
            return left.offset < right.offset
        }.map(\.element)
    }

    private func matchesTransferComponent(_ row: TransactionRow, direction: EntryKind,
                                          priceQuery: LedgerPriceSearchPolicy.Query?, fuzzy: Bool) -> Bool {
        let entry = row.entry
        return LedgerSearchEngine.matchesTransferComponent(
            query: query,
            sideTitle: row.side.title,
            accountName: store.accountName(row.accountID),
            toAccountKind: store.accountForHistoricalDisplay(entry.toAccountID)?.kind,
            entry: entry,
            amountMinor: rowAmount(row),
            originalComponentMinor: row.side == .fee ? entry.originalFeeMinor : entry.originalDiscountMinor,
            isFee: row.side == .fee,
            fuzzyAmountSearch: fuzzy
        )
    }

    private func rowAmount(_ row: TransactionRow) -> Int64 {
        switch row.side {
        case .record: row.entry.amountMinor
        case .excess: row.excess
        case .fee: row.entry.feeMinor
        case .discount: row.entry.discountMinor
        }
    }

    private func summaryStrip(_ summary: LedgerSearchSummary?, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("汇总 · \(count) 条明细").font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
                .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    Button { includeExcludedExpense.toggle() } label: {
                        summaryCard(includeExcludedExpense ? "支出（含不计）" : "支出", summary?.expenseTotal(includingExcluded: includeExcludedExpense),
                                    color: theme.expense, switchable: true)
                    }.accessibilityHint("切换是否包含不计收支的支出")
                    Button { includeExcludedIncome.toggle() } label: {
                        summaryCard(includeExcludedIncome ? "收入（含不计）" : "收入", summary?.incomeTotal(includingExcluded: includeExcludedIncome),
                                    color: theme.income, switchable: true)
                    }.accessibilityHint("切换是否包含不计收支的收入")
                    summaryCard("结余", summary?.balanceMinor)
                    summaryCard("手续费", summary?.fee)
                    summaryCard("优惠", summary?.discount)
                    summaryCard("退款", summary?.refund)
                    summaryCard("退款收入", summary?.refundIncome)
                    summaryCard("退款入账", summary?.refundTransfer)
                    summaryCard("转账", summary?.transfer)
                    summaryCard("待报销", summary?.pendingReimbursement)
                    summaryCard("已报销", summary?.reimbursed)
                    summaryCard("报销入账", summary?.reimbursementIncome)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.vertical, 5)
            }.scrollIndicators(.hidden)
        }
    }

    private func summaryCard(_ title: String, _ minor: Int64?, color: Color? = nil, switchable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title)
                if switchable { Image(systemName: "arrow.left.arrow.right").accessibilityHidden(true) }
            }.font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
            Text(minor.map { moneyDisplay.amount($0) } ?? "超出范围")
                .font(.subheadline.bold()).monospacedDigit().foregroundStyle(color ?? theme.text)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minWidth: 104, alignment: .leading)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 4, y: 1)
        .accessibilityElement(children: .combine)
    }
}

private struct LedgerSearchFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var draft: LedgerSearchFilter
    @State private var amountChoice: AmountChoice
    @State private var minimum: String
    @State private var maximum: String
    @State private var error: String?
    let document: LedgerDocument
    let showsHidden: Bool
    let apply: (LedgerSearchFilter) -> Void

    private static let times: [LedgerSearchTime] = [.all, .week, .month, .previousMonth, .quarter, .year, .previousYear, .custom]
    private enum AmountChoice: String, CaseIterable {
        case all = "全部", underTen = "10 以下", tenToHundred = "10–100"
        case hundredToThousand = "100–1 千", thousandToTenThousand = "1 千–1 万"
        case tenToHundredThousand = "1 万–10 万", aboveHundredThousand = "10 万以上", custom = "自定义"

        var bounds: (Int64?, Int64?) {
            switch self {
            case .all, .custom: (nil, nil)
            case .underTen: (nil, 1_000)
            case .tenToHundred: (1_000, 10_000)
            case .hundredToThousand: (10_000, 100_000)
            case .thousandToTenThousand: (100_000, 1_000_000)
            case .tenToHundredThousand: (1_000_000, 10_000_000)
            case .aboveHundredThousand: (10_000_000, nil)
            }
        }
    }

    init(filter: LedgerSearchFilter, document: LedgerDocument, showsHidden: Bool,
         apply: @escaping (LedgerSearchFilter) -> Void) {
        _draft = State(initialValue: filter)
        _minimum = State(initialValue: filter.minimumMinor.map(Money.inputString) ?? "")
        _maximum = State(initialValue: filter.maximumMinor.map(Money.inputString) ?? "")
        _amountChoice = State(initialValue: AmountChoice.allCases.first {
            $0 != .custom && $0.bounds.0 == filter.minimumMinor && $0.bounds.1 == filter.maximumMinor
        } ?? .custom)
        self.document = document
        self.showsHidden = showsHidden
        self.apply = apply
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section("时间") {
                    Picker("期间", selection: $draft.time) {
                        ForEach(Self.times, id: \.self) { time in
                            Text(time == .year ? "本年" : time.rawValue).tag(time)
                        }
                    }
                    .padding(.vertical, 4)
                    if draft.time == .custom {
                        DatePicker("起始日期", selection: Binding(get: { draft.start ?? firstDate },
                                                                set: { draft.start = $0 }), displayedComponents: .date)
                            .padding(.vertical, 4)
                        DatePicker("结束日期", selection: Binding(get: { draft.end ?? today },
                                                                set: { draft.end = $0 }), displayedComponents: .date)
                            .padding(.vertical, 4)
                    }
                }
                Section("金额（CNY）") {
                    Picker("金额区间", selection: $amountChoice) {
                        ForEach(AmountChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .padding(.vertical, 4)
                    if amountChoice == .custom {
                        TextField("最小金额", text: $minimum).keyboardType(.decimalPad).padding(.vertical, 4)
                        TextField("最大金额", text: $maximum).keyboardType(.decimalPad).padding(.vertical, 4)
                    }
                }
                Section("标签") {
                    Picker("匹配方式", selection: $draft.matchesAllTags) {
                        Text("任一匹配").tag(false)
                        Text("全部匹配").tag(true)
                    }
                    .padding(.vertical, 4)
                    ForEach(document.tags.filter { $0.isArchived != true }) { tag in
                        option(tag.name, subtitle: bookName(tag.bookID), isOn: member(tag.id, in: $draft.tagIDs))
                    }
                }
                scope
                if let error { Text(error).foregroundStyle(theme.expense) }
                Section {
                    Button("重置全部筛选", action: reset)
                        .frame(minHeight: 44)
                        .disabled(!hasFilters)
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle("筛选账单").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .secondaryAction) {
                    Button("重置", action: reset).disabled(!hasFilters)
                }
                ToolbarItem(placement: .confirmationAction) { Button("应用", action: submit) }
            }
        }.tint(theme.accentText)
    }

    private var scope: some View {
        Section("账本、账户与类型") {
            Picker("类型", selection: $draft.kinds) {
                Text("全部").tag(Set<EntryKind>())
                ForEach([EntryKind.expense, .income, .transfer]) { Text($0.title).tag(Set([$0])) }
                if draft.kinds.count > 1 || draft.kinds == [.refund] {
                    Text(draft.kinds == [.refund] ? "退款" : "多种类型").tag(draft.kinds)
                }
            }
            .padding(.vertical, 4)
            DisclosureGroup("账本 · \(draft.bookIDs.count) 项") {
                ForEach(document.books.filter { !$0.isArchived }) { book in
                    option(book.name, subtitle: book.currencyCode, isOn: member(book.id, in: $draft.bookIDs))
                }
            }
            .padding(.vertical, 4)
            DisclosureGroup("账户 · \(draft.accountIDs.count) 项") {
                ForEach(document.accounts.filter { !$0.isArchived && (showsHidden || !$0.isHidden) }) { account in
                    option(account.name, subtitle: bookName(account.bookID), isOn: member(account.id, in: $draft.accountIDs))
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func bookName(_ id: UUID?) -> String? {
        document.books.first { $0.id == id }?.name
    }

    private func option(_ name: String, subtitle: String?, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(theme.muted) }
            }
        }
        .toggleStyle(StatisticsCheckmarkStyle())
    }

    private var hasFilters: Bool {
        var filters = draft
        filters.query = ""
        filters.sort = .standard
        filters.minimumMinor = nil
        filters.maximumMinor = nil
        if filters.time != .custom {
            filters.start = nil
            filters.end = nil
        }
        return amountChoice != .all || filters != LedgerSearchFilter()
    }

    private func reset() {
        draft = LedgerSearchFilter(query: draft.query, sort: draft.sort)
        amountChoice = .all
        minimum = ""
        maximum = ""
        error = nil
    }

    private var today: Date { Date() }
    private var firstDate: Date { min(today, document.entries.map(\.accountingDate).min() ?? today) }

    private func member(_ id: UUID, in ids: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(get: { ids.wrappedValue.contains(id) }, set: { enabled in
            if enabled { ids.wrappedValue.insert(id) } else { ids.wrappedValue.remove(id) }
        })
    }

    private func submit() {
        var updated = draft
        if updated.time == .custom {
            updated.start = updated.start ?? firstDate
            updated.end = updated.end ?? today
        } else {
            updated.start = nil
            updated.end = nil
        }
        if amountChoice == .custom {
            let minText = minimum.trimmingCharacters(in: .whitespacesAndNewlines)
            let maxText = maximum.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.minimumMinor = Money.parseMinorUnits(minText)
            updated.maximumMinor = Money.parseMinorUnits(maxText)
            guard minText.isEmpty || updated.minimumMinor != nil, maxText.isEmpty || updated.maximumMinor != nil else {
                error = "请输入有效的非负金额，最多两位小数。"
                return
            }
        } else {
            (updated.minimumMinor, updated.maximumMinor) = amountChoice.bounds
        }
        if let message = updated.validationMessage {
            error = message
            return
        }
        apply(updated)
        dismiss()
    }
}

struct LedgerBillRow: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dynamicTypeSize) private var dynamicType
    let entry: LedgerEntry
    var showDate = false

    private var store: LedgerStore { controller.store }
    private var accountText: String {
        if entry.kind == .transfer {
            let source = entry.fromAccountID.map { store.accountName($0) } ?? "外部账户"
            let destination = entry.toAccountID.map { store.accountName($0) } ?? "外部账户"
            return source + " → " + destination
        }
        if entry.isSplitGroupMember { return "组合付款 · " + store.accountName(entry.accountID) }
        return store.accountName(entry.accountID)
    }

    var body: some View {
        let category = entry.bookID.flatMap { store.categories(in: $0).first { $0.id == entry.categoryID } }
        let shade = category.map { ledgerCategoryTint($0.colorHex, dark: theme.dark) } ?? theme.accentText
        HStack(spacing: 12) {
            LedgerCategoryGlyph(category: category, fallback: entry.kind == .transfer ? "arrow.left.arrow.right" : "tag.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(shade).frame(width: 38, height: 38)
                .background(shade.opacity(theme.dark ? 0.22 : 0.12), in: Circle())
            if dynamicType.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    labels(category)
                    amounts(alignment: .leading)
                }
            } else {
                labels(category)
                Spacer(minLength: 2)
                amounts(alignment: .trailing)
            }
        }
        .padding(.vertical, 6)
        .foregroundStyle(theme.text)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func labels(_ category: LedgerCategory?) -> some View {
        let preferences = store.recordPreferencesSnapshot
        let categoryStyle = LedgerCategoryDisplayStyle.resolve(from: preferences.categoryDisplayStyle)
        let isVoucher = entry.kind == .refund || !entry.claimSourceIDs.isEmpty || entry.reimbursementAdjustmentReceiptID != nil
        let title = isVoucher ? store.entryTitle(entry, categoryStyle: categoryStyle)
            : !entry.note.isEmpty ? entry.note
            : entry.kind == .transfer ? entry.kind.title : store.entryTitle(entry, categoryStyle: categoryStyle)
        let subtitle = !entry.note.isEmpty && entry.kind != .transfer && !isVoucher
            ? store.formattedCategoryName(for: category, fallbackName: entry.category, in: entry.bookID, style: categoryStyle)
            : ""
        let showsBillImages = preferences.showsBillImages == true
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
                if showsBillImages && !entry.attachmentPaths.isEmpty {
                    Image(systemName: "paperclip").font(.caption2).foregroundStyle(theme.muted)
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(theme.muted).lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
            }
            if let plan = store.installmentDisplayContext(for: entry) {
                Text("\(plan.planName) · 第 \(plan.sequence)/\(plan.termCount) 期")
                    .font(.caption2).foregroundStyle(theme.muted)
            }
            if isVoucher && !entry.note.isEmpty { Text(entry.note).font(.caption2).foregroundStyle(theme.muted) }
            if entry.isReimbursable { Text(claimStatus(entry)).font(.caption2).foregroundStyle(theme.accentText) }
            if showDate { Text(entry.accountingDate, format: .dateTime.year().month().day()).font(.caption2).foregroundStyle(theme.muted) }
        }
    }

    private func amounts(alignment: HorizontalAlignment) -> some View {
        let sign = entry.isReimbursable || entry.isReimbursementReceipt ? "" : entry.kind == .expense ? "−" : [.income, .refund].contains(entry.kind) ? "+" : ""
        let adjustment = expenseAfterRefunds
        let amount = adjustment.map(Money.display) ?? LedgerCurrency.displayEntryAmount(entry)
        return VStack(alignment: alignment, spacing: 3) {
            if adjustment != nil {
                Text(LedgerCurrency.displayEntryAmount(entry)).strikethrough().font(.caption2).foregroundStyle(theme.muted)
            }
            Text(moneyDisplay.direction(sign, amount: amount))
                .font(.subheadline.bold()).monospacedDigit().foregroundStyle(theme.billAmountColor(for: entry.kind))
                .lineLimit(dynamicType.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
            Group {
                if let leg = entry.foreignTransfer, leg.destinationCurrencyCode != entry.currencyCode {
                    Text("→ " + LedgerCurrency.display(leg.destinationAmountMinor, code: leg.destinationCurrencyCode))
                } else if adjustment == nil, let conversion = LedgerCurrency.displayConversion(entry, to: "CNY") {
                    Text("≈ " + Money.display(conversion.amountMinor))
                }
            }.font(.caption2).monospacedDigit().foregroundStyle(theme.muted)
            Text(accountText).font(.caption).foregroundStyle(theme.muted)
                .lineLimit(1).truncationMode(.tail)
        }
    }

    private var expenseAfterRefunds: Int64? {
        let entries = entry.bookID == store.activeBookID && !showDate ? store.overviewEntries : store.searchDocument.entries
        guard let cash = LedgerCategoryContribution.expense(entry, in: entries),
              cash.refunded > 0 || cash.discount > 0 else { return nil }
        return cash.amount
    }
}

struct LedgerBillDetail: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dismiss) private var dismiss
    let entryID: UUID
    let bookID: UUID?
    @State private var editor: LedgerRecordPresentation?
    @State private var installmentEditor: LedgerEntry?
    @State private var templateEntry: LedgerEntry?
    @State private var deletion: DeletionConfirmation?
    @State private var error: String?
    @State private var preview: PreviewAttachment?
    @State private var showShareHub = false

    private struct PreviewAttachment: Identifiable { let id: String }
    private struct DeletionConfirmation {
        let entry: LedgerEntry
        let selection: LedgerSearchBatchSelection
        let refundCount: Int
        let members: [LedgerEntry]
    }

    private func confirmDeletion(of entry: LedgerEntry) {
        let store = controller.store
        let identity = LedgerSearchEntryIdentity(entry)
        guard controller.canWrite(bookID: identity.bookID),
              let snapshot = LedgerSearchBatchSelection(identities: [identity], activeBookID: store.activeBookID,
                                                        entries: store.entries, includesRelated: true) else {
            error = "账单或关联凭证已变化，请重新打开。"
            return
        }
        let refundCount = store.entries.filter { $0.kind == .refund && $0.sourceExpenseID == entry.id && $0.bookID == entry.bookID }.count
        deletion = DeletionConfirmation(entry: entry, selection: snapshot, refundCount: refundCount, members: store.splitMembers(of: entry))
    }

    private func delete(_ confirmation: DeletionConfirmation, entireGroup: Bool = false) {
        let store = controller.store
        let identity = LedgerSearchEntryIdentity(confirmation.entry)
        guard controller.canWrite(bookID: identity.bookID),
              confirmation.selection.writeIDs(visibleSelection: [identity], activeBookID: store.activeBookID,
                                              entries: store.entries) == [identity.entryID] else {
            error = "账单或关联凭证已变化，请重新核对后再删除。"
            return
        }
        if confirmation.entry.isSplitGroupMember {
            guard confirmation.members == store.splitMembers(of: confirmation.entry) else { error = "组合付款已变化，请重新核对。"; return }
            error = store.deleteSplitPayment(confirming: confirmation.entry, entireGroup: entireGroup)
            if error == nil { dismiss() }
            return
        }
        store.pendingDeleteID = identity.entryID
        store.deletePendingEntry()
        if entry == nil { dismiss() } else { error = store.storageMessage ?? "删除未完成。" }
    }

    private var entry: LedgerEntry? {
        guard bookID == controller.store.activeBookID else { return nil }
        return LedgerSearchEntryIdentity(bookID: bookID, entryID: entryID).resolveUnique(in: controller.store.entries)
    }
    private func allowsStandardChanges(_ entry: LedgerEntry) -> Bool {
        !entry.isInstallmentOwned && !entry.isRecurringOwned && entry.claimSourceIDs.isEmpty && entry.reimbursementAdjustmentReceiptID == nil
    }

    private func allowsTemplate(_ entry: LedgerEntry) -> Bool {
        let store = controller.store
        if entry.isSplitGroupMember { return controller.canWrite(bookID: entry.bookID) && store.recordPreferencesSnapshot.templateShortcutsEnabled != false }
        guard let bookID = entry.bookID, controller.canWrite(bookID: bookID),
              store.recordPreferencesSnapshot.templateShortcutsEnabled ?? true,
              !entry.isReimbursable || entry.reimbursementAmountMinor == 0,
              !(entry.kind == .expense && store.entries.contains {
                  $0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id)
              }) else { return false }
        var snapshot = entry
        snapshot.attachmentPaths = []
        snapshot.location = nil
        snapshot.reimbursementAmountMinor = 0
        snapshot.reimbursementStatus = snapshot.isReimbursable ? .pending : .none
        return store.templateSnapshotIsRestorable(snapshot, in: bookID, requireVisibleAccounts: false)
    }

    private var categoryStyle: LedgerCategoryDisplayStyle {
        .resolve(from: controller.store.recordPreferencesSnapshot.categoryDisplayStyle)
    }

    private func hero(_ entry: LedgerEntry) -> some View {
        let category = controller.store.categories.first { $0.id == entry.categoryID }
        let tint = category.map { ledgerCategoryTint($0.colorHex, dark: theme.dark) } ?? theme.accentText
        let amountColor = theme.billAmountColor(for: entry.kind)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LedgerCategoryGlyph(category: category, fallback: entry.kind == .transfer ? "arrow.left.arrow.right" : "tag.fill")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(theme.dark ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(controller.store.entryTitle(entry, categoryStyle: categoryStyle)).font(.headline).foregroundStyle(theme.text)
                Spacer(minLength: 0)
                Text(entry.kind.title)
                    .font(.caption.weight(.semibold)).foregroundStyle(amountColor)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(amountColor.opacity(theme.dark ? 0.22 : 0.12), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }
            Text(moneyDisplay.entryAmount(entry))
                .ledgerHero(34).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(amountColor)
        }
        .padding(.vertical, 6)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let entry {
                    List {
                        Section {
                            hero(entry)
                            if let plan = controller.store.installmentDisplayContext(for: entry) {
                                if let planID = entry.installmentPlanID, let owner = entry.bookID {
                                    NavigationLink {
                                        InstallmentDetailView(bookID: owner, planID: planID)
                                    } label: { row("消费分期", plan.planName) }
                                } else { row("消费分期", plan.planName) }
                                row("期次", "第 \(plan.sequence) / \(plan.termCount) 期 · " + (plan.component == .interest ? "利息" : "本金"))
                            } else if let planID = entry.recurringPlanID {
                                NavigationLink {
                                    RecurringDetailView(planID: planID)
                                } label: {
                                    row("周期记账", controller.store.currentRecurringPlans.first { $0.id == planID }?.name ?? "周期账单")
                                }
                            }
                            row("日期", entry.accountingDate.formatted(date: .abbreviated, time: .shortened))
                            row("账本", controller.store.activeBook?.name ?? "—")
                            if entry.kind == .transfer {
                                row("转出账户", entry.fromAccountID.map { controller.store.accountName($0) } ?? "外部账户")
                                row("转入账户", entry.toAccountID.map { controller.store.accountName($0) } ?? "外部账户")
                                if let leg = entry.foreignTransfer { row("实际到账", moneyDisplay.currency(leg.destinationAmountMinor, code: leg.destinationCurrencyCode)) }
                            } else { row("账户", controller.store.accountName(entry.accountID)) }
                            if let loanID = entry.relatedLoanAccountID {
                                row("关联合同", controller.store.accountName(loanID))
                            }
                            if entry.categoryID != nil || !entry.category.isEmpty {
                                let category = controller.store.categories.first { $0.id == entry.categoryID }
                                row("分类", controller.store.formattedCategoryName(for: category, fallbackName: entry.category,
                                                                             in: entry.bookID, style: categoryStyle))
                            }
                            if entry.currencyCode != "CNY" {
                                row("折合人民币", moneyDisplay.amount(entry.amountMinor))
                                if let rate = entry.exchangeRate { row("入账汇率", rate) }
                            }
                            if entry.feeMinor != 0 { row("手续费", moneyDisplay.entryFee(entry)) }
                            if entry.discountMinor != 0 { row("优惠", moneyDisplay.entryDiscount(entry)) }
                            if !entry.note.isEmpty { row("备注", entry.note) }
                            if !entry.tagIDs.isEmpty {
                                row("标签", controller.store.tags.filter { entry.tagIDs.contains($0.id) }.map(\.name).joined(separator: "、"))
                            }
                        }.listRowBackground(theme.card)
                        let paths = controller.store.splitMembers(of: entry).first?.attachmentPaths ?? entry.attachmentPaths
                        if !paths.isEmpty {
                            Section("图片附件") {
                                HStack {
                                    ForEach(paths, id: \.self) { path in
                                        Button { preview = .init(id: path) } label: {
                                            LedgerPhotoPreview(storage: controller.store.imageStorage, selection: .existing(path))
                                                .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
                                        }.buttonStyle(.plain).accessibilityLabel("预览图片")
                                    }
                                }
                            }.listRowBackground(theme.card)
                        }
                        RelatedTransactionSections(entry: entry).listRowBackground(theme.card)
                        ReimbursementDetailSection(entry: entry).listRowBackground(theme.card)
                        if allowsStandardChanges(entry) {
                            Section {
                                if controller.store.canDuplicate(entry) && controller.canWrite(bookID: entry.bookID) {
                                    Button("再来一笔", systemImage: "doc.on.doc") {
                                        controller.presentDuplicate(entry, presentation: &editor, error: &error)
                                    }
                                }
                                if allowsTemplate(entry) {
                                    Button("存为模板", systemImage: "rectangle.on.rectangle") { templateEntry = entry }
                                }
                                Button(entry.kind == .refund ? "撤销本笔退款" : "删除账单", role: .destructive) { confirmDeletion(of: entry) }
                                    .foregroundStyle(theme.destructive)
                            }.listRowBackground(theme.card)
                        }
                        if let error { Text(error).foregroundStyle(theme.expense).listRowBackground(theme.card) }
                    }.scrollContentBackground(.hidden)
                } else { ContentUnavailableView("账单已移除", systemImage: "doc") }
            }.background(theme.background)
            .navigationTitle("账单详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if let entry {
                    ToolbarItem(placement: .primaryAction) {
                        HStack(spacing: 12) {
                            Button { showShareHub = true } label: {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("分享或导出账单")
                            if controller.store.canEditInstallmentOwnerMetadata(for: entry) {
                                Button("账单属性") { installmentEditor = entry }
                            } else if entry.kind != .balanceAdjustment, entry.kind != .refund, allowsStandardChanges(entry) {
                                Button(entry.isSplitGroupMember ? "编辑整组" : "编辑") {
                                    editor = LedgerRecordPresentation(draft: controller.store.makeDraft(kind: entry.kind, editing: entryID))
                                }
                            }
                        }
                    }
                }
            }
        }.tint(theme.accentText)
        .confirmationDialog(deletion?.entry.kind == .refund ? "撤销本笔退款？" : "删除这笔账单？",
                            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                            titleVisibility: .visible, presenting: deletion) { confirmation in
            if confirmation.entry.isSplitGroupMember {
                Button("删除整组", role: .destructive) { delete(confirmation, entireGroup: true) }
            }
            Button(confirmation.entry.isSplitGroupMember ? "仅删此笔" : confirmation.entry.kind == .refund ? "撤销本笔退款" : "删除账单", role: .destructive) {
                delete(confirmation)
            }
            Button("取消", role: .cancel) {}
        } message: { confirmation in
            if let group = controller.store.splitSummary(for: confirmation.entry) {
                Text(group.summary + "。有退款或报销凭证的子单须先撤销凭证。")
            } else if confirmation.entry.kind == .expense, confirmation.refundCount > 0 {
                Text("关联的 \(confirmation.refundCount) 笔退款也将一并删除。")
            }
        }
        .fullScreenCover(item: $editor) { QuickRecordSheet(presentation: $0) }
        .sheet(item: $installmentEditor) { InstallmentBillMetadataSheet(entry: $0) }
        .sheet(item: $templateEntry) { SaveAsTemplateSheet(entry: $0) }
        .sheet(isPresented: $showShareHub) {
            if let entry {
                LedgerShareHubView(entry: entry)
            }
        }
        .sheet(item: $preview) { item in
            NavigationStack {
                LedgerPhotoPreview(storage: controller.store.imageStorage, selection: .existing(item.id))
                    .padding().navigationTitle("图片附件").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { preview = nil } } }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).multilineTextAlignment(.trailing).textSelection(.enabled) }
    }
}

struct LedgerPhotoPreview: View {
    let storage: LedgerImageStorage
    let selection: LedgerImageSelection
    @State private var bitmap: CGImage?
    @State private var attempted = false

    var body: some View {
        Group {
            if let bitmap { Image(decorative: bitmap, scale: 1).resizable().scaledToFit() }
            else if attempted { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
            else { ProgressView() }
        }
        .task(id: selection.id) {
            let image = await Task.detached(priority: .utility) { [storage, selection] in storage.thumbnailCGImage(selection) }.value
            guard !Task.isCancelled else { return }
            bitmap = image
            attempted = true
        }
    }
}

private struct InstallmentBillMetadataSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    let entry: LedgerEntry
    @State private var reimbursable: Bool
    @State private var excludeTotals: Bool
    @State private var excludeBudget: Bool
    @State private var tags: Set<UUID>
    @State private var error: String?

    init(entry: LedgerEntry) {
        self.entry = entry
        _reimbursable = State(initialValue: entry.isReimbursable)
        _excludeTotals = State(initialValue: entry.excludeFromIncomeExpense)
        _excludeBudget = State(initialValue: entry.excludeFromBudget)
        _tags = State(initialValue: Set(entry.tagIDs))
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section(entry.isInstallmentInterest ? "分期利息" : "分期本金") {
                    Toggle("不计收支", isOn: $excludeTotals)
                    Toggle("不计预算", isOn: $excludeBudget)
                    if !entry.isInstallmentInterest { Toggle("待报销", isOn: $reimbursable) }
                }
                if !entry.isInstallmentInterest, let bookID = entry.bookID {
                    Section("标签") {
                        ForEach(controller.store.tags(in: bookID).filter { $0.isArchived != true || tags.contains($0.id) }) { tag in
                            Toggle(tag.name, isOn: Binding(get: { tags.contains(tag.id) }, set: { selected in
                                if selected { tags.insert(tag.id) } else { tags.remove(tag.id) }
                            }))
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .navigationTitle("账单属性").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        error = controller.store.updateInstallmentEntryMetadata(confirming: entry,
                            reimbursable: reimbursable, excludeFromIncomeExpense: excludeTotals,
                            excludeFromBudget: excludeBudget, tagIDs: tags)
                        if error == nil { dismiss() }
                    }.disabled(!controller.canWrite(bookID: entry.bookID))
                }
            }
        }
    }
}
