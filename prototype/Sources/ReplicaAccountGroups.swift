import SwiftUI

func replicaDefaultAssetGroup(_ account: LedgerAccount) -> String { account.defaultAssetGroupKey }

struct ReplicaAccountGlyph: View {
    let account: LedgerAccount
    var size: CGFloat = 29
    var body: some View {
        if let icon = account.customIconName {
            ReplicaIcon(name: icon, size: size * 0.7, template: !icon.hasPrefix("emoji_") && !icon.hasPrefix("color_")).frame(width: size, height: size).background(Color.yellow, in: Circle()).clipShape(Circle())
        } else if let name = account.bankName { ReplicaBankGlyph(name: name, size: size) } else { ReplicaAccountTypeGlyph(type: account.displayType, size: size) }

    }
}

struct ReplicaBankGlyph: View {
    let name: String
    var size: CGFloat = 29
    var body: some View { ReplicaIcon(name: name, size: size - 3, template: false).clipShape(Circle()).frame(width: size, height: size).background(Color.primary.opacity(0.25), in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1)) }
}

struct ReplicaAccountTypeGlyph: View {
    let type: LedgerAccountType
    var size: CGFloat = 29
    var body: some View {
        ReplicaIcon(name: type.icon, size: type.symbolOnly ? size * 0.52 : size - 3, template: false)
            .clipShape(Circle())
            .frame(width: size, height: size).background(type.symbolOnly ? Color(red: 1, green: 0.77, blue: 0.18) : Color.clear, in: Circle())
            .clipShape(Circle()).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
    }
}

@MainActor private final class AccountGroupsNavigation: ObservableObject {
    let assetSession: LedgerAssetDetailSession?
    @Published var collapsed: Set<String> = []
    @Published var editor = false
    @Published var editingID: UUID?
    @Published var name = ""
    @Published var error: String?
    @Published var pendingDelete: UUID?
    @Published var sortingGroups = false
    @Published var draggedGroup: String?
    @Published var groupDragOffset = CGSize.zero
    @Published var selectedAccount: LedgerAccount?
    @Published var detailID: UUID?
    @Published var addToGroupID: UUID?
    @Published var showsNewRecord = false
    @Published var emptyDeletionID: UUID?
    init(sortingGroups: Bool = false, assetSession: LedgerAssetDetailSession? = nil) { self.sortingGroups = sortingGroups; self.assetSession = assetSession }
}

