import SwiftUI
import Combine

@MainActor private final class ReplicaAccountSortState: ObservableObject {
    @Published var draggedID: UUID?
    @Published var dragOffset = CGSize.zero
    @Published var error: String?
    @Published var invalidated = false
    var bookID: UUID?
    var capturedBook = false
}

/// A record-account order surface, independent of asset group ordering.
/// A completed move delegates only sortOrder writes to the Store's existing bounded API.
struct ReplicaAccountSortView: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    /// The host may pass its current record-account selection policy. Nil uses Store eligibility.
    var accountIDs: [UUID]? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var state = ReplicaAccountSortState()

    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var members: [LedgerAccount] {
        if let accountIDs {
            let allowed = Set(accountIDs)
            return store.accounts.filter { !$0.isArchived && allowed.contains($0.id) }
        }
        let allowed = Set(store.selectableAccounts().map(\.id))
        return store.accounts.filter { !$0.isArchived && allowed.contains($0.id) }
    }
    private var ordered: [LedgerAccount] {
        members.enumerated().sorted {
            $0.element.sortOrder == $1.element.sortOrder ? $0.offset < $1.offset : $0.element.sortOrder < $1.element.sortOrder
        }.map(\.element)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(ordered) { account in
                        row(account)
                        if account.id != ordered.last?.id {
                            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5)
                                .padding(.leading, 11).padding(.trailing, 36)
                        }
                    }
                }.background(card)
            }.scrollIndicators(.hidden)
        }
        .frame(width: 616, height: 616).background(background).buttonStyle(.plain)
        .overlay { if ordered.isEmpty { Text("暂无账户").font(.system(size: 14)).foregroundStyle(.secondary).allowsHitTesting(false) } }
        .onAppear { if !state.capturedBook { state.bookID = store.activeBookID; state.capturedBook = true } }
        .onChange(of: store.activeBookID) { _ in
            state.invalidated = true
            state.error = "当前账本已变化，请关闭后重新打开账户排序。"
        }
        .onExitCommand(perform: close)
        .background { ReplicaModalEscapeGuard(active: state.error == nil, cancel: close) }
        .alert("记账账户排序", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) {
            Button("好") { state.error = nil }
        } message: { Text(state.error ?? "") }
    }

    private var header: some View {
        HStack {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Color.primary.opacity(0.75)).frame(width: 34, height: 34)
                    .background(card, in: Circle())
            }.accessibilityLabel("关闭记账账户排序")
            Spacer()
            Button(action: reset) {
                Text("重置").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.48))
                    .frame(width: 51, height: 34).background(card, in: Capsule())
            }
            .accessibilityLabel("重置账户排序")
            .help("恢复账户在本机账本中的原始记录顺序，不改变余额或账单。")
            .disabled(state.invalidated || members.isEmpty)
        }
        .padding(.horizontal, 8).frame(height: 51)
        .overlay { Text("记账账户排序").font(.system(size: 13, weight: .semibold)).allowsHitTesting(false) }
        .padding(.bottom, 7)
    }

    private func row(_ account: LedgerAccount) -> some View {
        HStack(spacing: 8) {
            ReplicaAccountGlyph(account: account, size: 29)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(account.displayType.title).font(.system(size: 10.5))
                    .foregroundStyle(Color(white: scheme == .dark ? 0.62 : 0.45)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(store.displayBalanceMinor(for: account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—")
                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Image(systemName: "line.3.horizontal").font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.primary.opacity(0.48)).frame(width: 26, height: 38)
                .accessibilityHidden(true)
        }
        .padding(.leading, 15).padding(.trailing, 13).frame(height: 49.5)
        .contentShape(Rectangle()).background(card)
        .offset(y: state.draggedID == account.id ? state.dragOffset.height : 0)
        .zIndex(state.draggedID == account.id ? 1 : 0)
        .gesture(DragGesture(minimumDistance: 6).onChanged { value in
            guard !state.invalidated else { return }
            state.draggedID = account.id; state.dragOffset = value.translation
        }.onEnded { value in
            defer { state.draggedID = nil; state.dragOffset = .zero }
            move(account.id, by: Int((value.translation.height / 50).rounded()))
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(account.name + "，" + account.displayType.title)
        .accessibilityValue("对" + account.name + "重新排序")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text("上移")) { move(account.id, by: -1) }
        .accessibilityAction(named: Text("下移")) { move(account.id, by: 1) }
        .disabled(state.invalidated)
    }

    private func move(_ id: UUID, by offset: Int) {
        var result = ordered.map(\.id)
        guard !state.invalidated, let from = result.firstIndex(of: id), !result.isEmpty else { return }
        let to = min(max(0, from + offset), result.count - 1)
        guard from != to else { return }
        result.remove(at: from); result.insert(id, at: to)
        persist(result)
    }

    private func reset() {
        // Account records have no immutable createdAt. Their retained array order is stable;
        // do not invent a creation timestamp or sort by names/opening-balance dates.
        persist(members.map(\.id))
    }

    private func persist(_ ids: [UUID]) {
        guard !state.invalidated, state.capturedBook, state.bookID == store.activeBookID else {
            state.error = "当前账本已变化，请重新打开账户排序。"; return
        }
        guard Set(ids).count == ids.count, Set(ids) == Set(members.map(\.id)) else {
            state.error = "账户列表已变化，请重新打开账户排序。"; return
        }
        guard ids != ordered.map(\.id) else { return }
        if let error = store.reorderAssetAccounts(ids) { state.error = error; return }
        if ordered.map(\.id) != ids { state.error = "当前账户排序值存在冲突，未能按请求显示；请检查账户顺序。" }
    }
}
