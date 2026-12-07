import SwiftUI
import Combine

enum ReplicaBorrowDirection: String, CaseIterable, Identifiable {
    case borrowed = "借入"
    case lent = "借出"
    var id: String { rawValue }
    var typeID: String { rawValue }
    var totalTitle: String { self == .borrowed ? "总借入" : "总借出" }
    var archivedTitle: String { "已归档" + rawValue }
}

struct ReplicaBorrowTotal {
    let amountMinor: Int64?
    let unavailableReason: String?
}

/// A read-only UI projection. It never updates ledger values or account scope.
enum ReplicaBorrowDisplay {
    static func matches(_ account: LedgerAccount, direction: ReplicaBorrowDirection) -> Bool {
        account.displayType.id == direction.typeID
    }

    static func members(_ accounts: [LedgerAccount], direction: ReplicaBorrowDirection, archived: Bool) -> [LedgerAccount] {
        accounts.enumerated().filter { matches($0.element, direction: direction) && $0.element.isArchived == archived }
            .sorted { $0.element.sortOrder == $1.element.sortOrder ? $0.offset < $1.offset : $0.element.sortOrder < $1.element.sortOrder }
            .map(\.element)
    }

    /// Reuses the Store's balance and base-currency conversion. Archived accounts
    /// are intentionally retained; source "only archive" preserves these totals.
    @MainActor static func total(_ direction: ReplicaBorrowDirection, store: LedgerStore,
                                 options: LedgerAssetOwnerOptions? = nil, asOf cutoff: Date? = nil) -> ReplicaBorrowTotal {
        let candidates = options.map { store.assetDisplayAccounts(options: $0, includesArchived: true, showsHidden: true) } ?? store.accounts
        let contracts = candidates.filter { matches($0, direction: direction) }
        // There is no independent source isHiddenCount field in this local model.
        guard !contracts.contains(where: \.isHidden) else {
            return ReplicaBorrowTotal(amountMinor: nil, unavailableReason: "包含隐藏账户，汇总暂不可用")
        }
        var total: Int64 = 0
        for account in contracts where account.includesInAssets != false {
            let projected: Int64?
            if let options { projected = store.assetDisplayBaseBalanceMinor(for: account.id, options: options, asOf: cutoff) }
            else { projected = store.displayAssetBalanceMinor(for: account.id, asOf: cutoff) }
            guard let value = projected else {
                return ReplicaBorrowTotal(amountMinor: nil, unavailableReason: "当前账户金额暂不可用")
            }
            let magnitude: Int64
            switch direction {
            case .borrowed:
                guard value < 0 else { continue }
                guard value != Int64.min else {
                    return ReplicaBorrowTotal(amountMinor: nil, unavailableReason: "金额超出支持范围")
                }
                magnitude = -value
            case .lent:
                guard value > 0 else { continue }
                magnitude = value
            }
            let next = total.addingReportingOverflow(magnitude)
            guard !next.overflow else {
                return ReplicaBorrowTotal(amountMinor: nil, unavailableReason: "金额超出支持范围")
            }
            total = next.partialValue
        }
        return ReplicaBorrowTotal(amountMinor: total, unavailableReason: nil)
    }

    @MainActor static func borrowedAt(_ account: LedgerAccount, store: LedgerStore) -> Date? {
        if let origin = store.replicaLoanOrigin(for: account) { return origin.date }
        return account.openingBalanceDate > Date(timeIntervalSince1970: 0) ? account.openingBalanceDate : nil
    }
}

private enum ReplicaBorrowSheet: Identifiable {
    case add(ReplicaBorrowDirection, LedgerAssetDetailSession)
    case edit(UUID, LedgerAssetDetailSession)
    case payment(UUID, LedgerAssetDetailSession)
    case sort([UUID])
    var id: String {
        switch self {
        case .add(let direction, _): return "add-" + direction.id
        case .edit(let id, _): return "edit-" + id.uuidString
        case .payment(let id, _): return "payment-" + id.uuidString
        case .sort(let ids): return "sort-" + ids.map(\.uuidString).joined(separator: ",")
        }
    }
}

@MainActor private final class ReplicaBorrowNavigation: ObservableObject {
    @Published var direction: ReplicaBorrowDirection
    @Published var archived = false
    @Published var detailID: UUID?
    @Published var sheet: ReplicaBorrowSheet?
    @Published var pendingDeleteID: UUID?
    @Published var pendingArchiveID: UUID?
    @Published var error: String?
    init(direction: ReplicaBorrowDirection) { self.direction = direction }
}

