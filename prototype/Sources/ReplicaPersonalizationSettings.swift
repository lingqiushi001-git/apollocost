import Foundation
import SwiftUI

/// Presentation decisions only. Hosts retain context guards and persist preferences;
/// these methods never modify a draft, account, category, or ledger document.
enum LedgerEntryUIPolicy {
    static func rememberedKind(enabled: Bool, lastRawValue: String?) -> EntryKind? {
        guard enabled else { return nil }
        guard let lastRawValue else { return .expense }
        switch lastRawValue {
        case "expense": return .expense
        case "income": return .income
        case "transfer": return .transfer
        default: return nil
        }
    }

    static func showsBillMarks(kind: EntryKind, isReimbursable: Bool, enabled: Bool) -> Bool {
        guard enabled else { return false }
        return kind == .income || (kind == .expense && !isReimbursable)
    }

    static func showsDiscount(kind: EntryKind, isSplitPayment: Bool, expenseEnabled: Bool) -> Bool {
        // Retain the host's existing non-income/split restrictions. The new toggle
        // gates expense only; it does not redefine transfer or other-kind support.
        kind != .income && !isSplitPayment && (kind != .expense || expenseEnabled)
    }

    static func showsParentChoice(hasChildren: Bool, hidesParent: Bool) -> Bool {
        !hidesParent || !hasChildren
    }

    /// `choices` must already be scoped, visible, and sorted by the host. Hide only
    /// the parent candidate when that same candidate list includes a direct child.
    static func childChoices(_ choices: [LedgerCategory], parentID: UUID, hidesParent: Bool) -> [LedgerCategory] {
        guard hidesParent, choices.contains(where: { $0.parentID == parentID }) else { return choices }
        return choices.filter { $0.id != parentID }
    }
}

@MainActor private final class ReplicaBillMarkPanelState: ObservableObject {
    @Published var excludesIncomeExpense: Bool
    @Published var excludesBudget: Bool

    init(excludesIncomeExpense: Bool, excludesBudget: Bool) {
        self.excludesIncomeExpense = excludesIncomeExpense
        self.excludesBudget = excludesBudget
    }
}

/// A pending copy of the two draft flags. Cancellation never writes either value.
/// Source confirms these fields together; the host keeps all ledger saves separate.
struct ReplicaBillMarkPanel: View {
    let showsBudget: Bool
    let close: () -> Void
    let confirm: (Bool, Bool) -> Void
    @StateObject private var selection: ReplicaBillMarkPanelState
    @Environment(\.colorScheme) private var scheme
    private var sourceScale: CGFloat { ReplicaMacLayout.sourceScale }

    init(initialExcludeIncomeExpense: Bool, initialExcludeBudget: Bool,
         showsBudget: Bool, close: @escaping () -> Void,
         confirm: @escaping (Bool, Bool) -> Void) {
        self.showsBudget = showsBudget
        self.close = close
        self.confirm = confirm
        _selection = StateObject(wrappedValue: ReplicaBillMarkPanelState(
            excludesIncomeExpense: initialExcludeIncomeExpense,
            excludesBudget: initialExcludeBudget))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    ReplicaIcon(name: "filter_record_close", size: 16)
                        .frame(width: 28, height: 32)
                }.accessibilityLabel("取消更多设置")
                Spacer(minLength: 0)
                Button("完成") {
                    confirm(selection.excludesIncomeExpense, selection.excludesBudget)
                    close()
                }.font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.blue).frame(width: 32, height: 32)
                    .accessibilityLabel("确认账单标记")
            }
            .overlay {
                Text("更多设置").font(.system(size: 13, weight: .semibold))
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 10).frame(height: 42)

            VStack(spacing: 15 * sourceScale) {
                if showsBudget {
                    markButton("标记为不计入预算", selected: $selection.excludesBudget)
                }
                markButton("标记为不计入收支", selected: $selection.excludesIncomeExpense)
            }.padding(.horizontal, 15 * sourceScale).padding(.top, 8).padding(.bottom, 20)
        }
        .buttonStyle(.plain)
        // Reuse the established native/source layout scale. The source prefers
        // 400 UIKit units; final popup geometry still needs its visual pairing.
        .frame(width: 400 * sourceScale)
        .background(scheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 16))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
    }

    private func markButton(_ title: String, selected: Binding<Bool>) -> some View {
        Button { selected.wrappedValue.toggle() } label: {
            HStack(spacing: 10 * sourceScale) {
                ReplicaIcon(name: selected.wrappedValue ? "claim_checkbox" : "claim_uncheckbox",
                            size: 18 * sourceScale, template: false)
                Text(title).font(.system(size: 16 * sourceScale)).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }.frame(height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(selected.wrappedValue ? "已选择" : "未选择")
        .accessibilityAddTraits(selected.wrappedValue ? .isSelected : [])
    }
}

@MainActor
func batchReimbursementOptions(store: LedgerStore, preferences: RecordPreferences,
                               onError: @escaping (String) -> Void) -> [ReplicaSettingsOption] {
    let policy = store.batchReimbursementAllocationPolicy
    func choose<Value>(_ key: WritableKeyPath<BatchReimbursementAllocationPolicy, Value>, _ value: Value) -> () -> Void {
        {
            if let error = store.updateRecordPreferences({ $0.batchReimbursementAllocationPolicy[keyPath: key] = value }) {
                onError(error)
            }
            preferences.reloadFromStorage()
        }
    }
    var options = [
        ReplicaSettingsOption(id: "batchAllocation", title: "批量报销分摊", subtitle: policy.example,
            value: policy.mode == .fifo ? "先进先出" : "等比例",
            choices: [("先进先出", choose(\.mode, .fifo)), ("等比例", choose(\.mode, .proportional))])
    ]
    if policy.mode == .fifo {
        options.append(ReplicaSettingsOption(id: "allocationDimension", title: "排序维度",
            value: policy.dimension == .date ? "时间" : "待报金额",
            choices: [("时间", choose(\.dimension, .date)), ("待报金额", choose(\.dimension, .eligibleAmount))]))
        options.append(ReplicaSettingsOption(id: "allocationOrder", title: "方向", subtitle: policy.ruleDescription,
            value: policy.order == .ascending ? "正序" : "倒序",
            choices: [("正序", choose(\.order, .ascending)), ("倒序", choose(\.order, .descending))]))
    }
    return options
}
