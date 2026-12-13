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
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @ObservedObject var draft: EntryDraft
    @State private var lines: [EntrySplitDraft]
    @State private var total: String
    @State private var selected: UUID?
    @State private var combination: Bool
    @State private var query = ""
    @State private var message: String?

    init(draft: EntryDraft) {
        self.draft = draft
        _lines = State(initialValue: draft.splitLines)
        _total = State(initialValue: QuickRecordCommit.previewMinor(draft).map(Money.inputString) ?? "")
        _selected = State(initialValue: draft.accountID)
        _combination = State(initialValue: draft.isSplitPayment)
    }

    private var accounts: [LedgerAccount] {
        controller.store.recordAccounts(in: controller.store.activeBookID, selectedID: selected)
            .filter { $0.currencyCode == "CNY" }
    }

    var body: some View {
        LedgerForm {
            Picker("付款方式", selection: $combination) {
                Text("单账户").tag(false)
                Text("组合付款").tag(true)
            }.pickerStyle(.segmented)
            if combination {
                Section("总支出 · CNY") {
                    TextField("总金额", text: $total).keyboardType(.decimalPad)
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
                                if let index = lines.firstIndex(where: { $0.id == line.id }), index > 0 {
                                    Button("上移") { lines.swapAt(index, index - 1) }.buttonStyle(.borderless)
                                }
                                Button(role: .destructive) {
                                    lines.removeAll { $0.id == line.id }
                                } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless).accessibilityLabel("移除该分摊")
                            }
                            LabeledContent("分摊金额") {
                                TextField("0.00", text: $line.amountText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            }
                            LabeledContent("优惠") {
                                TextField("0.00", text: $line.discountText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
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
        .navigationTitle("付款方式").navigationBarTitleDisplayMode(.inline)
        .onChange(of: combination) { _, enabled in
            if enabled, lines.isEmpty, let selected, accounts.contains(where: { $0.id == selected }) {
                lines = [EntrySplitDraft(accountID: selected, amountText: total,
                                         discountText: draft.discountText)]
            }
        }
    }

    private func apply() {
        if combination {
            guard draft.pendingAmountOperation == nil else { message = "请先在键盘上完成金额计算。"; return }
            guard let minor = Money.parseMinorUnits(total), minor > 0 else { message = "请输入有效总支出。"; return }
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
