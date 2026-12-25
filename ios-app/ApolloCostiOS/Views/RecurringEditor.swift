import ApolloCostCore
import SwiftUI

private let subscriptionAccentPalette: [(name: String, hex: String)] = [
    ("清瓷青", "#1D9D8E"),
    ("晴空蓝", "#2784DF"),
    ("石墨黑", "#1F2424"),
    ("深海蓝", "#1460F2"),
    ("暖茶棕", "#8D6E63")
]

private struct RecurringFields {
    let id: UUID
    var bookID: UUID
    var name: String
    var kind: LedgerRecurringEntryKind
    var currency: String
    var amount: String
    var rate: String
    var account: UUID?
    var category: UUID?
    var source: UUID?
    var destination: UUID?
    var fee: String
    var feeAccount: UUID?
    var discount: String
    var discountAccount: UUID?
    var note: String
    var tags: Set<UUID>
    var reimbursable: Bool
    var excludeStats: Bool
    var excludeBudget: Bool
    var schedule: RecurringSchedule
    var isSubscription: Bool
    var autoRenew: Bool
    var remindDaysBefore: Int?
    var accentHex: String?

    init(bookID: UUID, plan: LedgerRecurringPlan?, meta: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta?) {
        id = plan?.id ?? UUID()
        self.bookID = plan?.bookID ?? bookID
        name = plan?.name ?? ""
        kind = plan?.kind ?? .expense
        currency = plan?.foreignAmount?.currencyCode ?? "CNY"
        amount = (plan?.foreignAmount?.originalMinor ?? plan?.amountMinor).map(Money.inputString) ?? ""
        rate = plan?.foreignAmount?.exchangeRate ?? ""
        account = plan?.accountID
        category = plan?.categoryID
        source = plan?.transfer?.fromAccountID
        destination = plan?.transfer?.toAccountID
        fee = plan?.transfer.flatMap { $0.feeMinor > 0 ? Money.inputString($0.feeMinor) : nil } ?? ""
        feeAccount = plan?.transfer?.feeAccountID
        discount = plan?.transfer.flatMap { $0.discountMinor > 0 ? Money.inputString($0.discountMinor) : nil } ?? ""
        discountAccount = plan?.transfer?.discountAccountID
        note = plan?.note ?? ""
        tags = Set(plan?.tagIDs ?? [])
        reimbursable = plan?.isReimbursable == true
        excludeStats = plan?.excludeFromIncomeExpense == true
        excludeBudget = plan?.excludeFromBudget == true
        schedule = RecurringSchedule(plan: plan)
        isSubscription = true
        autoRenew = meta?.autoRenew ?? true
        remindDaysBefore = meta?.remindDaysBefore ?? 3
        accentHex = meta?.accentHex ?? "#1D9D8E"
    }

