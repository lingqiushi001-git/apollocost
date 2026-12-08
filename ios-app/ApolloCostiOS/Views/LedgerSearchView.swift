import ApolloCostCore
import SwiftUI

struct LedgerSearchView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var kind: EntryKind?
    @State private var period = LedgerSearchTime.all
    @State private var selected: TransactionRow?

    private var results: [TransactionRow] {
        let store = controller.store
        guard let bookID = store.activeBookID else { return [] }
        var filter = LedgerSearchFilter()
        filter.bookIDs = [bookID]
        filter.query = query
        filter.time = period
        filter.kinds = kind.map { [$0] } ?? []
        let document = store.searchDocument
        let visibility = TransactionRow.ReceiptVisibility(store: store)
        let bookEntries = store.entries
        let now = Date()
        let matches = LedgerSearchEngine.resultRows(document, using: filter, asOf: now,
            showsHidden: store.showsHiddenAccountsAndBills, periodRules: store.periodRules)
        var rows: [TransactionRow] = matches.compactMap { match in
            if let excess = match.refundIncomeAmount {
                return TransactionRow(entry: match.entry, side: .excess, excess: excess)
            }
            guard visibility.shows(match.entry, in: bookEntries) else { return nil }
            return TransactionRow(entry: match.entry)
        }
        var transfers = filter
        transfers.kinds = [.transfer]
        transfers.query = ""
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        for entry in LedgerSearchEngine.filter(document, using: transfers, asOf: now,
                showsHidden: store.showsHiddenAccountsAndBills, periodRules: store.periodRules) {
            for component in TransactionRow.transferComponents(entry) {
                let direction: EntryKind = component.side == .fee ? .expense : .income
                guard kind == nil || kind == direction else { continue }
                let fields = [component.side.title, entry.note, store.accountName(component.accountID), component.displayAmount]
                if needle.isEmpty || needle == "全部" || needle == "仅" + direction.title ||
                    fields.contains(where: { $0.localizedCaseInsensitiveContains(needle) }) {
                    rows.append(component)
                }
            }
        }
        return rows.sorted {
            if $0.entry.date != $1.entry.date { return $0.entry.date > $1.entry.date }
            if $0.entry.createdAt != $1.entry.createdAt { return $0.entry.createdAt > $1.entry.createdAt }
            if $0.entry.id != $1.entry.id { return $0.entry.id.uuidString < $1.entry.id.uuidString }
            if $0.side == .record { return $1.side != .record }
            if $1.side == .record { return false }
            return $0.id < $1.id
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    Picker("类型", selection: $kind) {
                        Text("全部类型").tag(nil as EntryKind?)
                        ForEach(EntryKind.recordableCases) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("期间", selection: $period) {
                        ForEach([LedgerSearchTime.all, .month, .previousMonth, .year], id: \.self) {
                            Text($0 == .all ? "全部时间" : $0.rawValue).tag($0)
                        }
                    }
                    Spacer()
                }.padding(.horizontal, 12)
                let matches = results
                if matches.isEmpty {
                    ContentUnavailableView("没有匹配的账单", systemImage: "magnifyingglass", description: Text("试试其他关键词或调整筛选条件。"))
                } else {
                    List(matches) { entry in
                        Button { selected = entry } label: { TransactionLine(row: entry, showDate: true) }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    }.listStyle(.plain)
                }
            }.background(theme.background)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索分类、备注、账户或金额")
                .navigationTitle("搜索账单").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.tint(theme.accentText)
        .sheet(item: $selected) { TransactionDestination(row: $0) }
    }
}

