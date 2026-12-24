import ApolloCostCore
import SwiftUI

private let savingsViewBoundary = "仅更新目标进度，不会转账或改变账户余额。"

struct SavingsView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var request: SavingsViewRequest?
    @State private var deletion: SavingsViewRequest?
    @State private var error: String?

    private var store: LedgerStore { controller.store }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle").foregroundStyle(theme.accentText)
                        Text(savingsViewBoundary)
                    }
                    .font(.subheadline).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(theme.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if let book = store.activeBook {
                        Label(book.name, systemImage: "book.closed").font(.subheadline.weight(.semibold))
                        if book.currencyCode != "CNY" {
                            unavailable("手动存钱计划仅支持人民币账本。")
                        } else {
                            if !controller.canWrite(bookID: book.id) {
                                unavailable("此账本已归档或当前只读，存钱计划暂不可修改。")
                            }
                            if store.savingsPlans.isEmpty {
                                ContentUnavailableView("暂无存钱计划", systemImage: "target",
                                                       description: Text("点右上角加号，为旅行、备用金等目标设立存钱计划。"))
                            }
                            ForEach(store.savingsPlans) { plan in planCard(plan, bookID: book.id) }
                        }
                    } else {
                        unavailable("请先选择账本。")
                    }
                }.padding(16)
            }
            .background(theme.background)
            .foregroundStyle(theme.text)
            .tint(theme.accentText)
            .navigationTitle("存钱计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if let book = store.activeBook, book.currencyCode == "CNY", controller.canWrite(bookID: book.id) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("新增存钱计划", systemImage: "plus") {
                            request = SavingsViewRequest(bookID: book.id, action: .create)
                        }
                    }
                }
            }
        }
        .sheet(item: $request) { SavingsViewEditor(request: $0) }
        .confirmationDialog("删除存钱计划？", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible, presenting: deletion) { item in
            Button("删除计划", role: .destructive) {
                guard case let .edit(plan) = item.action else { return }
                guard controller.canWrite(bookID: item.bookID), store.activeBook?.currencyCode == "CNY" else {
                    error = "账本已切换或当前只读，请重新打开操作。"
                    return
                }
                do { try store.deleteSavingsPlan(expected: plan, expectedBookID: item.bookID) }
                catch { self.error = error.localizedDescription }
            }
        } message: { _ in
            Text("计划及其虚拟存取记录将一并删除。")
        }
        .alert("存钱计划未能删除", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func unavailable(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).ledgerCard()
    }

    private func planCard(_ plan: LedgerSavingsPlan, bookID: UUID) -> some View {
        let balance = plan.balanceMinor ?? 0
        let progress = Double(balance) / Double(plan.targetMinor)
        let canWrite = controller.canWrite(bookID: bookID)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(plan.name).font(.headline)
                Spacer()
                if canWrite {
                    Menu {
                        Button("编辑计划", systemImage: "pencil") { request = .init(bookID: bookID, action: .edit(plan)) }
                        Button("删除计划", systemImage: "trash", role: .destructive) {
                            deletion = .init(bookID: bookID, action: .edit(plan))
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }.accessibilityLabel("管理存钱计划")
                }
            }
            Text(moneyDisplay.amount(balance)).ledgerHero(30).minimumScaleFactor(0.6).lineLimit(1)
                .accessibilityLabel("已存 " + moneyDisplay.amount(balance))
            ProgressView(value: min(progress, 1))
                .tint(theme.accent)
                .accessibilityLabel("存钱进度")
                .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0...1))))
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("进度", value: progress.formatted(.percent.precision(.fractionLength(0...1))))
                LabeledContent("目标", value: moneyDisplay.amount(plan.targetMinor))
                LabeledContent("还需", value: moneyDisplay.amount(max(plan.targetMinor - balance, 0)))
            }.font(.subheadline).monospacedDigit().foregroundStyle(theme.muted)
            Rectangle().fill(theme.hairline).frame(height: 0.5)
            LabeledContent("参考账户", value: accountName(plan.associatedAccountID)).font(.subheadline)
            if canWrite {
                ViewThatFits(in: .horizontal) {
                    HStack { planActions(plan, bookID: bookID) }
                    VStack(alignment: .leading) { planActions(plan, bookID: bookID) }
                }
            }
            Rectangle().fill(theme.hairline).frame(height: 0.5)
            DisclosureGroup("存取记录") {
                if plan.movements.isEmpty {
                    Text("暂无存取记录").font(.footnote).foregroundStyle(theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }
                ForEach(plan.movements.reversed()) { movement in
                    LabeledContent {
                        Text((movement.direction == .deposit ? "+" : "−") + moneyDisplay.amount(movement.amountMinor))
                            .monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(movement.direction.title)
                            Text(movement.date, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption).foregroundStyle(theme.muted)
                        }
                    }.font(.subheadline).padding(.top, 8)
                }
            }
        }.ledgerCard()
    }

    @ViewBuilder private func planActions(_ plan: LedgerSavingsPlan, bookID: UUID) -> some View {
        planButton("更改账户", icon: "wallet.pass", bookID: bookID, action: .account(plan))
        planButton("取出", icon: "minus.circle", bookID: bookID, action: .movement(plan, .withdrawal))
            .disabled((plan.balanceMinor ?? 0) == 0)
        planButton("存入", icon: "plus.circle", bookID: bookID, action: .movement(plan, .deposit), prominent: true)
    }

    private func planButton(_ title: String, icon: String, bookID: UUID,
                            action: SavingsViewRequest.Action, prominent: Bool = false) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            request = .init(bookID: bookID, action: action)
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 36)
                .foregroundStyle(prominent ? theme.accentForeground : theme.accentText)
                .background(prominent ? theme.accent : theme.soft, in: Capsule())
        }.buttonStyle(.plain)
    }

    private func accountName(_ id: UUID?) -> String {
        guard let id else { return "未关联" }
        guard let account = store.accounts.first(where: { $0.id == id }) else { return "原参考账户不可用" }
        return account.isArchived || account.isHidden ? account.name + "（不可用）" : account.name
    }
}