struct ReplicaAccountGroups: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    var archived = false
    let close: () -> Void
    var initialSortingGroups = false
    let assetDisplayOptions: LedgerAssetOwnerOptions?
    @Environment(\.colorScheme) private var scheme
    @StateObject private var state = AccountGroupsNavigation()
    @MainActor init(store: LedgerStore, archived: Bool = false, close: @escaping () -> Void, initialSortingGroups: Bool = false, assetDisplayOptions: LedgerAssetOwnerOptions? = nil) {
        self.store = store; self.archived = archived; self.close = close
        self.initialSortingGroups = initialSortingGroups; self.assetDisplayOptions = assetDisplayOptions
        let session = assetDisplayOptions.map { _ in LedgerAssetDetailSession(openedInBookID: store.activeBookID, wasInRecordScope: true) }
        _state = StateObject(wrappedValue: AccountGroupsNavigation(sortingGroups: initialSortingGroups, assetSession: session))
    }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var displayCandidates: [LedgerAccount] {
        if let assetDisplayOptions { return store.assetDisplayAccounts(options: assetDisplayOptions, includesArchived: true, showsHidden: true) }
        return store.accounts
    }
    private var accounts: [LedgerAccount] { displayCandidates.filter { $0.isArchived == archived }.sorted { $0.sortOrder < $1.sortOrder } }
    private var readOnlyMessage: String { "其他账本的资产仅可查看，请切换至归属账本后操作。" }
    private var allowsContextWrites: Bool {
        state.assetSession?.allowsWrites(activeBookID: store.activeBookID, isInRecordScope: true) ?? true
    }
    private func entryCommitAuthorization(accountID: UUID) -> (() -> Bool)? {
        guard state.assetSession != nil else { return nil }
        return { allowsContextWrites && store.accounts.contains { $0.id == accountID } }
    }
    private func hasRecordAccess(_ account: LedgerAccount) -> Bool { allowsContextWrites && store.accounts.contains { $0.id == account.id } }
    private var canSortGroups: Bool { allowsContextWrites && displayCandidates.allSatisfy(hasRecordAccess) && Set(keys) == Set(store.assetGroupKeys) }
    private var groupWriteCandidates: [LedgerAccount] {
        guard assetDisplayOptions != nil else { return store.accounts }
        // A global group deletion also clears assignments outside the visible owner filter.
        // Inspect all members for authorization only; do not render this audit collection.
        return store.assetDisplayAccounts(options: .init(isMultiBookEnabled: true, ownerSelectionEnabled: false), includesArchived: true, showsHidden: true)
    }
    private func canWriteGroup(_ key: String) -> Bool { allowsContextWrites && groupWriteCandidates.filter { self.key($0) == key }.allSatisfy(hasRecordAccess) }

    private var keys: [String] {
        if !archived && assetDisplayOptions == nil { return store.assetGroupKeys }
        var result: [String] = []
        for account in accounts { let value = key(account); if !result.contains(value) { result.append(value) } }
        if !archived { for group in store.assetGroups where !result.contains(group.id.uuidString) { result.append(group.id.uuidString) } }
        return store.orderedAssetGroupKeys(result)
    }
    private func key(_ account: LedgerAccount) -> String { store.assetGroupKey(for: account) }
    private func name(_ key: String) -> String { store.assetGroupName(for: key) }
    private func back() { if state.editor { state.editor = false } else if state.sortingGroups { if initialSortingGroups { close() } else { state.sortingGroups = false } } else { close() } }
    var body: some View {
        Group {
        if let id = state.detailID {
            VStack(spacing: 0) {
                HStack {
                    Button { state.detailID = nil } label: { Image(systemName: "chevron.left").font(.system(size: 19)).frame(width: 34, height: 34).background(card, in: Circle()) }.accessibilityLabel(archived ? "返回已归档账户" : "返回资产分组")
                    Spacer()
                    Button { guard allowsContextWrites && store.accounts.contains(where: { $0.id == id }) else { state.error = readOnlyMessage; return }; state.showsNewRecord = true } label: { Image(systemName: "plus").font(.system(size: 21)).frame(width: 34, height: 34).background(card, in: Circle()) }.accessibilityLabel("添加账户账单").disabled(!allowsContextWrites || !store.accounts.contains(where: { $0.id == id }))
                }.padding(.horizontal, 8).frame(height: 50).overlay { Text("账户详情").font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }
                ReplicaAccountDetail(store: store, accountID: id, requestEmptyDeletion: { state.emptyDeletionID = $0 }, assetDisplayOptions: assetDisplayOptions)
            }.frame(width: 616, height: 616).background(background)
                .sheet(isPresented: $state.showsNewRecord) { EntryEditorView(store: store, entryID: nil, defaultAccountID: id, canCommit: entryCommitAuthorization(accountID: id)) }
                .background { ReplicaModalEscapeGuard(active: state.emptyDeletionID == nil) { state.detailID = nil } }
        } else {
        VStack(spacing: 0) {
            HStack {
                Button(action: back) { Image(systemName: !state.sortingGroups || initialSortingGroups ? "xmark" : "chevron.left").font(.system(size: 19)).frame(width: 34, height: 34).background(card, in: Circle()).overlay { if state.sortingGroups && scheme == .light { Circle().stroke(LinearGradient(colors: [Color.black.opacity(0.30), Color.black.opacity(0.07)], startPoint: .leading, endPoint: .topTrailing), lineWidth: 0.5) } } }.accessibilityLabel(!state.sortingGroups || initialSortingGroups ? "关闭" : "返回资产分组")
                Spacer()
                if !archived && !state.sortingGroups {
                    Button { guard allowsContextWrites else { state.error = readOnlyMessage; return }; state.editingID = nil; state.name = ""; state.editor = true } label: { Image(systemName: "plus").font(.system(size: 21)).frame(width: 34, height: 34).background(card, in: Circle()) }.accessibilityLabel("添加资产分组").disabled(!allowsContextWrites)
                } else { Color.clear.frame(width: 34, height: 34) }
            }.padding(.horizontal, 8).frame(height: state.sortingGroups ? 58 : 50).overlay { Text(archived ? "已归档账户" : !state.sortingGroups ? "资产分组" : "分组排序").font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }.offset(y: state.sortingGroups ? -4 : 0)
            ScrollView {
                if state.sortingGroups { groupSortRows }
                else {
                    VStack(spacing: 12) { ForEach(keys, id: \.self) { group in section(group) } }
                        .padding(.horizontal, 13)
                }
            }.scrollIndicators(.hidden)
        }.frame(width: 616, height: 616).background(background)
        .overlay { if archived && accounts.isEmpty { Text("暂无数据").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(white: scheme == .dark ? 0.35 : 0.6)).position(x: 308, y: 281) } }
        .buttonStyle(.plain)
        .allowsHitTesting(!state.editor && state.addToGroupID == nil).accessibilityHidden(state.editor || state.addToGroupID != nil)
        .overlay {
            if state.editor {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.editor = false }
                    VStack(spacing: 0) {
                        HStack {
                            Button { state.editor = false } label: { Image(systemName: "xmark").font(.system(size: 13)).frame(width: 28, height: 34) }.accessibilityLabel("取消分组编辑")
                            Spacer()
                            Button("完成") { guard allowsContextWrites && (state.editingID.map { canWriteGroup($0.uuidString) } ?? true) else { state.error = readOnlyMessage; return }; if let error = store.saveAssetGroup(id: state.editingID, name: state.name) { state.error = error } else { state.editor = false } }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue)
                        }.padding(.horizontal, 12).frame(height: 46)
                        .overlay { Text(state.editingID == nil ? "创建新分组" : "修改分组").font(.system(size: 14, weight: .semibold)).allowsHitTesting(false) }
                        TextField("请输入分组名称", text: $state.name).textFieldStyle(.plain).font(.system(size: 14)).padding(.horizontal, 10).frame(height: 36).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 11).padding(.top, 4).padding(.bottom, 15).accessibilityLabel("分组名称")
                    }.frame(width: 308).background(card, in: RoundedRectangle(cornerRadius: 19)).buttonStyle(.plain)
                }
            }
        }
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
        .alert("删除分组", isPresented: Binding(get: { state.pendingDelete != nil }, set: { if !$0 { state.pendingDelete = nil } })) {
            Button("取消", role: .cancel) { state.pendingDelete = nil }
            Button("确定删除", role: .destructive) { guard let id = state.pendingDelete, canWriteGroup(id.uuidString) else { state.error = readOnlyMessage; state.pendingDelete = nil; return }; state.error = store.deleteAssetGroup(id); state.pendingDelete = nil }
        } message: { Text("该分组下包含资产账户，如果删除该分组，所包含的账户将被归属到默认分组中，请确定是否执行删除？") }
        .popover(item: $state.selectedAccount) { account in accountActions(account) }
        .overlay {
            if let id = state.addToGroupID {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.addToGroupID = nil }
                    ReplicaAccountPanel(store: store, selectedID: nil, groupStyle: true, close: { state.addToGroupID = nil }, add: {}) { accountID in
                        guard let accountID else { return nil }
                        guard canWriteGroup(id.uuidString), store.accounts.contains(where: { $0.id == accountID }) else { return readOnlyMessage }
                        let error = store.assignAssetGroup(accountID: accountID, groupID: id)
                        if error == nil { state.addToGroupID = nil }
                        return error
                    }
                }
            }
        }
        .background { ReplicaModalEscapeGuard(active: state.error == nil && state.pendingDelete == nil && state.selectedAccount == nil && state.addToGroupID == nil, cancel: back) }
        }
        }
        .allowsHitTesting(state.emptyDeletionID == nil).accessibilityHidden(state.emptyDeletionID != nil)
        .overlay {
            if let id = state.emptyDeletionID {
                ZStack { Color.clear.contentShape(Rectangle());ReplicaEmptyAccountDeletion(store: store, accountID: id, close: { state.emptyDeletionID = nil; if !store.accounts.contains(where: { $0.id == id }) { state.detailID = nil } }, canDelete: { allowsContextWrites && store.accounts.contains(where: { $0.id == id }) }).offset(y: 16.5) }.id(id)
            }
        }
    }
    private func displayedGroupBalance(_ members: [LedgerAccount]) -> String {
        var value: Int64 = 0
        for account in members {
            let projected: Int64?
            if let assetDisplayOptions { projected = store.assetDisplayBaseBalanceMinor(for: account.id, options: assetDisplayOptions) }
            else { projected = store.displayAssetBalanceMinor(for: account.id) }
            guard let balance = projected else { return "—" }
            let (sum, overflow) = value.addingReportingOverflow(balance)
            guard !overflow else { return "—" }
            value = sum
        }
        guard value != Int64.min else { return "—" }
        return (value < 0 ? "欠款: " : "余额: ") + moneyDisplay.amount(abs(value))
    }
    private func section(_ group: String) -> some View {
        let members = accounts.filter { key($0) == group }
        return VStack(spacing: 8) {
            HStack {
                Button {
                    if state.collapsed.contains(group) { state.collapsed.remove(group) } else { state.collapsed.insert(group) }
                } label: {
                    HStack(spacing: 4) { Text(name(group) + (archived ? "" : UUID(uuidString: group) == nil ? "(默认)" : "(自定义)")); Image(systemName: state.collapsed.contains(group) ? "chevron.right" : "chevron.down").font(.system(size: 9)); Spacer() }
                }.accessibilityLabel("展开或折叠资产分组" + name(group))
                if archived, members.contains(where: { $0.kind == .loan }) {
                    Text(displayedGroupBalance(members)).font(.system(size: 10, weight: .semibold))
                }
                if !archived && !state.sortingGroups {
                    if let id = UUID(uuidString: group) {
                        Button { guard canWriteGroup(group) else { state.error = readOnlyMessage; return }; state.addToGroupID = id } label: { Image(systemName: "plus").frame(width: 26, height: 24) }.accessibilityLabel("向" + name(group) + "添加账户").disabled(!canWriteGroup(group))
                    }
                    Menu {
                        if let id = UUID(uuidString: group) {
                            Button("修改") { guard canWriteGroup(group) else { state.error = readOnlyMessage; return }; state.editingID = id; state.name = name(group); state.editor = true }.disabled(!canWriteGroup(group))
                        }
                        Button("排序") { guard canSortGroups else { state.error = readOnlyMessage; return }; if let error = store.assetGroupOrderMessage { state.error = error } else { state.sortingGroups = true } }.disabled(!canSortGroups)
                        if let id = UUID(uuidString: group) { Button("删除", role: .destructive) { guard canWriteGroup(group) else { state.error = readOnlyMessage; return }; if members.isEmpty { state.error = store.deleteAssetGroup(id) } else { state.pendingDelete = id } }.disabled(!canWriteGroup(group)) }
                    } label: { Image(systemName: "ellipsis").frame(width: 26, height: 24) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(name(group) + "的更多操作")
                }
            }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.47)).padding(.horizontal, 7).frame(height: 22)
            if !state.collapsed.contains(group) {
                VStack(spacing: 0) {
                    if members.isEmpty {
                        Text("当前分组暂无账户").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 50)
                    }
                    ForEach(members) { account in
                        HStack(spacing: 8) {
                            Button { if archived || !hasRecordAccess(account) { state.detailID = account.id } else { state.selectedAccount = account } } label: {
                                HStack(spacing: 8) {
                                    ReplicaAccountGlyph(account: account)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 4) { Text(account.name).font(.system(size: 13, weight: .semibold)); if account.includesInAssets == false { Text("不计入").font(.system(size: 9)).foregroundStyle(.secondary).padding(.horizontal, 3).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 3)) } }
                                        Text(account.displayType.title).font(.system(size: 11)).foregroundStyle(.secondary)
                                    }; Spacer(); Text(displayedBalance(account).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—").font(.system(size: 14))
                                }.frame(maxWidth: .infinity).contentShape(Rectangle())
                            }.accessibilityLabel("分组中的账户" + account.name)

                        }.padding(.horizontal, 14).frame(height: 50)
                        if account.id != members.last?.id { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 14) }
                    }
                }.background(card, in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }
    private func displayedBalance(_ account: LedgerAccount) -> Int64? {
        if let assetDisplayOptions { return store.assetDisplayBalanceMinor(for: account.id, options: assetDisplayOptions) }
        return store.displayBalanceMinor(for: account.id)
    }
    private var groupSortRows: some View {
        VStack(spacing: 0) {
            ForEach(keys, id: \.self) { group in
                HStack {
                    Text(name(group)).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: "line.3.horizontal").font(.system(size: 17)).foregroundStyle(Color.primary.opacity(0.45))
                        .frame(width: 26, height: 38).accessibilityLabel("对" + name(group) + "重新排序")
                }.padding(.leading, 19).padding(.trailing, 14).frame(height: 38)
                    .background(Color(white: scheme == .dark ? 0.12 : 1))
                    .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.18)).frame(height: 0.5) }
                    .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.18)).frame(height: 0.5) }
                    .contentShape(Rectangle())
                    .offset(y: state.draggedGroup == group ? state.groupDragOffset.height : 0)
                    .zIndex(state.draggedGroup == group ? 1 : 0)
                    .gesture(DragGesture(minimumDistance: 6).onChanged { value in
                        guard canSortGroups else { return }; state.draggedGroup = group; state.groupDragOffset = value.translation
                    }.onEnded { value in
                        moveGroup(group, by: Int((value.translation.height / 38).rounded()))
                        state.draggedGroup = nil; state.groupDragOffset = .zero
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name(group)).accessibilityValue("对" + name(group) + "重新排序")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: Text("上移")) { moveGroup(group, by: -1) }
                    .accessibilityAction(named: Text("下移")) { moveGroup(group, by: 1) }
            }
        }
    }
    private func moveGroup(_ group: String, by offset: Int) {
        guard canSortGroups else { state.error = readOnlyMessage; return }
        var reordered = keys
        guard let from = reordered.firstIndex(of: group), !reordered.isEmpty else { return }
        let to = min(max(0, from + offset), reordered.count - 1)
        guard from != to else { return }
        reordered.remove(at: from); reordered.insert(group, at: to)
        state.error = store.reorderAssetGroups(reordered)
    }
    private func accountActions(_ account: LedgerAccount) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if archived {
                Button("恢复账户") { guard hasRecordAccess(account) else { state.error = readOnlyMessage; return }; store.setAccountArchived(account.id, archived: false); state.error = store.accountMessage; state.selectedAccount = nil }.disabled(!hasRecordAccess(account)).frame(height: 36)
            } else {
                Button("移回默认分组") { guard hasRecordAccess(account) else { state.error = readOnlyMessage; return }; state.error = store.assignAssetGroup(accountID: account.id, groupID: nil); state.selectedAccount = nil }.disabled(!hasRecordAccess(account)).frame(height: 36)
                ForEach(store.assetGroups) { group in
                    Button("移至" + group.name) { guard hasRecordAccess(account), canWriteGroup(group.id.uuidString) else { state.error = readOnlyMessage; return }; state.error = store.assignAssetGroup(accountID: account.id, groupID: group.id); state.selectedAccount = nil }.disabled(!hasRecordAccess(account) || !canWriteGroup(group.id.uuidString)).frame(height: 36)
                }
            }
        }.padding(.horizontal, 14).frame(minWidth: 160).buttonStyle(.plain)
    }
}
