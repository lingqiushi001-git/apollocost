import ApolloCostCore
import SwiftUI

struct AccountDetailView: View {
    let accountID: UUID
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AssetPreferences.ownerKey) private var ownerEnabled = false
    @AppStorage(AssetPreferences.cutoffKey) private var throughToday = true
    @AppStorage("ios.hideAssets") private var amountsHidden = false
    @State private var bookAtOpening: UUID?
    @State private var inScopeAtOpening = false
    @State private var unbilled = false
    @State private var expanded: Set<Date> = []
    @State private var action: AccountAction?
    @State private var showsInstallments = false
    @State private var archiveDialog = false
    @State private var calculation: LedgerTransferCalculation?
    @State private var restoreDialog = false
    @State private var error: String?

    private var store: LedgerStore { controller.store }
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
                LedgerForm {
                    summary(account)
                    if account.kind == .credit { statement(account) }
                    transactions(account, rows: visibleRows)
                    if canManage { management(account, hasRows: !allRows.isEmpty) }
                    else { Text("仅可查看。请在归属账本内重新打开以修改。").font(.footnote).foregroundStyle(theme.muted) }
                }
            } else {
                ContentUnavailableView("账户不可用", systemImage: "wallet.bifold", description: Text("请返回资产页重新选择。"))
            }
        }
        .navigationTitle(account?.name ?? "账户详情").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if bookAtOpening == nil {
                bookAtOpening = store.activeBookID
                inScopeAtOpening = store.accounts.contains { $0.id == accountID }
            }
        }
        .onChange(of: store.activeBookID) { _, _ in action = nil; dismiss() }
        .confirmationDialog("归档账户", isPresented: $archiveDialog, titleVisibility: .visible) {
            Button("仅归档") { archive(exclude: false) }
            Button("归档且不计入资产") { archive(exclude: true) }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("取消归档", isPresented: $restoreDialog, titleVisibility: .visible) {
            Button("取消归档（保留原资产统计设置）") { restore() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(account?.includesInAssets == false ? "恢复后仍不计入资产。如需开启，请在账户管理中手动打开「计入资产」。" : "将保留当前的资产统计设置。")
        }
        .sheet(item: $calculation) { detail in
            NavigationStack {
                ScrollView { Text(amountsHidden ? "••••" : detail.explanation).lineSpacing(8).padding() }
                    .navigationTitle("汇率计算").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { calculation = nil } }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsInstallments) { InstallmentsView(initialAccountID: accountID) }
        .sheet(item: $action) { selected in
            if let account, let bookAtOpening {
                AccountActionSheet(action: selected, account: account, bookID: bookAtOpening,
                                   cutoff: cutoff, canManage: { canManage }, deleted: { dismiss() })
            }
        }
        .alert("账户操作", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func display(_ value: Int64?, code: String) -> String {
        if amountsHidden { return "••••" }
        return value.map { LedgerCurrency.display($0, code: code) } ?? "—"
    }

    private func summary(_ account: LedgerAccount) -> some View {
        let balance = store.assetDisplayBalanceMinor(for: accountID, options: owners, asOf: cutoff)
        let debt = account.kind == .credit
        let shown = debt ? balance.flatMap { $0 == Int64.min ? nil : max(0, -$0) } : balance
        return Section {
            VStack(alignment: .leading, spacing: 7) {
                Text(debt ? "当前欠款" : "账户余额").font(.subheadline).foregroundStyle(theme.muted)
                Text(display(shown, code: account.currencyCode)).ledgerHero(32).minimumScaleFactor(0.55).lineLimit(1)
                Text([account.bankName, account.displayType.title, account.currencyCode].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(theme.muted)
                if let note = account.note, !note.isEmpty { Text(note).font(.subheadline) }
            }.padding(.vertical, 4)
            if debt {
                LabeledContent("总信用额度", value: display(account.creditLimitMinor, code: account.currencyCode))
                LabeledContent("可用额度", value: display(store.estimatedCreditAvailableMinor(for: accountID, asOf: cutoff, options: owners),
                                                        code: account.currencyCode))
                if let amounts = store.installmentDebtProjection(for: accountID, asOf: cutoff, options: owners) {
                    DisclosureGroup("分期额度明细") {
                        creditAmount("本金占额（扣除恢复后）", amounts.reservedPrincipalMinor)
                        creditAmount("利息占额", amounts.reservedInterestMinor)
                        creditAmount("剩余专项恢复额度", amounts.remainingRestorationMinor)
                        creditAmount("尚未入账的提前计欠", amounts.virtualDebtMinor)
                    }
                }
                if canManage, account.bookID == bookAtOpening {
                    Button("查看消费分期") { showsInstallments = true }
                }
                if let due = CreditBillingCalendar().nextDueDate(account: account, asOf: Date()) {
                    LabeledContent("下次还款日", value: due.formatted(.dateTime.year().month().day()))
                }
            }
        }
    }

    private func creditAmount(_ label: String, _ minor: Int64) -> some View {
        LabeledContent(label) {
            Text(display(minor, code: "CNY")).ledgerHero(17).monospacedDigit()
        }
    }

    @ViewBuilder private func statement(_ account: LedgerAccount) -> some View {
        let now = Date()
        let billing = CreditBillingCalendar()
        if let closed = billing.latestClosedStatement(account: account, asOf: now),
           let open = billing.statementMonth(containing: now, account: account) {
            let amount = unbilled ? store.creditUnbilledChargesMinor(for: accountID, asOf: now, options: owners)
                                  : store.creditStatementOutstandingMinor(for: accountID, asOf: now, options: owners)
            Section("信用账单") {
                Picker("账单状态", selection: $unbilled) { Text("已出账").tag(false); Text("未出账").tag(true) }
                    .pickerStyle(.segmented)
                LabeledContent((unbilled ? open : closed.month).formatted(.dateTime.year().month()) + (unbilled ? " · 未出账金额" : " · 剩余应还"),
                               value: display(amount, code: account.currencyCode))
                if !unbilled, let amount, amount > 0, canManage, !account.isArchived {
                    Button("还本期账单") { action = .repay(amount) }
                        .accessibilityIdentifier("account.repayStatement")
                }
            }
        } else { Section("信用账单") { Text("尚未设置账单日").foregroundStyle(theme.muted) } }
    }

    private func statementRows(_ rows: [LedgerStore.AccountLedgerRow], account: LedgerAccount, asOf now: Date) -> [LedgerStore.AccountLedgerRow] {
        let calendar = CreditBillingCalendar()
        guard account.kind == .credit,
              let closed = calendar.latestClosedStatement(account: account, asOf: now),
              let openMonth = calendar.statementMonth(containing: now, account: account),
              let period = calendar.interval(statementMonth: openMonth, account: account) else {
            let end = cutoff
            return rows.filter { row in end.map { row.entry.accountingDate < $0 } ?? true }
        }
        if unbilled {
            return rows.filter { $0.entry.accountingDate >= period.start && $0.entry.accountingDate < period.end && $0.entry.accountingDate <= now }
        }
        return rows.filter { $0.entry.accountingDate < closed.interval.end }
    }

    private func transactions(_ account: LedgerAccount, rows: [LedgerStore.AccountLedgerRow]) -> some View {
        let grouped = Dictionary(grouping: rows) { row in
            CreditBillingCalendar().statementMonth(containing: row.entry.accountingDate, account: account)
                ?? Calendar.current.dateInterval(of: .month, for: row.entry.accountingDate)?.start ?? row.entry.accountingDate
        }
        return Section(account.kind == .credit ? "账单周期流水" : "账户流水") {
            if grouped.isEmpty { Text("暂无流水").foregroundStyle(theme.muted) }
            ForEach(grouped.keys.sorted(by: >), id: \.self) { month in
                let items = grouped[month] ?? []
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(month) }, set: { open in
                    if open { expanded.insert(month) } else { expanded.remove(month) }
                })) {
                    ForEach(items, id: \.bookEntryID) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(row.entry.category.isEmpty ? row.entry.kind.title : row.entry.category)
                                Spacer()
                                if let detail = LedgerTransferCalculation(row.entry, accountID: accountID, currency: account.currencyCode) {
                                    Text((!amountsHidden && detail.accountChange > 0 ? "+" : "") + display(detail.accountChange, code: account.currencyCode)).monospacedDigit()
                                    if !amountsHidden {
                                        Button("汇率") { calculation = detail }.buttonStyle(.borderless).accessibilityLabel("查看汇率计算")
                                    }
                                } else {
                                    Text(display(row.change, code: account.currencyCode))
                                        .monospacedDigit().foregroundStyle(theme.color(for: row.entry.kind))
                                }
                            }
                            Text(row.entry.accountingDate.formatted(.dateTime.month().day()) + " · 余额 " + display(row.balance, code: account.currencyCode))
                                .font(.caption).foregroundStyle(theme.muted)
                            if !row.entry.note.isEmpty { Text(row.entry.note).font(.caption) }
                        }
                    }
                } label: {
                    HStack {
                        Text(month.formatted(.dateTime.year().month()))
                        Spacer()
                        Text("\(items.count) 笔").font(.caption).foregroundStyle(theme.muted)
                    }
                }
            }
        }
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
                    Button("调整余额") { action = .adjust }
                    if account.openingRecordDeleted != true {
                        Button("查看与修改期初余额") { action = .opening }
                    }
                }
                if account.kind == .credit { Button("信用额度与还款设置") { action = .creditTerms } }
                Toggle("隐藏账户", isOn: Binding(get: { account.isHidden }, set: { value in
                    guard canManage else { return }
                    store.setAccountHidden(accountID, hidden: value)
                    error = store.accountMessage
                }))
                Button("归档账户") { archiveDialog = true }
            }
            Button("删除账户", role: .destructive) {
                if hasRows { error = "此账户仍有关联流水，请归档以保留历史记录。" }
                else { action = .delete }
            }
        }
    }

    private func restore() {
        guard canManage, account?.isArchived == true else { return }
        error = store.updateManagedAccountArchive(accountID, in: bookAtOpening, archived: false, includesInAssets: nil)
    }

    private func archive(exclude: Bool) {
        guard canManage, account?.isArchived == false else { return }
        error = store.updateManagedAccountArchive(accountID, in: bookAtOpening, archived: true,
                                                  includesInAssets: exclude ? false : nil)
        if error == nil { dismiss() }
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
                        }
                    }
                case .repay(let minor):
                    Section {
                        LabeledContent("还入信用账户", value: account.name)
                        LabeledContent("本期应还", value: LedgerCurrency.display(minor, code: account.currencyCode))
                        Picker("付款账户", selection: $funding) {
                            Text("请选择").tag(UUID?.none)
                            ForEach(store.creditRepaymentSources(in: bookID)) { source in
                                Text(source.name + " · " + source.currencyCode).tag(Optional(source.id))
                            }
                        }
                    }
                case .delete:
                    Section {
                        Text("将从全部账本删除「\(account.name)」。输入 \(code) 确认。")
                        TextField("四位校验码", text: $enteredCode).keyboardType(.numberPad)
                            .accessibilityIdentifier("account.deletionCode")
                    }
                }
                if let error { Text(error).foregroundStyle(theme.expense) }
            }
            .navigationTitle(action.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action == .delete ? "删除" : "确认") { commit() }.disabled(!ready)
                }
            }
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
