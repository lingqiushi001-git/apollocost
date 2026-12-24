import ApolloCostCore
import SwiftUI

struct TransactionLine: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let row: TransactionRow
    var showDate = false

    var body: some View {
        if row.side == .record {
            LedgerBillRow(entry: row.entry, showDate: showDate)
        } else {
            let color = row.side == .fee ? theme.expense : theme.income
            HStack(spacing: 10) {
                Image(systemName: row.side == .fee ? "minus.circle" : "plus.circle")
                    .foregroundStyle(color).frame(width: 38, height: 38)
                    .background(color.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.side.title).font(.subheadline.weight(.semibold))
                    Text(controller.store.accountName(row.accountID)).font(.caption).foregroundStyle(theme.muted)
                    if showDate { Text(row.entry.accountingDate, format: .dateTime.year().month().day()).font(.caption2) }
                }
                Spacer()
                Text(moneyDisplay.direction(row.side == .fee ? "−" : "+", amount: row.displayAmount))
                    .monospacedDigit().font(.subheadline.bold()).foregroundStyle(color)
            }.frame(minHeight: 60).contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
    }
}

struct TransactionDestination: View {
    let row: TransactionRow
    var body: some View {
        if row.side == .record {
            LedgerBillDetail(entryID: row.entry.id, bookID: row.entry.bookID)
        } else {
            TransactionComponentDetail(row: row)
        }
    }
}

private struct TransactionComponentDetail: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let row: TransactionRow
    @State private var pending: LedgerEntry?
    @State private var error: String?
    @State private var source: LedgerEntry?

    private var current: TransactionRow? {
        let store = controller.store
        guard store.activeBookID == row.entry.bookID,
              let entry = store.entries.first(where: { $0.id == row.entry.id && $0.bookID == row.entry.bookID }) else { return nil }
        if row.side == .excess {
            guard let amount = LedgerRefundIncome.portion(forRefund: entry, in: store.entries, includesExcluded: true)?.amount else { return nil }
            return .init(entry: entry, side: .excess, excess: amount)
        }
        return TransactionRow.transferComponents(entry).first { $0.side == row.side }
    }

    var body: some View {
        NavigationStack {
            if let current {
                LedgerForm {
                    Section {
                        Text((current.side == .excess ? "+" : "") + current.displayAmount).ledgerHero(36).foregroundStyle(current.side == .fee ? theme.expense : theme.income)
                        LabeledContent("账户", value: controller.store.accountName(current.accountID))
                        LabeledContent("日期", value: current.entry.accountingDate.formatted(date: .abbreviated, time: .shortened))
                        if !current.entry.note.isEmpty { LabeledContent("备注", value: current.entry.note) }
                    }
                    Section("关联账单") {
                        Button(current.side == .excess ? "查看退款凭证" : "查看原转账") { source = current.entry }
                        if current.side == .excess, let expense = controller.store.entries.first(where: {
                            $0.id == current.entry.sourceExpenseID && $0.bookID == current.entry.bookID && $0.kind == .expense
                        }) {
                            Button("查看原支出") { source = expense }
                        }
                    }
                    if current.side == .excess {
                        Toggle("退款收入不计收支", isOn: Binding(get: { current.entry.refundIncomeExcluded == true }, set: { excluded in
                            guard writable(current.entry) else { return }
                            error = controller.store.setRefundIncomeExcluded(refundID: current.entry.id, excluded: excluded)
                        }))
                    } else if current.entry.isRecurringOwned {
                        Text("这笔转账由周期计划管理。").foregroundStyle(theme.muted)
                    } else {
                        Button("删除" + row.side.title, role: .destructive) { pending = current.entry }
                            .foregroundStyle(theme.destructive)
                    }
                    if let error { Text(error).foregroundStyle(theme.expense) }
                }.navigationTitle(row.side.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            } else { ContentUnavailableView("账单已变化", systemImage: "doc") }
        }
        .sheet(item: $source) { LedgerBillDetail(entryID: $0.id, bookID: $0.bookID) }
        .confirmationDialog("从原转账移除该项？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { expected in
            Button("删除" + row.side.title, role: .destructive) {
                guard writable(expected) else { return }
                let store = controller.store
                error = row.side == .fee ? store.removeTransferFee(confirming: expected) : store.removeTransferDiscount(confirming: expected)
                if error == nil { dismiss() }
            }
        }
        .tint(theme.accentText)
    }

    private func writable(_ expected: LedgerEntry) -> Bool {
        guard controller.canWrite(bookID: expected.bookID), controller.store.entries.contains(expected) else {
            error = "账单已变化，请重新打开详情。"; return false
        }
        return true
    }
}