    func draft(previous: LedgerRecurringPlan?) throws -> LedgerRecurringPlanDraft {
        guard let principal = Money.parseMinorUnits(amount), principal > 0 else {
            throw LedgerRecurringDomainError.invalid("请输入大于零的金额，最多保留两位小数。")
        }
        let foreign: LedgerRecurringForeignAmount?
        if currency == "CNY" {
            foreign = nil
        } else {
            guard LedgerCurrency.isValidCustomRate(rate, for: currency) else {
                throw LedgerRecurringDomainError.invalid("请输入有效的计划汇率。")
            }
            foreign = .init(currencyCode: currency, originalMinor: principal, exchangeRate: rate)
        }
        guard let base = LedgerRecurringTransfer.postingMinor(principal, foreign: foreign) else {
            throw LedgerRecurringDomainError.invalid("本金折算后超出可记账的金额范围。")
        }

        let transfer: LedgerRecurringTransfer?
        if kind == .transfer {
            guard let feeMinor = Money.parseMinorUnits(fee.isEmpty ? "0" : fee),
                  let discountMinor = Money.parseMinorUnits(discount.isEmpty ? "0" : discount) else {
                throw LedgerRecurringDomainError.invalid("手续费和优惠需为有效金额，最多保留两位小数。")
            }
            transfer = .init(fromAccountID: source, toAccountID: destination,
                             feeMinor: feeMinor, feeAccountID: feeMinor == 0 ? nil : feeAccount,
                             discountMinor: discountMinor, discountAccountID: discountMinor == 0 ? nil : discountAccount)
        } else {
            transfer = nil
        }
        let count: Int
        if schedule.unlimited {
            count = 0
        } else {
            guard let value = Int(schedule.count), (1...LedgerRecurringDomain.maximumOccurrenceCount).contains(value) else {
                throw LedgerRecurringDomainError.invalid("执行次数应在 1 至 10000 次之间。")
            }
            count = value
        }
        let rule = schedule.rule
        let legacyDaily = previous?.rule == nil && rule == .daily(everyDays: 1) && !schedule.unlimited
        return .init(id: id, bookID: bookID, name: name, kind: kind,
                     accountID: transfer == nil ? account : nil, categoryID: transfer == nil ? category : nil,
                     amountMinor: base, note: note, startAt: schedule.start,
                     endDate: schedule.hasEnd ? schedule.end : nil,
                     intervalDays: schedule.frequency == .daily ? schedule.interval : 1,
                     totalOccurrences: count, timeZoneIdentifier: schedule.zoneID, rule: legacyDaily ? nil : rule,
                     isUnlimited: schedule.unlimited ? true : nil,
                     isReimbursable: kind == .expense && reimbursable ? true : nil,
                     excludeFromIncomeExpense: kind != .transfer && excludeStats ? true : nil,
                     excludeFromBudget: kind == .expense && excludeBudget ? true : nil,
                     tagIDs: tags.isEmpty ? nil : tags.sorted { $0.uuidString < $1.uuidString },
                     foreignAmount: foreign, transfer: transfer)
    }
}