private struct SavingsViewRequest: Identifiable {
    enum Action {
        case create, edit(LedgerSavingsPlan), account(LedgerSavingsPlan)
        case movement(LedgerSavingsPlan, LedgerSavingsMovement.Direction)

        var title: String {
            switch self {
            case .create: "新增存钱计划"
            case .edit: "编辑存钱计划"
            case .account: "更改参考账户"
            case .movement(_, let direction): direction.title
            }
        }
    }

    let id = UUID()
    let bookID: UUID
    let action: Action
}

private struct SavingsViewEditor: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let request: SavingsViewRequest
    @State private var name = ""
    @State private var amount = ""
    @State private var accountID: UUID?
    @State private var error: String?

    init(request: SavingsViewRequest) {
        self.request = request
        switch request.action {
        case .edit(let plan):
            _name = State(initialValue: plan.name)
            _amount = State(initialValue: Money.inputString(plan.targetMinor))
        case .account(let plan): _accountID = State(initialValue: plan.associatedAccountID)
        default: break
        }
    }

    private var store: LedgerStore { controller.store }
    private var canWrite: Bool { controller.canWrite(bookID: request.bookID) && store.activeBook?.currencyCode == "CNY" }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section {
                    switch request.action {
                    case .create, .edit:
                        TextField("计划名称", text: $name)
                        TextField("目标金额（¥）", text: $amount).keyboardType(.decimalPad)
                        if case .create = request.action { accountPicker }
                    case .account:
                        accountPicker
                    case .movement(let plan, let direction):
                        LabeledContent(plan.name, value: moneyDisplay.amount(plan.balanceMinor ?? 0))
                        TextField(direction.title + "金额（¥）", text: $amount).keyboardType(.decimalPad)
                    }
                } footer: { Text(savingsViewBoundary) }
                if !canWrite || error != nil {
                    Text(canWrite ? (error ?? "") : "账本已切换或当前只读，请重新打开操作。")
                        .foregroundStyle(theme.expense)
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle(request.action.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(!canWrite) }
            }
        }
    }

    private var accountPicker: some View {
        let choices = store.savingsAccountChoices(for: request.bookID)
        return Picker("参考账户", selection: $accountID) {
            Text("未关联").tag(UUID?.none)
            if let accountID, !choices.contains(where: { $0.id == accountID }) {
                Text("原参考账户不可用").tag(Optional(accountID))
            }
            ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private func save() {
        guard canWrite else { return }
        do {
            switch request.action {
            case .create:
                try store.createSavingsPlan(name: name, targetText: amount, expectedBookID: request.bookID,
                                            associatedAccountID: accountID)
            case .edit(let plan):
                try store.updateSavingsPlan(expected: plan, name: name, targetText: amount, expectedBookID: request.bookID)
            case .account(let plan):
                try store.updateSavingsAccount(planID: plan.id, expectedAccountID: plan.associatedAccountID,
                                               accountID: accountID, expectedBookID: request.bookID)
            case .movement(let plan, let direction):
                guard store.savingsPlans.contains(plan) else { throw LedgerSavingsPlan.SavingsError.planChanged }
                try store.recordSavingsMovement(planID: plan.id, direction: direction, amountText: amount, expectedBookID: request.bookID)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
