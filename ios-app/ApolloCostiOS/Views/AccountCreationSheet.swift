import ApolloCostCore
import SwiftUI

struct AccountCreationSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @AppStorage(AssetPreferences.ownerKey) private var ownerEnabled = false
    @State private var openingBookID: UUID?
    @State private var step = Step.type
    @State private var type: LedgerAccountType?
    @State private var bank: String?
    @State private var showsContract = false
    @State private var search = ""
    @State private var expanded: Set<LedgerAccountKind> = [.cash, .bank]
    private enum Step { case type, bank, details }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .type: typeList
                case .bank: BankDirectory { name in
                    bank = name
                    step = .details
                }
                case .details:
                    if let type, let openingBookID {
                        AccountFields(type: type, bank: bank, openingBookID: openingBookID,
                                      allowsOwnerChoice: AssetPreferences.ownerOptions(store: controller.store, enabled: ownerEnabled).isEffective,
                                      saved: { dismiss() })
                    }
                }
            }
            .navigationTitle(step == .type ? "选择账户类型" : step == .bank ? "选择银行" : "账户资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(step == .type ? "取消" : "上一步") {
                        if step == .type { dismiss() }
                        else if step == .details && type?.requiresBank == true { step = .bank }
                        else { step = .type }
                    }
                }
            }
        }
        .tint(theme.accentText)
        .onAppear { if openingBookID == nil { openingBookID = controller.store.activeBookID } }
        .onChange(of: controller.store.activeBookID) { _, _ in dismiss() }
        .sheet(isPresented: $showsContract) {
            BorrowContractSheet(direction: type?.id == "借入" ? .borrowed : .lent, bookID: openingBookID,
                                onSaved: { dismiss() })
        }
    }

    private var typeList: some View {
        LedgerForm {
            ForEach(LedgerAccountKind.allCases) { kind in
                let members = LedgerAccountType.all.filter {
                    Self.pickerGroup($0) == kind && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || kind.title.contains(search))
                }
                if !members.isEmpty {
                    DisclosureGroup(isExpanded: Binding(get: { !search.isEmpty || expanded.contains(kind) },
                                                        set: { open in
                        if open { expanded.insert(kind) } else { expanded.remove(kind) }
                    })) {
                        ForEach(members) { item in
                            Button(item.title) {
                                type = item
                                bank = nil
                                if ["借入", "借出"].contains(item.id) { showsContract = true }
                                else { step = item.requiresBank ? .bank : .details }
                            }.accessibilityIdentifier("account.type." + item.id)
                        }
                    } label: { Text(kind.title).font(.headline) }
                }
            }
        }.searchable(text: $search, prompt: "搜索账户类型")
    }

    // These two picker headings also cover historical account kinds. Keep the
    // Core subtype and its existing posting classification intact on save.
    private static func pickerGroup(_ type: LedgerAccountType) -> LedgerAccountKind {
        switch type.id {
        case "定期存款": .savings
        case "其他资产": .other
        default: type.kind
        }
    }
}

private struct BankDirectory: View {
    @Environment(\.ledgerTheme) private var theme
    @State private var search = ""
    @State private var custom = ""
    @State private var customEntry = false
    let select: (String) -> Void
    private var customName: String { custom.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    if customEntry {
                        TextField("银行名称（最多 60 字）", text: $custom)
                        Button("使用此银行") { select(customName) }
                            .disabled(!LedgerBankCatalog.acceptsName(customName))
                    } else {
                        Button("自定义银行") { custom = search; customEntry = true }
                    }
                }
                ForEach(LedgerBankCatalog.sections) { section in
                    let matches = section.names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
                    if !matches.isEmpty {
                        Section {
                            ForEach(matches, id: \.self) { name in Button(name) { select(name) } }
                        } header: { Text(section.id == "🔥" ? "🔥 常用银行" : section.title).id(section.id) }
                    }
                }
            }
            .listRowBackground(theme.card)
            .scrollContentBackground(.hidden).background(theme.background)
            .searchable(text: $search, prompt: "搜索银行名称")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(LedgerBankCatalog.sections) { section in
                            Button(section.id == "🔥" ? "🔥 常用银行" : section.title) { withAnimation { proxy.scrollTo(section.id, anchor: .top) } }
                        }
                    } label: { Label("银行索引", systemImage: "list.bullet") }.disabled(!search.isEmpty)
                }
            }
        }
    }
}

