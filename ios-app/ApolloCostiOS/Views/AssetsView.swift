import ApolloCostCore
import SwiftUI
import UIKit

enum AssetPreferences {
    @MainActor static func ownerOptions(store: LedgerStore, enabled: Bool) -> LedgerAssetOwnerOptions {
        LedgerAssetOwnerOptions(isMultiBookEnabled: store.books.count > 1, ownerSelectionEnabled: enabled)
    }
}

struct AssetsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dynamicTypeSize) private var dynamicType
    private enum Route: Hashable { case borrowed, groups, archived, recordOrder }
    @State private var path: [Route] = []
    @State private var collapsed: Set<String> = []
    @State private var today = Date()
    @State private var add = false
    @State private var showsCardSettings = false
    @State private var planSheet: PlanDestination?
    @State private var preferenceError: String?
    @State private var preferredMode: LedgerIOSAssetGroupingMode? = nil
    @State private var selectedCustomGroupID: UUID? = nil

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var hidden: Bool { preferences.hidesAssetAmounts ?? false }
    private var targetCurrency: String {
        guard let code = preferences.assetDisplayCurrencyCode, LedgerCurrency.codes.contains(code) else { return "CNY" }
        return code
    }
    private var convertsToDisplayCurrency: Bool { preferences.convertsAssetsToDisplayCurrency ?? true }
    private var asOfToday: Bool { preferences.assetsOnlyThroughToday ?? true }
    private var ownerEnabled: Bool { preferences.assetOwnerBookEnabled ?? false }
    private var showsCurrentCreditBill: Bool { preferences.showsCurrentCreditBill ?? true }
    private var showBorrowed: Bool { preferences.showBorrowedInAssets ?? true }
    private var showLent: Bool { preferences.showLentInAssets ?? true }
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
                let orderedKeys = store.managedAssetGroupKeys(options: ownerOptions)
                let customGroups = store.assetGroups
                let orderedCustomGroups = LedgerIOSAssetGroupingProjection.orderedCustomGroups(
                    customGroups: customGroups,
                    orderedKeys: orderedKeys
                )
                let effectiveMode = LedgerIOSAssetGroupingProjection.resolvedMode(
                    preferred: preferredMode,
                    hasCustomGroups: !customGroups.isEmpty
                )
                let activeCustomGroupID: UUID? = {
                    guard let selectedCustomGroupID,
                          orderedCustomGroups.contains(where: { $0.id == selectedCustomGroupID }) else { return nil }
                    return selectedCustomGroupID
                }()
                let sections = LedgerIOSAssetGroupingProjection.sections(
                    mode: effectiveMode,
                    accounts: accounts,
                    customGroups: customGroups,
                    orderedKeys: orderedKeys,
                    selectedCustomGroupID: activeCustomGroupID
                )

                LazyVStack(alignment: .leading, spacing: 14) {
                    summary(cutoff: cutoff)
                    PlanDueBanners { planSheet = $0 }
                    if store.books.filter({ !$0.isArchived }).count > 1 {
                        HStack {
                            bookSelector
                            Spacer()
                        }.font(.subheadline.weight(.semibold))
                    }
                    groupingModePicker(effectiveMode: effectiveMode)
                    if effectiveMode == .customGroups {
                        if orderedCustomGroups.isEmpty {
                            emptyCustomGroupHint
                        } else {
                            customGroupFilterStrip(orderedCustomGroups, activeID: activeCustomGroupID)
                        }
                    }
                    if sections.isEmpty {
                        ContentUnavailableView(
                            "暂无可展示账户",
                            systemImage: "wallet.bifold",
                            description: Text("点击右上角 + 新建账户。")
                        )
                        .padding(.vertical, 24)
                    } else {
                        ForEach(sections) { section in
                            accountSection(section, cutoff: cutoff)
                        }
                    }
                    if !sharedLedger.allSharedPoolsWithBalances.isEmpty {
                        sharedPoolSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            .background(theme.background)
            .navigationTitle("资产与账户")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .borrowed: BorrowManagerView(initialDirection: .borrowed)
                case .groups: AccountGroupsAndSortView(initialTab: .groups)
                case .archived: AccountGroupsAndSortView(initialTab: .archived)
                case .recordOrder: AccountGroupsAndSortView(initialTab: .recordOrder)
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { add = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("新建账户")
                    Menu {
                        Button { showsCardSettings = true } label: { Label("卡片展示字段", systemImage: "slider.horizontal.3") }
                        Button { planSheet = .installments } label: { Label("消费分期", systemImage: "creditcard.and.123") }
                        Button { path.append(.borrowed) } label: { Label("借入借出", systemImage: "arrow.left.arrow.right") }
                        Button { path.append(.groups) } label: { Label("资产分组", systemImage: "folder") }
                        Button { path.append(.archived) } label: { Label("已归档账户", systemImage: "archivebox") }
                        Button { path.append(.recordOrder) } label: { Label("记账账户排序", systemImage: "arrow.up.arrow.down") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("资产管理")
                }
            }
        }
        .onAppear { today = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = .now }
        .sheet(isPresented: $add) { AccountCreationSheet() }
        .sheet(isPresented: $showsCardSettings) {
            NavigationStack {
                LedgerForm {
                    AssetCardFieldSettings(settings: .init(store: store, error: $preferenceError))
                }
                .navigationTitle("卡片展示字段")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { showsCardSettings = false } }
                }
                .ledgerSettingsError($preferenceError)
            }
            .presentationDetents(dynamicType.isAccessibilitySize ? [.large] : [.medium, .large])
        }
        .sheet(item: $planSheet) { $0.destination }
        .alert("设置未保存", isPresented: Binding(get: { !showsCardSettings && preferenceError != nil }, set: { if !$0 { preferenceError = nil } })) {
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
        hidden ? "••••" : amount.map { moneyDisplay.currency($0, code: code) } ?? "—"
    }

    private func converted(_ baseMinor: Int64?) -> Int64? {
        guard let baseMinor else { return nil }
        let code = targetCurrency
        if code == "CNY" { return baseMinor }
        guard let rate = LedgerCurrency.reciprocalRate(controller.rate(code)) else { return nil }
        return LedgerCurrency.convertSigned(baseMinor, rate: rate)
    }

    private var currencyControls: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(LedgerCurrency.codes, id: \.self) { code in
                    Button {
                        preferenceError = store.updateRecordPreferences { $0.assetDisplayCurrencyCode = code }
                    } label: {
                        let name = code + " · " + LedgerCurrency.name(code)
                        if code == targetCurrency { Label(name, systemImage: "checkmark") }
                        else { Text(name) }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(targetCurrency)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .padding(.horizontal, 10).frame(minHeight: 30)
                .background(theme.soft, in: Capsule())
            }
            .accessibilityLabel("折算币种")
            .accessibilityValue(targetCurrency)
            .accessibilityIdentifier("assets.displayCurrency")

            Button {
                preferenceError = store.updateRecordPreferences {
                    $0.convertsAssetsToDisplayCurrency = !($0.convertsAssetsToDisplayCurrency ?? true)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: convertsToDisplayCurrency ? "checkmark.circle.fill" : "circle")
                    Text("折算")
                }
                .foregroundStyle(convertsToDisplayCurrency ? theme.accentText : theme.muted)
                .padding(.horizontal, 10).frame(minHeight: 30)
                .background(theme.soft, in: Capsule())
            }
            .accessibilityLabel("折算")
            .accessibilityValue(convertsToDisplayCurrency ? "开" : "关")
            .accessibilityIdentifier("assets.convertToggle")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(theme.accentText)
    }

    private func summary(cutoff: Date?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                         : AnyLayout(HStackLayout(spacing: 6))
            layout {
                HStack {
                    Text(asOfToday ? "截至今日" : "含未来流水")
                        .font(.caption).foregroundStyle(theme.muted)
                    Button {
                        preferenceError = store.updateRecordPreferences { $0.hidesAssetAmounts = !($0.hidesAssetAmounts ?? false) }
                    } label: {
                        Image(systemName: hidden ? "eye.slash" : "eye").frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel(hidden ? "显示资产金额" : "隐藏资产金额")
                }
                if !dynamicType.isAccessibilitySize { Spacer(minLength: 0) }
                currencyControls
            }
            if convertsToDisplayCurrency {
                let totals = store.assetDisplayTotals(options: ownerOptions, asOf: cutoff)
                summaryAmounts(title: "净资产折合 " + targetCurrency, code: targetCurrency,
                               net: converted(totals?.net), assets: converted(totals?.assets),
                               liabilities: converted(totals?.liabilities))
            } else if let totals = store.assetNativeTotalsByCurrency(options: ownerOptions, asOf: cutoff) {
                if totals.count > 1 {
                    Text("各币种净资产").font(.subheadline).foregroundStyle(theme.muted)
                    let columns = dynamicType.isAccessibilitySize ? 1 : 2
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns), spacing: 12) {
                        ForEach(totals) { total in
                            let amount = display(total.net, total.currencyCode)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(total.currencyCode).font(.caption).foregroundStyle(theme.muted)
                                Text(amount).ledgerHero(24).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(total.currencyCode + " 净资产")
                            .accessibilityValue(hidden ? "已隐藏" : amount)
                        }
                    }
                } else {
                    let code = totals.first?.currencyCode ?? "CNY"
                    summaryAmounts(title: "净资产 " + code, code: code, net: totals.first?.net ?? 0,
                                   assets: totals.first?.assets ?? 0, liabilities: totals.first?.liabilities ?? 0)
                }
            } else {
                Text("原币资产汇总暂不可用").foregroundStyle(theme.muted).font(.caption)
            }
        }.ledgerCard(radius: 22)
    }

    @ViewBuilder private func summaryAmounts(title: String, code: String, net: Int64?, assets: Int64?, liabilities: Int64?) -> some View {
        let netText = display(net, code)
        Text(title).font(.subheadline).foregroundStyle(theme.muted)
        Text(netText).ledgerHero(34).monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
            .accessibilityLabel(hidden ? "净资产金额已隐藏" : "净资产 " + netText)
        let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                     : AnyLayout(HStackLayout(spacing: 14))
        layout {
            assetMetric("总资产", display(assets, code), theme.income)
            assetMetric("总负债", display(liabilities, code), theme.expense)
        }
        if net == nil || assets == nil || liabilities == nil {
            Text("资产估值暂不可用").foregroundStyle(theme.muted).font(.caption)
        }
    }

    @ViewBuilder
    private func groupingModePicker(effectiveMode: LedgerIOSAssetGroupingMode) -> some View {
        if dynamicType.isAccessibilitySize {
            Picker("资产分组视图", selection: Binding(
                get: { effectiveMode },
                set: { next in
                    preferredMode = next
                    if next == .accountType { selectedCustomGroupID = nil }
                }
            )) {
                ForEach(LedgerIOSAssetGroupingMode.allCases) { mode in
                    Text(mode.chineseTitle).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("assets.groupingMode")
        } else {
            HStack(spacing: 0) {
                ForEach(LedgerIOSAssetGroupingMode.allCases) { mode in
                    let isSelected = effectiveMode == mode
                    Button {
                        if effectiveMode != mode || preferredMode == nil {
                            withAnimation(.easeOut(duration: 0.18)) {
                                preferredMode = mode
                                if mode == .accountType { selectedCustomGroupID = nil }
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    } label: {
                        Text(mode.chineseTitle)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? theme.accentText : theme.muted)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background {
                                if isSelected {
                                    if theme.dark {
                                        Capsule().fill(theme.soft)
                                            .overlay(Capsule().strokeBorder(theme.accent.opacity(0.35), lineWidth: 0.7))
                                    } else {
                                        Capsule().fill(theme.card)
                                            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(theme.card.opacity(theme.dark ? 0.72 : 0.65), in: Capsule())
            .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 0.7).allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("资产分组视图")
            .accessibilityIdentifier("assets.groupingMode")
        }
    }

    private func customGroupFilterStrip(_ groups: [LedgerAssetGroup], activeID: UUID?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全部", isSelected: activeID == nil) {
                    if selectedCustomGroupID != nil {
                        withAnimation(.easeOut(duration: 0.18)) { selectedCustomGroupID = nil }
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                }
                ForEach(groups) { group in
                    filterChip(title: group.name, isSelected: activeID == group.id) {
                        if selectedCustomGroupID != group.id {
                            withAnimation(.easeOut(duration: 0.18)) { selectedCustomGroupID = group.id }
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }
                }
            }
            .padding(.horizontal, 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("自定义分组筛选")
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? theme.accentText : theme.muted)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(isSelected ? theme.soft : theme.card, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(isSelected ? theme.accent.opacity(0.45) : theme.hairline, lineWidth: 0.7)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var emptyCustomGroupHint: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.badge.plus")
                .font(.subheadline)
                .foregroundStyle(theme.muted)
            Text("尚未创建自定义分组")
                .font(.caption)
                .foregroundStyle(theme.muted)
            Spacer()
            Button("去新建") {
                path.append(.groups)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(theme.accentText)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(theme.soft, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
    }

    private func assetMetric(_ title: String, _ value: String, _ color: Color) -> some View {
        let large = dynamicType.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                           : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(title).font(.caption).foregroundStyle(theme.muted)
            if !large { Spacer(minLength: 0) }
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(color).monospacedDigit()
        }
        .lineLimit(large ? nil : 1).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(hidden ? "已隐藏" : value)
    }

    private func accountSection(_ section: LedgerIOSAssetGroupSection, cutoff: Date?) -> some View {
        let isExpanded = !collapsed.contains(section.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if collapsed.contains(section.id) { collapsed.remove(section.id) }
                        else { collapsed.insert(section.id) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(section.title)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(theme.muted)
                        Text(String(section.accounts.count))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(theme.muted.opacity(0.75))
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.muted.opacity(0.65))
                    }
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "已展开" : "已折叠")
                Spacer()
                if !section.accounts.isEmpty {
                    let subtotal = groupSubtotal(section.accounts, cutoff: cutoff)
                    Text(subtotal)
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(theme.muted)
                        .accessibilityLabel(hidden ? "分组小计已隐藏" : "分组小计 " + subtotal)
                }
            }
            .padding(.horizontal, 6)

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    if section.accounts.isEmpty {
                        Text("该分组暂无账户")
                            .font(.subheadline)
                            .foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(accountCard)
                    } else {
                        ForEach(section.accounts) { account in
                            accountRow(account, cutoff: cutoff)
                                .background(accountCard)
                        }
                    }
                }
            }
        }
    }

    private var sharedPoolSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("共享账户（不计入个人净资产）")
                .font(.footnote.weight(.medium))
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 6)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sharedLedger.allSharedPoolsWithBalances, id: \.pool.id) { item in
                    let amount = hidden ? "••••" : SharedLedgerCurrency.display(item.balanceMinor, code: item.pool.currencyCode)
                    HStack(spacing: 12) {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(theme.accentText)
                            .frame(width: 32, height: 32)
                            .background(theme.soft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.pool.name).font(.subheadline.weight(.semibold))
                            Text(item.book.name).font(.caption).foregroundStyle(theme.muted)
                        }
                        Spacer()
                        Text(amount).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    .padding(14)
                    .background(accountCard)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.pool.name + "，" + item.book.name)
                    .accessibilityValue(hidden ? "已隐藏" : amount)
                }
            }
        }
    }

    private var accountCard: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(theme.card)
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
    }

    private func accountRow(_ account: LedgerAccount, cutoff: Date?) -> some View {
        let creditSummary: LedgerCreditRowSummary? = showsCurrentCreditBill && account.kind == .credit
            ? store.creditRowSummary(for: account.id, asOf: today, options: ownerOptions)
            : nil
        let details = metadata(account)
        let balanceText = display(store.assetDisplayBalanceMinor(for: account.id, options: ownerOptions, asOf: cutoff), account.currencyCode)
        return NavigationLink { AccountDetailView(accountID: account.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: accountIconName(for: account))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.accentText)
                    .frame(width: 32, height: 32)
                    .background(theme.soft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(account.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.text)
                    HStack(spacing: 6) {
                        if !details.isEmpty {
                            Text(details).font(.caption).foregroundStyle(theme.muted)
                        }
                        if account.includesInAssets == false {
                            statusBadge("不计资产")
                        }
                        if account.isHidden {
                            statusBadge("已隐藏")
                        }
                    }
                    if preferences.showsAssetCardNote == true,
                       let note = account.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                        Text(note).font(.caption).foregroundStyle(theme.muted)
                    }
                    if let creditSummary, let outstanding = creditSummary.statementOutstandingMinor, outstanding > 0 {
                        let dueSuffix = creditSummary.nextDueDate.map { " · \($0.formatted(.dateTime.month().day())) 还款" } ?? ""
                        Text("本期应还 " + display(outstanding, account.currencyCode) + dueSuffix)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(creditSummary.isOverdueOrDueSoon ? theme.expense : theme.muted)
                            .accessibilityLabel(hidden ? "本期应还金额已隐藏" + dueSuffix : "本期应还 " + display(outstanding, account.currencyCode) + dueSuffix)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(balanceText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.text)
                        .accessibilityLabel(hidden ? "余额已隐藏" : balanceText)
                    if convertsToDisplayCurrency && account.currencyCode != targetCurrency {
                        let base = store.assetDisplayBaseBalanceMinor(for: account.id, options: ownerOptions, asOf: cutoff)
                        let estimate = display(converted(base), targetCurrency)
                        Text("≈ " + estimate)
                            .font(.caption).foregroundStyle(theme.muted)
                            .accessibilityLabel(hidden ? "折合金额已隐藏" : "折合 " + targetCurrency + " " + estimate)
                    }
                }.monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.muted.opacity(0.6))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func accountIconName(for account: LedgerAccount) -> String {
        switch account.kind {
        case .cash: "banknote"
        case .bank: "building.columns"
        case .wallet: "wallet.bifold"
        case .credit: "creditcard"
        case .prepaid: "giftcard"
        case .investment: "chart.line.uptrend.xyaxis"
        case .savings: "yensign.circle"
        case .loan: account.displayType.usesDebtBalance ? "arrow.down.left.circle" : "arrow.up.right.circle"
        case .other: "tray"
        }
    }

    private func statusBadge(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(theme.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(theme.soft, in: Capsule())
    }

    private func groupSubtotal(_ accounts: [LedgerAccount], cutoff: Date?) -> String {
        if hidden { return "••••" }
        if convertsToDisplayCurrency {
            let base = store.assetGroupBaseTotalMinor(for: accounts, options: ownerOptions, asOf: cutoff)
            return display(converted(base), targetCurrency)
        }
        guard let code = accounts.first?.currencyCode else { return "—" }
        guard accounts.allSatisfy({ $0.currencyCode == code }) else { return "多币种" }
        var subtotal: Int64 = 0
        for account in accounts where account.includesInAssets != false {
            guard let value = store.assetDisplayBalanceMinor(for: account.id, options: ownerOptions, asOf: cutoff) else { return "—" }
            let sum = subtotal.addingReportingOverflow(value)
            guard !sum.overflow else { return "—" }
            subtotal = sum.partialValue
        }
        return display(subtotal, code)
    }

    private func metadata(_ account: LedgerAccount) -> String {
        var parts: [String] = []
        if preferences.showsAssetCardType ?? true { parts.append(account.displayType.title) }
        if preferences.showsAssetCardCurrency ?? true { parts.append(account.currencyCode) }
        if store.books.count > 1 {
            let owner = LedgerAssetOwnerDisplay.ownerBookID(bookID: account.bookID, visibleInAllBooks: account.visibleInAllBooks)
            parts.append(owner.flatMap { id in store.books.first { $0.id == id }?.name } ?? "所有账本")
        }
        return parts.joined(separator: " · ")
    }
}
