import SwiftUI
import Combine

/// Display values only. The host owns formatting, completion/archive state,
/// selection routing, errors, deletion confirmation and all ledger writes.
struct ReplicaInstallmentArchiveRow: Identifiable, Equatable {
    let id: UUID
    var name: String
    var category: String
    var account: String
    /// Formatted contract principal + interest, never only the principal.
    var principalInterest: String
    /// Already formatted, for example "无利息" or "含利息：¥1.00".
    var interestDescription: String
    var pending: String
    var creditRestoration: String
    var debtDescription: String
    var executionDescription: String
    var completed: Bool
    var archived: Bool
}

enum ReplicaInstallmentArchiveTab: Int, CaseIterable, Identifiable {
    case consumption
    case bill

    var id: Int { rawValue }
    var title: String { self == .consumption ? "消费分期" : "账单分期" }
}

/// A 616-point archive surface. Only consumption rows are supplied in this
/// bounded component; the bill tab reproduces the observed empty state.
@MainActor struct ReplicaInstallmentArchivePage: View {
    let rows: [ReplicaInstallmentArchiveRow]
    let onSelect: (UUID) -> Void
    let onUnarchive: (UUID) -> Void
    let onDelete: (UUID) -> Void
    let onClose: () -> Void
    let onTabChange: (ReplicaInstallmentArchiveTab) -> Void
    /// The host disables this while its confirmation or child page owns Escape.
    let handlesEscape: Bool

    @StateObject private var state: ReplicaInstallmentArchiveUIState
    @Environment(\.colorScheme) private var colorScheme

    init(
        rows: [ReplicaInstallmentArchiveRow],
        initialTab: ReplicaInstallmentArchiveTab = .consumption,
        handlesEscape: Bool = true,
        onSelect: @escaping (UUID) -> Void,
        onUnarchive: @escaping (UUID) -> Void,
        onDelete: @escaping (UUID) -> Void,
        onClose: @escaping () -> Void,
        onTabChange: @escaping (ReplicaInstallmentArchiveTab) -> Void = { _ in }
    ) {
        self.rows = rows
        self.handlesEscape = handlesEscape
        self.onSelect = onSelect
        self.onUnarchive = onUnarchive
        self.onDelete = onDelete
        self.onClose = onClose
        self.onTabChange = onTabChange
        _state = StateObject(wrappedValue: ReplicaInstallmentArchiveUIState(initialTab))
    }

    private var background: Color { Color(white: colorScheme == .dark ? 0.067 : 0.957) }
    private var archivedRows: [ReplicaInstallmentArchiveRow] { rows.filter(\.archived) }
    private var visibleRows: [ReplicaInstallmentArchiveRow] { state.selectedTab == .consumption ? archivedRows : [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            if visibleRows.isEmpty {
                Text("暂无数据")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.primary.opacity(0.38))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .offset(y: -25)
                    .accessibilityHint(state.selectedTab == .bill ? "账单分期当前仅提供已验证的归档空态，尚未接入账单分期功能。" : "当前没有已归档的消费分期。")
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(visibleRows) { row in archiveCard(row) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 13)
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(width: 616, height: 616)
        .background(background)
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .accessibilityIdentifier("installment-archive-page")
        .onExitCommand { if handlesEscape { onClose() } }
        .background { ReplicaModalEscapeGuard(active: handlesEscape, cancel: onClose) }
    }

    private var header: some View {
        ZStack {
            HStack {
                Button(action: onClose) {
                    ReplicaIcon(name: "filter_record_close", size: 24)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
                }
                .accessibilityLabel("关闭已归档分期")
                Spacer()
            }
            .padding(.horizontal, 8)
            HStack(spacing: 0) {
                ForEach(ReplicaInstallmentArchiveTab.allCases) { tab in
                    Button {
                        guard state.selectedTab != tab else { return }
                        state.selectedTab = tab
                        onTabChange(tab)
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background {
                                if state.selectedTab == tab {
                                    Capsule().fill(colorScheme == .dark ? Color.black.opacity(0.45) : Color.white)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(state.selectedTab == tab ? .isSelected : [])
                    .accessibilityHint(tab == .bill ? "当前仅展示账单分期的归档空态。" : "显示已归档的消费分期。")
                }
            }
            .padding(2)
            .frame(width: 128, height: 28)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.045), in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("归档分期类型")
        }
        .frame(height: 50)
    }

    private func archiveCard(_ row: ReplicaInstallmentArchiveRow) -> some View {
        Button { onSelect(row.id) } label: {
            ReplicaInstallmentPlanCard(row: row)
        }
        .accessibilityLabel("\(row.name)，\(row.completed ? "完成，" : "")分类：\(row.category)，账户：\(row.account)，待入账金额：\(row.pending)，分期后恢复额度：\(row.creditRestoration)，分期金额计入欠款：\(row.debtDescription)，\(row.executionDescription)，\(row.principalInterest)，\(row.interestDescription)")
        .contextMenu {
            Button("取消归档") { onUnarchive(row.id) }
            Button("删除", role: .destructive) { onDelete(row.id) }
        }
        .accessibilityAction(named: Text("取消归档")) { onUnarchive(row.id) }
        .accessibilityAction(named: Text("删除")) { onDelete(row.id) }
    }

}


/// One display-only card shared by the active and archived lists. The caller
/// owns buttons, context menus, accessibility actions and every side effect.
struct ReplicaInstallmentPlanCard: View {
    let row: ReplicaInstallmentArchiveRow
    @Environment(\.colorScheme) private var colorScheme
    private var card: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    private var secondary: Color { Color.primary.opacity(colorScheme == .dark ? 0.55 : 0.56) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(row.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if row.completed {
                        Text("完成")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(secondary)
                            .padding(.horizontal, 3)
                            .frame(height: 12)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 3))
                    }
                }
                .frame(height: 17, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    metadata("分类：" + row.category)
                    metadata("账户：" + row.account)
                    metadata("待入账金额：" + row.pending)
                    metadata("分期后恢复额度：" + row.creditRestoration)
                    metadata("分期金额计入欠款：" + row.debtDescription)
                    metadata(row.executionDescription)
                }
            }
            .padding(.top, 9)
            .padding(.bottom, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(row.principalInterest)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .frame(height: 16)
                    Text(row.interestDescription)
                        .font(.system(size: 10))
                        .foregroundStyle(secondary)
                        .frame(height: 12)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
                    .frame(width: 8)
            }
            .frame(maxHeight: .infinity)
            .offset(y: 3)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: 134, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card, in: RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private func metadata(_ text: String) -> some View {
        HStack(spacing: 0) {
            Text(text)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 4)
                .frame(height: 13)
                .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 3))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor private final class ReplicaInstallmentArchiveUIState: ObservableObject {
    @Published var selectedTab: ReplicaInstallmentArchiveTab
    init(_ selectedTab: ReplicaInstallmentArchiveTab) { self.selectedTab = selectedTab }
}
