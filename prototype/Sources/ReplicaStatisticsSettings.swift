import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Display order only. Stable identifiers never enter the statistics engine or ledger.
enum ReplicaStatisticsSection: String, CaseIterable, Identifiable {
    case incomeExpense, categories, billSummary, flowTrend, assetTrend, transfers, reimbursements
    var id: String { rawValue }
    static let defaultOrder = allCases.map(\.rawValue)

    var title: String {
        switch self {
        case .incomeExpense: return "收支统计"
        case .categories: return "分类统计"
        case .billSummary: return "账单汇总"
        case .flowTrend: return "消费趋势"
        case .assetTrend: return "资产趋势"
        case .transfers: return "流转统计"
        case .reimbursements: return "报销统计"
        }
    }

    static func normalized(_ order: [String]) -> [String] {
        let supported = Set(defaultOrder)
        var seen: Set<String> = []
        return order.filter { supported.contains($0) && seen.insert($0).inserted }
            + defaultOrder.filter { !seen.contains($0) }
    }

    static func moving(_ order: [String], id: String, by offset: Int) -> [String] {
        var result = normalized(order)
        guard let index = result.firstIndex(of: id), result.indices.contains(index + offset) else { return result }
        result.swapAt(index, index + offset)
        return result
    }
}

@MainActor private final class ReplicaStatisticsSortState: ObservableObject {
    @Published var dragged: String?
    @Published var dragOrder: [String]?
    var dragOriginal: [String]?
    @Published var notice: String?
    func endDrag() { dragged = nil; dragOrder = nil; dragOriginal = nil }
}

/// Each completed local move persists only display order. Closing does not revert it.
/// This is an explicit usable local policy; original Mac persistence timing is not established.
struct ReplicaStatisticsSortView: View {
    @Binding var order: [String]
    let close: () -> Void
    var embedded = false
    @Environment(\.colorScheme) private var scheme
    @StateObject private var state = ReplicaStatisticsSortState()

    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { scheme == .dark ? Color(white: 32.0 / 255) : .white }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(state.dragOrder ?? ReplicaStatisticsSection.normalized(order), id: \.self) { id in
                        sortRow(id)
                    }
                }.background(card)
            }.scrollIndicators(.hidden)
        }
        .frame(width: embedded ? nil : 616, height: embedded ? nil : 616)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
        .background(background)
        .buttonStyle(.plain)
        .preference(key: ReplicaSettingsHeaderTitleKey.self, value: embedded ? "图表排序" : "")
        .preference(key: ReplicaSettingsPresentationKey.self, value: embedded)
        .onExitCommand(perform: dismiss)
        .background { ReplicaModalEscapeGuard(active: state.notice == nil, cancel: dismiss) }
        .alert("图表排序", isPresented: Binding(get: { state.notice != nil }, set: { if !$0 { state.notice = nil } })) {
            Button("好") { state.notice = nil }
        } message: { Text(state.notice ?? "") }
    }

    private var header: some View {
        HStack {
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .frame(width: 34, height: 34).background(card, in: Circle())
            }.accessibilityLabel("关闭图表排序")
            Spacer()
            Spacer()
            Button { state.endDrag(); persist(ReplicaStatisticsSection.defaultOrder) } label: {
                Text("重置").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.48))
                    .frame(width: 51, height: 34).background(card, in: Capsule())
            }.accessibilityLabel("重置")
                .accessibilityHint("恢复默认图表顺序并保存。")
        }.padding(.horizontal, 8).frame(height: 50.5)
            .overlay { if !embedded { Text("图表排序").font(.system(size: 13, weight: .semibold)).allowsHitTesting(false) } }
            .padding(.bottom, 7)
    }

    private var separator: some View {
        Rectangle().fill(Color.primary.opacity(scheme == .dark ? 0.07 : 0.10))
            .frame(height: 0.5).padding(.leading, 15).padding(.trailing, 36)
    }

    private func sortRow(_ id: String) -> some View {
        let title = ReplicaStatisticsSection(rawValue: id)?.title ?? id
        return HStack {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Image(systemName: "line.3.horizontal").font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.primary.opacity(0.48))
        }
        .padding(.horizontal, 15).frame(height: 55 * ReplicaMacLayout.sourceScale).contentShape(Rectangle())
        .overlay(alignment: .bottom) { separator }
        .focusable()
        .onMoveCommand { direction in
            if direction == .up { move(id, by: -1) }
            if direction == .down { move(id, by: 1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("排序图表" + title)
        .accessibilityHint("可拖动，或使用上下方向键调整顺序。移动后自动保存。")
        .accessibilityAction(named: Text("向上移动")) { move(id, by: -1) }
        .accessibilityAction(named: Text("向下移动")) { move(id, by: 1) }
        .onDrag { state.dragged = id; state.dragOriginal = ReplicaStatisticsSection.normalized(order); state.dragOrder = state.dragOriginal; return NSItemProvider(object: id as NSString) }
        .onDrop(of: [UTType.text], delegate: ReplicaStatisticsSortDrop(target: id, order: $order, state: state, persist: persist))
    }

    private func dismiss() { state.endDrag(); close() }
    private func move(_ id: String, by offset: Int) {
        state.endDrag()
        persist(ReplicaStatisticsSection.moving(order, id: id, by: offset))
    }
    private func persist(_ candidate: [String]) {
        let value = ReplicaStatisticsSection.normalized(candidate)
        guard value != ReplicaStatisticsSection.normalized(order) else { return }
        order = value
        guard ReplicaStatisticsSection.normalized(order) == value else {
            state.endDrag()
            state.notice = "图表顺序未能保存，请检查副本文件夹是否可写后重试。"
            return
        }
    }
}

private struct ReplicaStatisticsSortDrop: DropDelegate {
    let target: String
    @Binding var order: [String]
    let state: ReplicaStatisticsSortState
    let persist: ([String]) -> Void
    func dropEntered(info: DropInfo) {
        var latest = state.dragOrder ?? ReplicaStatisticsSection.normalized(order)
        guard let source = state.dragged, source != target,
              let from = latest.firstIndex(of: source), let to = latest.firstIndex(of: target) else { return }
        latest.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        state.dragOrder = latest
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard let value = state.dragOrder, let original = state.dragOriginal,
              ReplicaStatisticsSection.normalized(order) == original else {
            state.endDrag()
            state.notice = "图表顺序已经变化，请重新拖动后再保存。"
            return false
        }
        state.endDrag()
        persist(value)
        return ReplicaStatisticsSection.normalized(order) == value
    }
}