struct LedgerBillRow: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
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
        if !entry.splitLines.isEmpty {
            let names = entry.splitLines.compactMap(\.accountID).map { store.accountName($0) }
            if !names.isEmpty { return names.joined(separator: "、") }
        }
        return store.accountName(entry.accountID)
    }

    var body: some View {
        let category = store.categories.first { $0.id == entry.categoryID }
        let shade = category.map { ledgerSwatch($0.colorHex) } ?? theme.accentText
        HStack(spacing: 10) {
            LedgerCategoryGlyph(category: category, fallback: entry.kind == .transfer ? "arrow.left.arrow.right" : "tag.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(shade).frame(width: 38, height: 38)
                .background(shade.opacity(0.12), in: Circle())
            if dynamicType.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    labels
                    amounts(alignment: .leading)
                }
            } else {
                labels
                Spacer(minLength: 2)
                amounts(alignment: .trailing)
            }
        }
        .padding(.vertical, 4)
        .foregroundStyle(theme.text)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private var labels: some View {
        let isVoucher = entry.kind == .refund || !entry.claimSourceIDs.isEmpty || entry.reimbursementAdjustmentReceiptID != nil
        let title = entry.note.isEmpty || isVoucher ? (entry.kind == .transfer ? store.transferDisplayTitle(entry) : store.entryTitle(entry)) : entry.note
        let accountAndCategory = entry.note.isEmpty || entry.kind == .transfer || entry.category.isEmpty
            ? accountText : accountText + " · " + entry.category
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
                if !entry.attachmentPaths.isEmpty { Image(systemName: "paperclip").font(.caption2).foregroundStyle(theme.muted) }
            }
            Text(accountAndCategory).font(.caption).foregroundStyle(theme.muted).lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
            if let plan = store.installmentDisplayContext(for: entry) {
                Text("\(plan.planName) · 第 \(plan.sequence)/\(plan.termCount) 期")
                    .font(.caption2).foregroundStyle(theme.muted)
            }
            if isVoucher && !entry.note.isEmpty { Text(entry.note).font(.caption2).foregroundStyle(theme.muted) }
            if entry.isReimbursable { Text(claimStatus(entry)).font(.caption2).foregroundStyle(theme.accentText) }
            if showDate { Text(entry.date, format: .dateTime.year().month().day()).font(.caption2).foregroundStyle(theme.muted) }
        }
    }

    private func amounts(alignment: HorizontalAlignment) -> some View {
        let sign = entry.kind == .expense ? "−" : [.income, .refund].contains(entry.kind) ? "+" : ""
        let isAdjusted = entry.kind == .expense && !entry.isReimbursable &&
            (entry.discountMinor > 0 || store.entries.contains { $0.kind == .refund && $0.sourceExpenseID == entry.id })
        let amount = isAdjusted ? Money.display(store.remainingRefundMinor(for: entry.id)) : LedgerCurrency.displayEntryAmount(entry)
        let code = entry.crossCurrencyRefund.flatMap { $0.roundedTargetMinor == 0 ? $0.sourceCurrency : nil } ?? entry.currencyCode
        return VStack(alignment: alignment, spacing: 2) {
            if isAdjusted {
                Text(LedgerCurrency.displayEntryAmount(entry)).strikethrough().font(.caption2).foregroundStyle(theme.muted)
            }
            Text(sign + amount)
                .font(.subheadline.bold()).monospacedDigit().foregroundStyle(theme.color(for: entry.kind))
            HStack(spacing: 3) {
                Text(isAdjusted ? "CNY" : code)
                if !isAdjusted, let conversion = LedgerCurrency.displayConversion(entry, to: "CNY") {
                    Text("≈ " + Money.display(conversion.amountMinor))
                } else if let leg = entry.foreignTransfer, leg.destinationCurrencyCode != code {
                    Text("→ " + LedgerCurrency.display(leg.destinationAmountMinor, code: leg.destinationCurrencyCode))
                }
            }.font(.caption2).monospacedDigit().foregroundStyle(theme.muted)
        }
        .fixedSize(horizontal: !dynamicType.isAccessibilitySize, vertical: false)
    }
}

