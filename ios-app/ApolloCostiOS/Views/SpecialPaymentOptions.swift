import ApolloCostCore
import SwiftUI

struct TransferAdjustmentFields: View {
    @ObservedObject var draft: EntryDraft
    let accounts: [LedgerAccount]

    var body: some View {
        Section("转账附加项") {
            amountField("手续费", $draft.feeText)
            if draft.feeText != "0" && !draft.feeText.isEmpty {
                AccountChoice(title: "扣费账户", accounts: accounts, selection: $draft.feeAccountID)
            }
            amountField("优惠", $draft.discountText)
            if draft.discountText != "0" && !draft.discountText.isEmpty {
                AccountChoice(title: "优惠入账账户", accounts: accounts, selection: $draft.discountAccountID)
            }
        }
    }

    private func amountField(_ label: String, _ value: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField("0.00", text: value).keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing).monospacedDigit()
                .accessibilityLabel(label)
        }
    }
}

struct AccountChoice: View {
    let title: String
    let accounts: [LedgerAccount]
    @Binding var selection: UUID?

    var body: some View {
        Picker(title, selection: $selection) {
            Text("请选择").tag(nil as UUID?)
            ForEach(accounts) { account in
                Text(account.name + " · " + account.currencyCode).tag(Optional(account.id))
            }
        }
    }
}

