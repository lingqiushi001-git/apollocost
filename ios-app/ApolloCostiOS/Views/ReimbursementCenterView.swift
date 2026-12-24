import ApolloCostCore
import SwiftUI

struct ReimbursementPendingMetric: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @State private var showsCenter = false

    var body: some View {
        let store = controller.store
        let period = store.periodRules.monthInterval(containing: controller.month)
        let pending = store.activeBookID.flatMap { bookID in
            period.flatMap {
                LedgerReimbursementDisplayOptions(pendingAllDates: store.pendingReimbursementAllDates)
                    .statisticsPending(document: store.searchDocument, scope: LedgerSearchFilter(bookIDs: [bookID]),
                                       period: $0, showsHidden: store.showsHiddenAccountsAndBills)
            }
        }
        Button { showsCenter = true } label: {
            HStack {
                Label(store.pendingReimbursementAllDates ? "全部待报销" : "本期待报销", systemImage: "doc.text")
                Spacer()
                Text(pending.map { moneyDisplay.amount($0) } ?? "—").fontWeight(.semibold).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(theme.accentText)
        .sheet(isPresented: $showsCenter) { ReimbursementCenterView() }
    }
}

private struct ClaimEditorRequest: Identifiable {
    let id = UUID()
    let bookID: UUID
    let selection: LedgerStore.ReimbursementSelection
    var receipt: LedgerEntry?
}

struct ReimbursementCenterView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let statisticsScope: LedgerSearchFilter?
    let pendingIdentities: Set<LedgerSearchEntryIdentity>?

    init(statisticsScope: LedgerSearchFilter? = nil, pendingIdentities: Set<LedgerSearchEntryIdentity>? = nil) {
        self.statisticsScope = statisticsScope
        self.pendingIdentities = pendingIdentities
        _allBooks = State(initialValue: statisticsScope != nil)
    }

    @State private var openingBook: UUID?
    @State private var allBooks = false
    @State private var completed = false
    @State private var query = ""
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var editor: ClaimEditorRequest?
    @State private var revocation: ClaimEditorRequest?
    @State private var error: String?

    private var store: LedgerStore { controller.store }
    private var canWrite: Bool {
        controller.canWrite(bookID: openingBook)
    }

    var body: some View {
        let document = store.searchDocument
        let categoryStyle = LedgerCategoryDisplayStyle.resolve(from: store.recordPreferencesSnapshot.categoryDisplayStyle)
        let bookIDs = allBooks ? (statisticsScope ?? LedgerSearchFilter()).scopedBookIDs(in: document) : Set([openingBook].compactMap { $0 })
        let rows = LedgerReimbursementDisplayOptions.managementRows(in: document, bookIDs: bookIDs,
            completed: completed, query: query, showsHidden: store.showsHiddenAccountsAndBills, includesArchivedBooks: allBooks)
            .filter { !allBooks || completed || pendingIdentities?.contains($0.claimIdentity) != false }
        let summaryTotal = LedgerReimbursementDisplayOptions.managementTotalMinor(for: rows, completed: completed, in: document.entries)
        return NavigationStack {
            List {
                Section {
                    StatisticsChoicePicker(title: "报销状态", selection: $completed, choices: [false, true]) {
                        $0 ? "已报销" : "待报销"
                    }
                    if statisticsScope != nil || document.books.count > 1 {
                        Picker("账本范围", selection: $allBooks) {
                            Text("当前账本").tag(false)
                            Text(statisticsScope == nil ? "全部账本" : "统计范围").tag(true)
                        }
                    }
                    LabeledContent(completed ? "已报销合计（\(rows.count) 笔）" : "待报销合计（\(rows.count) 笔）",
                                   value: summaryTotal.map { moneyDisplay.amount($0) } ?? "—")
                        .monospacedDigit()
                }.listRowBackground(theme.card)
                Section {
                    if rows.isEmpty {
                        ContentUnavailableView(completed ? "暂无已报销账单" : "暂无待报销账单",
                                               systemImage: "doc.text.magnifyingglass",
                                               description: Text(query.isEmpty ? "可在支出账单中设置待报销。" : "试试其他分类、备注或金额。"))
                    } else {
                        ForEach(rows, id: \.claimIdentity) { row in
                            if selecting, canWrite, row.bookID == openingBook, !row.isInstallmentOwned, !row.isRecurringOwned {
                                Button {
                                    if !selected.insert(row.id).inserted { selected.remove(row.id) }
                                } label: {
                                    HStack {
                                        Image(systemName: selected.contains(row.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(theme.accentText)
                                        managementLabel(row, document: document, categoryStyle: categoryStyle)
                                    }
                                }.buttonStyle(.plain).accessibilityAddTraits(selected.contains(row.id) ? .isSelected : [])
                            } else {
                                NavigationLink {
                                    ClaimRecordView(identity: row.claimIdentity, openingBook: openingBook, onSwitch: { openingBook = $0 })
                                } label: { managementLabel(row, document: document, categoryStyle: categoryStyle) }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(completed ? "已结算支出" : "待结算支出")
                        Spacer()
                        if selecting {
                            let ids = Set(rows.filter { $0.bookID == openingBook && !$0.isInstallmentOwned && !$0.isRecurringOwned }.map(\.id))
                            Button(selected == ids ? "清除选择" : "全选本账本") { selected = selected == ids ? [] : ids }
                        }
                    }
                }.listRowBackground(theme.card)
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden).background(theme.background)
            .searchable(text: $query, prompt: "分类、备注或金额")
            .navigationTitle("报销管理").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? "完成" : "选择") {
                        selecting.toggle()
                        selected = []
                    }.disabled(!canWrite || rows.isEmpty && !selecting)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    Button {
                        guard canWrite, let openingBook,
                              let selection = store.captureReimbursementSelection(expenseIDs: selected, completed: completed)
                        else { error = "所选账单已变化，请重新选择。"; return }
                        let request = ClaimEditorRequest(bookID: openingBook, selection: selection)
                        if completed { revocation = request } else { editor = request }
                    } label: {
                        Text(completed ? "撤销报销（\(selected.count)）" : "登记实收（\(selected.count)）")
                            .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(completed ? theme.destructive : theme.accent)
                    .disabled(selected.isEmpty || !canWrite)
                    .padding(.horizontal).padding(.vertical, 4).background(.regularMaterial)
                }
            }
        }
        .tint(theme.accentText)
        .onAppear { if openingBook == nil { openingBook = store.activeBookID } }
        .onChange(of: completed) { resetSelection() }
        .onChange(of: allBooks) { resetSelection() }
        .onChange(of: query) { selected = [] }
        .onChange(of: store.activeBookID) { resetSelection(); editor = nil; revocation = nil }
        .sheet(item: $editor) { request in ClaimEditor(request: request) { resetSelection() } }
        .claimRevocation($revocation, error: $error) { resetSelection() }
        .claimError($error)
    }

    private func managementLabel(_ row: LedgerEntry, document: LedgerDocument, categoryStyle: LedgerCategoryDisplayStyle) -> some View {
        let amount = completed ? row.reimbursementAmountMinor :
            LedgerReimbursementDisplayOptions.remaining(row, entries: document.entries)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.note.isEmpty ? row.claimCategory(in: document, style: categoryStyle) : row.note).lineLimit(2)
                if row.isSplitGroupMember {
                    Text("组合付款 · " + store.accountName(row.accountID)).font(.caption).foregroundStyle(theme.accentText)
                }
                Text(row.date, format: .dateTime.year().month().day()).font(.caption).foregroundStyle(theme.muted)
                if allBooks {
                    Text((document.books.first { $0.id == row.bookID }?.name ?? "账本") +
                         (row.bookID == openingBook && canWrite ? "" : " · 只读"))
                        .font(.caption).foregroundStyle(theme.muted)
                }
            }
            Spacer()
            Text(moneyDisplay.amount(amount)).monospacedDigit().font(.subheadline.weight(.semibold))
        }.foregroundStyle(theme.text).frame(minHeight: 44)
    }

    private func resetSelection() { selecting = false; selected = [] }
}

