import SwiftUI

struct ReplicaSavingsDraft {
    enum Action {
        case create
        case association(UUID, expectedAccountID: UUID?)
        case movement(UUID, LedgerSavingsMovement.Direction)

        var title: String {
            switch self {
            case .create: return "新增存钱计划"
            case .association: return "更改存钱关联账户"
            case .movement(_, let direction): return direction.title
            }
        }
    }

    let bookID: UUID
    let action: Action
}

@MainActor private final class ReplicaSavingsSelection: ObservableObject {
    @Published var planID: UUID?
}

@MainActor struct ReplicaSavingsView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @ObservedObject var store: LedgerStore
    let openEditor: (ReplicaSavingsDraft.Action) -> Void

    @StateObject private var selection = ReplicaSavingsSelection()
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.colorScheme) private var scheme

    private var selectedPlan: LedgerSavingsPlan? { store.savingsPlans.first { $0.id == selection.planID } }
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let plan = selectedPlan {
                    detail(plan)
                } else {
                    HStack {
                        Text(interface["存钱计划"]).font(.headline)
                        Spacer()
                        Button { openEditor(.create) } label: { Label(interface["新增存钱计划"], systemImage: "plus") }
                            .disabled(store.activeBook?.currencyCode != "CNY")
                    }
                    if store.activeBook?.currencyCode != "CNY" {
                        Text(interface["手动存钱计划目前支持人民币账本。"]).foregroundStyle(.secondary)
                    } else if store.savingsPlans.isEmpty {
                        Text(interface["暂无存钱计划"]).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 28)
                            .background(card, in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        ForEach(store.savingsPlans) { plan in
                            Button { selection.planID = plan.id } label: {
                                planProgress(plan)
                                    .padding(16).background(card, in: RoundedRectangle(cornerRadius: 12))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityRepresentation {
                                    Button(plan.name) { selection.planID = plan.id }
                                        .accessibilityValue(progressDescription(plan))
                                }
                        }
                    }
                }
            }.frame(maxWidth: 560).padding(22)
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(scheme == .dark ? Color(white: 0.067) : Color(white: 0.957))
        .onChange(of: store.activeBookID) { _ in selection.planID = nil }
    }

    private func planProgress(_ plan: LedgerSavingsPlan) -> some View {
        let balance = plan.balanceMinor ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(plan.name).font(.system(size: 15, weight: .semibold))
                Spacer()
                if selectedPlan == nil {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            ProgressView(value: min(Double(balance) / Double(plan.targetMinor), 1)).tint(.green)
                .accessibilityLabel(interface["存钱进度"])
            HStack {
                Text(interface.format("已存 %@", moneyDisplay.currency(balance, code: "CNY")))
                Spacer()
                Text(interface.format("目标 %@", moneyDisplay.currency(plan.targetMinor, code: "CNY")))
            }.font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func progressDescription(_ plan: LedgerSavingsPlan) -> String {
        let saved = moneyDisplay.currency(plan.balanceMinor ?? 0, code: "CNY")
        let target = moneyDisplay.currency(plan.targetMinor, code: "CNY")
        return [interface.format("已存 %@", saved), interface.format("目标 %@", target)].joined(separator: interface.usesEnglish ? ", " : "，")
    }

    private func associatedAccountName(_ plan: LedgerSavingsPlan) -> String {
        guard let id = plan.associatedAccountID else { return interface["未关联账户"] }
        return store.activeBookID.flatMap { bookID in store.savingsAccountChoices(for: bookID).first { $0.id == id }?.name }
            ?? interface["原关联账户不可用"]
    }

    private func detail(_ plan: LedgerSavingsPlan) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { selection.planID = nil } label: { Label(interface["返回存钱计划"], systemImage: "chevron.left") }
                .buttonStyle(.plain).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 14) {
                planProgress(plan)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(interface["存钱关联账户"]).font(.system(size: 12, weight: .semibold))
                        Text(associatedAccountName(plan)).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(interface["更改账户"]) {
                        openEditor(.association(plan.id, expectedAccountID: plan.associatedAccountID))
                    }
                }
                Divider()
                HStack {
                    Text(interface["仅更新目标进度，不会转账或改变账户余额"]).font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button(interface["取出"]) { openEditor(.movement(plan.id, .withdrawal)) }
                        .disabled((plan.balanceMinor ?? 0) == 0)
                    Button(interface["存入"]) { openEditor(.movement(plan.id, .deposit)) }.buttonStyle(.borderedProminent)
                }
            }.padding(16).background(card, in: RoundedRectangle(cornerRadius: 12))
            Text(interface["存取记录"]).font(.headline)
            if plan.movements.isEmpty {
                Text(interface["暂无存取记录"]).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(plan.movements.reversed()) { movement in
                        if movement.id != plan.movements.last?.id { Divider() }
                        HStack {
                            Text(interface[movement.direction.title])
                            Text(movement.date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(interface.usesEnglish ? Locale(identifier: "en_US") : .current))).foregroundStyle(.secondary)
                            Spacer()
                            Text(moneyDisplay.currency(movement.amountMinor, code: "CNY")).monospacedDigit()
                        }.padding(.vertical, 10)
                    }
                }.padding(.horizontal, 16).background(card, in: RoundedRectangle(cornerRadius: 12))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor private final class ReplicaSavingsEditorState: ObservableObject {
    @Published var name = ""
    @Published var amount = ""
    @Published var accountID: UUID?
    @Published var error: String?

    init(accountID: UUID?) { self.accountID = accountID }
}

