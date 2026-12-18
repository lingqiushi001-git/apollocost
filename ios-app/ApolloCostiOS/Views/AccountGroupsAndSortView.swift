import ApolloCostCore
import SwiftUI

struct AccountGroupsAndSortView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case groups = "资产分组"
        case archived = "已归档"
        case recordOrder = "记账排序"

        var id: Self { self }
    }

    private enum Editor: Identifiable {
        case name(UUID?)
        case move(LedgerAccount)
        case addMember(UUID)

        var id: String {
            switch self {
            case .name(let id): "name-" + (id?.uuidString ?? "new")
            case .move(let account): "move-" + account.id.uuidString
            case .addMember(let id): "member-" + id.uuidString
            }
        }
    }

    private enum Confirmation {
        case delete(LedgerAssetGroup)
        case restore(LedgerAccount)

        var title: String {
            switch self {
            case .delete(let group): "删除“\(group.name)”？"
            case .restore(let account): "恢复“\(account.name)”？"
            }
        }

        var message: String {
            switch self {
            case .delete: "该分组内的账户将回到各自的默认分组。"
            case .restore: "恢复后，账户将遵循原有的记账可用设置。"
            }
        }
    }

    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @State private var tab: Tab
    @State private var bookID: UUID?
    @State private var hasOpened = false
    @State private var invalidated = false
    @State private var collapsed: Set<String> = []
    @State private var sortingGroups = false
    @State private var editor: Editor?
    @State private var groupName = ""
    @State private var editorError: String?
    @State private var confirmation: Confirmation?
    @State private var notice: String?
    private let showsTabs: Bool

    init(initialTab: Tab = .groups, showsTabs: Bool = true) {
        _tab = State(initialValue: initialTab)
        self.showsTabs = showsTabs
    }

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var ownerEnabled: Bool { preferences.assetOwnerBookEnabled ?? false }
    private var asOfToday: Bool { preferences.assetsOnlyThroughToday ?? true }
    private var hideAssets: Bool { preferences.hidesAssetAmounts ?? false }
    private var ownerOptions: LedgerAssetOwnerOptions {
        AssetPreferences.ownerOptions(store: store, enabled: ownerEnabled)
    }
    private var scopeChanged: Bool { invalidated || (hasOpened && store.activeBookID != bookID) }
    private var canWrite: Bool { !scopeChanged && controller.canWrite(bookID: bookID) }
    private var scopedAccounts: Set<UUID> { Set(store.accounts.map(\.id)) }
    private var archivedAndCurrentAccounts: [LedgerAccount] {
        store.assetDisplayAccounts(options: ownerOptions, includesArchived: true, showsHidden: true)
    }
    private var navigationTitle: String {
        switch tab {
        case .groups: sortingGroups ? "分组排序" : "资产分组"
        case .archived: "已归档账户"
        case .recordOrder: "记账账户排序"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if scopeChanged {
                ContentUnavailableView("当前账本已变化", systemImage: "books.vertical",
                                       description: Text("请返回后重新打开账户管理。"))
            } else {
                if showsTabs {
                    Picker("账户管理", selection: $tab) {
                        ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                switch tab {
                case .groups:
                    if sortingGroups { groupOrder }
                    else { accountGroups(archived: false) }
                case .archived:
                    accountGroups(archived: true)
                case .recordOrder:
                    recordOrder
                }
            }
        }
        .background(theme.background)
        .foregroundStyle(theme.text)
        .tint(theme.accentText)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { toolbarAction } }
        .onAppear {
            guard !hasOpened else { return }
            bookID = store.activeBookID
            hasOpened = true
        }
        .onReceive(store.$activeBookID) { activeBookID in
            guard hasOpened, activeBookID != bookID else { return }
            invalidated = true
            editor = nil
            confirmation = nil
            notice = nil
        }
        .onChange(of: tab) { _, _ in sortingGroups = false }
        .sheet(item: $editor) { request in editorSheet(request) }
        .alert(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { request in
            confirmationActions(request)
        } message: { Text($0.message) }
        .alert("账户管理", isPresented: Binding(
            get: { notice != nil }, set: { if !$0 { notice = nil } }
        )) {
            Button("好", role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
    }

    @ViewBuilder private var toolbarAction: some View {
        if !scopeChanged {
            switch tab {
            case .groups:
                if sortingGroups {
                    Button("完成") { sortingGroups = false }
                } else {
                    Menu {
                        Button("新建分组", systemImage: "plus") { editName(nil) }
                        Button("分组排序", systemImage: "arrow.up.arrow.down") {
                            guard canWrite else { return }
                            notice = store.assetGroupReorderingError(in: bookID)
                            if notice == nil { sortingGroups = true }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("资产分组操作")
                        .disabled(!canWrite)
                }
            case .archived:
                EmptyView()
            case .recordOrder:
                Button("重置") {
                    guard canWrite else { return }
                    notice = store.resetRecordAccountOrder(in: bookID)
                }.disabled(!canWrite || store.recordAccounts(in: bookID).isEmpty)
            }
        }
    }

    private func accountGroups(archived: Bool) -> some View {
        let members = archivedAndCurrentAccounts.filter { $0.isArchived == archived }
        let grouped = Dictionary(grouping: members, by: store.assetGroupKey(for:))
        let managedKeys = store.managedAssetGroupKeys(options: ownerOptions)
        let keys = archived
            ? store.orderedAssetGroupKeys(managedKeys + grouped.keys.filter { !managedKeys.contains($0) }.sorted())
                .filter { grouped[$0] != nil }
            : managedKeys
        return LedgerForm {
            if keys.isEmpty {
                ContentUnavailableView("暂无已归档账户", systemImage: "archivebox")
            }
            ForEach(keys, id: \.self) { key in
                let accounts = grouped[key] ?? []
                Section {
                    if !collapsed.contains(key) {
                        if accounts.isEmpty {
                            Text("当前分组暂无账户").font(.subheadline).foregroundStyle(theme.muted)
                        }
                        ForEach(accounts) { account in accountRow(account) }
                    }
                } header: {
                    groupHeader(key, count: accounts.count, archived: archived)
                }
            }
        }
    }

    private func groupHeader(_ key: String, count: Int, archived: Bool) -> some View {
        HStack {
            Button {
                if collapsed.contains(key) { collapsed.remove(key) }
                else { collapsed.insert(key) }
            } label: {
                Label(store.assetGroupName(for: key), systemImage: collapsed.contains(key) ? "chevron.right" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .accessibilityValue(collapsed.contains(key) ? "已折叠" : "已展开")
            Text(String(count)).monospacedDigit()
            Spacer()
            if !archived, let group = store.assetGroups.first(where: { $0.id.uuidString == key }) {
                Menu {
                    Button("添加账户", systemImage: "person.badge.plus") { openEditor(.addMember(group.id)) }
                    Button("重命名", systemImage: "pencil") { editName(group) }
                    Button("删除分组", systemImage: "trash", role: .destructive) { confirmation = .delete(group) }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.body).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(group.name + "的操作")
                .disabled(!canWrite || !store.canManageAssetGroup(key, in: bookID))
            }
        }.foregroundStyle(theme.muted)
    }

    private func accountRow(_ account: LedgerAccount) -> some View {
        HStack {
            NavigationLink { AccountDetailView(accountID: account.id) } label: {
                accountLabel(account, asset: true)
            }
            if canWrite && scopedAccounts.contains(account.id) {
                Menu {
                    if account.isArchived {
                        Button("更改为" + (account.includesInAssets == false ? "计入资产" : "不计入资产")) {
                            guard canWrite else { return }
                            notice = store.updateManagedAccountArchive(account.id, in: bookID, archived: true,
                                                                        includesInAssets: account.includesInAssets == false)
                        }
                        Button("恢复账户", systemImage: "arrow.uturn.backward") { confirmation = .restore(account) }
                    } else {
                        Button("移动到账户分组", systemImage: "folder") { openEditor(.move(account)) }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(account.name + "的操作")
            }
        }
    }

    private func accountLabel(_ account: LedgerAccount, asset: Bool) -> some View {
        let details = [account.displayType.title, asset && account.includesInAssets == false ? "不计入资产" : nil,
                       account.isHidden ? "已隐藏" : nil, scopedAccounts.contains(account.id) ? nil : "其他账本 · 只读"]
        let cutoff = LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: asOfToday, now: .now)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(account.name).font(.subheadline.weight(.semibold))
                Text(details.compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(theme.muted)
            }
            Spacer(minLength: 8)
            if asset {
                if hideAssets {
                    Text("••••").accessibilityLabel("金额已隐藏")
                } else {
                    let balance = store.assetDisplayBalanceMinor(for: account.id, options: ownerOptions, asOf: cutoff)
                    Text(balance.map { LedgerCurrency.display($0, code: account.currencyCode) } ?? "—").monospacedDigit()
                }
            } else {
                Text(account.currencyCode).font(.caption).foregroundStyle(theme.muted)
            }
        }
    }

    private var groupOrder: some View {
        let options = LedgerAssetOwnerOptions(isMultiBookEnabled: true)
        let keys = store.managedAssetGroupKeys(options: options)
        return reorderingList {
            Section {
                ForEach(keys, id: \.self) { key in
                    Text(store.assetGroupName(for: key)).moveDisabled(!canWrite)
                }.onMove { offsets, destination in
                    guard canWrite else { return }
                    guard keys == store.managedAssetGroupKeys(options: options) else {
                        notice = "分组顺序已变化，请重新拖动。"
                        return
                    }
                    var order = keys
                    order.move(fromOffsets: offsets, toOffset: destination)
                    notice = store.reorderManagedAssetGroups(order, in: bookID)
                }
            }
        }
    }

    private var recordOrder: some View {
        let ordered = store.recordAccounts(in: bookID)
        return reorderingList {
            if ordered.isEmpty {
                ContentUnavailableView("暂无可记账账户", systemImage: "wallet.bifold")
            } else {
                Section {
                    ForEach(ordered) { account in
                        accountLabel(account, asset: false).moveDisabled(!canWrite)
                    }.onMove { offsets, destination in
                        guard canWrite else { return }
                        var order = ordered.map(\.id)
                        guard order == store.recordAccounts(in: bookID).map(\.id) else {
                            notice = "记账账户顺序已变化，请重新拖动。"
                            return
                        }
                        order.move(fromOffsets: offsets, toOffset: destination)
                        notice = store.reorderRecordAccounts(order, in: bookID)
                    }
                } footer: {
                    Text("拖动可调整快捷记账中的账户顺序。")
                }
            }
        }
    }

    private func reorderingList<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        List { content().listRowBackground(theme.card) }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
    }

    private func editName(_ group: LedgerAssetGroup?) {
        groupName = group?.name ?? ""
        openEditor(.name(group?.id))
    }

    private func openEditor(_ request: Editor) {
        editorError = nil
        editor = request
    }

    private func editorSheet(_ request: Editor) -> some View {
        NavigationStack {
            LedgerForm {
                switch request {
                case .name:
                    TextField("分组名称", text: $groupName)
                case .move(let account):
                    groupDestinations(for: account)
                case .addMember(let groupID):
                    let accounts = archivedAndCurrentAccounts.filter {
                        !$0.isArchived && scopedAccounts.contains($0.id) && $0.assetGroupID != groupID
                    }
                    if accounts.isEmpty {
                        ContentUnavailableView("暂无可添加的账户", systemImage: "tray")
                    }
                    ForEach(accounts) { account in
                        Button { assign(account.id, to: groupID) } label: {
                            LabeledContent(account.name, value: store.assetGroupName(for: store.assetGroupKey(for: account)))
                        }
                    }
                }
                if let editorError { Text(editorError).foregroundStyle(theme.expense) }
            }
            .navigationTitle(editorTitle(request))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { editor = nil } }
                if case .name(let id) = request {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            guard canWrite else { return }
                            editResult(store.saveManagedAssetGroup(id: id, name: groupName, in: bookID))
                        }.disabled(!canWrite || groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    @ViewBuilder private func groupDestinations(for account: LedgerAccount) -> some View {
        Button("移回默认分组 · " + account.defaultAssetGroupKey) { assign(account.id, to: nil) }
            .disabled(!canWrite || account.assetGroupID == nil)
        ForEach(store.assetGroups) { group in
            Button(group.name) { assign(account.id, to: group.id) }
                .disabled(!canWrite || account.assetGroupID == group.id ||
                          !store.canManageAssetGroup(group.id.uuidString, in: bookID))
        }
    }

    private func editorTitle(_ request: Editor) -> String {
        switch request {
        case .name(let id): id == nil ? "新建分组" : "重命名分组"
        case .move: "移动账户"
        case .addMember: "添加账户"
        }
    }

    private func assign(_ accountID: UUID, to groupID: UUID?) {
        guard canWrite else { return }
        editResult(store.assignManagedAssetGroup(accountID: accountID, groupID: groupID, in: bookID))
    }

    private func editResult(_ error: String?) {
        if let error { editorError = error }
        else { editor = nil }
    }

    @ViewBuilder private func confirmationActions(_ request: Confirmation) -> some View {
        Button("取消", role: .cancel) {}
        switch request {
        case .delete(let group):
            Button("删除分组", role: .destructive) {
                guard canWrite else { return }
                notice = store.deleteManagedAssetGroup(group.id, in: bookID)
            }
        case .restore(let account):
            if account.includesInAssets == false {
                Button("恢复并计入资产") { restore(account.id, includesInAssets: true) }
                Button("恢复，继续不计入资产") { restore(account.id, includesInAssets: false) }
            } else {
                Button("恢复账户") { restore(account.id, includesInAssets: nil) }
            }
        }
    }

    private func restore(_ id: UUID, includesInAssets: Bool?) {
        guard canWrite else { return }
        notice = store.updateManagedAccountArchive(id, in: bookID, archived: false,
                                                   includesInAssets: includesInAssets)
    }
}