private struct AccountFields: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    let type: LedgerAccountType
    let bank: String?
    let openingBookID: UUID
    let allowsOwnerChoice: Bool
    let saved: () -> Void

    @State private var name = ""
    @State private var note = ""
    @State private var code = "CNY"
    @State private var amount = ""
    @State private var rate = ""
    @State private var includesAssets = true
    @State private var selectable = true
    @State private var shared = false
    @State private var terms = CreditTermsDraft()
    @State private var funding: UUID?
    @State private var loanDate = Date()
    @State private var hasDueDate = false
    @State private var loanDue = Date()
    @State private var error: String?

    private var openingAmountTitle: String {
        switch type.kind {
        case .prepaid: "期初储值余额"
        case .investment: "期初资产市值"
        case .credit: "期初欠款"
        case .loan: type.usesDebtBalance ? "期初应付本金" : "期初应收本金"
        default: "期初余额"
        }
    }

    var body: some View {
        LedgerForm {
            Section {
                LabeledContent("类型", value: type.title)
                if let bank { LabeledContent("银行", value: bank) }
                TextField("账户名称", text: $name)
                TextField("备注（选填）", text: $note, axis: .vertical)
            }
            Section {
                if type.kind != .credit && type.kind != .loan {
                    Picker("账户币种", selection: $code) {
                        ForEach(LedgerCurrency.codes, id: \.self) { Text($0) }
                    }.onChange(of: code) { _, value in rate = controller.rate(value) }
                } else { LabeledContent("账户币种", value: "CNY") }
                if code != "CNY" { amountField("1 " + code + " 折合 CNY", $rate) }
                amountField(openingAmountTitle, $amount)
                if type.kind == .credit { amountField("总信用额度", $terms.limit) }
            }
            if type.kind == .credit { CreditTermsFields(terms: $terms) }
            if type.kind == .loan { loanFields }
            Section {
                Toggle("计入总资产", isOn: $includesAssets)
                Toggle("记账时可选", isOn: $selectable)
                if allowsOwnerChoice { Toggle("全部账本共用", isOn: $shared) }
            }
            if let error { Text(error).foregroundStyle(theme.expense) }
        }
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) } }
    }

    private func amountField(_ label: String, _ binding: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField("0.00", text: binding).multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation).accessibilityLabel(label)
        }
    }

    private var loanFields: some View {
        Section("本金往来") {
            Picker(type.usesDebtBalance ? "收款账户" : "付款账户", selection: $funding) {
                Text("仅登记").tag(UUID?.none)
                ForEach(controller.store.selectableAccounts(in: openingBookID).filter { $0.kind != .loan && $0.currencyCode == "CNY" }) { account in
                    Text(account.name).tag(Optional(account.id))
                }
            }
            DatePicker("发生日期", selection: $loanDate, displayedComponents: .date)
            Toggle("设置到期日", isOn: $hasDueDate)
            if hasDueDate { DatePicker("到期日", selection: $loanDue, displayedComponents: .date) }
        }
    }

    private func save() {
        guard controller.canWrite(bookID: openingBookID) else { error = "账本已变化，请重新开户。"; return }
        let store = controller.store
        let owner = allowsOwnerChoice && shared ? nil : openingBookID
        if type.kind == .loan {
            error = store.saveReplicaLoanAccount(name: name, note: note, typeID: type.id, amountText: amount,
                fundingAccountID: funding, date: loanDate, dueDate: hasDueDate ? loanDue : nil,
                currencyCode: code, ownerBookID: owner, includesInAssets: includesAssets, selectableForRecords: selectable)
        } else {
            let credit = type.kind == .credit
            error = store.createReplicaAccount(name: name, note: note, typeID: type.id, balanceText: amount,
                currencyCode: code, ownerBookID: owner, includesInAssets: includesAssets, selectableForRecords: selectable,
                bankName: bank, creditLimitText: credit ? terms.limit : "", billingDay: credit ? terms.billDay : nil,
                dueDay: credit && !terms.afterBill ? terms.dueDay : nil, dueAfterDays: credit && terms.afterBill ? terms.afterDays : nil,
                billingIncludesSameDay: credit && terms.includeBillDay,
                repaymentReminderMinuteOfDay: credit ? terms.reminderMinutes : nil,
                valuationRate: code == "CNY" ? nil : rate, allowsCustomBank: bank.map { !LedgerBankCatalog.names.contains($0) } ?? false)
        }
        if error == nil { saved() }
    }
}

struct CreditTermsDraft {
    var limit: String
    var billDay: Int
    var afterBill: Bool
    var dueDay: Int
    var afterDays: Int
    var includeBillDay: Bool
    var reminder: Date

    init(account: LedgerAccount? = nil) {
        limit = account?.creditLimitMinor.map(Money.inputString) ?? ""
        billDay = account?.billingDay ?? 1
        afterBill = account?.dueAfterDays != nil
        dueDay = account?.dueDay ?? 20
        afterDays = account?.dueAfterDays ?? 20
        includeBillDay = account?.billingIncludesSameDay == true
        let minutes = account?.repaymentReminderMinuteOfDay ?? 480
        reminder = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    var reminderMinutes: Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: reminder)
        return (parts.hour ?? 8) * 60 + (parts.minute ?? 0)
    }
}

struct CreditTermsFields: View {
    @Binding var terms: CreditTermsDraft

    private func calendarDay(_ label: String, _ selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(1...31, id: \.self) { day in Text(day == 31 ? "月末（31 日）" : "每月 \(day) 日").tag(day) }
        }
    }

    @ViewBuilder var body: some View {
        Section("出账与还款") {
            calendarDay("账单日", $terms.billDay)
            Toggle("出账日计入当期", isOn: $terms.includeBillDay)
            Picker("还款规则", selection: $terms.afterBill) { Text("固定日期").tag(false); Text("账单日后").tag(true) }
            if terms.afterBill { Stepper("账单日后 \(terms.afterDays) 天还款", value: $terms.afterDays, in: 1...31) }
            else { calendarDay("还款日", $terms.dueDay) }
        }
        Section {
            DatePicker("还款提醒时间", selection: $terms.reminder, displayedComponents: .hourAndMinute)
        } footer: { Text("当前无法开启还款通知，可保存提醒时间。") }
    }

}
