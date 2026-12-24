import ApolloCostCore
import SwiftUI

struct RelatedTransactionSections: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let entry: LedgerEntry
    @State private var refundSource: LedgerEntry?
    @State private var selectedRow: TransactionRow?
    @State private var cancellation: RefundGroup?
    @State private var error: String?

    private struct RefundGroup: Identifiable {
        let source: LedgerEntry
        let receipts: [LedgerEntry]
        var id: UUID { source.id }
    }

    private var store: LedgerStore { controller.store }
    private var refunds: [LedgerEntry] {
        store.entries.filter { $0.kind == .refund && $0.sourceExpenseID == entry.id && $0.bookID == entry.bookID }
            .sorted {
                if $0.date != $1.date { return $0.date > $1.date }
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    var body: some View {
        Group {
            if let group = store.splitSummary(for: entry) {
                Section("组合付款 · \(group.members.count) 户") {
                    Text(group.summary).font(.subheadline).monospacedDigit()
                    ForEach(group.members) { member in
                        Button { selectedRow = .init(entry: member) } label: {
                            Text(store.splitLineDescription(member)).font(.caption)
                        }.disabled(member.id == entry.id)
                    }
                }.listRowBackground(theme.card)
            }
            if entry.kind == .transfer {
                let rows = TransactionRow.transferComponents(entry)
                if !rows.isEmpty {
                    Section("转账附加项") {
                        ForEach(rows) { row in
                            Button { selectedRow = row } label: { LabeledContent(row.side.title, value: row.displayAmount) }
                        }
                    }.listRowBackground(theme.card)
                }
            }
            if store.canRecordRefund(for: entry) {
                let refunds = self.refunds
                if refunds.isEmpty {
                    Section {
                        Button { refundSource = entry } label: {
                            Label("登记退款", systemImage: "arrowshape.turn.up.backward")
                        }.foregroundStyle(theme.accentText)
                    }.listRowBackground(theme.card)
                } else {
                    Section("退款") {
                        LabeledContent("实付", value: moneyDisplay.amount(entry.expensePaidMinor))
                        LabeledContent("已退", value: moneyDisplay.amount(store.refundedMinor(for: entry.id)))
                        LabeledContent("退款后净额", value: moneyDisplay.amount(store.remainingRefundMinor(for: entry.id)))
                        let excess = LedgerRefundIncome.portions(for: entry, in: store.entries, includesExcluded: true)
                            .reduce(Decimal(0)) { $0 + Decimal($1.amount) }
                        if excess > 0 { LabeledContent("超退收入", value: moneyDisplay.aggregateAmount(excess)) }
                        Button("再次退款") { refundSource = entry }
                        ForEach(refunds) { refund in
                            Button { selectedRow = .init(entry: refund) } label: {
                                VStack(alignment: .leading) {
                                    LabeledContent("退款凭证", value: moneyDisplay.entryAmount(refund))
                                    Text(refund.date, format: .dateTime.year().month().day()).font(.caption).foregroundStyle(theme.muted)
                                }
                            }
                        }
                        Button("撤销全部退款", role: .destructive) { cancellation = RefundGroup(source: entry, receipts: refunds) }
                            .foregroundStyle(theme.destructive)
                    }.listRowBackground(theme.card)
                }
            }
            if entry.kind == .refund {
                Section("退款明细") {
                    if let fx = entry.crossCurrencyRefund {
                        LabeledContent("退款原额", value: moneyDisplay.currency(fx.sourceMinor, code: fx.sourceCurrency))
                        LabeledContent("原消费币种折算", value: moneyDisplay.currency(fx.roundedTargetMinor, code: fx.targetCurrency))
                    } else if let fx = entry.importedRefundFX {
                        LabeledContent("退款原额", value: moneyDisplay.currency(fx.sourceAmountMinor, code: fx.sourceCurrencyCode))
                    }
                    if let posting = entry.thirdCurrencyRefundPosting {
                        LabeledContent("账户实际到账", value: moneyDisplay.currency(posting.roundedAccountMinor, code: posting.accountCurrency))
                    }
                    if let expense = store.entries.first(where: { $0.kind == .expense && $0.id == entry.sourceExpenseID && $0.bookID == entry.bookID }) {
                        Button("查看原支出") { selectedRow = .init(entry: expense) }
                    }
                    if let excess = LedgerSearchEngine.refundIncomeAmount(entry, document: store.searchDocument) {
                        Button { selectedRow = .init(entry: entry, side: .excess, excess: excess) } label: {
                            LabeledContent("退款收入", value: moneyDisplay.amount(excess, directionRequested: "+"))
                        }
                    }
                }.listRowBackground(theme.card)
            }
            if let error { Text(error).foregroundStyle(theme.expense).listRowBackground(theme.card) }
        }
        .sheet(item: $selectedRow) { TransactionDestination(row: $0) }
        .sheet(item: $refundSource) { RefundSheet(source: $0) }
        .confirmationDialog("撤销这笔支出的全部退款？", isPresented: Binding(get: { cancellation != nil }, set: { if !$0 { cancellation = nil } }),
                            titleVisibility: .visible, presenting: cancellation) { group in
            Button("撤销 \(group.receipts.count) 笔退款", role: .destructive) {
                guard controller.canWrite(bookID: group.source.bookID), store.entries.contains(group.source),
                      refunds == group.receipts else { error = "关联退款已变化，请重新核对。"; return }
                error = store.cancelReplicaRefunds(expenseID: group.source.id)
            }
        } message: { _ in Text("关联的退款凭证和超额收入会一并移除，账户余额会重新计算。") }
    }
}

struct RefundSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let source: LedgerEntry
    @State private var amount = ""
    @State private var code: String
    @State private var accountID: UUID?
    @State private var date: Date
    @State private var note = ""
    @State private var error: String?

    init(source: LedgerEntry) {
        self.source = source
        _code = State(initialValue: source.currencyCode)
        _accountID = State(initialValue: source.accountID)
        _date = State(initialValue: max(source.date, Date()))
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section("原支出") {
                    LabeledContent(source.note.isEmpty ? source.category : source.note, value: moneyDisplay.entryAmount(source))
                    LabeledContent("尚未退回 · CNY", value: moneyDisplay.amount(controller.store.remainingRefundMinor(for: source.id)))
                }
                Section("本次退款") {
                    let suggestedFull = controller.store.suggestedFullRefundMinor(for: source.id, currencyCode: code)
                    LabeledContent("退款金额") {
                        HStack(spacing: 8) {
                            TextField("0.00", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            if let suggestedFull, suggestedFull > 0 {
                                Button("填全额") { amount = Money.inputString(suggestedFull) }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .accessibilityLabel("填入剩余可退全额")
                            }
                        }
                    }
                    Picker("退款币种", selection: $code) {
                        ForEach(LedgerCurrency.codes, id: \.self) { Text($0).tag($0) }
                    }
                    AccountChoice(title: "到账账户", accounts: controller.store.selectableAccounts(in: source.bookID), selection: $accountID)
                    DatePicker("退款日期", selection: $date, in: Calendar.current.startOfDay(for: source.date)...)
                    TextField("备注", text: $note)
                    if let impact = controller.store.refundImpact(for: source, amountText: amount, currencyCode: code,
                                                                  accountID: accountID, date: date) {
                        Text(impact).font(.footnote).foregroundStyle(theme.accentText)
                    }
                }
                if let error { Text(error).foregroundStyle(theme.expense) }
            }.navigationTitle("登记退款").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("入账", action: save) }
            }
        }.tint(theme.accentText)
    }

    private func save() {
        guard controller.canWrite(bookID: source.bookID) else { error = "账本已切换或只读，请重新打开。"; return }
        guard let accountID else { error = "请选择退款到账账户。"; return }
        error = controller.store.recordRefund(confirming: source, amountText: amount, currencyCode: code,
                                              accountID: accountID, date: date, note: note)
        if error == nil { dismiss() }
    }
}