/// Selection always refers to a leaf, including when its card is collapsed.
struct PaymentRows<SwipeContent: View>: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    let rows: [TransactionRow]
    let entries: [LedgerEntry]
    @Binding var selection: Set<LedgerSearchEntryIdentity>?
    let selectable: Set<LedgerSearchEntryIdentity>
    var search = false
    var onLongPressEnterBatch: ((LedgerSearchEntryIdentity) -> Void)? = nil
    let open: (TransactionRow) -> Void
    @ViewBuilder let swipeActions: (LedgerEntry) -> SwipeContent
    @State private var expandedSplitGroups: Set<UUID> = []

    var body: some View {
        let groups = LedgerSplitGroup.projections(matching: rows.map(\.entry), in: search ? entries : controller.store.overviewEntries)
        ForEach(rows) { row in
            if let id = row.entry.splitGroupID, let group = groups[id] {
                if row.entry.id == group.members.first?.id {
                    let isExpanded = expandedSplitGroups.contains(id)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if !expandedSplitGroups.insert(id).inserted {
                                expandedSplitGroups.remove(id)
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.entry.category + " · " + (search ? group.hitLabel : "组合付款 \(group.members.count) 户"))
                                    .font(.subheadline.bold())
                                Text(group.summary).font(.caption).monospacedDigit().foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.muted)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(isExpanded ? "收起组合付款明细" : "展开组合付款明细")

                    if isExpanded {
                        ForEach(group.members) { member in
                            VStack(alignment: .leading, spacing: 0) {
                                leaf(.init(entry: member))
                                Text(controller.store.splitLineDescription(member))
                                    .font(.caption2).foregroundStyle(.secondary).padding(.bottom, 6).padding(.leading, 48)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if selection == nil {
                                    swipeActions(member)
                                }
                            }
                        }
                    }
                }
            } else {
                leaf(row)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if selection == nil && row.side == .record {
                            swipeActions(row.entry)
                        }
                    }
            }
        }
    }

    @ViewBuilder private func leaf(_ row: TransactionRow) -> some View {
        let identity = LedgerSearchEntryIdentity(row.entry)
        BatchSelectableRow(
            selection: $selection,
            row: row,
            selectable: selectable,
            showDate: search,
            onLongPressEnterBatch: onLongPressEnterBatch.map { handler in { handler(identity) } }
        ) { open(row) }
        if search, row.entry.bookID != controller.store.activeBookID,
           let name = controller.store.books.first(where: { $0.id == row.entry.bookID })?.name {
            Text(name).font(.caption2).foregroundStyle(.secondary).padding(.leading, 48)
        }
    }
}

extension PaymentRows where SwipeContent == EmptyView {
    init(
        rows: [TransactionRow],
        entries: [LedgerEntry],
        selection: Binding<Set<LedgerSearchEntryIdentity>?>,
        selectable: Set<LedgerSearchEntryIdentity>,
        search: Bool = false,
        onLongPressEnterBatch: ((LedgerSearchEntryIdentity) -> Void)? = nil,
        open: @escaping (TransactionRow) -> Void
    ) {
        self.rows = rows
        self.entries = entries
        self._selection = selection
        self.selectable = selectable
        self.search = search
        self.onLongPressEnterBatch = onLongPressEnterBatch
        self.open = open
        self.swipeActions = { _ in EmptyView() }
    }
}
