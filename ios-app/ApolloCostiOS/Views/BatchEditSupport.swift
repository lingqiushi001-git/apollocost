@_spi(RecordEditing) import ApolloCostCore
import SwiftUI
import UIKit

struct BatchSelectableRow: View {
    @Binding var selection: Set<LedgerSearchEntryIdentity>?
    let row: TransactionRow
    let selectable: Set<LedgerSearchEntryIdentity>
    var showDate = false
    var onLongPressEnterBatch: (() -> Void)? = nil
    let open: () -> Void

    private var identity: LedgerSearchEntryIdentity { .init(row.entry) }
    private var canSelect: Bool { row.side == .record && selectable.contains(identity) }
    private var isSelected: Bool { canSelect && selection?.contains(identity) == true }

    var body: some View {
        let base = Button {
            if let selected = selection {
                guard canSelect else { return }
                selection = isSelected ? selected.subtracting([identity]) : selected.union([identity])
            } else {
                open()
            }
        } label: {
            HStack(spacing: 8) {
                if selection != nil {
                    Image(systemName: canSelect ? (isSelected ? "checkmark.circle.fill" : "circle") : "minus.circle")
                        .foregroundStyle(canSelect ? Color.accentColor : Color.secondary)
                        .frame(width: 22).accessibilityHidden(true)
                }
                TransactionLine(row: row, showDate: showDate)
            }
        }
        .buttonStyle(.plain)
        .disabled(selection != nil && !canSelect)
        .accessibilityAddTraits(isSelected ? .isSelected : [])

        if selection == nil, canSelect, let onLongPressEnterBatch {
            base
                .onLongPressGesture(minimumDuration: 0.45) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onLongPressEnterBatch()
                }
                .accessibilityAction(named: "批量编辑") {
                    onLongPressEnterBatch()
                }
        } else {
            base
        }
    }
}

struct BatchEditSupport: ViewModifier {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Binding var selection: Set<LedgerSearchEntryIdentity>?
    let selectable: Set<LedgerSearchEntryIdentity>

    @State private var edit: Confirmation?
    @State private var deletion: Confirmation?
    @State private var error: String?

    private struct Confirmation: Identifiable {
        let id = UUID()
        let action: BatchEditAction?
        let bookID: UUID
        let entries: [LedgerEntry]
        let snapshot: LedgerSearchBatchSelection
    }

    private var store: LedgerStore { controller.store }
    private var selected: Set<LedgerSearchEntryIdentity> { (selection ?? []).intersection(selectable) }

