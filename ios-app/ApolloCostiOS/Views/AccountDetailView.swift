import ApolloCostCore
import SwiftUI
import UIKit

struct AccountDetailView: View {
    let accountID: UUID
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dismiss) private var dismiss
    @State private var bookAtOpening: UUID?
    @State private var inScopeAtOpening = false
    @State private var unbilled = false
    @State private var expanded: Set<Date> = []
    @State private var didInitializeExpansion = false
    @State private var action: AccountAction?
    @State private var queuedAction: AccountAction?
    @State private var showsManagement = false
    @State private var showsInstallments = false
    @State private var recorder: LedgerRecordPresentation?
    @State private var selectedBill: LedgerEntry?
    @State private var archiveDialog = false
    @State private var calculation: LedgerTransferCalculation?
    @State private var restoreDialog = false
    @State private var error: String?

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var categoryDisplayStyle: LedgerCategoryDisplayStyle { .resolve(from: preferences.categoryDisplayStyle) }
    private var ownerEnabled: Bool { preferences.assetOwnerBookEnabled ?? false }
    private var throughToday: Bool { preferences.assetsOnlyThroughToday ?? true }
    private var amountsHidden: Bool { preferences.hidesAssetAmounts ?? false }
    private var owners: LedgerAssetOwnerOptions { AssetPreferences.ownerOptions(store: store, enabled: ownerEnabled) }
    private var cutoff: Date? { LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: throughToday, now: Date()) }
    private var account: LedgerAccount? { store.assetDisplayAccount(id: accountID, options: owners) }
    private var canManage: Bool {
        inScopeAtOpening && controller.canWrite(bookID: bookAtOpening) && account != nil && store.accounts.contains { $0.id == accountID }
    }

    var body: some View {
        Group {
            if let account {
                let allRows = store.assetDisplayLedgerRows(for: accountID, options: owners)
                let visibleRows = statementRows(allRows, account: account, asOf: Date())
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        summary(account)
                        if account.kind == .credit { statement(account) }
                        transactions(account, rows: visibleRows)
                        if !canManage {
                            Text("仅可查看。请在归属账本内重新打开以修改。").font(.footnote).foregroundStyle(theme.muted)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
                .background(theme.background)
                .onAppear {
                    if !didInitializeExpansion {
                        didInitializeExpansion = true
                        expandLatestMonth(in: visibleRows, account: account)
                    }
                }
                .onChange(of: unbilled) { _, _ in
                    let updatedRows = statementRows(store.assetDisplayLedgerRows(for: accountID, options: owners), account: account, asOf: Date())
                    let billing = CreditBillingCalendar()
                    let keys = Set(updatedRows.map { billing.statementMonthOrCalendarMonth(for: $0.entry.accountingDate, account: account) })
                    if expanded.isDisjoint(with: keys), let latest = keys.max() {
                        expanded.insert(latest)
                    }
                }
            } else {
                ContentUnavailableView("账户不可用", systemImage: "wallet.bifold", description: Text("请返回资产页重新选择。"))
            }
        }
        .navigationTitle(account?.name ?? "账户详情").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canManage {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("管理") { showsManagement = true }
                        .accessibilityIdentifier("account.manage")
                }
            }
        }
        .onAppear {
            if bookAtOpening == nil {
                bookAtOpening = store.activeBookID
                inScopeAtOpening = store.accounts.contains { $0.id == accountID }
            }
        }
        .onChange(of: store.activeBookID) { _, _ in
            action = nil
            queuedAction = nil
            recorder = nil
            showsManagement = false
            selectedBill = nil
            dismiss()
        }
        .sheet(isPresented: $showsManagement, onDismiss: {
            if let next = queuedAction {
                queuedAction = nil
                action = next
            }
        }) {
            if let account {
                let hasRows = !store.assetDisplayLedgerRows(for: accountID, options: owners).isEmpty
                NavigationStack {
                    LedgerForm {
                        management(account, hasRows: hasRows)
                    }
                    .navigationTitle("账户管理")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showsManagement = false }
                        }
                    }
                    .confirmationDialog("归档账户", isPresented: $archiveDialog, titleVisibility: .visible) {
                        Button("仅归档") { archive(exclude: false) }
                        Button("归档且不计入资产") { archive(exclude: true) }
                        Button("取消", role: .cancel) {}
                    }
                    .confirmationDialog("取消归档", isPresented: $restoreDialog, titleVisibility: .visible) {
                        Button("取消归档（保留原资产统计设置）") { restore() }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text(account.includesInAssets == false ? "恢复后仍不计入资产。如需开启，请在账户管理中手动打开「计入资产」。" : "将保留当前的资产统计设置。")
                    }
                    .alert("账户操作", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                        Button("好") { error = nil }
                    } message: { Text(error ?? "") }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .sheet(item: $calculation) { detail in
            NavigationStack {
                ScrollView { Text(amountsHidden ? "••••" : detail.explanation).lineSpacing(8).padding() }
                    .navigationTitle("汇率计算").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { calculation = nil } }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsInstallments) { InstallmentsView(initialAccountID: accountID) }
        .sheet(item: $selectedBill) { entry in
            LedgerBillDetail(entryID: entry.id, bookID: entry.bookID)
                .environment(\.ledgerTheme, theme)
                .tint(theme.accentText)
        }
        .fullScreenCover(item: $recorder) { QuickRecordSheet(presentation: $0) }
        .sheet(item: $action) { selected in
            if let account, let bookAtOpening {
                AccountActionSheet(action: selected, account: account, bookID: bookAtOpening,
                                   cutoff: cutoff, canManage: { canManage }, deleted: { dismiss() })
            }
        }
        .alert("账户操作", isPresented: Binding(get: { error != nil && !showsManagement }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func display(_ value: Int64?, code: String) -> String {
        if amountsHidden { return "••••" }
        return value.map { moneyDisplay.currency($0, code: code) } ?? "—"
    }

    private func displaySignedChange(_ value: Int64?, code: String) -> String {
        if amountsHidden { return "••••" }
        return value.map { moneyDisplay.currency($0, code: code, directionRequested: $0 > 0 ? "+" : "") } ?? "—"
    }

    private func expandLatestMonth(in rows: [LedgerStore.AccountLedgerRow], account: LedgerAccount) {
        let billing = CreditBillingCalendar()
        if let latest = rows.map({ billing.statementMonthOrCalendarMonth(for: $0.entry.accountingDate, account: account) }).max() {
            expanded.insert(latest)
        }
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

    private func summary(_ account: LedgerAccount) -> some View {
        let balance = store.assetDisplayBalanceMinor(for: accountID, options: owners, asOf: cutoff)
        let debt = account.kind == .credit
        let shown = debt ? CreditBillingCalendar.creditDisplayDebtMinor(from: balance) : balance
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: accountIconName(for: account))
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(theme.accentText)
                    .frame(width: 36, height: 36)
                    .background(theme.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(debt ? "当前欠款" : "账户余额").font(.subheadline.weight(.semibold))
                    Text([account.bankName, account.displayType.title, account.currencyCode].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(theme.muted)
                }
            }
            Text(display(shown, code: account.currencyCode))
                .ledgerHero(34).monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
            if let note = account.note, !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(theme.muted) }
            if debt {
                Rectangle().fill(theme.hairline).frame(height: 0.5)
                LabeledContent("总信用额度", value: display(account.creditLimitMinor, code: account.currencyCode))
                LabeledContent("可用额度", value: display(store.estimatedCreditAvailableMinor(for: accountID, asOf: cutoff, options: owners),
                                                        code: account.currencyCode))
                if let amounts = store.installmentDebtProjection(for: accountID, asOf: cutoff, options: owners) {
                    Rectangle().fill(theme.hairline).frame(height: 0.5)
                    DisclosureGroup("分期额度明细") {
                        creditAmount("本金占额（扣除恢复后）", amounts.reservedPrincipalMinor)
                        creditAmount("利息占额", amounts.reservedInterestMinor)
                        creditAmount("剩余专项恢复额度", amounts.remainingRestorationMinor)
                        creditAmount("尚未入账的提前计欠", amounts.virtualDebtMinor)
                    }
                }
                if account.isArchived, canManage, account.bookID == bookAtOpening {
                    Button("查看消费分期") { showsInstallments = true }
                }
                if let due = CreditBillingCalendar().nextDueDate(account: account, asOf: Date()) {
                    Rectangle().fill(theme.hairline).frame(height: 0.5)
                    LabeledContent("下次还款日", value: due.formatted(.dateTime.year().month().day()))
                }
            }
            if canManage && !account.isArchived {
                quickActions(account)
            }
        }
        .font(.subheadline)
        .foregroundStyle(theme.text)
        .tint(theme.accentText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ledgerCard(radius: 22)
    }

    private func quickButton(_ title: String, icon: String, prominent: Bool = false,
                             perform: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            perform()
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 36)
                .foregroundStyle(prominent ? theme.accentForeground : theme.accentText)
                .background(prominent ? theme.accent : theme.soft, in: Capsule())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func quickActions(_ account: LedgerAccount) -> some View {
        let canQuickRecord = account.kind != .loan && store.selectableAccounts().contains(where: { $0.id == account.id })
        let creditDue = account.kind == .credit
            ? store.creditRowSummary(for: accountID, asOf: Date(), options: owners)?.statementOutstandingMinor
            : nil
        if account.kind != .loan {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if canQuickRecord {
                        quickButton("记一笔", icon: "plus") {
                            let draft = store.makeDraft(kind: .expense, defaultAccountID: account.id)
                            recorder = LedgerRecordPresentation(
                                draft: draft,
                                assetSession: .init(assetsEnabledAtOpening: preferences.assetsEnabled ?? true, isOrdinaryNew: true),
                                usesOrdinaryPreferences: false
                            )
                        }
                    }
                    if account.kind == .credit {
                        if let due = creditDue, due > 0, account.currencyCode == "CNY" {
                            quickButton("还本期账单", icon: "creditcard", prominent: true) { action = .repay(due) }
                                .accessibilityIdentifier("account.quickRepayStatement")
                        } else {
                            quickButton("还本期账单", icon: "creditcard") {}
                                .disabled(true).opacity(0.5)
                        }
                        if account.bookID == bookAtOpening {
                            quickButton("消费分期", icon: "calendar") { showsInstallments = true }
                        }
                    }
                    quickButton("调整余额", icon: "slider.horizontal.3") { action = .adjust }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func creditAmount(_ label: String, _ minor: Int64) -> some View {
        LabeledContent(label) {
            Text(display(minor, code: "CNY")).ledgerHero(17).monospacedDigit()
        }
    }

    private func statement(_ account: LedgerAccount) -> some View {
        let now = Date()
        let billing = CreditBillingCalendar()
        return VStack(alignment: .leading, spacing: 12) {
            Text("信用账单").font(.subheadline.weight(.semibold)).foregroundStyle(theme.text)
            if let closed = billing.latestClosedStatement(account: account, asOf: now),
               let open = billing.statementMonth(containing: now, account: account) {
                let amount = unbilled ? store.creditUnbilledChargesMinor(for: accountID, asOf: now, options: owners)
                                      : store.creditStatementOutstandingMinor(for: accountID, asOf: now, options: owners)
                StatisticsChoicePicker(title: "账单状态", selection: $unbilled, choices: [false, true]) { $0 ? "未出账" : "已出账" }
                LabeledContent((unbilled ? open : closed.month).formatted(.dateTime.year().month()) + (unbilled ? " · 未出账金额" : " · 剩余应还"),
                               value: display(amount, code: account.currencyCode))
                    .font(.subheadline).monospacedDigit()
                if !unbilled, let amount, amount > 0, canManage, !account.isArchived {
                    Button("还本期账单") { action = .repay(amount) }
                        .accessibilityIdentifier("account.repayStatement")
                }
            } else {
                Text("尚未设置账单日").foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ledgerCard()
    }

    private func statementRows(_ rows: [LedgerStore.AccountLedgerRow], account: LedgerAccount, asOf now: Date) -> [LedgerStore.AccountLedgerRow] {
        CreditBillingCalendar().filterStatementItems(rows, date: \.entry.accountingDate, account: account, unbilled: unbilled, cutoff: cutoff, asOf: now)
    }

    private func monthNetChange(for items: [LedgerStore.AccountLedgerRow], account: LedgerAccount) -> Int64? {
        var total: Int64 = 0
        for row in items {
            guard let delta = LedgerTransferCalculation(row.entry, accountID: accountID, currency: account.currencyCode)?.accountChange ?? row.change else {
                return nil
            }
            let (next, overflow) = total.addingReportingOverflow(delta)
            guard !overflow else { return nil }
            total = next
        }
        return total
    }

    private func monthHeader(_ month: Date, items: [LedgerStore.AccountLedgerRow], account: LedgerAccount, isOpen: Bool) -> some View {
        let title = month.formatted(.dateTime.year().month())
        let net = monthNetChange(for: items, account: account)
        let amount = net.map { displaySignedChange($0, code: account.currencyCode) }
        let state = isOpen ? "已展开" : "已折叠"
        let spokenChange = amount.map { amountsHidden ? "净变动已隐藏" : "净变动 \($0)" }
        let heading = HStack(spacing: 6) {
            Text(title)
            Text("\(items.count) 笔").font(.caption)
            Image(systemName: "chevron.right").font(.caption2)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
        }
        let subtotal = Group {
            if let net, let amount {
                let color = amountsHidden ? theme.muted : (net > 0 ? theme.income : net < 0 ? theme.expense : theme.muted)
                let value = Text(amount).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(color)
                Text("净变动 \(value)")
                    .font(.caption)
                    .lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.75)
            }
        }
        return Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                if isOpen { expanded.remove(month) } else { expanded.insert(month) }
            }
        } label: {
            Group {
                if dynamicType.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        heading
                        subtotal
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 6) {
                        heading
                        Spacer(minLength: 0)
                        subtotal
                    }
                }
            }
            .font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(items.count) 笔")
        .accessibilityValue(spokenChange.map { "\(state)，\($0)" } ?? state)
    }

    @ViewBuilder private func transactions(_ account: LedgerAccount, rows: [LedgerStore.AccountLedgerRow]) -> some View {
        let billing = CreditBillingCalendar()
        let grouped = Dictionary(grouping: rows) { row in
            billing.statementMonthOrCalendarMonth(for: row.entry.accountingDate, account: account)
        }
        Text(account.kind == .credit ? "账单周期流水" : "账户流水")
            .font(.footnote.weight(.medium)).foregroundStyle(theme.muted).padding(.horizontal, 6)
        if grouped.isEmpty {
            Text("暂无流水").foregroundStyle(theme.muted).padding(.horizontal, 6)
        }
        ForEach(grouped.keys.sorted(by: >), id: \.self) { month in
            let items = grouped[month] ?? []
            let isOpen = expanded.contains(month)
            VStack(alignment: .leading, spacing: 6) {
                monthHeader(month, items: items, account: account, isOpen: isOpen)
                if isOpen {
                    LazyVStack(spacing: 0) {
                        ForEach(items, id: \.bookEntryID) { row in
                            if row.bookEntryID != items.first?.bookEntryID {
                                Rectangle().fill(theme.hairline).frame(height: 0.5).padding(.leading, 56)
                            }
                            transactionRow(row, account: account)
                        }
                    }
                    .background(theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
                    .transition(.opacity)
                }
            }
        }
    }

    private func transactionRow(_ row: LedgerStore.AccountLedgerRow, account: LedgerAccount) -> some View {
        let entry = row.entry
        let detail = LedgerTransferCalculation(entry, accountID: accountID, currency: account.currencyCode)
        let category = entry.bookID.flatMap { store.categories(in: $0).first { $0.id == entry.categoryID } }
        let tint = category.map { ledgerCategoryTint($0.colorHex, dark: theme.dark) } ?? theme.accentText
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button {
                if entry.bookID == store.activeBookID {
                    selectedBill = entry
                } else {
                    error = "该流水归属其他账本，请切换至对应账本查看详情。"
                }
            } label: {
                HStack(spacing: 10) {
                    LedgerCategoryGlyph(category: category, fallback: entry.kind == .transfer ? "arrow.left.arrow.right" : "tag.fill")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(tint.opacity(theme.dark ? 0.22 : 0.12), in: Circle())
                        .accessibilityHidden(true)
                    layout {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.entryTitle(entry, categoryStyle: categoryDisplayStyle))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(theme.text)
                            Text(entry.accountingDate.formatted(.dateTime.month().day()))
                                .font(.caption).foregroundStyle(theme.muted)
                            if !entry.note.isEmpty {
                                Text(entry.note).font(.caption).foregroundStyle(theme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: dynamicType.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                            Text(displaySignedChange(detail.map(\.accountChange) ?? row.change, code: account.currencyCode))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .lineLimit(dynamicType.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.65)
                                .foregroundStyle(theme.billAmountColor(for: entry.kind))
                            Text("余额 " + display(row.balance, code: account.currencyCode))
                                .font(.caption.monospacedDigit()).foregroundStyle(theme.muted)
                                .lineLimit(dynamicType.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
                        }
                        .layoutPriority(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let detail, !amountsHidden {
                Button { calculation = detail } label: {
                    Text("汇率").font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(theme.soft, in: Capsule())
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看汇率计算")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    @ViewBuilder private func management(_ account: LedgerAccount, hasRows: Bool) -> some View {
        Section("账户管理") {
            if account.isArchived {
                Button("取消归档") { restoreDialog = true }
            } else {
                if account.includesInAssets == false {
                    Text("当前不计入资产。如需纳入统计，请手动开启「计入资产」。").font(.footnote).foregroundStyle(theme.muted)
                }
                Toggle("计入资产", isOn: Binding(get: { account.includesInAssets != false }, set: { included in
                    guard canManage, self.account?.isArchived == false else { return }
                    error = store.updateManagedAccountArchive(accountID, in: bookAtOpening, archived: false, includesInAssets: included)
                }))
                if account.kind != .loan {
                    Button("调整余额") { openManagedAction(.adjust) }
                    if account.openingRecordDeleted != true {
                        Button("查看与修改期初余额") { openManagedAction(.opening) }
                    }
                }
                if account.kind == .credit { Button("信用额度与还款设置") { openManagedAction(.creditTerms) } }
                Toggle("隐藏账户", isOn: Binding(get: { account.isHidden }, set: { value in
                    guard canManage else { return }
                    store.setAccountHidden(accountID, hidden: value)
                    error = store.accountMessage
                }))
                Button("归档账户") { archiveDialog = true }
            }
            Button("删除账户", role: .destructive) {
                if hasRows { error = "此账户仍有关联流水，请归档以保留历史记录。" }
                else { openManagedAction(.delete) }
            }
            .foregroundStyle(theme.destructive)
        }
    }

    private func openManagedAction(_ next: AccountAction) {
        queuedAction = next
        showsManagement = false
    }

    private func restore() {
        guard canManage, account?.isArchived == true else { return }
        error = store.updateManagedAccountArchive(accountID, in: bookAtOpening, archived: false, includesInAssets: nil)
    }

    private func archive(exclude: Bool) {
        guard canManage, account?.isArchived == false else { return }
        error = store.updateManagedAccountArchive(accountID, in: bookAtOpening, archived: true,
                                                  includesInAssets: exclude ? false : nil)
        if error == nil {
            showsManagement = false
            dismiss()
        }
    }
}

private enum AccountAction: Identifiable, Equatable {
    case adjust, opening, repay(Int64), delete, creditTerms
    var id: String { title }
    var title: String {
        switch self {
        case .creditTerms: "信用设置"
        case .adjust: "调整余额"
        case .opening: "期初余额"
        case .repay: "还本期账单"
        case .delete: "删除空账户"
        }
    }
}

private struct AccountActionSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let action: AccountAction
    let account: LedgerAccount
    let bookID: UUID
    let cutoff: Date?
    let canManage: () -> Bool
    let deleted: () -> Void
    @State private var amount = ""
    @State private var note = ""
    @State private var counts = false
    @State private var date = Date()
    @State private var changesDate = false
    @State private var funding: UUID?
    @State private var code = Int.random(in: 1000...9999)
    @State private var enteredCode = ""
    @State private var confirmsOpeningDeletion = false
    @State private var confirmsAccountDeletion = false
    @State private var error: String?
    @State private var snapshot: LedgerAccount?
    @State private var terms = CreditTermsDraft()
    @State private var openingCutoff: Date?
    @State private var openingBalance: Int64?
    private var store: LedgerStore { controller.store }

    var body: some View {
        NavigationStack {
            LedgerForm {
                switch action {
                case .creditTerms:
                    Section {
                        LabeledContent("总信用额度") {
                            TextField("未设置", text: $terms.limit).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                        }
                    }
                    CreditTermsFields(terms: $terms)
                case .adjust, .opening:
                    Section(action == .opening ? (account.openingCurrencyCode ?? account.currencyCode) : account.currencyCode) {
                        TextField(account.kind == .credit ? "欠款" : "余额", text: $amount).keyboardType(.numbersAndPunctuation)
                        if action == .adjust {
                            TextField("调整备注", text: $note)
                            if account.currencyCode == "CNY" { Toggle("差额计入收支", isOn: $counts) }
                        } else {
                            LabeledContent("原期初日期", value: account.openingBalanceDate == .distantPast ? "未指定" : account.openingBalanceDate.formatted())
                            Toggle("修改期初日期", isOn: $changesDate)
                            if changesDate { DatePicker("新日期", selection: $date) }
                            Button("删除期初记录", role: .destructive) { confirmsOpeningDeletion = true }
                                .foregroundStyle(theme.destructive)
                        }
                    }
                case .repay(let minor):
                    Section {
                        LabeledContent("还入信用账户", value: account.name)
                        LabeledContent("本期应还", value: moneyDisplay.currency(minor, code: account.currencyCode))
                        Picker("付款账户", selection: $funding) {
                            Text("请选择").tag(UUID?.none)
                            ForEach(store.creditRepaymentSources(in: bookID)) { source in
                                Text(source.name + " · " + source.currencyCode).tag(Optional(source.id))
                            }
                        }
                    }
                case .delete:
                    Section {
                        Text("将从全部账本永久删除「\(account.name)」，此操作无法撤销。")
                            .foregroundStyle(theme.destructive)
                        Text("请输入校验码 \(String(code))。")
                        TextField("四位校验码", text: $enteredCode).keyboardType(.numberPad)
                            .accessibilityIdentifier("account.deletionCode")
                        Button("永久删除账户", role: .destructive) { confirmsAccountDeletion = true }
                            .foregroundStyle(ready ? theme.destructive : theme.muted)
                            .disabled(!ready)
                    }
                }
                if let error { Text(error).foregroundStyle(theme.expense) }
            }
            .navigationTitle(action.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if action == .delete {
                        Button("删除", role: .destructive) { confirmsAccountDeletion = true }
                            .foregroundStyle(ready ? theme.destructive : theme.muted)
                            .disabled(!ready)
                    } else {
                        Button("确认") { commit() }.disabled(!ready)
                    }
                }
            }
        }
        .confirmationDialog("永久删除资产账户「\(account.name)」？", isPresented: $confirmsAccountDeletion, titleVisibility: .visible) {
            Button("永久删除账户", role: .destructive) { commit() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将从全部账本永久删除该空账户，此操作无法撤销。")
        }
        .confirmationDialog("删除期初记录并将期初余额清零？", isPresented: $confirmsOpeningDeletion, titleVisibility: .visible) {
            Button("删除期初记录", role: .destructive) { commit(deleteOpening: true) }
            Button("取消", role: .cancel) {}
        }
        .onAppear {
            guard snapshot == nil else { return }
            snapshot = account
            terms = CreditTermsDraft(account: account)
            openingCutoff = cutoff
            openingBalance = store.balanceMinor(for: account.id, asOf: cutoff)
            let original = action == .opening ? account.openingBalanceMinor : store.balanceMinor(for: account.id, asOf: cutoff)
            if original != Int64.min { amount = Money.inputString(account.kind == .credit ? -original : original) }
            if account.openingBalanceDate != .distantPast { date = account.openingBalanceDate }
        }
    }

    private var ready: Bool {
        switch action {
        case .creditTerms: terms.limit.isEmpty || Money.parseMinorUnits(terms.limit) != nil
        case .delete: enteredCode == String(code)
        case .repay: funding != nil
        case .adjust, .opening: Money.parseSignedMinorUnits(amount) != nil
        }
    }

    private func commit(deleteOpening: Bool = false) {
        guard let snapshot, canManage(), controller.canWrite(bookID: bookID),
              let live = store.accounts.first(where: { $0.id == account.id }),
              action == .delete || !live.isArchived else { error = "账户或账本已变化，请重新打开。"; return }
        switch action {
        case .creditTerms:
            error = store.updateCreditBilling(for: snapshot, limitText: terms.limit, billDay: terms.billDay,
                dueDay: terms.afterBill ? nil : terms.dueDay, dueAfterDays: terms.afterBill ? terms.afterDays : nil,
                includesSameDay: terms.includeBillDay, reminderMinutes: terms.reminderMinutes, in: bookID)
        case .adjust:
            guard live == snapshot, store.balanceMinor(for: account.id, asOf: openingCutoff) == openingBalance else {
                error = "账户余额已变化，请重新打开调整面板。"; return
            }
            guard let value = Money.parseSignedMinorUnits(amount), value != Int64.min else { error = "请输入有效金额。"; return }
            error = store.recordBalanceAdjustment(accountID: account.id,
                targetBalanceText: Money.inputString(account.kind == .credit ? -value : value),
                note: note, countsAsIncomeExpense: counts, balanceCutoff: openingCutoff)
        case .opening:
            guard live.openingBalanceMinor == snapshot.openingBalanceMinor,
                  live.openingBalanceDate == snapshot.openingBalanceDate,
                  live.openingRecordDeleted == snapshot.openingRecordDeleted else { error = "期初记录已变化，请重新打开。"; return }
            error = store.updateAccountOpeningRecord(account.id, amountText: deleteOpening ? nil : amount,
                date: changesDate && !deleteOpening ? date : nil, deleting: deleteOpening)
        case .repay(let minor):
            guard let funding else { return }
            error = store.repayCreditStatement(accountID: account.id, from: funding, expectedAmountMinor: minor, in: bookID)
        case .delete:
            guard enteredCode == String(code) else { return }
            error = store.deleteAccountSafely(account.id, in: bookID, verificationCode: code, input: enteredCode)
        }
        if error == nil { dismiss(); if action == .delete { deleted() } }
    }
}


extension LedgerStore.AccountLedgerRow {
    var bookEntryID: LedgerSearchEntryIdentity { LedgerSearchEntryIdentity(entry) }
}
