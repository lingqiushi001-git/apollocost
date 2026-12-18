import ApolloCostCore
import SwiftUI

enum AssetPreferences {
    @MainActor static func ownerOptions(store: LedgerStore, enabled: Bool) -> LedgerAssetOwnerOptions {
        LedgerAssetOwnerOptions(isMultiBookEnabled: store.books.count > 1, ownerSelectionEnabled: enabled)
    }
}

struct AssetsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    private enum Route: Hashable { case borrowed, lent, groups, archived, recordOrder }
    @State private var path: [Route] = []
    @State private var collapsed: Set<String> = []
    @State private var today = Date()
    @State private var add = false
    @State private var rates = false
    @State private var planSheet: PlanDestination?
    @State private var preferenceError: String?

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var hidden: Bool { preferences.hidesAssetAmounts ?? false }
    private var asOfToday: Bool { preferences.assetsOnlyThroughToday ?? true }
    private var ownerEnabled: Bool { preferences.assetOwnerBookEnabled ?? false }
    private var showBorrowed: Bool {
        (preferences.showsBorrowShortcuts ?? true) && (preferences.showBorrowedInAssets ?? true)
    }
    private var showLent: Bool {
        (preferences.showsBorrowShortcuts ?? true) && (preferences.showLentInAssets ?? true)
    }
    private var ownerOptions: LedgerAssetOwnerOptions {
        AssetPreferences.ownerOptions(store: store, enabled: ownerEnabled)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                let cutoff = LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: asOfToday, now: today)
                let accounts = store.filteredAssetDisplayAccounts(
                    options: ownerOptions,
                    showsBorrowed: showBorrowed,
                    showsLent: showLent
                )
                let groups = Dictionary(grouping: accounts, by: store.assetGroupKey(for:))
                LazyVStack(alignment: .leading, spacing: 14) {
                    summary(cutoff: cutoff)
                    PlanDueBanners { planSheet = $0 }
                    if showBorrowed || showLent {
                        HStack(spacing: 12) {
                            if showBorrowed { contractShortcut(.borrowed, cutoff: cutoff) }
                            if showLent { contractShortcut(.lent, cutoff: cutoff) }
                        }
                    }
                    HStack {
                        bookSelector
                        Spacer()
                        Button { add = true } label: { Label("新建账户", systemImage: "plus") }
                    }.font(.subheadline.weight(.semibold))
                    ForEach(store.managedAssetGroupKeys(options: ownerOptions), id: \.self) { key in
                        accountGroup(key, members: groups[key] ?? [], cutoff: cutoff)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 12)
            }
            .background(theme.background)
            .navigationTitle("资产与账户")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .borrowed: BorrowManagerView(initialDirection: .borrowed)
                case .lent: BorrowManagerView(initialDirection: .lent)
                case .groups: AccountGroupsAndSortView(initialTab: .groups)
                case .archived: AccountGroupsAndSortView(initialTab: .archived)
                case .recordOrder: AccountGroupsAndSortView(initialTab: .recordOrder)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { planSheet = .installments } label: { Label("消费分期", systemImage: "creditcard.and.123") }
                        Button { planSheet = .recurring } label: { Label("周期记账", systemImage: "calendar.badge.clock") }
                        Button { path.append(.borrowed) } label: { Label("借入借出", systemImage: "arrow.left.arrow.right") }
                        Button { path.append(.groups) } label: { Label("资产分组", systemImage: "folder") }
                        Button { path.append(.archived) } label: { Label("已归档账户", systemImage: "archivebox") }
                        Button { path.append(.recordOrder) } label: { Label("记账账户排序", systemImage: "arrow.up.arrow.down") }
                        Divider()
                        Button { add = true } label: { Label("开户引导", systemImage: "plus") }
                        Button { rates = true } label: { Label("汇率", systemImage: "globe") }
                        if store.books.count > 1 {
                            Toggle("按归属账本展示", isOn: Binding(
                                get: { ownerEnabled },
                                set: { value in preferenceError = store.updateRecordPreferences { $0.assetOwnerBookEnabled = value } }
                            ))
                        }
                        Toggle("显示隐藏账户与账单", isOn: Binding(get: { store.showsHiddenAccountsAndBills },
                                                          set: store.setShowsHiddenAccountsAndBills))
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("资产管理")
                }
            }
        }
        .onAppear { today = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = .now }
        .sheet(isPresented: $add) { AccountCreationSheet() }
        .sheet(item: $planSheet) { $0.destination }
        .sheet(isPresented: $rates) { CurrencySettingsView() }
        .alert("设置未保存", isPresented: Binding(get: { preferenceError != nil }, set: { if !$0 { preferenceError = nil } })) {
            Button("好", role: .cancel) { preferenceError = nil }
        } message: {
            Text(preferenceError ?? "")
        }
    }

    @ViewBuilder private var bookSelector: some View {
        if store.books.filter({ !$0.isArchived }).count > 1 {
            Menu {
                ForEach(store.books.filter { !$0.isArchived }) { book in
                    Button { store.selectBook(book.id) } label: {
                        if book.id == store.activeBookID { Label(book.name, systemImage: "checkmark") }
                        else { Text(book.name) }
                    }
                }
            } label: { Label(store.activeBook?.name ?? "选择账本", systemImage: "books.vertical") }
        } else { Text(store.activeBook?.name ?? "账户") }
    }

    private func display(_ amount: Int64?, _ code: String = "CNY") -> String {
        hidden ? "••••" : amount.map { LedgerCurrency.display($0, code: code) } ?? "—"
    }

    private func summary(cutoff: Date?) -> some View {
        let totals = store.assetDisplayTotals(options: ownerOptions, asOf: cutoff)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("净资产折合 CNY").font(.subheadline).foregroundStyle(theme.muted)
                Spacer()
                Button {
                    preferenceError = store.updateRecordPreferences { $0.hidesAssetAmounts = !hidden }
                } label: {
                    Image(systemName: hidden ? "eye.slash" : "eye").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(hidden ? "显示资产金额" : "隐藏资产金额")
            }
            Text(display(totals?.net)).ledgerHero(34).minimumScaleFactor(0.55).lineLimit(1)
            HStack {
                assetMetric("总资产", display(totals?.assets), theme.income)
                Spacer()
                assetMetric("总负债", display(totals?.liabilities), theme.expense)
            }
            if totals == nil { Text("资产估值暂不可用").foregroundStyle(theme.muted).font(.caption) }
            Divider()
            Toggle("仅统计至今日", isOn: Binding(
                get: { asOfToday },
                set: { value in preferenceError = store.updateRecordPreferences { $0.assetsOnlyThroughToday = value } }
            )).font(.subheadline)
        }.ledgerCard(radius: 22)
    }

    private func contractShortcut(_ direction: BorrowDirection, cutoff: Date?) -> some View {
        let total = store.borrowContractSummary(typeID: direction.rawValue, options: ownerOptions, asOf: cutoff)
        return Button {
            path.append(direction == .borrowed ? .borrowed : .lent)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(direction.outstanding).font(.caption).foregroundStyle(theme.muted)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.muted)
                }
                Text(display(total.amountMinor)).font(.subheadline.bold()).monospacedDigit()
                if let reason = total.unavailableReason { Text(reason).font(.caption2).foregroundStyle(theme.muted) }
            }.frame(maxWidth: .infinity, alignment: .leading).ledgerCard()
        }.buttonStyle(.plain)
    }

    private func assetMetric(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(theme.muted)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(color).monospacedDigit()
        }
    }

    private func accountGroup(_ key: String, members: [LedgerAccount], cutoff: Date?) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { !members.isEmpty && !collapsed.contains(key) }, set: { expanded in
            if expanded { collapsed.remove(key) } else { collapsed.insert(key) }
        })) {
            ForEach(members) { account in
                Divider()
                NavigationLink { AccountDetailView(accountID: account.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(account.name).font(.subheadline.bold())
                            Text(metadata(account)).font(.caption).foregroundStyle(theme.muted)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(display(store.assetDisplayBalanceMinor(for: account.id, options: ownerOptions, asOf: cutoff), account.currencyCode))
                            if account.currencyCode != "CNY" {
                                Text("≈ " + display(store.assetDisplayBaseBalanceMinor(for: account.id, options: ownerOptions, asOf: cutoff)))
                                    .font(.caption).foregroundStyle(theme.muted)
                            }
                        }.monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.muted)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        } label: {
            HStack {
                Text(store.assetGroupName(for: key)).font(.headline)
                Text(String(members.count)).foregroundStyle(theme.muted).font(.caption.monospacedDigit())
                Spacer()
                if !members.isEmpty {
                    let subtotal = display(groupBalance(members, cutoff: cutoff))
                    Text(subtotal).font(.subheadline.monospacedDigit())
                        .accessibilityLabel("分组折合余额 " + subtotal)
                }
            }.frame(minHeight: 32)
        }.disabled(members.isEmpty).ledgerCard()
    }

    private func groupBalance(_ accounts: [LedgerAccount], cutoff: Date?) -> Int64? {
        store.assetGroupBaseTotalMinor(for: accounts, options: ownerOptions, asOf: cutoff)
    }

    private func metadata(_ account: LedgerAccount) -> String {
        var parts = [account.displayType.title, account.currencyCode]
        if store.books.count > 1 {
            let owner = LedgerAssetOwnerDisplay.ownerBookID(bookID: account.bookID, visibleInAllBooks: account.visibleInAllBooks)
            parts.append(owner.flatMap { id in store.books.first { $0.id == id }?.name } ?? "所有账本")
        }
        if account.isHidden { parts.append("已隐藏") }
        return parts.joined(separator: " · ")
    }
}