    static func selectableIdentities(in rows: [TransactionRow], activeBookID: UUID?) -> Set<LedgerSearchEntryIdentity> {
        guard let activeBookID else { return [] }
        let candidates = rows.compactMap { row -> LedgerSearchResultRow? in
            let entry = row.entry
            guard row.side == .record, entry.bookID == activeBookID,
                  EntryKind.recordableCases.contains(entry.kind),
                  !entry.isRecurringOwned, !entry.isInstallmentOwned,
                  !entry.isReimbursementReceipt, !entry.isReimbursementAdjustment,
                  entry.relatedLoanAccountID == nil else { return nil }
            return LedgerSearchResultRow(entry: entry)
        }
        return LedgerReimbursementDisplayOptions.batchSelectableIdentities(in: candidates)
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selection != nil { toolbar }
            }
            .onChange(of: selectable) {
                if selection != nil { selection = selected }
            }
            .onChange(of: store.activeBookID) {
                selection = nil
            }
            .sheet(item: $edit) { confirmation in
                if let action = confirmation.action {
                    BatchEditForm(action: action, bookID: confirmation.bookID, entries: confirmation.entries) { write in
                        commit(confirmation, write: write)
                    }
                }
            }
            .confirmationDialog("永久删除所选账单？", isPresented: Binding(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), titleVisibility: .visible, presenting: deletion) { confirmation in
                Button("删除 \(confirmation.snapshot.count) 笔账单", role: .destructive) {
                    error = commit(confirmation, write: store.batchDeleteRecords)
                }
                Button("取消", role: .cancel) {}
            } message: { confirmation in
                Text("共选中 \(confirmation.snapshot.count) 笔账单。删除后无法恢复。有关联退款或报销的账单须逐笔处理。")
            }
            .alert("批量操作", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("已选 \(selected.count) 笔").font(.subheadline.bold())
                    if selected.isEmpty && selectable.isEmpty {
                        Text("当前账本没有可选账单").font(.footnote).foregroundStyle(theme.muted)
                    } else {
                        Text(netTotal).font(.footnote).monospacedDigit().foregroundStyle(theme.muted)
                    }
                }
                Spacer()
                Button("退出") { selection = nil }.frame(minHeight: 44)
                    .accessibilityLabel("退出批量编辑")
            }
            ViewThatFits(in: .horizontal) {
                HStack { selectionActions; Spacer(minLength: 8); writeActions }
                VStack(alignment: .leading, spacing: 0) {
                    HStack { selectionActions }
                    HStack { writeActions }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        .tint(theme.accentText)
    }

    private var selectionActions: some View {
        Group {
            Button("全选") { selection = selectable }.disabled(selectable.isEmpty || selected == selectable)
                .accessibilityLabel("全选可见的当前账本账单")
            Button("清空") { selection = [] }.disabled(selected.isEmpty)
                .accessibilityLabel("清空批量选择")
        }
        .frame(minHeight: 44)
        .buttonStyle(.borderless)
    }

    private var writeActions: some View {
        Group {
            Menu("批量改写") {
                ForEach(BatchEditAction.allCases) { action in
                    Button(action.rawValue) { edit = prepare(action) }
                }
            }
            Button("删除", role: .destructive) { deletion = prepare(nil) }
                .foregroundStyle(selected.isEmpty ? theme.muted : theme.destructive)
        }
        .frame(minHeight: 44)
        .buttonStyle(.borderless)
        .disabled(selected.isEmpty)
    }

    private var netTotal: String {
        let document = store.searchDocument
        let entries = document.entries.filter { selected.contains(LedgerSearchEntryIdentity($0)) }
        guard let net = LedgerSearchEngine.summary(entries, document: document)?.balanceMinor else {
            return "净收支超出支持范围"
        }
        return "净收支 " + Money.display(net)
    }

    private func prepare(_ action: BatchEditAction?) -> Confirmation? {
        guard let bookID = store.activeBookID, controller.canWrite(bookID: bookID), !selected.isEmpty else {
            error = "请先选择当前可写账本的账单。"
            return nil
        }
        if let message = store.confirmCurrentLedgerRevision() {
            error = "账本已变化，无法确认所选账单。\n" + message
            return nil
        }
        let entries = store.searchDocument.entries
        guard let snapshot = LedgerSearchBatchSelection(identities: selected, activeBookID: bookID,
                                                        entries: entries, includesRelated: true) else {
            error = "所选账单或关联凭证不完整，请刷新后重新选择。"
            return nil
        }
        return Confirmation(action: action, bookID: bookID,
                            entries: entries.filter { selected.contains(LedgerSearchEntryIdentity($0)) },
                            snapshot: snapshot)
    }

    private func commit(_ confirmation: Confirmation, write: (Set<UUID>) -> String?) -> String? {
        guard controller.canWrite(bookID: confirmation.bookID),
              let ids = confirmation.snapshot.writeIDs(visibleSelection: selected, activeBookID: store.activeBookID,
                                                       entries: store.searchDocument.entries) else {
            return "所选账单或关联退款、报销凭证已变化。请关闭面板并重新选择。"
        }
        if let message = store.confirmCurrentLedgerRevision() {
            return "账本已在其他会话中变化，本次操作未保存。\n" + message
        }
        // Store writes check the disk revision again under the ledger lock.
        if let message = write(ids) { return message }
        selection = nil
        if confirmation.action == .book { error = store.committedBookSelectionWarning }
        return nil
    }
}

private enum BatchEditAction: String, CaseIterable, Identifiable {
    case account = "账户", book = "账本", category = "分类", note = "备注"
    case date = "时间", tags = "标签", currency = "货币", flags = "标记"
    var id: Self { self }
}