private extension LedgerEntry {
    var claimIdentity: LedgerSearchEntryIdentity { LedgerSearchEntryIdentity(self) }

    func claimCategory(in document: LedgerDocument, style: LedgerCategoryDisplayStyle) -> String {
        LedgerCategoryDisplayStyle.format(
            category: document.categories.first { $0.id == categoryID },
            fallbackName: category, categories: document.categories, style: style
        )
    }
}

struct ReimbursementDetailSection: View {
    @Environment(\.ledgerTheme) private var theme
    @EnvironmentObject private var controller: AppLedgerController
    let entry: LedgerEntry
    @State private var error: String?

    var body: some View {
        let store = controller.store
        let canToggle = store.canTogglePendingReimbursement(for: entry)
        let hasDetails = entry.isReimbursable || entry.isReimbursementReceipt || entry.isReimbursementAdjustment
        if canToggle || hasDetails {
            Section("报销") {
                if canToggle {
                    let remaining = store.remainingReimbursementMinor(for: entry.id)
                    Toggle("待报销", isOn: Binding(get: { entry.isReimbursable }, set: {
                        error = store.setPendingReimbursement($0, confirming: entry, expectedRemainingMinor: remaining)
                    }))
                }
                if hasDetails {
                    NavigationLink {
                        ClaimRecordView(identity: entry.claimIdentity, openingBook: entry.bookID)
                    } label: {
                        LabeledContent(entry.isReimbursementReceipt || entry.isReimbursementAdjustment ? "查看报销凭证" : "报销详情") {
                            Text(claimStatus(entry))
                        }
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(theme.expense) }
            }.listRowBackground(theme.card)
        }
    }
}

func claimStatus(_ entry: LedgerEntry) -> String {
    if entry.isReimbursementReceipt { return "已入账" }
    if entry.isReimbursementAdjustment { return "差额" }
    switch entry.reimbursementStatus {
    case .pending: return "待报销"
    case .partial: return "部分报销"
    case .completed: return "已报销"
    case .closed: return "已结案"
    case .refunded: return "已退款"
    case .none: return "—"
    }
}

private struct ClaimRecordView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let identity: LedgerSearchEntryIdentity
    let openingBook: UUID?
    var onSwitch: ((UUID) -> Void)? = nil
    @State private var switchedBook: UUID?
    @State private var editor: ClaimEditorRequest?
    @State private var revocation: ClaimEditorRequest?
    @State private var error: String?