struct LedgerBillDetail: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let entryID: UUID
    let bookID: UUID?
    @State private var editor: LedgerRecordPresentation?
    @State private var installmentEditor: LedgerEntry?
    @State private var deletion: DeletionConfirmation?
    @State private var error: String?
    @State private var preview: PreviewAttachment?

    private struct PreviewAttachment: Identifiable { let id: String }
    private struct DeletionConfirmation {
        let entry: LedgerEntry
        let selection: LedgerSearchBatchSelection
        let refundCount: Int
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
        deletion = DeletionConfirmation(entry: entry, selection: snapshot, refundCount: refundCount)
    }

    private func delete(_ confirmation: DeletionConfirmation) {
        let store = controller.store
        let identity = LedgerSearchEntryIdentity(confirmation.entry)
        guard controller.canWrite(bookID: identity.bookID),
              confirmation.selection.writeIDs(visibleSelection: [identity], activeBookID: store.activeBookID,
                                              entries: store.entries) == [identity.entryID] else {
            error = "账单或关联凭证已变化，请重新核对后再删除。"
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

    var body: some View {
        NavigationStack {
            Group {
                if let entry {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(controller.store.entryTitle(entry)).font(.headline)
                                Text(LedgerCurrency.displayEntryAmount(entry)).font(.ledgerHero(36)).foregroundStyle(theme.color(for: entry.kind))
                            }.padding(.vertical, 6)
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
                            row("收支类型", entry.kind.title)
                            row("日期", entry.date.formatted(date: .abbreviated, time: .shortened))
                            row("账本", controller.store.activeBook?.name ?? "—")
                            if entry.kind == .transfer {
                                row("转出账户", entry.fromAccountID.map { controller.store.accountName($0) } ?? "外部账户")
                                row("转入账户", entry.toAccountID.map { controller.store.accountName($0) } ?? "外部账户")
                                if let leg = entry.foreignTransfer { row("实际到账", LedgerCurrency.display(leg.destinationAmountMinor, code: leg.destinationCurrencyCode)) }
                            } else if entry.splitLines.isEmpty { row("账户", controller.store.accountName(entry.accountID)) }
                            if let loanID = entry.relatedLoanAccountID {
                                row("关联合同", controller.store.accountName(loanID))
                            }
                            if let category = controller.store.categories.first(where: { $0.id == entry.categoryID }) {
                                row("分类", controller.store.categoryDisplayName(for: category))
                            }
                            if entry.currencyCode != "CNY" {
                                row("折合人民币", Money.display(entry.amountMinor))
                                if let rate = entry.exchangeRate { row("入账汇率", rate) }
                            }
                            if entry.feeMinor != 0 { row("手续费", LedgerCurrency.displayEntryFee(entry)) }
                            if entry.discountMinor != 0 { row("优惠", LedgerCurrency.displayEntryDiscount(entry)) }
                            if !entry.note.isEmpty { row("备注", entry.note) }
                            if !entry.tagIDs.isEmpty {
                                row("标签", controller.store.tags.filter { entry.tagIDs.contains($0.id) }.map(\.name).joined(separator: "、"))
                            }
                        }
                        if !entry.attachmentPaths.isEmpty {
                            Section("图片附件") {
                                HStack {
                                    ForEach(entry.attachmentPaths, id: \.self) { path in
                                        Button { preview = .init(id: path) } label: {
                                            LedgerPhotoPreview(storage: controller.store.imageStorage, selection: .existing(path))
                                                .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
                                        }.buttonStyle(.plain).accessibilityLabel("预览图片")
                                    }
                                }
                            }
                        }
                        RelatedTransactionSections(entry: entry)
                        ReimbursementDetailSection(entry: entry)
                        if allowsStandardChanges(entry) {
                            Section {
                                Button(entry.kind == .refund ? "撤销本笔退款" : "删除账单", role: .destructive) { confirmDeletion(of: entry) }
                            }
                        }
                        if let error { Text(error).foregroundStyle(theme.expense) }
                    }.scrollContentBackground(.hidden)
                } else { ContentUnavailableView("账单已移除", systemImage: "doc") }
            }.background(theme.background)
            .navigationTitle("账单详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if let entry, controller.store.canEditInstallmentOwnerMetadata(for: entry) {
                        Button("账单属性") { installmentEditor = entry }
                    } else if let entry, entry.kind != .balanceAdjustment, entry.kind != .refund, allowsStandardChanges(entry) {
                        Button("编辑") {
                            editor = LedgerRecordPresentation(draft: controller.store.makeDraft(kind: entry.kind, editing: entryID))
                        }
                    }
                }
            }
        }.tint(theme.accentText)
        .confirmationDialog(deletion?.entry.kind == .refund ? "撤销本笔退款？" : "删除这笔账单？",
                            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                            titleVisibility: .visible, presenting: deletion) { confirmation in
            Button(confirmation.entry.kind == .refund ? "撤销本笔退款" : "删除账单", role: .destructive) {
                delete(confirmation)
            }
            Button("取消", role: .cancel) {}
        } message: { confirmation in
            if confirmation.entry.kind == .expense, confirmation.refundCount > 0 {
                Text("关联的 \(confirmation.refundCount) 笔退款也将一并删除。")
            }
        }
        .fullScreenCover(item: $editor) { QuickRecordSheet(presentation: $0) }
        .sheet(item: $installmentEditor) { InstallmentBillMetadataSheet(entry: $0) }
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