struct ReplicaBorrowManager: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    var showBorrowedInAssets: Binding<Bool>
    var showLentInAssets: Binding<Bool>
    let assetOwnerOptions: LedgerAssetOwnerOptions
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var state: ReplicaBorrowNavigation

    init(store: LedgerStore, initialDirection: ReplicaBorrowDirection, close: @escaping () -> Void,
         showBorrowedInAssets: Binding<Bool>, showLentInAssets: Binding<Bool>,
         assetOwnerOptions: LedgerAssetOwnerOptions = .init(isMultiBookEnabled: true)) {
        self.store = store; self.close = close
        self.showBorrowedInAssets = showBorrowedInAssets; self.showLentInAssets = showLentInAssets
        self.assetOwnerOptions = assetOwnerOptions
        _state = StateObject(wrappedValue: ReplicaBorrowNavigation(direction: initialDirection))
    }

    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var secondary: Color { Color.primary.opacity(0.42) }
    private var members: [LedgerAccount] { ReplicaBorrowDisplay.members(store.assetDisplayAccounts(options: assetOwnerOptions, includesArchived: true, showsHidden: true), direction: state.direction, archived: state.archived) }
    private var showsInAssets: Binding<Bool> { state.direction == .borrowed ? showBorrowedInAssets : showLentInAssets }

    var body: some View {
        Group {
            if let id = state.detailID {
                VStack(spacing: 0) {
                    HStack {
                        Button { state.detailID = nil } label: { Image(systemName: "chevron.left").font(.system(size: 19)).frame(width: 34, height: 34).background(card, in: Circle()) }
                            .accessibilityLabel("返回" + (state.archived ? "已归档" : "") + state.direction.rawValue)
                        Spacer()
                    }.padding(.horizontal, 8).frame(height: 50)
                    ReplicaAccountDetail(store: store, accountID: id, assetDisplayOptions: assetOwnerOptions)
                }
            } else {
                VStack(spacing: 0) {
                    header
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(members) { account in accountRow(account) }
                        }.padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 18)
                    }.scrollIndicators(.hidden)
                }
                .overlay { if members.isEmpty { Text("暂无数据").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.primary.opacity(0.28)).position(x: 308, y: 292).allowsHitTesting(false) } }
            }
        }
        .frame(width: 616, height: 616).background(background).buttonStyle(.plain)
        .sheet(item: $state.sheet) { sheet in
            switch sheet {
            case .add(let direction, let session):
                ReplicaAccountCreation(store: store, initialTypeID: direction.typeID, canCommit: { allowsSheetWrite(session, accountID: nil) }, close: { state.sheet = nil })
            case .edit(let id, let session):
                ReplicaAccountCreation(store: store, editingAccountID: id, canCommit: { allowsSheetWrite(session, accountID: id) }, close: { state.sheet = nil })
            case .payment(let id, let session):
                ReplicaLoanPayment(store: store, accountID: id, close: { state.sheet = nil }, canCommit: { allowsSheetWrite(session, accountID: id) })
            case .sort(let ids):
                ReplicaAccountSortView(store: store, close: { state.sheet = nil }, accountIDs: ids)
            }
        }
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) {
            Button("好") { state.error = nil }
        } message: { Text(state.error ?? "") }
        .confirmationDialog("归档账户", isPresented: Binding(get: { state.pendingArchiveID != nil }, set: { if !$0 { state.pendingArchiveID = nil } }), titleVisibility: .visible) {
            Button("仅归档") {
                if let id = state.pendingArchiveID {
                    guard store.accounts.contains(where: { $0.id == id }) else { state.error = readOnlyMessage; state.pendingArchiveID = nil; return }
                    store.setAccountArchived(id, archived: true); state.error = store.accountMessage
                }
                state.pendingArchiveID = nil
            }
            Button("取消", role: .cancel) { state.pendingArchiveID = nil }
        } message: { Text("归档后仍保留账户和历史记录，不改变计入总资产设置。") }
        .alert("删除账户", isPresented: Binding(get: { state.pendingDeleteID != nil }, set: { if !$0 { state.pendingDeleteID = nil } })) {
            Button("取消", role: .cancel) { state.pendingDeleteID = nil }
            Button("删除", role: .destructive) {
                if let id = state.pendingDeleteID {
                    guard store.accounts.contains(where: { $0.id == id }) else { state.error = readOnlyMessage; state.pendingDeleteID = nil; return }
                    state.error = store.deleteAccountSafely(id)
                }
                state.pendingDeleteID = nil
            }
        } message: { Text("删除后无法恢复。含关联记录的账户暂不支持同时删除，可使用归档保留历史。") }
        .onChange(of: store.activeBookID) { _ in
            // Retain open edit/payment drafts; their captured session denies a foreign-book save.
            if case .sort = state.sheet { state.sheet = nil }
            state.pendingDeleteID = nil; state.pendingArchiveID = nil
        }
        .onExitCommand(perform: back)
        .background { ReplicaModalEscapeGuard(active: state.sheet == nil && state.error == nil && state.pendingDeleteID == nil && state.pendingArchiveID == nil, cancel: back) }
    }

    private var header: some View {
        HStack {
            Button(action: back) { Image(systemName: state.archived ? "chevron.left" : "xmark").font(.system(size: state.archived ? 19 : 20, weight: .regular)).foregroundStyle(Color.primary.opacity(0.9)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.09), lineWidth: 0.5)) }
                .accessibilityLabel(state.archived ? "返回借入借出管理" : "关闭借入借出管理")
            Spacer()
            if !state.archived {
                HStack(spacing: 0) {
                    Menu {
                        Menu("显示范围，" + (showsInAssets.wrappedValue ? "同时显示在资产首页" : "仅显示在当前页")) {
                            rangeChoice("仅显示在当前页", value: false)
                            rangeChoice("同时显示在资产首页", value: true)
                        }
                        Button("查看已归档") { state.archived = true }
                        Button("排序") {
                            guard members.allSatisfy(hasRecordAccess) else { state.error = readOnlyMessage; return }
                            state.sheet = .sort(members.map(\.id))
                        }.disabled(members.isEmpty || !members.allSatisfy(hasRecordAccess))
                            .help(members.allSatisfy(hasRecordAccess) ? "排序" : readOnlyMessage)
                    } label: { Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold)).frame(width: 36, height: 34) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 36, height: 34).accessibilityLabel("借入借出更多")
                    Button { state.sheet = .add(state.direction, openingSession(accountID: nil)) } label: { Image(systemName: "plus").font(.system(size: 22, weight: .regular)).frame(width: 36, height: 34) }.accessibilityLabel("添加" + state.direction.rawValue)
                }.padding(.horizontal, 2).background(card, in: Capsule()).overlay(Capsule().stroke(Color.primary.opacity(0.09), lineWidth: 0.5))
            }
        }.padding(.horizontal, 8).frame(height: 50)
            .overlay { directionPicker }
    }

    private var directionPicker: some View {
        HStack(spacing: 0) {
            ForEach(ReplicaBorrowDirection.allCases) { direction in
                Button { state.direction = direction } label: {
                    Text(state.archived ? direction.archivedTitle : direction.rawValue).font(.system(size: 12, weight: .semibold))
                        .frame(width: state.archived ? 90 : 44, height: 21)
                        .background(state.direction == direction ? (scheme == .dark ? Color.black : .white) : .clear, in: Capsule())
                }.accessibilityLabel(state.archived ? direction.archivedTitle : direction.rawValue)
                    .accessibilityAddTraits(state.direction == direction ? .isSelected : [])
            }
        }.padding(2).background(card, in: Capsule()).overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    private func rangeChoice(_ title: String, value: Bool) -> some View {
        Button { showsInAssets.wrappedValue = value } label: {
            HStack { Text(title); if showsInAssets.wrappedValue == value { Image(systemName: "checkmark") } }
        }
    }

    private func accountRow(_ account: LedgerAccount) -> some View {
        let row = Button { state.detailID = account.id } label: {
            HStack(spacing: 8) {
                ReplicaAccountGlyph(account: account, size: 29)
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.name).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                    Text("借款时间: " + loanDate(account)).font(.system(size: 10.5, weight: .medium)).foregroundStyle(secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(store.assetDisplayBalanceMinor(for: account.id, options: assetOwnerOptions).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—")
                    .font(.system(size: 13.5, weight: .medium)).lineLimit(1)
            }.padding(.horizontal, 14).frame(height: 50).frame(maxWidth: .infinity, alignment: .leading).background(card, in: RoundedRectangle(cornerRadius: 20)).contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .accessibilityLabel(account.name)
        .accessibilityValue((store.assetDisplayBalanceMinor(for: account.id, options: assetOwnerOptions).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—") + "，借款时间: " + loanDate(account))
        .contextMenu {
            Button("编辑") { requestEdit(account) }.disabled(!hasRecordAccess(account))
            Button(account.isArchived ? "取消归档" : "归档") { archiveAction(account) }.disabled(!hasRecordAccess(account))
            if !account.isArchived { Button(state.direction == .borrowed ? "还款" : "收款") { requestPayment(account) }.disabled(!hasRecordAccess(account)) }
            Button("删除", role: .destructive) { requestDelete(account) }.disabled(!hasRecordAccess(account))
        }
        return Group {
            if !hasRecordAccess(account) { row.accessibilityHint(readOnlyMessage) }
            else { accountRowWithActions(row, account: account) }
        }
    }
    @ViewBuilder private func accountRowWithActions<Row: View>(_ row: Row, account: LedgerAccount) -> some View {
        Group {
            // Named AX actions are exposed outermost first on this Mac.
            if account.isArchived {
                row.accessibilityAction(named: Text("删除")) { requestDelete(account) }
                    .accessibilityAction(named: Text("取消归档")) { archiveAction(account) }
                    .accessibilityAction(named: Text("编辑")) { requestEdit(account) }
            }
            else {
                row.accessibilityAction(named: Text("删除")) { requestDelete(account) }
                    .accessibilityAction(named: Text(state.direction == .borrowed ? "还款" : "收款")) { requestPayment(account) }
                    .accessibilityAction(named: Text("归档")) { archiveAction(account) }
                    .accessibilityAction(named: Text("编辑")) { requestEdit(account) }
            }
        }
    }

    private func loanDate(_ account: LedgerAccount) -> String {
        guard let date = ReplicaBorrowDisplay.borrowedAt(account, store: store) else { return "—" }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_Hans_CN"); formatter.dateFormat = "yyyy年M月d日"
        return formatter.string(from: date)
    }

    private var readOnlyMessage: String { "其他账本的资产仅可查看，请切换至归属账本后操作。" }
    private func hasRecordAccess(_ account: LedgerAccount) -> Bool { store.accounts.contains { $0.id == account.id } }
    private func openingSession(accountID: UUID?) -> LedgerAssetDetailSession {
        LedgerAssetDetailSession(openedInBookID: store.activeBookID,
            wasInRecordScope: accountID.map { id in store.accounts.contains { $0.id == id } } ?? true)
    }
    private func allowsSheetWrite(_ session: LedgerAssetDetailSession, accountID: UUID?) -> Bool {
        session.allowsWrites(activeBookID: store.activeBookID,
            isInRecordScope: accountID.map { id in store.accounts.contains { $0.id == id } } ?? true)
    }
    private func requestEdit(_ account: LedgerAccount) {
        guard hasRecordAccess(account) else { state.error = readOnlyMessage; return }
        state.sheet = .edit(account.id, openingSession(accountID: account.id))
    }
    private func requestPayment(_ account: LedgerAccount) {
        guard hasRecordAccess(account) else { state.error = readOnlyMessage; return }
        state.sheet = .payment(account.id, openingSession(accountID: account.id))
    }
    private func archiveAction(_ account: LedgerAccount) {
        guard hasRecordAccess(account) else { state.error = readOnlyMessage; return }
        if account.isArchived { store.setAccountArchived(account.id, archived: false); state.error = store.accountMessage }
        else { state.pendingArchiveID = account.id }
    }

    private func requestDelete(_ account: LedgerAccount) {
        guard hasRecordAccess(account) else { state.error = readOnlyMessage; return }
        if !store.accountLedgerRows(account.id).isEmpty {
            state.error = "此账户含有关联记录，当前版本暂不支持同时删除账户和记录。你可以使用归档保留历史。"
        } else { state.pendingDeleteID = account.id }
    }

    private func back() {
        if state.detailID != nil { state.detailID = nil }
        else if state.archived { state.archived = false }
        else { close() }
    }
}