    private var store: LedgerStore { controller.store }
    private var canWrite: Bool {
        (switchedBook ?? openingBook) == identity.bookID && controller.canWrite(bookID: identity.bookID)
    }
    var body: some View {
        let document = store.searchDocument
        let rows = document.entries.filter { $0.bookID == identity.bookID }
        let categoryStyle = LedgerCategoryDisplayStyle.resolve(from: store.recordPreferencesSnapshot.categoryDisplayStyle)
        List {
            if let row = identity.resolveUnique(in: rows) {
                Section {
                    claimHeader(row, document: document, categoryStyle: categoryStyle)
                    LabeledContent("状态", value: claimStatus(row))
                    LabeledContent("账本", value: document.books.first { $0.id == row.bookID }?.name ?? "—")
                    LabeledContent("账户", value: document.accounts.first { $0.id == row.accountID }?.name ?? "未选择账户")
                    LabeledContent("时间", value: row.date.formatted(date: .abbreviated, time: .shortened))
                    if !row.note.isEmpty { LabeledContent("备注", value: row.note) }
                    if !canWrite {
                        let archived = document.books.first { $0.id == row.bookID }?.isArchived == true
                        Label(archived ? "账本已归档，仅可查看" : "当前仅可查看", systemImage: "lock")
                    }
                }.listRowBackground(theme.card)
                if row.isReimbursementReceipt {
                    receiptContents(row, rows: rows, document: document, categoryStyle: categoryStyle)
                } else if row.isReimbursementAdjustment {
                    if let receipt = rows.first(where: { $0.id == row.reimbursementAdjustmentReceiptID }) {
                        receiptLink(receipt).listRowBackground(theme.card)
                    }
                } else {
                    let receipts = rows.filter { $0.claimSourceIDs.contains(row.id) }
                    if [.pending, .partial].contains(row.reimbursementStatus) {
                        Section {
                            LabeledContent("剩余待报销", value: moneyDisplay.amount(LedgerReimbursementDisplayOptions.remaining(row, entries: rows)))
                            if row.isInstallmentOwned || row.isRecurringOwned { Text("计划生成的账单仅供查看。").foregroundStyle(theme.muted) }
                            else if canWrite { Button("登记报销") { open([row.id], completed: false) } }
                            else if let book = document.books.first(where: { $0.id == row.bookID && !$0.isArchived }),
                                    !controller.isViewingRestoredCopy {
                                Button("切换到「\(book.name)」并处理") {
                                    guard !controller.isViewingRestoredCopy,
                                          let snapshot = store.switchToPendingReimbursement(row),
                                          controller.canWrite(bookID: book.id) else {
                                        error = "账本或待报销账单已变化，请重新打开。"
                                        return
                                    }
                                    switchedBook = book.id
                                    onSwitch?(book.id)
                                    editor = ClaimEditorRequest(bookID: book.id, selection: snapshot)
                                }
                            }
                        }.listRowBackground(theme.card)
                    }
                    if !receipts.isEmpty {
                        Section("报销凭证") { ForEach(receipts) { receiptLink($0) } }.listRowBackground(theme.card)
                    }
                    if canWrite, row.isSettledReimbursement {
                        Section {
                            Button("撤销报销", role: .destructive) { open([row.id], completed: true) }
                                .foregroundStyle(theme.destructive)
                        }.listRowBackground(theme.card)
                    }
                }
            } else { ContentUnavailableView("账单已移除", systemImage: "doc").listRowBackground(theme.card) }
        }
        .environment(\.defaultMinListRowHeight, 48)
        .listSectionSpacing(16)
        .scrollContentBackground(.hidden).background(theme.background)
        .navigationTitle("报销详情").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { ClaimEditor(request: $0) {} }
        .claimRevocation($revocation, error: $error) {}
        .claimError($error)
    }