struct SplitPaymentEditor: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @ObservedObject var draft: EntryDraft
    let bookID: UUID?
    let includesHiddenAccounts: Bool
    let showsCancelButton: Bool
    @State private var lines: [EntrySplitDraft]
    @State private var total: String
    @State private var selected: UUID?
    @State private var combination: Bool
    @State private var query = ""
    @State private var message: String?
    @State private var expandedDiscountLineID: UUID?
    @State private var seededInitialLines = false

    init(
        draft: EntryDraft,
        bookID: UUID? = nil,
        includesHiddenAccounts: Bool = false,
        initialCombination: Bool? = nil,
        showsCancelButton: Bool = false
    ) {
        self.draft = draft
        self.bookID = bookID
        self.includesHiddenAccounts = includesHiddenAccounts
        self.showsCancelButton = showsCancelButton
        _lines = State(initialValue: draft.splitLines)
        let preview = QuickRecordCommit.previewMinor(draft)
        _total = State(initialValue: (preview ?? 0) > 0 ? Money.inputString(preview!) : "")
        _selected = State(initialValue: draft.accountID)
        _combination = State(initialValue: initialCombination ?? draft.isSplitPayment)
        _expandedDiscountLineID = State(initialValue: draft.splitLines.first {
            (Money.parseMinorUnits($0.discountText) ?? 0) > 0
        }?.id)
    }

    private var accounts: [LedgerAccount] {
        ledgerRecordAccountChoices(
            store: controller.store,
            bookID: bookID ?? controller.store.activeBookID,
            selectedID: selected,
            includesHidden: includesHiddenAccounts
        )
        .filter { $0.currencyCode == "CNY" }
    }

    private var activeDiscountLineID: UUID? {
        lines.first(where: { (Money.parseMinorUnits($0.discountText) ?? 0) > 0 })?.id ?? expandedDiscountLineID
    }

    var body: some View {
        LedgerForm {
            Picker("付款方式", selection: $combination) {
                Text("单账户").tag(false)
                Text("组合付款").tag(true)
            }.pickerStyle(.segmented)
            if combination {
                Section("总支出 · CNY") {
                    TextField("留空将按分摊合计自动回填", text: $total).keyboardType(.decimalPad).monospacedDigit()
                }
                Section("分摊明细") {
                    if !lines.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(lines) { line in
                                    Text(controller.store.accountName(line.accountID))
                                        .font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 5)
                                        .foregroundStyle(theme.accentText).background(theme.soft, in: Capsule())
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                    ForEach($lines) { $line in
                        let lineIndex = lines.firstIndex(where: { $0.id == line.id })
                        let remainder = lineIndex.flatMap {
                            LedgerIOSSplitBalanceSummary.remainderForLine(
                                at: $0,
                                totalText: total,
                                lineAmountTexts: lines.map(\.amountText)
                            )
                        }
                        let hasDiscount = (Money.parseMinorUnits(line.discountText) ?? 0) > 0
                        let showsDiscountField = expandedDiscountLineID == line.id || hasDiscount
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Menu {
                                    ForEach(accounts.filter { candidate in !lines.contains { $0.accountID == candidate.id } }) { target in
                                        Button(target.name) { line.accountID = target.id }
                                    }
                                } label: {
                                    Label(controller.store.accountName(line.accountID), systemImage: "arrow.triangle.2.circlepath")
                                        .font(.subheadline.bold())
                                }.accessibilityHint("更换付款账户，保留本笔账单及凭证")
                                Spacer()
                                if let lineIndex, lineIndex > 0 {
                                    Button("上移") { lines.swapAt(lineIndex, lineIndex - 1) }.buttonStyle(.borderless)
                                }
                                Button(role: .destructive) {
                                    if expandedDiscountLineID == line.id { expandedDiscountLineID = nil }
                                    lines.removeAll { $0.id == line.id }
                                } label: { Image(systemName: "minus.circle") }
                                    .foregroundStyle(theme.destructive)
                                    .buttonStyle(.borderless).accessibilityLabel("移除该分摊")
                            }
                            HStack(spacing: 8) {
                                Text("分摊金额")
                                Spacer()
                                if let remainder, Money.parseMinorUnits(line.amountText) != remainder {
                                    Button("填余款") {
                                        line.amountText = Money.inputString(remainder)
                                        message = nil
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .foregroundStyle(theme.accentText)
                                    .background(theme.soft, in: Capsule())
                                }
                                TextField("0.00", text: $line.amountText)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(minWidth: 84, maxWidth: 120)
                            }
                            if showsDiscountField {
                                HStack(spacing: 8) {
                                    LabeledContent("优惠") {
                                        TextField("0.00", text: $line.discountText)
                                            .keyboardType(.decimalPad)
                                            .multilineTextAlignment(.trailing)
                                    }
                                    Button {
                                        line.discountText = ""
                                        if expandedDiscountLineID == line.id { expandedDiscountLineID = nil }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(theme.muted)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("移除该行优惠")
                                }
                            } else if activeDiscountLineID == nil {
                                Button {
                                    expandedDiscountLineID = line.id
                                } label: {
                                    Label("优惠", systemImage: "plus")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .foregroundStyle(theme.accentText)
                                        .background(theme.soft, in: Capsule())
                                }
                                .buttonStyle(.borderless)
                            }
                        }.monospacedDigit()
                    }
                }
                if let impact = controller.store.splitPaymentImpact(lines) {
                    Section("保存后的变化") { Text(impact).font(.subheadline).monospacedDigit() }
                }
                Section("添加付款账户") {
                    TextField("搜索账户", text: $query)
                    ForEach(accounts.filter { candidate in
                        !lines.contains { $0.accountID == candidate.id } &&
                        (query.isEmpty || candidate.name.localizedCaseInsensitiveContains(query))
                    }) { account in
                        Button { lines.append(EntrySplitDraft(accountID: account.id, amountText: "")) } label: {
                            Label(account.name, systemImage: "plus.circle")
                        }
                    }
                }
            } else {
                AccountChoice(title: "付款账户", accounts: accounts, selection: $selected)
            }
            if let message { Text(message).foregroundStyle(theme.expense) }
            Button("应用付款方式", action: apply)
        }
        .environment(\.defaultMinListRowHeight, 48)
        .listSectionSpacing(16)
        .safeAreaInset(edge: .top, spacing: 0) {
            if combination {
                balanceBar
            }
        }
        .navigationTitle("付款方式").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCancelButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .onAppear {
            if draft.pendingAmountOperation != nil {
                if let err = draft.finishAmountCalculation() {
                    message = err
                } else if let minor = Money.parseMinorUnits(draft.amountText), minor > 0 {
                    total = Money.inputString(minor)
                }
            }
            if !seededInitialLines {
                seededInitialLines = true
                if combination { seedLinesIfNeeded() }
            }
        }
        .onChange(of: combination) { _, enabled in
            if enabled { seedLinesIfNeeded() }
        }
    }

    private var balanceBar: some View {
        let summary = LedgerIOSSplitBalanceSummary.evaluate(totalText: total, lineAmountTexts: lines.map(\.amountText))
        let totalLabel: String = summary.totalMinor.map { moneyDisplay.amount($0) }
            ?? (summary.allocatedMinor > 0 ? moneyDisplay.amount(summary.allocatedMinor) + " (自动)" : "未填")
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("总支出").font(.caption2).foregroundStyle(theme.muted)
                    Text(totalLabel).font(.caption.bold()).foregroundStyle(theme.text)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("已分").font(.caption2).foregroundStyle(theme.muted)
                    Text(moneyDisplay.amount(summary.allocatedMinor)).font(.caption.bold()).foregroundStyle(theme.text)
                }
                Spacer()
                balanceBadge(for: summary.status)
            }
            .monospacedDigit()
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            Divider()
        }
    }

    @ViewBuilder
    private func balanceBadge(for status: LedgerIOSSplitBalanceSummary.Status) -> some View {
        switch status {
        case .awaitingInput:
            Text("待输入")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.muted)
        case .autoBackfill:
            Text("自动回填总支出")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(theme.accentText)
                .background(theme.soft, in: Capsule())
        case .balanced:
            Label("已配平", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(theme.income)
                .background(theme.income.opacity(0.14), in: Capsule())
        case .remaining(let remaining):
            Text("待分 \(moneyDisplay.amount(remaining))")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(theme.accentText)
                .background(theme.soft, in: Capsule())
        case .exceeded(let over):
            Text("超出 \(moneyDisplay.amount(over))")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(theme.expense)
                .background(theme.expense.opacity(0.14), in: Capsule())
        }
    }

    private func seedLinesIfNeeded() {
        guard lines.isEmpty, let selected, accounts.contains(where: { $0.id == selected }) else { return }
        let seededDiscount = (Money.parseMinorUnits(draft.discountText) ?? 0) > 0 ? draft.discountText : ""
        let firstLine = EntrySplitDraft(accountID: selected, amountText: total, discountText: seededDiscount)
        lines = [firstLine]
        if !seededDiscount.isEmpty { expandedDiscountLineID = firstLine.id }
    }

    private func apply() {
        if combination {
            if draft.pendingAmountOperation != nil, let err = draft.finishAmountCalculation() {
                message = err
                return
            }
            let trimmedTotal = total.trimmingCharacters(in: .whitespacesAndNewlines)
            let minor: Int64
            if trimmedTotal.isEmpty {
                let summary = LedgerIOSSplitBalanceSummary.evaluate(totalText: "", lineAmountTexts: lines.map(\.amountText))
                guard summary.allocatedMinor > 0 else {
                    message = "请输入有效总支出或各账户分摊金额。"
                    return
                }
                minor = summary.allocatedMinor
                total = Money.inputString(minor)
            } else {
                guard let parsed = Money.parseMinorUnits(trimmedTotal), parsed > 0 else {
                    message = "请输入有效总支出。"
                    return
                }
                minor = parsed
            }
            message = draft.applySplitPayment(lines, total: minor)
            if message == nil { dismiss() }
        } else {
            guard let selected, accounts.contains(where: { $0.id == selected }) else { message = "请选择付款账户。"; return }
            draft.setSplitPayment(false, accounts: accounts)
            draft.splitLines = []
            draft.discountAccountID = selected
            controller.store.selectRecordAccount(selected, draft: draft)
            dismiss()
        }
    }
}