@MainActor struct ReplicaSavingsEditor: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @ObservedObject var store: LedgerStore
    let draft: ReplicaSavingsDraft
    let close: () -> Void
    @StateObject private var state: ReplicaSavingsEditorState

    init(store: LedgerStore, draft: ReplicaSavingsDraft, close: @escaping () -> Void) {
        self.store = store
        self.draft = draft
        self.close = close
        let accountID: UUID?
        if case .association(_, let expectedAccountID) = draft.action { accountID = expectedAccountID }
        else { accountID = nil }
        _state = StateObject(wrappedValue: ReplicaSavingsEditorState(accountID: accountID))
    }

    private var accountChoices: [LedgerAccount] { store.savingsAccountChoices(for: draft.bookID) }

    private var accountPicker: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker(interface["存钱关联账户"], selection: $state.accountID) {
                Text(interface["未关联账户"]).tag(UUID?.none)
                if let accountID = state.accountID, !accountChoices.contains(where: { $0.id == accountID }) {
                    Text(interface["原关联账户不可用"]).tag(Optional(accountID))
                }
                ForEach(accountChoices) { account in
                    Text(account.name).tag(Optional(account.id))
                }
            }
            Text(interface["关联账户用于查看计划。仅更新目标进度，不会转账或改变账户余额。"])
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(interface[draft.action.title]).font(.headline)
            switch draft.action {
            case .create:
                TextField(interface["计划名称"], text: $state.name)
                TextField(interface["目标金额"], text: $state.amount)
                accountPicker
            case .association:
                accountPicker
            case .movement(let id, _):
                if let plan = store.savingsPlans.first(where: { $0.id == id && draft.bookID == store.activeBookID }) {
                    Text(plan.name).foregroundStyle(.secondary)
                }
                TextField(interface["存取金额"], text: $state.amount)
            }
            if let error = state.error { Text(interface[error]).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(interface["取消"], action: close).keyboardShortcut(.cancelAction)
                Button(interface["完成"], action: save).keyboardShortcut(.defaultAction)
                    .disabled(draft.bookID != store.activeBookID)
            }
        }.padding(20).frame(width: 380)
            .onExitCommand(perform: close)
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
    }

    private func save() {
        do {
            switch draft.action {
            case .create:
                try store.createSavingsPlan(name: state.name, targetText: state.amount, expectedBookID: draft.bookID,
                                            associatedAccountID: state.accountID)
            case .association(let id, let expectedAccountID):
                try store.updateSavingsAccount(planID: id, expectedAccountID: expectedAccountID,
                                               accountID: state.accountID, expectedBookID: draft.bookID)
            case .movement(let id, let direction):
                try store.recordSavingsMovement(planID: id, direction: direction,
                    amountText: state.amount, expectedBookID: draft.bookID)
            }
            close()
        } catch {
            state.error = error.localizedDescription
        }
    }
}