    private func claimHeader(_ row: LedgerEntry, document: LedgerDocument, categoryStyle: LedgerCategoryDisplayStyle) -> some View {
        let category = document.categories.first { $0.id == row.categoryID }
        let special = row.isReimbursementReceipt || row.isReimbursementAdjustment
        let tint = special ? theme.accentText : category.map { ledgerCategoryTint($0.colorHex, dark: theme.dark) } ?? theme.expense
        let title = row.isReimbursementReceipt ? "实收" : row.isReimbursementAdjustment ? "报销差额" :
            row.claimCategory(in: document, style: categoryStyle)
        return HStack(spacing: 12) {
            Group {
                if special {
                    Image(systemName: row.isReimbursementReceipt ? "arrow.uturn.backward.circle" : "arrow.left.arrow.right.circle")
                } else {
                    LedgerCategoryGlyph(category: category)
                }
            }
            .font(.title3).foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .background(tint.opacity(theme.dark ? 0.22 : 0.12), in: Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(theme.muted)
                Text(moneyDisplay.amount(row.amountMinor)).ledgerHero(34)
                    .foregroundStyle(theme.billAmountColor(for: row.kind))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
    }

    @ViewBuilder private func receiptContents(_ row: LedgerEntry, rows: [LedgerEntry], document: LedgerDocument,
                                              categoryStyle: LedgerCategoryDisplayStyle) -> some View {
        let sources = rows.filter { row.claimSourceIDs.contains($0.id) }.sorted { $0.date < $1.date }
        Section("实收分摊 · \(sources.count) 笔支出") {
            ForEach(sources) { source in
                VStack(alignment: .leading) {
                    LabeledContent(source.note.isEmpty ? source.claimCategory(in: document, style: categoryStyle) : source.note,
                                   value: moneyDisplay.amount(row.claimAmount(for: source.id)))
                    Text(source.date, format: .dateTime.year().month().day().hour().minute())
                        .font(.caption).foregroundStyle(theme.muted)
                }
            }
        }.listRowBackground(theme.card)
        let adjustments = rows.filter { $0.reimbursementAdjustmentReceiptID == row.id }
        if !adjustments.isEmpty {
            Section("统计差额") {
                ForEach(adjustments) { diff in
                    LabeledContent(diff.kind == .expense ? "差额支出" : "超额收入",
                                   value: moneyDisplay.amount(diff.amountMinor)).foregroundStyle(theme.billAmountColor(for: diff.kind))
                }
            }.listRowBackground(theme.card)
        }
        if canWrite && rows.contains(where: { $0.reimbursementAllocationSnapshot?.priorReceiptIDs.contains(row.id) == true }) {
            Text("请先撤销后续收款，再处理这张凭证。").foregroundStyle(theme.muted).listRowBackground(theme.card)
        } else if canWrite {
            Section {
                Button("修改报销凭证") { open(row.claimSourceIDs, completed: true, receipt: row) }
                Button(row.isGroupedReimbursementReceipt ? "撤销整组报销" : "撤销报销", role: .destructive) {
                    open(row.claimSourceIDs, completed: true)
                }
                .foregroundStyle(theme.destructive)
            }.listRowBackground(theme.card)
        }
    }

    private func receiptLink(_ receipt: LedgerEntry) -> some View {
        NavigationLink {
            ClaimRecordView(identity: receipt.claimIdentity, openingBook: openingBook)
        } label: { LabeledContent("报销入账", value: moneyDisplay.amount(receipt.amountMinor)) }
    }

    private func open(_ ids: Set<UUID>, completed: Bool, receipt: LedgerEntry? = nil) {
        guard canWrite, let openingBook = switchedBook ?? openingBook, let snapshot = store.captureReimbursementSelection(expenseIDs: ids, completed: completed)
        else { error = "账本或报销状态已变化，请重新打开。"; return }
        let request = ClaimEditorRequest(bookID: openingBook, selection: snapshot, receipt: receipt)
        if completed && receipt == nil { revocation = request } else { editor = request }
    }
}

private struct ClaimEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let request: ClaimEditorRequest
    let onSaved: () -> Void
    @State private var amount: String
    @State private var date: Date
    @State private var account: UUID?
    @State private var note: String
    @State private var policy: ReimbursementRemainderPolicy?
    @State private var error: String?

    init(request: ClaimEditorRequest, onSaved: @escaping () -> Void) {
        self.request = request
        self.onSaved = onSaved
        _amount = State(initialValue: (request.receipt?.amountMinor ?? request.selection.pendingTotalMinor).map(Money.inputString) ?? "")
        _date = State(initialValue: request.receipt?.date ?? .now)
        _account = State(initialValue: request.receipt?.accountID)
        _note = State(initialValue: request.receipt?.note ?? "")
    }

    private var store: LedgerStore { controller.store }
    private var sources: [LedgerEntry] { store.entries.filter { request.selection.expenseIDs.contains($0.id) && $0.bookID == request.bookID } }
    private var isSingle: Bool { request.selection.expenseIDs.count == 1 }
    private var isUnderpaid: Bool {
        guard request.receipt == nil, let amount = Money.parseMinorUnits(amount), amount > 0,
              let total = request.selection.pendingTotalMinor else { return false }
        return amount < total
    }
    private var canSplit: Bool {
        guard isSingle, let row = sources.first else { return false }
        return row.currencyCode == "CNY" && row.originalAmountMinor == nil
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("到账信息") {
                    if let total = request.selection.pendingTotalMinor {
                        LabeledContent("应报销合计", value: moneyDisplay.amount(total))
                    }
                    LabeledContent("人民币实收") {
                        TextField("0.00", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .monospacedDigit().accessibilityLabel("实收金额")
                    }
                    Picker("入账账户", selection: $account) {
                        Text("不选择账户").tag(nil as UUID?)
                        ForEach(store.reimbursementReceiptAccounts) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    if account == nil {
                        Text("仅记录收款，不改变账户余额。").font(.footnote).foregroundStyle(theme.muted)
                    }
                    DatePicker("报销时间", selection: $date)
                    if isSingle || request.receipt != nil { TextField("报销备注", text: $note, axis: .vertical) }
                }.listRowBackground(theme.card)
                if isUnderpaid && isSingle {
                    Section("差额处理") {
                        if canSplit {
                            Picker("处理方式", selection: $policy) {
                                Text("请选择").tag(nil as ReimbursementRemainderPolicy?)
                                Text("留在待报销").tag(Optional(ReimbursementRemainderPolicy.keepPending))
                                Text("直接结案").tag(Optional(ReimbursementRemainderPolicy.closeRemainder))
                            }
                        }
                        Text(!canSplit ? "外币只能直接结案，差额计入支出。"
                             : policy == .keepPending ? "保留原支出，余款可继续报销。"
                             : policy == .closeRemainder ? "原支出将结案，差额计入支出。" : "选择差额留待下次报销，或计入本次支出。")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }.listRowBackground(theme.card)
                } else if !isSingle || request.receipt != nil {
                    allocationSection
                }
                if let error { Section { Text(error).foregroundStyle(theme.expense) }.listRowBackground(theme.card) }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden).background(theme.background)
            .navigationTitle(request.receipt != nil ? "修改报销凭证" : isSingle ? "登记报销" : "批量报销")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(isUnderpaid && canSplit && policy == nil)
                }
            }
        }.tint(theme.accentText)
    }
    private var allocationSection: some View {
        Section(request.receipt == nil ? "本次分摊规则" : "沿用原凭证规则") {
            let receipt = request.receipt
            let rule = receipt.map { $0.reimbursementAllocationSnapshot?.policy ?? .init() } ?? request.selection.policy
            Text(rule.ruleDescription).font(.subheadline.weight(.medium))
            if let receipt {
                LabeledContent("原实收", value: moneyDisplay.amount(receipt.amountMinor))
            } else {
                Text("所选支出一并结案，差额计入收支。").font(.footnote).foregroundStyle(theme.muted)
            }
            if let preview = store.previewReimbursementAllocations(selection: request.selection, amountText: amount, editing: receipt) {
                let document = store.searchDocument
                let categoryStyle = LedgerCategoryDisplayStyle.resolve(from: store.recordPreferencesSnapshot.categoryDisplayStyle)
                ForEach(preview) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent(item.source.note.isEmpty ? item.source.claimCategory(in: document, style: categoryStyle) : item.source.note,
                                       value: "待报 " + moneyDisplay.amount(item.eligibleMinor))
                        Text(item.source.date, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption).foregroundStyle(theme.muted)
                        Text(item.comparisonText(original: receipt)).font(.footnote).monospacedDigit()
                    }
                }
            } else {
                Text("请核对金额，或关闭后重新打开以刷新预览。").font(.footnote).foregroundStyle(theme.expense)
            }
        }.listRowBackground(theme.card)
    }

    private func save() {
        let ids = request.selection.expenseIDs
        guard controller.canWrite(bookID: request.bookID),
              request.selection == store.captureReimbursementSelection(expenseIDs: ids, completed: request.selection.completed)
        else { error = "报销规则或关联账单已变化，请关闭后刷新预览。"; return }
        if let receipt = request.receipt {
            guard store.previewReimbursementAllocations(selection: request.selection, amountText: amount, editing: receipt) != nil else {
                error = "无法还原本次分摊，请核对实收或先撤销后续收款。"
                return
            }
            error = store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: amount, accountID: account,
                                                           date: date, note: note, expectedSelection: request.selection)
        } else {
            error = store.registerReimbursement(confirming: request.selection, amountText: amount, accountID: account,
                                                date: date, note: note,
                                                remainderPolicy: canSplit ? policy ?? .closeRemainder : .closeRemainder)
        }
        if error == nil { onSaved(); dismiss() }
    }
}

private struct ClaimRevocation: ViewModifier {
    @EnvironmentObject private var controller: AppLedgerController
    @Binding var request: ClaimEditorRequest?
    @Binding var error: String?
    let onSaved: () -> Void
    func body(content: Content) -> some View {
        content.confirmationDialog("撤销选中的报销？", isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }),
                                   titleVisibility: .visible, presenting: request) { item in
            Button("撤销报销", role: .destructive) {
                let store = controller.store
                guard controller.canWrite(bookID: item.bookID) else { error = "账本已切换。"; return }
                error = store.cancelReplicaReimbursement(expenseIDs: item.selection.expenseIDs, expectedSelection: item.selection)
                if error == nil { onSaved() }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("撤销最近一次收款和对应差额，恢复本次核销前的待报余额。") }
    }
}

private extension View {
    func claimRevocation(_ request: Binding<ClaimEditorRequest?>, error: Binding<String?>, onSaved: @escaping () -> Void) -> some View {
        modifier(ClaimRevocation(request: request, error: error, onSaved: onSaved))
    }
    func claimError(_ error: Binding<String?>) -> some View {
        alert("无法完成操作", isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error.wrappedValue ?? "") }
    }
}