struct RecurringEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let originBookID: UUID
    let plan: LedgerRecurringPlan?
    let didSave: (String) -> Void
    @State private var fields: RecurringFields
    @State private var didSeedMeta = false
    @State private var error: String?

    init(originBookID: UUID, plan: LedgerRecurringPlan? = nil,
         initialMeta: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta? = nil,
         didSave: @escaping (String) -> Void) {
        self.originBookID = originBookID
        self.plan = plan
        self.didSave = didSave
        _fields = State(initialValue: RecurringFields(bookID: originBookID, plan: plan, meta: initialMeta))
    }

    private var store: LedgerStore { controller.store }
    private var books: [LedgerBook] { store.books.filter { !$0.isArchived && $0.currencyCode == "CNY" } }
    private var accounts: [LedgerAccount] {
        store.recurringSelectableAccounts(in: fields.bookID, currencyCode: fields.kind == .transfer ? "CNY" : fields.currency)
    }
    private var categories: [LedgerCategory] {
        let all = store.categories(in: fields.bookID).filter {
            !$0.isArchived && $0.isOrdinaryEntryCategory && $0.kind == fields.kind.ledgerEntryKind
        }
        let ids = Set(all.map(\.id))
        return all.filter { $0.parentID.map(ids.contains) ?? true }
            .sorted { $0.sortOrder < $1.sortOrder }
    }
    private var visibleTags: [LedgerTag] {
        store.tags(in: fields.bookID).filter { $0.isArchived != true || fields.tags.contains($0.id) }
    }
    private var nativeForeignAccount: Bool {
        accounts.contains { $0.id == fields.account && $0.currencyCode != "CNY" }
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section("周期计划") {
                    TextField("计划名称", text: $fields.name)
                    StatisticsChoicePicker(title: "类型", selection: $fields.kind, choices: LedgerRecurringEntryKind.allCases) { $0.title }
                    Picker("关联账本", selection: $fields.bookID) {
                        ForEach(books) { Text($0.name).tag($0.id) }
                    }
                }
                Section("金额与账户") {
                    Picker("币种", selection: $fields.currency) {
                        ForEach(LedgerCurrency.codes, id: \.self) { Text($0).tag($0) }
                    }
                    decimalField("金额（\(fields.currency)）", text: $fields.amount)
                    if fields.currency != "CNY" {
                        decimalField("计划汇率", text: $fields.rate)
                        if let nominal = Money.parseMinorUnits(fields.amount),
                           let base = LedgerCurrency.convert(nominal, rate: fields.rate) {
                            LabeledContent("折合人民币", value: moneyDisplay.amount(base))
                        }
                    }
                    if fields.kind == .transfer {
                        accountPicker("转出账户", selected: $fields.source, external: true)
                        accountPicker("转入账户", selected: $fields.destination, external: true)
                    } else {
                        accountPicker("记账账户", selected: $fields.account)
                        Picker("分类", selection: $fields.category) {
                            Text("请选择").tag(nil as UUID?)
                            ForEach(categories) { category in
                                Text(store.formattedCategoryName(
                                    for: category,
                                    fallbackName: category.name,
                                    in: fields.bookID,
                                    style: .parentAndChild
                                ))
                                .tag(Optional(category.id))
                            }
                        }
                    }
                }
                if fields.kind == .transfer { transferExtras }
                Section("卡片与提醒") {
                    StatisticsChoicePicker(title: renewModeTitle, selection: $fields.autoRenew, choices: [true, false]) {
                        renewModeOptionLabel($0)
                    }
                    Picker("提前提醒", selection: $fields.remindDaysBefore) {
                        Text("不提醒").tag(nil as Int?)
                        ForEach(LedgerLocalPreferenceSnapshot.subscriptionRemindDayOptions, id: \.self) { days in
                            Text("提前 \(days) 天").tag(Optional(days))
                        }
                    }
                    HStack(spacing: 12) {
                        Text("卡面配色")
                        Spacer()
                        ForEach(subscriptionAccentPalette, id: \.hex) { swatch in
                            let selected = fields.accentHex == swatch.hex
                            let rgb = UInt32(swatch.hex.dropFirst(), radix: 16) ?? 0x1D9D8E
                            Button {
                                fields.accentHex = swatch.hex
                            } label: {
                                Circle()
                                    .fill(Color(ledgerRGB: rgb))
                                    .frame(width: 24, height: 24)
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .overlay {
                                        Circle().strokeBorder(selected ? theme.text : .clear, lineWidth: 1.5)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(swatch.name)
                        }
                    }
                }
                Section("安排与属性") {
                    NavigationLink {
                        RecurringScheduleView(schedule: $fields.schedule)
                    } label: {
                        LabeledContent("执行安排", value: RecurringSchedule.describe(fields.schedule.rule))
                    }
                    NavigationLink {
                        LedgerForm {
                            if visibleTags.isEmpty { Text("当前账本暂无可选标签") }
                            ForEach(visibleTags) { tag in
                                Toggle(tag.name + (tag.isArchived == true ? "（已归档）" : ""), isOn: Binding(
                                    get: { fields.tags.contains(tag.id) },
                                    set: { selected in
                                        if selected { fields.tags.insert(tag.id) } else { fields.tags.remove(tag.id) }
                                    }))
                            }
                        }.navigationTitle("标签")
                    } label: {
                        LabeledContent("标签", value: visibleTags.filter { fields.tags.contains($0.id) }.map(\.name).joined(separator: "、"))
                    }
                    if fields.kind != .transfer { Toggle("不计入收支", isOn: $fields.excludeStats) }
                    if fields.kind == .expense {
                        Toggle("不计入预算", isOn: $fields.excludeBudget)
                        Toggle("待报销", isOn: $fields.reimbursable).disabled(nativeForeignAccount)
                    }
                    TextField("备注", text: $fields.note, axis: .vertical)
                }
            }
            .navigationTitle(plan == nil ? "新建周期计划" : "编辑周期计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
            }
            .onAppear {
                if !didSeedMeta, let plan,
                   let existing = store.recordPreferencesSnapshot.recurringSubscriptionMeta?[plan.id.uuidString] {
                    didSeedMeta = true
                    fields.isSubscription = true
                    fields.autoRenew = existing.autoRenew
                    fields.remindDaysBefore = existing.remindDaysBefore
                    fields.accentHex = existing.accentHex ?? "#1D9D8E"
                }
            }
            .onChange(of: fields.bookID) {
                fields.account = nil
                fields.source = nil
                fields.destination = nil
                fields.feeAccount = nil
                fields.discountAccount = nil
                fields.category = nil
                fields.tags = []
                refreshRate()
            }
            .onChange(of: fields.kind) {
                if !categories.contains(where: { $0.id == fields.category }) { fields.category = nil }
                clearUnavailableAccount()
            }
            .onChange(of: fields.currency) {
                refreshRate()
                clearUnavailableAccount()
            }
            .onChange(of: nativeForeignAccount) { if nativeForeignAccount { fields.reimbursable = false } }
            .alert("计划未保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("返回编辑", role: .cancel) { }
            } message: { Text(error ?? "") }
        }
    }

    private var transferExtras: some View {
        Section("转账附加金额 · \(fields.currency)") {
            decimalField("手续费", text: $fields.fee)
            if !fields.fee.isEmpty { accountPicker("扣费账户", selected: $fields.feeAccount) }
            decimalField("优惠", text: $fields.discount)
            if !fields.discount.isEmpty { accountPicker("优惠入账账户", selected: $fields.discountAccount) }
        }
    }

    private func decimalField(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            TextField("0", text: text).multilineTextAlignment(.trailing).keyboardType(.decimalPad).monospacedDigit()
        }
    }

    private func accountPicker(_ title: String, selected: Binding<UUID?>, external: Bool = false) -> some View {
        Picker(title, selection: selected) {
            Text(external ? "外部账户" : "请选择").tag(nil as UUID?)
            ForEach(accounts) { Text("\($0.name) · \($0.currencyCode)").tag(Optional($0.id)) }
        }
    }

    private func refreshRate() {
        fields.rate = fields.currency == "CNY" ? "" : store.cachedCurrencyRate(fields.currency, in: fields.bookID)
    }

    private func clearUnavailableAccount() {
        if !accounts.contains(where: { $0.id == fields.account }) { fields.account = nil }
    }

    private var renewModeTitle: String {
        switch fields.kind {
        case .expense: "续费方式"
        case .income: "入账方式"
        case .transfer: "划转方式"
        }
    }

    private func renewModeOptionLabel(_ auto: Bool) -> String {
        switch fields.kind {
        case .expense: auto ? "自动续费" : "手动到期"
        case .income: auto ? "固定入账" : "手动确认"
        case .transfer: auto ? "自动划转" : "手动确认"
        }
    }

    private func save() {
        do {
            let draft = try fields.draft(previous: plan)
            if let plan {
                guard plan == store.currentRecurringPlans.first(where: { $0.id == plan.id }) else {
                    error = "计划内容已变化，请关闭表单后重新打开。"
                    return
                }
                error = store.updateRecurringPlan(draft, originatingBookID: originBookID)
            } else {
                error = store.createRecurringPlan(draft, originatingBookID: originBookID)
            }
            guard error == nil else { return }

            let meta = LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta(
                isSubscription: true,
                autoRenew: fields.autoRenew,
                remindDaysBefore: fields.remindDaysBefore,
                accentHex: fields.accentHex
            )
            _ = store.updateRecordPreferences { values in
                var map = values.recurringSubscriptionMeta ?? [:]
                map[draft.id.uuidString] = meta
                values.recurringSubscriptionMeta = map
            }
            if fields.remindDaysBefore != nil {
                Task {
                    _ = await SubscriptionReminderScheduler.requestAuthorizationIfNeeded()
                    SubscriptionReminderScheduler.syncReminders(
                        plans: store.currentRecurringPlans,
                        metaMap: store.recordPreferencesSnapshot.recurringSubscriptionMeta
                    )
                }
            } else {
                SubscriptionReminderScheduler.syncReminders(
                    plans: store.currentRecurringPlans,
                    metaMap: store.recordPreferencesSnapshot.recurringSubscriptionMeta
                )
            }

            didSave(books.first { $0.id == draft.bookID }?.name ?? "所选账本")
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