private struct BatchEditForm: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let action: BatchEditAction
    let bookID: UUID
    let entries: [LedgerEntry]
    let commit: ((Set<UUID>) -> String?) -> String?

    @State private var target: UUID?
    @State private var note = ""
    @State private var date = Date()
    @State private var tagMode = TagMode.add
    @State private var tagIDs: Set<UUID> = []
    @State private var currency = "CNY"
    @State private var rate = ""
    @State private var excludeBudget = false
    @State private var excludeTotals = false
    @State private var pendingReimbursement = false
    @State private var error: String?

    private enum TagMode: String, CaseIterable {
        case add = "添加", replace = "设为", clear = "清空"
    }

    private var store: LedgerStore { controller.store }
    private var tags: [LedgerTag] { store.tags(in: bookID).filter { $0.isArchived != true } }
    private var categories: [LedgerCategory] {
        guard let kind = entries.first?.kind, entries.allSatisfy({ $0.kind == kind }) else { return [] }
        let available = store.categories(in: bookID).filter { $0.kind == kind && $0.isOrdinaryEntryCategory && !$0.isArchived }
        let ids = Set(available.map(\.id))
        return available.filter { $0.parentID.map(ids.contains) ?? true }
    }
    private var accounts: [LedgerAccount] {
        guard let first = entries.first, entries.allSatisfy({
            [.expense, .income].contains($0.kind) && !$0.isSplitGroupMember && $0.currencyCode == first.currencyCode
        }) else { return [] }
        return store.selectableAccounts(in: bookID).filter { $0.currencyCode == first.currencyCode }
    }

    private var ready: Bool {
        switch action {
        case .account, .book, .category: target != nil
        case .tags: tagMode == .clear || !tagIDs.isEmpty
        case .currency: currency == "CNY" || LedgerCurrency.isValidCustomRate(rate, for: currency)
        case .flags: excludeBudget || excludeTotals || pendingReimbursement
        case .note, .date: true
        }
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section("修改 \(entries.count) 笔账单") { fields }
                if let error { Text(error).foregroundStyle(theme.expense) }
            }
            .navigationTitle("批量修改" + action.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        error = commit(write)
                        if error == nil { dismiss() }
                    }.disabled(!ready)
                }
            }
        }
        .tint(theme.accentText)
        .onAppear {
            if let first = entries.first, entries.allSatisfy({ $0.currencyCode == first.currencyCode }) {
                currency = first.currencyCode
            }
            rate = store.cachedCurrencyRate(currency)
        }
        .onChange(of: currency) { rate = store.cachedCurrencyRate(currency) }
    }

    @ViewBuilder private var fields: some View {
        switch action {
        case .account:
            if accounts.isEmpty {
                Text("请选择同币种、单账户的收入或支出。转账和组合付款须逐笔修改账户。")
            } else {
                Picker("目标账户", selection: $target) {
                    Text("请选择").tag(nil as UUID?)
                    ForEach(accounts) { Text($0.name).tag(Optional($0.id)) }
                }
            }
        case .book:
            Picker("目标账本", selection: $target) {
                Text("请选择").tag(nil as UUID?)
                ForEach(store.books.filter { !$0.isArchived && $0.id != bookID }) {
                    Text($0.name).tag(Optional($0.id))
                }
            }
        case .category:
            if categories.isEmpty {
                Text("请选择同一收支类型的账单和可用分类。")
            } else {
                Picker("目标分类", selection: $target) {
                    Text("请选择").tag(nil as UUID?)
                    ForEach(categories) { Text(store.categoryDisplayName(for: $0)).tag(Optional($0.id)) }
                }
            }
        case .note:
            TextField("新备注（留空可清除）", text: $note, axis: .vertical)
        case .date:
            DatePicker("入账时间", selection: $date)
        case .tags:
            Picker("操作", selection: $tagMode) {
                ForEach(TagMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if tagMode == .clear {
                Text("将清空所选账单的全部标签。")
            } else if tags.isEmpty {
                Text("当前账本暂无可用标签。")
            } else {
                ForEach(tags) { tag in
                    Toggle(tag.name, isOn: Binding(get: { tagIDs.contains(tag.id) }, set: { enabled in
                        if enabled { tagIDs.insert(tag.id) } else { tagIDs.remove(tag.id) }
                    }))
                }
            }
        case .currency:
            Picker("币种", selection: $currency) {
                ForEach(LedgerCurrency.codes, id: \.self) { Text($0).tag($0) }
            }
            if currency != "CNY" {
                TextField("1 \(currency) 折合人民币", text: $rate).keyboardType(.decimalPad)
            }
        case .flags:
            Toggle("不计预算", isOn: $excludeBudget)
            Toggle("不计收支", isOn: $excludeTotals)
            if entries.allSatisfy({ $0.kind == .expense }) {
                Toggle("待报销", isOn: $pendingReimbursement)
            }
        }
    }

    private func write(_ ids: Set<UUID>) -> String? {
        switch action {
        case .account:
            return target.map { store.batchUpdateAccount(entryIDs: ids, accountID: $0) } ?? missingTarget
        case .book:
            return target.map { store.batchMoveRecords(entryIDs: ids, to: $0) } ?? missingTarget
        case .category:
            return target.map { store.batchUpdateCategory(entryIDs: ids, categoryID: $0) } ?? missingTarget
        case .note:
            return store.batchUpdateNotes(entryIDs: ids, note: note)
        case .date:
            return store.batchUpdateDate(entryIDs: ids, date: date)
        case .tags:
            if tagMode == .add { return store.batchUpdateTags(entryIDs: ids, tagIDs: tagIDs, adding: true) }
            if let error = store.batchEditError(entryIDs: ids) { return error }
            let replacement = tagMode == .clear ? [] : tagIDs.sorted { $0.uuidString < $1.uuidString }
            guard Set(replacement).isSubset(of: Set(tags.map(\.id))) else { return "可用标签已变化，请重新选择。" }
            // Replace in one Store write, including removal of archived references.
            return store.writeBatchFields(entryIDs: ids) { $0.tagIDs = replacement }
        case .currency:
            if entries.allSatisfy({ $0.currencyCode == currency }) { return store.confirmCurrentLedgerRevision() }
            return store.batchUpdateCurrency(entryIDs: ids, currencyCode: currency, rate: rate)
        case .flags:
            return store.batchMarkRecords(entryIDs: ids, excludeIncomeExpense: excludeTotals,
                                          excludeBudget: excludeBudget, pendingReimbursement: pendingReimbursement)
        }
    }

    private var missingTarget: String { "请选择修改目标。" }
}
