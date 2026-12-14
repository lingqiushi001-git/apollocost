import SwiftUI
import Combine

struct LedgerAssetDetailSession: Equatable {
    let openedInBookID: UUID?
    let wasInRecordScope: Bool
    func allowsWrites(activeBookID: UUID?, isInRecordScope: Bool) -> Bool {
        guard let openedInBookID else { return false }
        return wasInRecordScope && isInRecordScope && activeBookID == openedInBookID
    }
}

@MainActor private final class AccountDetailNavigation: ObservableObject {
    let assetSession: LedgerAssetDetailSession?
    init(assetSession: LedgerAssetDetailSession? = nil) { self.assetSession = assetSession }
    @Published var collapsed: Set<Date> = []
    @Published var calculation: LedgerTransferCalculation?
    @Published var selectedEntry: UUID?
    @Published var editor = false
    @Published var repayment = false
    @Published var balanceAdjustment = false
    @Published var repaymentInitialMinor: Int64?
    @Published var showsUnbilled = false
    @Published var openingDetail = false
    @Published var openingEditMenu = false
    @Published var openingDelete = false
    @Published var openingPanel: String?
    @Published var openingPendingDate = Date()
    @Published var name = ""
    @Published var note = ""
    @Published var included = true
    @Published var selectable = true
    @Published var error: String?
    @Published var pendingArchive = false
    @Published var pendingDelete = false
    @Published var verifiesEmptyDelete = false
}

@MainActor private final class EmptyAccountDeleteState: ObservableObject {
    let code = String(Int.random(in: 1000...9999))
    @Published var input = ""
    @Published var error: String?
}

struct ReplicaEmptyAccountDeletion: View {
    @ObservedObject var store: LedgerStore
    let accountID: UUID
    let close: () -> Void
    var canDelete: () -> Bool = { true }
    @StateObject private var state = EmptyAccountDeleteState()
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    private var fill: Color { Color.primary.opacity(scheme == .dark ? 0.08 : 0.06) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("提示").font(.system(size: 14, weight: .semibold)).frame(height: 17, alignment: .topLeading).padding(.horizontal, 12)
            Text("此操作将会在全部账本中删除账户，请输入【\(state.code)】来确认执行")
                .font(.system(size: 12.6, weight: .semibold)).foregroundStyle(.secondary).lineSpacing(2).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .frame(width: 170, height: 50, alignment: .topLeading).padding(.horizontal, 14).padding(.top, 5).offset(y: 2)
            TextField(state.code, text: $state.input).textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center).focused($focused)
                .frame(height: 40).background(fill, in: Capsule()).padding(.top, 10).accessibilityLabel("删除账户校验码").onSubmit(performDelete)
            Button("执行", action: performDelete).font(.system(size: 14, weight: .semibold)).foregroundStyle(.red).frame(maxWidth: .infinity).frame(height: 41).background(fill, in: Capsule()).padding(.top, 16).accessibilityLabel("执行删除账户")
            Button("取消", action: close).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 41).background(fill, in: Capsule()).padding(.top, 7).accessibilityLabel("取消账户删除校验")
        }.buttonStyle(.plain).padding(.horizontal, 29).padding(.top, 17).padding(.bottom, 31).frame(width: 270, height: 273)
            .background(Color(.sRGB, white: scheme == .dark ? 0.12 : 0.95, opacity: 1), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(.sRGB, white: scheme == .dark ? 0.35 : 0.6, opacity: 1), lineWidth: 1) }
            .shadow(color: .black.opacity(0.65), radius: 6, y: 2)
            .background { ReplicaModalEscapeGuard(active: state.error == nil, cancel: close) }
            .task { try? await Task.sleep(for: .milliseconds(350));focused = true }
            .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
    }
    private func performDelete() {
        guard canDelete() else { state.error = "此资产会话仅可查看，请重新打开归属账本后操作。"; return }
        guard state.input == state.code else { close();return }
        if let error = store.deleteAccountSafely(accountID) { state.error = error }
        else { close() }
    }
}

enum ReplicaAccountCreationDefaults {
    static func initialType(_ typeID: String?, editingAccountID: UUID?) -> LedgerAccountType? {
        guard editingAccountID == nil, let typeID else { return nil }
        return LedgerAccountType.all.first { $0.id == typeID }
    }
}

@MainActor private final class AccountCreationNavigation: ObservableObject {
    let ownerChoiceEnabledAtOpening: Bool
    @Published var type: LedgerAccountType?
    @Published var showsTypes = true
    @Published var showsBanks = false
    @Published var bankName: String?
    @Published var loanFundingAccountID: UUID?
    @Published var loanDate = ReplicaPreviewClock.referenceDate ?? Date()
    @Published var loanDueDate: Date?
    @Published var pendingLoanDate = Date()
    @Published var loanImages: [LedgerImageSelection] = []
    @Published var loanIconName = ""
    @Published var addingFundingAccount = false
    @Published var creditLimit = ""
    @Published var billingDay: Int?
    @Published var dueDay: Int?
    @Published var dueAfterDays: Int?
    @Published var billingIncludesSameDay = false
    @Published var pendingDay = 1
    @Published var reminderMinuteOfDay = 480
    @Published var pendingHour = 8
    @Published var pendingMinute = 0
    @Published var collapsed: Set<String> = []
    @Published var name = ""
    @Published var note = ""
    @Published var balance = ""
    @Published var currency = "CNY"
    @Published var included = true
    @Published var selectable = true
    @Published var owner: UUID?
    @Published var draftOwner: UUID?
    @Published var panel: String?
    @Published var error: String?
    init(account: LedgerAccount? = nil, balance: String = "", origin: LedgerEntry? = nil, ownerChoiceEnabledAtOpening: Bool = true) {
        self.ownerChoiceEnabledAtOpening = ownerChoiceEnabledAtOpening
        guard let account else { return }
        type = account.displayType;showsTypes = false;name = account.name;note = account.note ?? "";self.balance = balance;currency = account.currencyCode;included = account.includesInAssets != false;selectable = account.selectableForRecords != false
        if account.displayType.usesDebtBalance, let minor = Money.parseSignedMinorUnits(balance) { self.balance = Money.inputString(-minor) }
        loanDueDate = account.loanDueDate;loanIconName = account.customIconName ?? ""
        if let origin {
            self.balance = Money.inputString(origin.amountMinor);loanDate = origin.date
            loanFundingAccountID = account.displayType.usesDebtBalance ? origin.toAccountID : origin.fromAccountID
            loanImages = origin.attachmentPaths.map(LedgerImageSelection.existing)
        }
        bankName = account.bankName;creditLimit = account.creditLimitMinor.map(Money.inputString) ?? "";billingDay = account.billingDay;dueDay = account.dueDay;dueAfterDays = account.dueAfterDays;billingIncludesSameDay = account.billingIncludesSameDay == true
        owner = account.visibleInAllBooks == true ? nil : account.bookID
        reminderMinuteOfDay = account.repaymentReminderMinuteOfDay ?? 480
    }
}

struct ReplicaAccountCreation: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    let editingAccountID: UUID?
    private let startsWithType: Bool
    private let assetOwnerOptions: LedgerAssetOwnerOptions?
    private let canCommit: () -> Bool
    private let loanOriginBookID: UUID?
    @StateObject private var state: AccountCreationNavigation
    @Environment(\.colorScheme) private var scheme
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var secondary: Color { Color.primary.opacity(0.42) }
    init(store: LedgerStore, editingAccountID: UUID? = nil, initialOwnerBookID: UUID? = nil, initialTypeID: String? = nil, assetOwnerOptions: LedgerAssetOwnerOptions? = nil, canCommit: @escaping () -> Bool = { true }, close: @escaping () -> Void) {
        self.store = store;self.editingAccountID = editingAccountID;self.close = close;self.canCommit = canCommit
        self.assetOwnerOptions = assetOwnerOptions
        startsWithType = ReplicaAccountCreationDefaults.initialType(initialTypeID, editingAccountID: editingAccountID) != nil
        let account = editingAccountID.flatMap { id in store.accounts.first { $0.id == id } }
        let origin = account.flatMap { store.replicaLoanOrigin(for: $0) }
        loanOriginBookID = origin?.bookID
        let navigation = AccountCreationNavigation(account: account, balance: editingAccountID.map { Money.inputString(store.balanceMinor(for: $0)) } ?? "", origin: origin,
            ownerChoiceEnabledAtOpening: (assetOwnerOptions ?? LedgerAssetOwnerOptions(isMultiBookEnabled: true,
                ownerSelectionEnabled: RecordPreferences().values.assetOwnerBookEnabled)).isEffective)
        if editingAccountID == nil { navigation.owner = initialOwnerBookID }
        if let initialType = ReplicaAccountCreationDefaults.initialType(initialTypeID, editingAccountID: editingAccountID) {
            navigation.type = initialType
            navigation.showsTypes = false
            navigation.showsBanks = initialType.requiresBank
        }
        _state = StateObject(wrappedValue: navigation)
    }
    private func back() {
        if state.panel != nil { state.panel = nil }
        else if state.showsBanks { if startsWithType { close() } else { state.showsBanks = false;state.showsTypes = true } }
        else if state.showsTypes { if editingAccountID != nil && state.type != nil { state.showsTypes = false } else { close() } }
        else if editingAccountID != nil || startsWithType { close() }
        else if state.type?.requiresBank == true { state.showsBanks = true }
        else { state.showsTypes = true }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: back) { Image(systemName: state.showsTypes || editingAccountID != nil ? "xmark" : "chevron.left").font(.system(size: 20)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.06), lineWidth: 0.5)) }.accessibilityLabel(editingAccountID != nil ? (state.showsTypes ? "返回修改账户" : "取消修改账户") : state.showsTypes ? "关闭添加账户" : startsWithType ? "取消添加账户" : "返回选择账户类型")
                Spacer()
                if !state.showsTypes && !state.showsBanks {
                    ReplicaSaveDisc(label: editingAccountID == nil ? "保存添加账户" : "保存修改账户") {
                        guard let type = state.type else { return }
                        save(type)
                        if state.error == nil { close() }
                    }.frame(width: 34, height: 34)

                } else { Color.clear.frame(width: 34, height: 34) }
            }.padding(.horizontal, 8).frame(height: 50).overlay { Text(state.showsTypes ? "选择类型" : state.showsBanks ? state.type?.title ?? "选择银行" : editingAccountID == nil ? (isLoanContract ? "添加" + (state.type?.title ?? "") : "添加账户") : (isLoanContract ? "修改" + (state.type?.title ?? "") : "修改账户")).font(.system(size: 13, weight: .bold)).offset(y: isLoanContract ? -1 : 0).allowsHitTesting(false) }
            Group {
                if state.showsBanks { bankList }
                else { ScrollView { if state.showsTypes { typeList } else if let type = state.type { if isLoanContract { loanEditor(type) } else { editor(type) } } }.scrollIndicators(.hidden) }
            }
        }.frame(width: 616, height: 616).background(background).buttonStyle(.plain)
        .allowsHitTesting(state.panel == nil).accessibilityHidden(state.panel != nil)
        .overlay {
            if let panel = state.panel {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.panel = nil }
                    if panel == "balance" {
                        ReplicaAmountPanel(title: "金额", initialText: state.balance, initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.75, blue: 0.08), heading: isLoanContract ? (state.type?.title ?? "借款") + "金额" : state.type?.usesDebtBalance == true ? "欠款调整" : "余额调整", requiresAccount: false, allowsSignedAmount: !usesLoanForm, currencyCode: state.currency, close: { state.panel = nil }) { text, _ in state.balance = text; state.panel = nil; return nil }
                    } else if panel == "currency" {
                        ReplicaCurrencyPanel(selectedCode: state.currency, rate: { store.cachedCurrencyRate($0) }, close: { state.panel = nil }, select: { state.currency = $0;state.panel = nil })
                    } else if panel == "limit" {
                        ReplicaAmountPanel(title: "金额", initialText: state.creditLimit, initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.75, blue: 0.08), heading: "总信用额度", requiresAccount: false, currencyCode: state.currency, close: { state.panel = nil }) { text, _ in state.creditLimit = text;state.panel = nil;return nil }
                    } else if ["billday", "dueday", "dueafter"].contains(panel) { creditDayPanel(panel) }
                    else if panel == "reminderTime" { reminderTimePanel }
                    else if panel == "loanFunding" {
                        ReplicaAccountPanel(store: store, selectedID: state.loanFundingAccountID, excludesLoans: true, loanStyle: true,
                            accountsOverride: loanFundingAccounts,
                            balanceOverride: { store.balanceMinor(for: $0, in: loanFundingBookID) ?? 0 },
                            close: { state.panel = nil }, add: { state.addingFundingAccount = true }) { id in
                                state.loanFundingAccountID = id
                                state.panel = nil
                                return nil
                            }
                    } else if panel == "loanDate" || panel == "loanDue" {
                        VStack(spacing: 0) {
                            ReplicaDatePanel(date: $state.pendingLoanDate, close: { state.panel = nil }, confirm: { if panel == "loanDate" { state.loanDate = state.pendingLoanDate } else { state.loanDueDate = state.pendingLoanDate };state.panel = nil })
                            if panel == "loanDue", state.loanDueDate != nil { Button("清除时间") { state.loanDueDate = nil;state.panel = nil }.font(.system(size: 12)).foregroundStyle(.blue).padding(.bottom, 12) }
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    } else if panel == "loanImages" {
                        ReplicaImagePanel(store: store, images: state.loanImages, close: { state.panel = nil }) { state.loanImages = $0;state.panel = nil;return nil }
                    } else if panel == "loanNote" {
                        ReplicaRemarkPanel(text: state.note, close: { state.panel = nil }) { state.note = $0;state.panel = nil;return nil }
                    } else if panel == "loanIcon" { loanIconPanel }
                    else { ownerPanel }
                }
            }
        }
        .sheet(isPresented: $state.addingFundingAccount) { ReplicaAccountCreation(store: store, assetOwnerOptions: assetOwnerOptions, canCommit: canCommit, close: { state.addingFundingAccount = false }) }
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
        .background { ReplicaModalEscapeGuard(active: state.error == nil, cancel: back) }
    }
    private var typeList: some View {
        LazyVStack(spacing: 12) {
            ForEach(LedgerAccountType.groups, id: \.self) { group in
                VStack(spacing: 9) {
                    Button { if state.collapsed.contains(group) { state.collapsed.remove(group) } else { state.collapsed.insert(group) } } label: { HStack { Text(group).font(.system(size: 13, weight: .semibold));Spacer();Image(systemName: state.collapsed.contains(group) ? "chevron.right" : "chevron.down").font(.system(size: 10)).foregroundStyle(secondary) }.frame(height: 24) }.accessibilityLabel("展开或折叠账户类型" + group)
                    if !state.collapsed.contains(group) {
                        let members = LedgerAccountType.all.filter { $0.group == group }
                        VStack(spacing: 0) {
                            ForEach(members) { type in
                                Button { if state.type?.usesDebtBalance != type.usesDebtBalance, let value = Money.parseSignedMinorUnits(state.balance) { state.balance = Money.inputString(-value) };if state.type?.id != type.id { state.bankName = nil };state.type = type;state.showsTypes = false;state.showsBanks = type.requiresBank } label: { HStack(spacing: 7.5) { ReplicaAccountTypeGlyph(type: type);Text(type.title).font(.system(size: 13, weight: .semibold));Spacer();chevron }.padding(.leading, 12).padding(.trailing, 10).frame(height: 45.7).contentShape(Rectangle()) }.accessibilityLabel("账户类型" + type.title)
                                if type.id != members.last?.id { line }
                            }
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    }
                }
            }
        }.padding(.horizontal, 12.5).padding(.top, 6).padding(.bottom, 15)
    }
    private var bankList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(LedgerBankCatalog.sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(secondary).frame(height: 15).id(section.id)
                            LazyVStack(spacing: 0) {
                                ForEach(section.names, id: \.self) { name in
                                    Button { state.bankName = name;state.showsBanks = false } label: { HStack(spacing: 7) { ReplicaBankGlyph(name: name);Text(name).font(.system(size: 13, weight: .semibold));Spacer() }.padding(.horizontal, 12).frame(height: 46.2).contentShape(Rectangle()) }.accessibilityLabel("开户银行" + name)
                                }
                            }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        }
                    }
                }.padding(.leading, 14).padding(.trailing, 27).padding(.top, 5).padding(.bottom, 15)
            }.scrollIndicators(.hidden).overlay(alignment: .bottomTrailing) {
                VStack(spacing: 0) { ForEach(LedgerBankCatalog.sections) { section in Button(section.id) { proxy.scrollTo(section.id, anchor: .top) }.font(.system(size: 9, weight: .bold)).foregroundStyle(.blue).frame(width: 15, height: 18.5).accessibilityLabel("银行索引" + section.id) } }.padding(.trailing, 11).padding(.bottom, 20)
            }
        }
    }
    private func creditDayPanel(_ field: String) -> some View {
        VStack(spacing: 0) {
            HStack { Button { state.panel = nil } label: { ReplicaIcon(name: "filter_record_close", size: 16) }.accessibilityLabel("取消信用日期");Spacer();Text("选择时间").font(.system(size: 14, weight: .semibold));Spacer();Button("完成") { if field == "billday" { state.billingDay = state.pendingDay } else if field == "dueday" { state.dueDay = state.pendingDay;state.dueAfterDays = nil } else { state.dueAfterDays = state.pendingDay;state.dueDay = nil };state.panel = nil }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue) }.padding(.horizontal, 16).frame(height: 46)
            HStack(spacing: 0) { ReplicaWheel(selection: $state.pendingDay, values: Array(1...31), suffix: "", labels: field == "dueafter" ? [:] : [31: "月末（31）"]).frame(width: 173);Text(field == "dueafter" ? "天" : "每月").font(.system(size: 18)).frame(width: 173) }.frame(height: 180).background { Capsule().fill(Color.primary.opacity(0.12)).frame(height: 26).padding(.horizontal, 7) }
        }.buttonStyle(.plain).padding(.bottom, 5).frame(width: 346).background(card, in: RoundedRectangle(cornerRadius: 20)).background { ReplicaModalEscapeGuard(active: true) { state.panel = nil } }
    }
    private var reminderTimePanel: some View {
        VStack(spacing: 0) {
            HStack { Button { state.panel = nil } label: { ReplicaIcon(name: "filter_record_close", size: 18) }.accessibilityLabel("取消提醒时间");Spacer();Button("确定") { state.reminderMinuteOfDay = state.pendingHour * 60 + state.pendingMinute;state.panel = nil }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).offset(x: 1) }.padding(.horizontal, 16).frame(height: 46).overlay { Text("选择提醒时间").font(.system(size: 14, weight: .semibold)).allowsHitTesting(false) }
            HStack(spacing: 0) {
                ReplicaWheel(selection: $state.pendingHour, values: Array(0...23), suffix: "", cyclic: true, labels: Dictionary(uniqueKeysWithValues: (0...23).map { ($0, String(format: "%02d", $0)) }), viewportHeight: 160, perspectiveRadius: 67).frame(width: 57).accessibilityLabel("提醒小时")
                ReplicaWheel(selection: $state.pendingMinute, values: Array(0...59), suffix: "", cyclic: true, labels: Dictionary(uniqueKeysWithValues: (0...59).map { ($0, String(format: "%02d", $0)) }), viewportHeight: 160, perspectiveRadius: 67).frame(width: 57).accessibilityLabel("提醒分钟")
            }.offset(x: -4, y: -4).frame(maxWidth: .infinity).frame(height: 160).background { Capsule().fill(Color.primary.opacity(0.12)).frame(height: 26).padding(.horizontal, 7).offset(y: -3) }
        }.buttonStyle(.plain).padding(.bottom, 5).frame(width: 346).background(card, in: RoundedRectangle(cornerRadius: 20)).background { ReplicaModalEscapeGuard(active: true) { state.panel = nil } }
    }
    private func editor(_ type: LedgerAccountType) -> some View {
        VStack(spacing: type.usesDebtBalance ? 11.25 : 12) {
            VStack(spacing: 0) {
                Button { state.showsTypes = true } label: { HStack(spacing: 8) { Group { if let bank = state.bankName { ReplicaBankGlyph(name: bank) } else { ReplicaAccountTypeGlyph(type: type) } };Text(state.bankName ?? type.title).font(.system(size: 13.5, weight: .semibold));Spacer();if state.bankName != nil { Text(type.title).font(.system(size: 13)).offset(x: 9.5) };chevron.offset(x: 5) }.padding(.horizontal, 15).frame(height: 50) }.accessibilityLabel("更换账户类型")
                line
                row("账户名称") { TextField("", text: $state.name).multilineTextAlignment(.trailing).overlay(alignment: .trailing) { if state.name.isEmpty { Text(state.bankName.map { "如：" + $0 + type.title + "6688" } ?? "请输入账户名称").font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.25)).allowsHitTesting(false) } }.accessibilityLabel("新增账户名称") }
                line
                row("账户备注") { TextField("", text: $state.note).multilineTextAlignment(.trailing).overlay(alignment: .trailing) { if state.note.isEmpty { Text("点击填写备注（可不填）").font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.25)).allowsHitTesting(false) } }.accessibilityLabel("新增账户备注") }
            }.background(card, in: RoundedRectangle(cornerRadius: 20))
            if type.kind == .credit {
                VStack(spacing: 0) {
                    balanceRow(type)
                    line
                    Button { state.panel = "limit" } label: { row("总信用额度") { Text(state.creditLimit.isEmpty ? "请输入总额度" : state.creditLimit).font(.system(size: state.creditLimit.isEmpty ? 12 : 13.5)).foregroundStyle(state.creditLimit.isEmpty ? Color.primary.opacity(0.25) : .primary).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置信用额度")
                    line
                    Button { state.pendingDay = state.billingDay ?? 1;state.panel = "billday" } label: { row("账单日") { Text(state.billingDay.map { "每月\($0)日" } ?? "请选择日期").foregroundStyle(state.billingDay == nil ? Color.primary.opacity(0.25) : .primary).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置账单日")
                    line
                    ReplicaNativePopup(label: "设置还款日期", choices: [("固定日期", { state.pendingDay = state.dueDay ?? 1;state.panel = "dueday" }), ("账单日后隔几天还款", { state.pendingDay = state.dueAfterDays ?? 1;state.panel = "dueafter" })])
                        .frame(height: 42).overlay { row("还款日期") { Text(state.dueDay.map { "每月\($0)日" } ?? state.dueAfterDays.map { "账单日后\($0)天" } ?? "请点击设置").foregroundStyle(state.dueDay == nil && state.dueAfterDays == nil ? Color.primary.opacity(0.25) : .primary).offset(x: 5);chevron.offset(x: 5) }.allowsHitTesting(false) }

                    line
                    row("出账日账单计入当期") { Toggle("出账日账单计入当期", isOn: $state.billingIncludesSameDay).labelsHidden().toggleStyle(RecordSettingsSwitch(onColor: Color(red: 0.33, green: 0.74, blue: 0.98), thumbWidth: 29)).offset(x: 2.5) }
                }.background(card, in: RoundedRectangle(cornerRadius: 20))
                VStack(spacing: 0) {
                    Button { state.error = "当前无法开启还款提醒。" } label: { row("还款提醒") { Text("关闭提醒").offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("还款提醒")
                    line
                    Button { state.pendingHour = state.reminderMinuteOfDay / 60;state.pendingMinute = state.reminderMinuteOfDay % 60;state.panel = "reminderTime" } label: { row("提醒时间") { Text(String(format: "%d:%02d", state.reminderMinuteOfDay / 60, state.reminderMinuteOfDay % 60)).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置还款提醒时间")
                }.background(card, in: RoundedRectangle(cornerRadius: 20))
            }
            if usesLoanForm {
                VStack(spacing: 0) { balanceRow(type);line;loanFundingRow(type) }.background(card, in: RoundedRectangle(cornerRadius: 20))
                loanDates(type, contract: false)
            }
            VStack(spacing: 0) {
                if type.kind != .credit && !usesLoanForm { balanceRow(type);line }
                Button { state.panel = "currency" } label: { row("账户币种") { Text(LedgerCurrency.name(state.currency) + " (" + state.currency + ")").offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置新账户币种")
                line
                row("计入总资产") { Toggle("计入总资产", isOn: $state.included).labelsHidden().toggleStyle(RecordSettingsSwitch(onColor: Color(red: 0.33, green: 0.74, blue: 0.98), thumbWidth: 29)).offset(x: 2.5) }
            }.background(card, in: RoundedRectangle(cornerRadius: 20))
            row("记账时可被选择") { Toggle("记账时可被选择", isOn: $state.selectable).labelsHidden().toggleStyle(RecordSettingsSwitch(onColor: Color(red: 0.33, green: 0.74, blue: 0.98), thumbWidth: 29)).offset(x: 2.5) }.background(card, in: RoundedRectangle(cornerRadius: 20))
            Button { guard state.ownerChoiceEnabledAtOpening else { return }; state.draftOwner = state.owner;state.panel = "owner" } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) { Text("归属到账本");Text("设置后，账户仅在指定账本中显示").font(.system(size: 10)).foregroundStyle(secondary) }
                    Spacer();Text(store.books.first { $0.id == state.owner }?.name ?? "全部账本").font(.system(size: 13)).offset(x: 5);chevron.offset(x: 5)
                }.padding(.horizontal, 15).frame(height: 50).background(card, in: RoundedRectangle(cornerRadius: 20))
            }.accessibilityLabel("设置新账户归属账本").disabled(!state.ownerChoiceEnabledAtOpening)
        }.padding(.horizontal, 13).padding(.top, 7).textFieldStyle(.plain).font(.system(size: 13.5))
    }
    private var usesLoanForm: Bool {
        guard state.type?.kind == .loan else { return false }
        return editingAccountID == nil || store.accounts.first { $0.id == editingAccountID }?.loanOriginEntryID != nil
    }
    private var isLoanContract: Bool { usesLoanForm && ["借入", "借出"].contains(state.type?.id ?? "") }
    private func save(_ type: LedgerAccountType) {
        guard canCommit() else { state.error = "此资产会话已不可修改，请回到原账本后重试，或关闭并重新打开。"; return }
        if usesLoanForm {
            state.error = store.saveReplicaLoanAccount(id: editingAccountID, name: state.name, note: state.note, typeID: type.id, amountText: state.balance, fundingAccountID: state.loanFundingAccountID, date: state.loanDate, dueDate: state.loanDueDate, currencyCode: state.currency, ownerBookID: state.owner, includesInAssets: state.included, selectableForRecords: state.selectable, iconName: state.loanIconName.isEmpty ? nil : state.loanIconName, images: state.loanImages)
        } else if let id = editingAccountID {
            state.error = store.saveReplicaAccountProfile(id, name: state.name, note: state.note, typeID: type.id, balanceText: state.balance, currencyCode: state.currency, ownerBookID: state.owner, includesInAssets: state.included, selectableForRecords: state.selectable, bankName: state.bankName, creditLimitText: state.creditLimit, billingDay: state.billingDay, dueDay: state.dueDay, dueAfterDays: state.dueAfterDays, billingIncludesSameDay: state.billingIncludesSameDay, repaymentReminderMinuteOfDay: state.reminderMinuteOfDay)
        } else {
            state.error = store.createReplicaAccount(name: state.name, note: state.note, typeID: type.id, balanceText: state.balance, currencyCode: state.currency, ownerBookID: state.owner, includesInAssets: state.included, selectableForRecords: state.selectable, bankName: state.bankName, creditLimitText: state.creditLimit, billingDay: state.billingDay, dueDay: state.dueDay, dueAfterDays: state.dueAfterDays, billingIncludesSameDay: state.billingIncludesSameDay, repaymentReminderMinuteOfDay: state.reminderMinuteOfDay)
        }
    }
    private func loanEditor(_ type: LedgerAccountType) -> some View {
        VStack(spacing: 11.5) {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) { Text("借款人名称").font(.system(size: 14));Text(type.usesDebtBalance ? "向谁借款" : "借款给谁").font(.system(size: 9.5)).foregroundStyle(secondary) }.offset(y: 1.75)
                    Spacer(minLength: 15)
                    TextField("", text: $state.name).multilineTextAlignment(.trailing).overlay(alignment: .trailing) { if state.name.isEmpty { Text("请输入借款人名称").font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.25)).allowsHitTesting(false) } }.accessibilityLabel("新增账户名称")
                }.padding(.horizontal, 15).frame(height: 50)
                line;balanceRow(type)
            }.background(card, in: RoundedRectangle(cornerRadius: 20))
            VStack(spacing: 0) {
                Button { state.panel = "loanNote" } label: { row("借款备注") { Text(state.note.isEmpty ? "点击填写备注（可不填）" : state.note).font(.system(size: state.note.isEmpty ? 12 : 13.5)).foregroundStyle(state.note.isEmpty ? Color.primary.opacity(0.25) : .primary).lineLimit(1) } }.accessibilityLabel("填写借款备注")
                line
                Button { state.panel = "loanImages" } label: { row("借款图片") { Text(state.loanImages.isEmpty ? "点击选择图片（可不选）" : "已选择\(state.loanImages.count)张图片").font(.system(size: 12)).foregroundStyle(state.loanImages.isEmpty ? Color.primary.opacity(0.25) : .primary).offset(x: 7);chevron.offset(x: 5) } }.accessibilityLabel("选择借款图片")
            }.background(card, in: RoundedRectangle(cornerRadius: 20))
            VStack(spacing: 0) {
                loanFundingRow(type);line
                Button { state.panel = "currency" } label: { row("借款币种") { Text(LedgerCurrency.name(state.currency) + " (" + state.currency + ")").offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置新账户币种")
            }.background(card, in: RoundedRectangle(cornerRadius: 20))
            loanDates(type, contract: true)
            VStack(spacing: 0) {
                Button { state.panel = "loanIcon" } label: { row("设置图标") { if state.loanIconName.isEmpty { ReplicaAccountTypeGlyph(type: type).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1)).offset(x: 7) } else { ReplicaIcon(name: state.loanIconName, size: 25, template: !state.loanIconName.hasPrefix("emoji_") && !state.loanIconName.hasPrefix("color_")).frame(width: 29, height: 29).background(Color.yellow, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1)).offset(x: 7) };chevron.offset(x: 5) }.frame(height: 50) }.accessibilityLabel("设置借款图标")
                line
                row("计入总资产") { Toggle("计入总资产", isOn: $state.included).labelsHidden().toggleStyle(RecordSettingsSwitch(onColor: Color(red: 0.33, green: 0.74, blue: 0.98), thumbWidth: 29)).offset(x: 2.5) }
            }.background(card, in: RoundedRectangle(cornerRadius: 20))
            row("记账时可被选择") { Toggle("记账时可被选择", isOn: $state.selectable).labelsHidden().toggleStyle(RecordSettingsSwitch(onColor: Color(red: 0.33, green: 0.74, blue: 0.98), thumbWidth: 29)).offset(x: 2.5) }.background(card, in: RoundedRectangle(cornerRadius: 20))
            Button { guard state.ownerChoiceEnabledAtOpening else { return }; state.draftOwner = state.owner;state.panel = "owner" } label: { HStack { VStack(alignment: .leading, spacing: 4) { Text("归属到账本");Text("设置后，账户仅在指定账本中显示").font(.system(size: 10)).foregroundStyle(secondary) };Spacer();Text(store.books.first { $0.id == state.owner }?.name ?? "全部账本").font(.system(size: 13)).offset(x: 5);chevron.offset(x: 5) }.padding(.horizontal, 15).frame(height: 50).background(card, in: RoundedRectangle(cornerRadius: 20)) }.accessibilityLabel("设置新账户归属账本").disabled(!state.ownerChoiceEnabledAtOpening)
        }.padding(.horizontal, 13).padding(.top, 7).padding(.bottom, 15).textFieldStyle(.plain).font(.system(size: 13.5))
    }
    private func loanFundingRow(_ type: LedgerAccountType) -> some View {
        let name = loanFundingAccounts.first { $0.id == state.loanFundingAccountID }?.name
        let title = name ?? (state.loanFundingAccountID == nil ? "点击选择账户（如无可不选）" : "原收付款账户")
        return Button { state.panel = "loanFunding" } label: {
            row(type.usesDebtBalance ? "收款账户" : "付款账户") {
                Text(title)
                    .font(.system(size: state.loanFundingAccountID == nil ? 12 : 13.5))
                    .foregroundStyle(state.loanFundingAccountID == nil ? Color.primary.opacity(0.25) : .primary)
                    .offset(x: 5)
                chevron.offset(x: 5)
            }
        }.accessibilityLabel("选择借款资金账户")
    }
    private var loanFundingBookID: UUID? { loanOriginBookID ?? state.owner ?? store.activeBookID }
    private var loanFundingAccounts: [LedgerAccount] {
        store.selectableAccounts(in: loanFundingBookID, selectedID: state.loanFundingAccountID)
            .filter { $0.currencyCode == "CNY" && $0.kind != .loan }
    }
    private func loanDates(_ type: LedgerAccountType, contract: Bool) -> some View {
        VStack(spacing: 0) {
            Button { state.pendingLoanDate = state.loanDate;state.panel = "loanDate" } label: { row(contract ? "借款时间" : type.usesDebtBalance ? "收款时间" : "付款时间") { Text(loanDateText(state.loanDate)).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置借款时间")
            line
            Button { state.pendingLoanDate = state.loanDueDate ?? state.loanDate;state.panel = "loanDue" } label: { row(type.usesDebtBalance ? "还款时间" : "收款时间") { Text(state.loanDueDate.map(loanDateText) ?? "点击选择时间（可不选）").font(.system(size: state.loanDueDate == nil ? 12 : 13.5)).foregroundStyle(state.loanDueDate == nil ? Color.primary.opacity(0.25) : .primary).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置借款到期时间")
        }.background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func loanDateText(_ date: Date) -> String { let formatter = DateFormatter();formatter.dateFormat = "yyyy/M/d";return formatter.string(from: date) }
    private var loanIconPanel: some View {
        VStack(spacing: 0) {
            HStack { Button { state.panel = nil } label: { Image(systemName: "chevron.left").font(.system(size: 20)).frame(width: 34, height: 34).background(card, in: Circle()) }.accessibilityLabel("取消借款图标");Spacer();Text("设置图标").font(.system(size: 13, weight: .bold));Spacer();Color.clear.frame(width: 34, height: 34) }.padding(.horizontal, 8).frame(height: 50)
            ReferenceIconPicker(selected: $state.loanIconName) { _ in state.panel = nil }
        }.frame(width: 616, height: 616).background(background)
    }
    private func balanceRow(_ type: LedgerAccountType) -> some View {
        let title = type.title == "借入" ? "借入金额" : type.title == "借出" ? "借出金额" : type.kind == .loan ? (type.usesDebtBalance ? "应付金额" : "应收金额") : type.usesDebtBalance ? "当前欠款" : "账户余额"
        return Button { state.panel = "balance" } label: { row(title) { Text(state.balance.isEmpty ? "请输入" + title : state.balance).font(.system(size: state.balance.isEmpty ? 12 : 13.5)).foregroundStyle(state.balance.isEmpty ? Color.primary.opacity(0.25) : .primary).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置新账户余额")
    }
    private var ownerPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Button { state.panel = nil } label: { ReplicaIcon(name: "filter_record_close", size: 16) }.accessibilityLabel("取消账户归属")
                Spacer();Text("选择账本").font(.system(size: 13, weight: .semibold));Button("全部账本") { state.draftOwner = nil }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.blue).padding(.horizontal, 5).overlay(Capsule().stroke(Color.primary.opacity(0.04)))
                Spacer();Button("完成") { state.owner = state.draftOwner;state.panel = nil }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue)
            }.padding(.horizontal, 16).frame(height: 46)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(store.books.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }) { book in
                        Button { state.draftOwner = state.draftOwner == book.id ? nil : book.id } label: { HStack(spacing: 8) { ReplicaBookIcon(symbol: book.symbolName, size: 18).frame(width: 27, height: 27).background(bookColor(book.colorHex), in: Circle());Text(book.name).font(.system(size: 13, weight: .semibold));Spacer();Image(systemName: state.draftOwner == book.id ? "checkmark.circle.fill" : "circle").foregroundStyle(state.draftOwner == book.id ? Color.blue : secondary) }.padding(.horizontal, 11).frame(height: 46) }.accessibilityLabel("新账户归属" + book.name)
                        if book.id != store.books.filter({ !$0.isArchived }).sorted(by: { $0.sortOrder < $1.sortOrder }).last?.id { line }
                    }
                }.background(card, in: RoundedRectangle(cornerRadius: 20))
            }.frame(height: min(230, CGFloat(store.books.filter { !$0.isArchived }.count) * 46.5))
        }.padding(.horizontal, 10).padding(.bottom, 27).frame(width: 385).background(background, in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true) { state.panel = nil } }
    }
    private func bookColor(_ hex: String) -> Color { let raw = UInt64(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0xFFCC33;return Color(red: Double((raw >> 16) & 255) / 255, green: Double((raw >> 8) & 255) / 255, blue: Double(raw & 255) / 255) }
    private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.35)) }
    private var line: some View { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15) }
    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View { HStack(spacing: 5) { Text(label);Spacer(minLength: 15);content() }.padding(.horizontal, 15).frame(height: 42) }
}

struct ReplicaAccountDetail: View {
    @Environment(\.ledgerPeriodRules) private var periodRules
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerNumberFonts) private var numberFonts
    @Environment(\.ledgerAppearance) private var appearance
    @ObservedObject var store: LedgerStore
    let accountID: UUID
    var requestEmptyDeletion: ((UUID) -> Void)? = nil
    var assetDisplayOptions: LedgerAssetOwnerOptions? = nil
    var assetDisplayCutoff: Date?
    @StateObject private var state: AccountDetailNavigation
    @StateObject private var recordPreferences = RecordPreferences()
    @Environment(\.colorScheme) private var scheme
    init(store: LedgerStore, accountID: UUID, requestEmptyDeletion: ((UUID) -> Void)? = nil,
         assetDisplayOptions: LedgerAssetOwnerOptions? = nil, assetDisplayCutoff: Date? = nil) {
        self.store = store; self.accountID = accountID
        self.requestEmptyDeletion = requestEmptyDeletion; self.assetDisplayOptions = assetDisplayOptions
        self.assetDisplayCutoff = assetDisplayCutoff
        let session = assetDisplayOptions.map { _ in LedgerAssetDetailSession(
            openedInBookID: store.activeBookID, wasInRecordScope: store.accounts.contains { $0.id == accountID }) }
        _state = StateObject(wrappedValue: AccountDetailNavigation(assetSession: session))
    }
    private var account: LedgerAccount? {
        if let assetDisplayOptions { return store.assetDisplayAccount(id: accountID, options: assetDisplayOptions) }
        return store.accounts.first { $0.id == accountID }
    }
    private var allowsAssetWrites: Bool {
        guard let session = state.assetSession else { return true }
        guard account != nil else { return false }
        return session.allowsWrites(activeBookID: store.activeBookID,
            isInRecordScope: store.accounts.contains { $0.id == accountID })
    }
    private var readOnlyMessage: String { "此资产会话仅可查看，请切换至归属账本后重新打开以修改。" }
    private var assetCommitAuthorization: (() -> Bool)? {
        guard state.assetSession != nil else { return nil }
        return { allowsAssetWrites }
    }
    private func performAssetWrite(_ action: () -> Void) {
        guard allowsAssetWrites else { state.error = readOnlyMessage; return }
        action()
    }
    private func projectedAccountName(_ id: UUID?) -> String {
        guard let id else { return store.accountName(nil) }
        if let name = store.accounts.first(where: { $0.id == id })?.name { return name }
        if let assetDisplayOptions, let related = store.assetDisplayAccount(id: id, options: assetDisplayOptions) { return related.name }
        return assetDisplayOptions == nil ? store.accountName(id) : "其他账本账户"
    }
    private func projectedTransferTitle(_ entry: LedgerEntry) -> String {
        guard let assetDisplayOptions, !store.accounts.contains(where: { $0.id == accountID }) else { return store.transferDisplayTitle(entry) }
        let from = entry.fromAccountID.flatMap { store.assetDisplayAccount(id: $0, options: assetDisplayOptions) }?.displayType
        let to = entry.toAccountID.flatMap { store.assetDisplayAccount(id: $0, options: assetDisplayOptions) }?.displayType
        if from?.id == "其他应付" { return "增加债务" }
        if to?.id == "其他应收" { return "增加债权" }
        if from?.id == "借入" { return "借入" }
        if to?.id == "借出" { return "借出" }
        if to?.usesDebtBalance == true { return "还款" }
        if from?.kind == .loan && from?.usesDebtBalance == false { return "收款" }
        return "转账"
    }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var rows: [LedgerStore.AccountLedgerRow] {
        if let assetDisplayOptions { return store.assetDisplayLedgerRows(for: accountID, options: assetDisplayOptions) }
        return store.accountLedgerRows(accountID)
    }
    private var now: Date { ReplicaPreviewClock.referenceDate ?? Date() }
    private var openingDate: Date? { account.flatMap { ($0.kind == .credit || $0.openingCurrencyCode != nil) && $0.openingRecordDeleted != true && $0.openingBalanceDate > Date(timeIntervalSince1970: 0) ? $0.openingBalanceDate : nil } }
    private func sectionMonth(_ date: Date) -> Date {
        if let account, account.kind == .credit {
            return CreditBillingCalendar().statementMonth(containing: date, account: account)
                ?? Calendar.current.dateInterval(of: .month, for: date)!.start
        }
        return periodRules.monthInterval(containing: date)!.start
    }
    private var months: [Date] { Array(Set(rows.map { sectionMonth($0.entry.accountingDate) } + (openingDate.map { [sectionMonth($0)] } ?? []))).sorted(by: >) }
    private func beginEdit(_ account: LedgerAccount) { guard allowsAssetWrites else { state.error = readOnlyMessage; return }; state.name = account.name; state.note = account.note ?? ""; state.included = account.includesInAssets != false; state.selectable = account.selectableForRecords != false; state.editor = true }
    var body: some View {
        ScrollView {
            if let account {
                VStack(spacing: account.kind == .credit ? 12 : 15) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: account.kind == .credit ? 6.5 : 9) {
                            ReplicaAccountGlyph(account: account, size: 25)
                            Text(account.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Spacer()
                            if account.kind == .credit || account.kind == .loan {
                                Button(account.kind == .loan && !account.displayType.usesDebtBalance ? "收款" : "还款") { performAssetWrite { state.repaymentInitialMinor = nil;state.repayment = true } }.font(.system(size: 11, weight: .semibold)).frame(width: account.kind == .credit ? 34.5 : nil, height: account.kind == .credit ? 17 : 20).padding(.horizontal, account.kind == .credit ? 0 : 8).background(Color.primary.opacity(0.045), in: Capsule()).disabled(!allowsAssetWrites)
                            }
                            Menu {
                                Button("修改") { beginEdit(account) }
                                if account.isArchived {
                                    Button("取消归档（保留原资产统计设置）") { performAssetWrite { store.setAccountArchived(account.id, archived: false); state.error = store.accountMessage } }
                                } else {
                                    Button(account.isHidden ? "显示账户" : "隐藏账户") { performAssetWrite { store.setAccountHidden(account.id, hidden: !account.isHidden); state.error = store.accountMessage } }
                                    Button("归档账户") { performAssetWrite { state.pendingArchive = true } }
                                }
                                Button("删除账户", role: .destructive) {
                                    guard allowsAssetWrites else { state.error = readOnlyMessage; return }
                                    if rows.isEmpty {
                                        if state.assetSession != nil { state.verifiesEmptyDelete = true }
                                        else if let requestEmptyDeletion { requestEmptyDeletion(account.id) }
                                        else { state.verifiesEmptyDelete = true }
                                    } else { state.pendingDelete = true }
                                }
                            } label: { Text("更多").font(.system(size: 11, weight: .semibold)) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 34.5, height: 17).background(Color.primary.opacity(0.045), in: Capsule()).accessibilityLabel("账户更多操作").disabled(!allowsAssetWrites).help(allowsAssetWrites ? "账户更多操作" : readOnlyMessage)
                        }.offset(y: 2)
                        if account.includesInAssets == false {
                            Text("当前不计入资产。如需开启，请在「更多 → 修改」中打开「计入资产」。").font(.caption).foregroundStyle(.secondary)
                        }
                        Text((account.kind == .loan ? (account.displayType.usesDebtBalance ? "应付金额 " : "应收金额 ") : account.displayType.usesDebtBalance ? "当前欠款 " : "账户余额 ") + "(\(account.currencyCode))").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.38)).padding(.top, 1)
                        Button { performAssetWrite {
                            if state.assetSession != nil { state.balanceAdjustment = true }
                            else { store.activeSheet = .balanceAdjustment(account.id) }
                        } } label: {
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                accountBalanceTitle(account)
                                Image(systemName: "pencil.line").font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42))
                            }
                        }.accessibilityLabel("调整账户余额").accessibilityValue(displayedAccountBalance(account)).disabled(!allowsAssetWrites)
                        if account.kind == .loan {
                            VStack(alignment: .leading, spacing: 2) {
                                Text((account.displayType.id == "其他应付" ? "总收款 " : account.displayType.id == "其他应收" ? "总付款 " : account.displayType.usesDebtBalance ? "借款总额 " : "借出总额 ") + moneyDisplay.amount(loanPrincipal(account)))
                                if loanInterest(account) > 0 { Text((account.displayType.usesDebtBalance ? "利息支出 " : "利息收入 ") + moneyDisplay.amount(loanInterest(account))) }
                            }.font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.42)).padding(.top, 4)
                        }
                        if account.kind == .credit {
                            HStack(spacing: 20) {
                                Text("可用额度 " + (store.estimatedCreditAvailableMinor(for: account.id).map { moneyDisplay.amount($0).replacingOccurrences(of: "¥", with: "") } ?? "—"))
                                if let due = CreditBillingCalendar().dueDescription(account: account, asOf: ReplicaPreviewClock.referenceDate ?? Date()) { Text("还款日 " + due) }
                            }.font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.42)).frame(height: 14).padding(.top, 4).offset(y: 2.5)
                        }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).frame(height: account.kind == .credit ? 134 : account.kind == .loan ? (loanInterest(account) > 0 ? 154 : 138) : 104).background(card, in: RoundedRectangle(cornerRadius: 20))
                    if !allowsAssetWrites { Text(readOnlyMessage).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                    if account.kind == .credit, !months.isEmpty, recordPreferences.values.showsCurrentCreditBill != false { creditSummary(account) }
                    if account.kind == .credit {
                        VStack(spacing: 7.5) { ForEach(months, id: \.self) { month in monthSection(month) } }.padding(.top, -0.5)
                    } else { ForEach(months, id: \.self) { month in monthSection(month) } }
                    if months.isEmpty { Text("暂无数据").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.primary.opacity(0.3)).padding(.top, 65) }
                }.padding(.horizontal, 13).padding(.top, account.kind == .loan ? 8 : account.kind == .credit ? 13 : 12).padding(.bottom, 20)
            }
        }.scrollIndicators(.hidden).background(background).buttonStyle(.plain)
        .allowsHitTesting(!state.verifiesEmptyDelete).accessibilityHidden(state.verifiesEmptyDelete)
        .overlay {
            if state.verifiesEmptyDelete {
                ZStack { Color.clear.contentShape(Rectangle());ReplicaEmptyAccountDeletion(store: store, accountID: accountID, close: { state.verifiesEmptyDelete = false }, canDelete: { allowsAssetWrites }) }
            }
        }
        .onAppear { resetCreditDisplay(); recordPreferences.reloadFromStorage() }
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged).receive(on: RunLoop.main)) { notification in
            guard let source = notification.object as? any LedgerPreferenceStorage,
                  (source as AnyObject) === (LedgerPreferenceContext.active as AnyObject) else { return }
            recordPreferences.reloadFromStorage()
        }
        .onChange(of: accountID) { _ in resetCreditDisplay() }
        .onChange(of: months) { _ in resetCreditDisplay() }
        .onChange(of: store.entries) { _ in state.showsUnbilled = false }
        .sheet(item: $state.calculation) { calculation in
            VStack(alignment: .leading, spacing: 14) {
                Text("汇率计算").font(.headline)
                Text(calculation.explanation).lineSpacing(6).textSelection(.enabled)
                Button("完成") { state.calculation = nil }.keyboardShortcut(.defaultAction)
            }.padding(24).frame(width: 380)
        }
        .sheet(item: Binding(get: { state.selectedEntry.map(EntryIdentity.init) }, set: { state.selectedEntry = $0?.id })) { value in OverviewEntryDetail(store: store, entryID: value.id, closeAction: { state.selectedEntry = nil }, comparisonCurrencyCode: account?.currencyCode, canCommit: assetCommitAuthorization) }
        .sheet(isPresented: $state.editor) { ReplicaAccountCreation(store: store, editingAccountID: accountID, canCommit: { allowsAssetWrites }, close: { state.editor = false }) }
        .sheet(isPresented: $state.balanceAdjustment) {
            ReplicaBalanceAdjustment(store: store, accountID: accountID, close: { state.balanceAdjustment = false },
                canCommit: { allowsAssetWrites }, balanceCutoff: assetDisplayCutoff)
        }
        .sheet(isPresented: $state.repayment) {
            if let account, ["其他应收", "其他应付"].contains(account.displayType.id) { EntryEditorView(store: store, entryID: nil, defaultAccountID: nil, loanPaymentAccountID: accountID, canCommit: assetCommitAuthorization) }
            else if account?.kind == .loan { ReplicaLoanPayment(store: store, accountID: accountID, close: { state.repayment = false }, canCommit: { allowsAssetWrites }) }
            else { EntryEditorView(store: store, entryID: nil, defaultAccountID: nil, repaymentAccountID: accountID, initialRepaymentAmountMinor: state.repaymentInitialMinor, canCommit: assetCommitAuthorization) }
        }
        .sheet(isPresented: $state.openingDetail) { openingDetail }
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
        .alert("确定要归档这个账户吗？", isPresented: $state.pendingArchive) {
            Button("取消", role: .cancel) {}
            Button("仅归档") { performAssetWrite { store.setAccountArchived(accountID, archived: true); state.error = store.accountMessage } }
            Button("归档，同时不计入资产") { performAssetWrite { store.setAccountArchived(accountID, archived: true, excludeFromAssets: true); state.error = store.accountMessage } }
        } message: { Text("归档这个账户后，将无法再使用此账户记账。是否同时不计入资产统计？") }
        .alert("删除账户", isPresented: $state.pendingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { performAssetWrite { state.error = store.deleteAccountSafely(accountID) } }
        } message: { Text("删除后无法恢复。有关联账单的账户需要先归档。") }
    }
    private func resetCreditDisplay() {
        state.collapsed = account?.kind == .credit ? Set(months.dropFirst()) : []
        state.showsUnbilled = false
    }
    @ViewBuilder private func creditSummary(_ account: LedgerAccount) -> some View {
        let policy = CreditBillingCalendar()
        if let closed = policy.latestClosedStatement(account: account, asOf: now), let current = policy.statementMonth(containing: now, account: account) {
            let month = state.showsUnbilled ? current : closed.month
            let amount = state.showsUnbilled ? store.creditUnbilledChargesMinor(for: account.id, asOf: now) : store.creditStatementOutstandingMinor(for: account.id, asOf: now)
            let hasClosedHistory = account.openingBalanceDate < closed.interval.end || rows.contains { $0.entry.accountingDate < closed.interval.end }
            let status = state.showsUnbilled ? "未出账" : amount == 0 ? "已还清" : "剩余应还"
            let statusSuffix = !state.showsUnbilled && !hasClosedHistory ? "" : "（" + status + "）"
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text("🏦 " + dateText(month, format: "yyyy年M月") + "账单" + statusSuffix).font(.system(size: 11.5))
                        if hasClosedHistory {
                            Button { state.showsUnbilled.toggle() } label: { ReplicaIcon(name: "mutiplebooks_entry", size: 8.5) }.accessibilityLabel("切换已出账与未出账")
                        }
                    }.foregroundStyle(Color.primary.opacity(0.42)).offset(y: 2)
                    Text(amount.map { moneyDisplay.amount($0) } ?? "—").font(.system(size: 16, weight: .semibold))
                }
                Spacer()
                Button(state.showsUnbilled ? "还款" : "本期还款") { performAssetWrite { state.repaymentInitialMinor = amount;state.repayment = true } }.font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).frame(height: 20).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 5)).accessibilityLabel(state.showsUnbilled ? "未出账还款" : "本期还款").disabled(!allowsAssetWrites)
            }.padding(.horizontal, 12).frame(height: 50).background(card, in: RoundedRectangle(cornerRadius: 16))
        }
    }
    private func loanPrincipal(_ account: LedgerAccount) -> Int64 {
        rows.filter { $0.entry.kind == .transfer && (account.displayType.usesDebtBalance ? $0.entry.fromAccountID == account.id : $0.entry.toAccountID == account.id) }.reduce(0) { $0 + $1.entry.amountMinor }
    }
    private func loanInterest(_ account: LedgerAccount) -> Int64 { rows.filter { $0.entry.relatedLoanAccountID == account.id }.reduce(0) { $0 + $1.entry.amountMinor } }
    private func flowTotal(_ rows: [LedgerStore.AccountLedgerRow], incoming: Bool) -> Int64? { store.accountFlowTotal(rows, incoming: account?.kind == .loan ? !incoming : incoming) }
    private struct EntryIdentity: Identifiable { let id: UUID }
    private func nativeAmount(_ value: Int64) -> String { moneyDisplay.currency(value, code: account?.currencyCode ?? "CNY") }
    private func accountBalanceTitle(_ account: LedgerAccount) -> some View {
        let dinSize: CGFloat = account.kind == .credit ? 29.5 : 28
        let originalOffset: CGFloat = account.kind == .credit ? 1 : 0
        let font: Font = numberFonts.titleFont(dinSize: dinSize)
        let offset: CGFloat = originalOffset + numberFonts.titleOffset(dinSize: dinSize)
        return Text(displayedAccountBalance(account)).font(font).offset(y: offset)
    }
    private func displayedAccountBalance(_ account: LedgerAccount) -> String {
        let projected: Int64?
        if let assetDisplayOptions {
            projected = store.assetDisplayBalanceMinor(for: account.id, options: assetDisplayOptions, asOf: assetDisplayCutoff)
        }
        else { projected = store.displayBalanceMinor(for: account.id) }
        guard let value = projected else { return "—" }
        guard !account.displayType.usesDebtBalance || value != Int64.min else { return "—" }
        return moneyDisplay.currency(account.displayType.usesDebtBalance ? -value : value, code: account.currencyCode)
    }
    private func monthSection(_ month: Date) -> some View {
        let cycle = account.flatMap { $0.kind == .credit ? CreditBillingCalendar().interval(statementMonth: month, account: $0) : nil }
        let start = cycle?.start ?? month
        let end = cycle?.end ?? (account?.kind == .credit
            ? Calendar.current.date(byAdding: .month, value: 1, to: month)!
            : periodRules.monthInterval(containing: month)!.end)
        let items = rows.filter { $0.entry.accountingDate >= start && $0.entry.accountingDate < end }
        let opening = openingDate.flatMap { $0 >= start && $0 < end ? $0 : nil }
        let incoming = flowTotal(items, incoming: true)
        let outgoing = flowTotal(items, incoming: false)
        let days = Array(Set(items.map { Calendar.current.startOfDay(for: $0.entry.accountingDate) } + (opening.map { [Calendar.current.startOfDay(for: $0)] } ?? []))).sorted(by: >)
        return VStack(spacing: 0) {
            Button { if state.collapsed.contains(month) { state.collapsed.remove(month) } else { state.collapsed.insert(month) } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(month.formatted(.dateTime.year().month(.twoDigits)).replacingOccurrences(of: " ", with: "")).font(.system(size: 14, weight: .semibold))
                        Text(dateText(start, format: "MM月dd日") + " - " + dateText(Calendar.current.date(byAdding: .day, value: -1, to: end)!, format: "MM月dd日")).font(.system(size: cycle == nil ? 10 : 9)).foregroundStyle(Color.primary.opacity(0.42)).padding(.horizontal, 5).frame(height: 14).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 3))
                        if cycle != nil {
                            HStack(spacing: 3) {
                                Text("账单金额: " + (end > now ? "未出账" : statementAmount(items)))
                                if end <= now { Image(systemName: "info.circle").font(.system(size: 7)) }
                            }.font(.system(size: 9)).foregroundStyle(Color.primary.opacity(0.42)).padding(.horizontal, 5).frame(height: 14).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) { Text((account?.kind == .loan ? "收款: " : "流出: ") + ((account?.kind == .loan ? incoming : outgoing).map(nativeAmount) ?? "—")).foregroundStyle(appearance.expenseColor); Text((account?.kind == .loan ? "付款: " : "流入: ") + ((account?.kind == .loan ? outgoing : incoming).map(nativeAmount) ?? "—")).foregroundStyle(appearance.incomeColor) }.font(.system(size: 11, weight: .semibold))
                    Image(systemName: state.collapsed.contains(month) ? "chevron.right" : "chevron.down").font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.42))
                }.padding(.horizontal, 12).frame(height: cycle == nil ? 49 : 61.5).contentShape(Rectangle())
            }.accessibilityLabel("展开或折叠账户月份" + month.formatted(.dateTime.year().month(.twoDigits)))
            if !state.collapsed.contains(month) {
                ForEach(days, id: \.self) { day in
                    HStack {
                        Text(dateText(day, format: "MM-dd EEEE")); Spacer()
                        if account?.kind == .credit || account?.currencyCode != "CNY" {
                            let daily = items.filter { Calendar.current.isDate($0.entry.accountingDate, inSameDayAs: day) }
                            let out = store.accountFlowTotal(daily, incoming: false) ?? 0, incoming = store.accountFlowTotal(daily, incoming: true) ?? 0
                            Text((out > 0 ? "流出: " + nativeAmount(out) : "") + (out > 0 && incoming > 0 ? "  " : "") + (incoming > 0 ? "流入: " + nativeAmount(incoming) : ""))
                        } else if account?.kind == .loan {
                            let daily = items.filter { Calendar.current.isDate($0.entry.accountingDate, inSameDayAs: day) }
                            let paid = flowTotal(daily, incoming: false) ?? 0, received = flowTotal(daily, incoming: true) ?? 0
                            Text((received > 0 ? "收款: " + moneyDisplay.amount(received) : "") + (received > 0 && paid > 0 ? "  " : "") + (paid > 0 ? "付款: " + moneyDisplay.amount(paid) : ""))
                        }
                    }.font(.system(size: 8.5)).foregroundStyle(Color.primary.opacity(0.42)).padding(.horizontal, 14).frame(height: cycle == nil ? 20 : 19.5).overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5) }
                    ForEach(items.filter { Calendar.current.isDate($0.entry.accountingDate, inSameDayAs: day) }) { row in
                        let amount = entryRowAmount(row)
                        let balance = entryRowBalance(row)
                        HStack(spacing: 2) {
                            Button { performAssetWrite { state.selectedEntry = row.id } } label: {
                                entryRow(row, amountText: amount, balanceText: balance)
                            }
                            .accessibilityLabel(accountEntryAccessibilityLabel(row.entry))
                            .accessibilityValue(amount + "，" + balance)
                            .disabled(!allowsAssetWrites)
                            if let detail = calculation(row.entry) {
                                Button("汇率") { state.calculation = detail }
                                    .accessibilityLabel("查看汇率计算").padding(.trailing, 8)
                            }
                        }
                        if row.id != items.last?.id || opening.map({ Calendar.current.isDate($0, inSameDayAs: day) }) == true { Rectangle().fill(account?.kind == .loan ? Color(.sRGB, white: scheme == .dark ? 0.19 : 0.88, opacity: 1) : Color.primary.opacity(0.06)).frame(height: account?.kind == .loan ? 1 : 0.5).padding(.leading, 14) }
                    }
                    if let opening, Calendar.current.isDate(opening, inSameDayAs: day), let account {
                        Button { performAssetWrite { state.openingDetail = true } } label: { openingRow(account, date: opening) }.accessibilityLabel("账户创建记录").disabled(!allowsAssetWrites)
                    }
                }
            }
        }.background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func statementAmount(_ items: [LedgerStore.AccountLedgerRow]) -> String {
        guard let out = store.accountFlowTotal(items, incoming: false), let incoming = store.accountFlowTotal(items, incoming: true) else { return "—" }
        return moneyDisplay.amount(max(0, out - incoming))
    }
    private func openingNote(_ account: LedgerAccount) -> String {
        let value = account.openingBalanceMinor
        let debt = account.kind == .credit
        return (debt ? "初始欠款为 " : "初始余额为 ") + (value == Int64.min ? "—" : moneyDisplay.currency(debt ? -value : value, code: account.openingCurrencyCode ?? account.currencyCode))
    }
    private func openingRow(_ account: LedgerAccount, date: Date) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil.line").font(.system(size: 17)).foregroundStyle(.white).frame(width: 27, height: 27).background(Color.yellow, in: Circle())
            VStack(alignment: .leading, spacing: 3) { Text("账户创建").font(.system(size: 13, weight: .bold));Text(dateText(date, format: "MM-dd") + " · " + openingNote(account)).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42)) }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(account.openingBalanceMinor == Int64.min ? "—" : moneyDisplay.currency(account.kind == .credit ? -account.openingBalanceMinor : account.openingBalanceMinor, code: account.openingCurrencyCode ?? account.currencyCode)).font(.system(size: 14)).foregroundStyle(Color.yellow)
                Text((account.kind == .credit ? "欠款：" : "余额：") + (account.openingBalanceMinor == Int64.min ? "—" : moneyDisplay.currency(account.kind == .credit ? -account.nativeOpeningBalanceMinor : account.nativeOpeningBalanceMinor, code: account.currencyCode))).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42))
            }
        }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
    }
    private var openingDetail: some View {
        VStack(spacing: 0) {
            HStack {
                Button { state.openingDetail = false } label: { ReplicaIcon(name: "record_close", size: 24) }.accessibilityLabel("关闭账户创建详情")
                Spacer();Text("账单详情").font(.system(size: 14, weight: .semibold));Spacer()
            }.padding(.horizontal, 16).frame(height: 50)
            HStack(spacing: 10) {
                Spacer()
                Button("编辑") { performAssetWrite { state.openingEditMenu = true } }.disabled(!allowsAssetWrites)
                Button("删除") { performAssetWrite { state.openingDelete = true } }.disabled(!allowsAssetWrites)
            }.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 16).frame(height: 30)
            if let account {
                VStack(spacing: 0) {
                    openingDetailLine("类型", "账户创建")
                    openingDetailLine("时间", dateText(account.openingBalanceDate, format: "yyyy年M月d日"))
                    openingDetailLine("备注", openingNote(account))
                }.padding(.horizontal, 16)
            }
            Spacer()
        }.frame(width: 616, height: 616).background(background).buttonStyle(.plain)
        .allowsHitTesting(state.openingPanel == nil).accessibilityHidden(state.openingPanel != nil)
        .overlay {
            if let panel = state.openingPanel, let account {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.openingPanel = nil }
                    if panel == "amount" {
                        ReplicaAmountPanel(title: "金额", initialText: account.openingBalanceMinor == Int64.min ? "" : Money.inputString(account.kind == .credit ? -account.openingBalanceMinor : account.openingBalanceMinor), initialAccountID: nil, accounts: [], accountTitle: "", accent: .yellow, heading: "修改金额", requiresAccount: false, allowsSignedAmount: true, currencyCode: account.openingCurrencyCode ?? account.currencyCode, close: { state.openingPanel = nil }) { text, _ in
                            guard allowsAssetWrites else { return readOnlyMessage }
                            if let error = store.updateCreditOpeningRecord(accountID, debtText: text) { return error }
                            state.openingPanel = nil;return nil
                        }
                    } else {
                        ReplicaDatePanel(date: $state.openingPendingDate, close: { state.openingPanel = nil }, confirm: {
                            guard allowsAssetWrites else { state.error = readOnlyMessage; return }
                            if let error = store.updateCreditOpeningRecord(accountID, date: state.openingPendingDate) { state.error = error }
                            else { state.openingPanel = nil }
                        }, title: "调整时间")
                    }
                }
            }
        }
        .alert("", isPresented: $state.openingEditMenu) {
            Button("调整时间") { performAssetWrite { state.openingPendingDate = account?.openingBalanceDate ?? now;state.openingPanel = "date" } }
            Button("修改金额") { performAssetWrite { state.openingPanel = "amount" } }
            Button("取消", role: .cancel) {}
        }
        .alert("是否确定删除该条数据", isPresented: $state.openingDelete) {
            Button("取消", role: .cancel) {}
            Button("确定删除", role: .destructive) {
                guard allowsAssetWrites else { state.error = readOnlyMessage; return }
                if let error = store.updateCreditOpeningRecord(accountID, deleting: true) { state.error = error }
                else { state.openingDetail = false }
            }
        }
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
    }
    private func openingDetailLine(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(Color.primary.opacity(0.42));Spacer();Text(value) }.font(.system(size: 13)).frame(height: 45).overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5) }
    }
    private func displayChange(_ row: LedgerStore.AccountLedgerRow) -> Int64? {
        if row.entry.relatedLoanAccountID == accountID { return row.entry.kind == .expense ? -row.entry.amountMinor : row.entry.amountMinor }
        return row.change
    }
    private func accountEntryAccessibilityLabel(_ entry: LedgerEntry) -> String {
        let note = store.installmentDisplayNote(for: entry)
        let context = store.installmentDisplayContext(for: entry)
        return "账户账单" + note + (context.map { "，分期 \($0.sequence)/\($0.termCount)" } ?? "")
    }

    // In this context the sign describes transaction direction, unlike balance signs.
    private func directionalFlowAmount(_ value: Int64) -> String {
        let text = nativeAmount(value)
        let magnitude = value < 0 && (text.hasPrefix("-") || text.hasPrefix("−")) ? String(text.dropFirst()) : text
        return moneyDisplay.direction(value > 0 ? "+" : value < 0 ? "-" : "", amount: magnitude)
    }

    private func calculation(_ entry: LedgerEntry) -> LedgerTransferCalculation? {
        account.flatMap { LedgerTransferCalculation(entry, accountID: accountID, currency: $0.currencyCode) }
    }

    private func entryRowAmount(_ row: LedgerStore.AccountLedgerRow) -> String {
        let entry = row.entry
        if let calculation = calculation(entry) { return directionalFlowAmount(calculation.accountChange) }
        if entry.kind == .balanceAdjustment {
            return moneyDisplay.currency(entry.amountMinor, code: entry.currencyCode)
        }
        return displayChange(row).map { directionalFlowAmount($0) } ?? "—"
    }

    private func entryRowBalance(_ row: LedgerStore.AccountLedgerRow) -> String {
        if row.balance < 0 && (account?.displayType.usesDebtBalance == true || account?.kind == .cash) {
            return "欠款：" + (row.balance == Int64.min ? "—" : nativeAmount(-row.balance))
        }
        return "余额：" + nativeAmount(row.balance)
    }

    private func entryRow(_ row: LedgerStore.AccountLedgerRow, amountText: String, balanceText: String) -> some View {
        let entry = row.entry
        let installmentContext = store.installmentDisplayContext(for: entry)
        let displayNote = store.installmentDisplayNote(for: entry)
        return HStack(alignment: .top, spacing: 8) {
            Group {
                if let account, account.kind == .loan, entry.kind == .transfer, entry.id == account.loanOriginEntryID { ReplicaAccountTypeGlyph(type: LedgerAccountType.all.first { $0.id == (account.displayType.usesDebtBalance ? "借入" : "借出") } ?? account.displayType, size: 27) }
                else if entry.kind == .balanceAdjustment { Image(systemName: "pencil.line").font(.system(size: 17)).foregroundStyle(.white).frame(width: 27, height: 27).background(Color.yellow, in: Circle()) }
                else { ReplicaIcon(name: entry.kind == .transfer ? "转账" : ReplicaAssets.categoryNames[entry.category] ?? "icon_2", size: account?.kind == .credit ? 15.2 : 20).foregroundStyle(.white).frame(width: 27, height: 27).background(entry.kind == .transfer ? Color(red: 1, green: 0.74, blue: 0.08) : entry.kind == .income || entry.kind == .refund ? appearance.incomeColor : appearance.expenseColor, in: Circle()).replicaSystemIcon(entry.replicaSystemIconTitle) }
            }.padding(.top, 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.kind == .transfer ? projectedTransferTitle(entry) : entry.category).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(dateText(entry.accountingDate, format: "MM-dd") + (displayNote.isEmpty ? (entry.kind == .balanceAdjustment ? " · 余额调整为 " + moneyDisplay.currency(entry.amountMinor, code: entry.currencyCode) : "") : " · " + displayNote)).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42)).lineLimit(2)
                if let context = installmentContext {
                    Text("分期 \(context.sequence)/\(context.termCount)")
                        .font(.system(size: 9.5)).foregroundStyle(Color.primary.opacity(0.42))
                        .padding(.horizontal, 3)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 3))
                }
                if entry.kind == .transfer, (entry.fromAccountID != nil && entry.toAccountID != nil) || (account?.kind == .credit && (entry.fromAccountID != nil || entry.toAccountID != nil)) { Text((entry.fromAccountID.map { projectedAccountName($0) } ?? "[外部账户]") + " ➜ " + (entry.toAccountID.map { projectedAccountName($0) } ?? "[外部账户]")).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42)).lineLimit(1) }
                if entry.relatedLoanAccountID == accountID { Text("入账到账户：" + projectedAccountName(entry.accountID)).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42)).padding(.horizontal, 3).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 3)) }
                if entry.discountMinor > 0 { Text("优惠 " + moneyDisplay.entryDiscount(entry)).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42)).padding(.horizontal, 3).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 3)) }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                Text(amountText).font(.system(size: 14)).foregroundStyle(appearance.billAmountColor(entry.kind == .transfer || entry.kind == .balanceAdjustment ? Color(red: 1, green: 0.74, blue: 0.08) : (displayChange(row) ?? 0) > 0 ? appearance.incomeColor : appearance.expenseColor))
                Text(balanceText).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.42))
            }
        }.padding(.horizontal, 14).padding(.vertical, account?.kind == .credit ? 8.75 : account?.kind == .loan ? 9 : account?.currencyCode != "CNY" ? 7.5 : 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
    private func dateText(_ date: Date, format: String) -> String { let formatter = DateFormatter();formatter.locale = Locale(identifier: "zh_CN");formatter.dateFormat = format;return formatter.string(from: date) }
}

@MainActor private final class BalanceAdjustmentNavigation: ObservableObject { @Published var counts = false }

struct ReplicaBalanceAdjustment: View {
    @ObservedObject var store: LedgerStore
    let accountID: UUID
    let close: () -> Void
    var canCommit: () -> Bool = { true }
    var balanceCutoff: Date? = nil
    @StateObject private var state = BalanceAdjustmentNavigation()
    private var usesDebt: Bool { store.accounts.first { $0.id == accountID }?.displayType.usesDebtBalance == true }
    private var displayedBalance: String {
        let value = store.balanceMinor(for: accountID, asOf: balanceCutoff)
        guard !usesDebt || value != Int64.min else { return "" }
        return Money.inputString(usesDebt ? -value : value)
    }
    var body: some View {
        ZStack {
            Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture(perform: close)
            ReplicaAmountPanel(title: "金额", initialText: displayedBalance, initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.75, blue: 0.08), heading: usesDebt ? "欠款调整" : "余额调整", requiresAccount: false, allowsSignedAmount: true, balanceAdjustmentCounts: $state.counts, currencyCode: store.accounts.first { $0.id == accountID }?.currencyCode ?? "CNY", close: close) { text, _ in
                guard canCommit() else { return "此资产会话已不可修改，请回到原账本后重试，或关闭并重新打开。" }
                let target: String
                if usesDebt {
                    guard let debt = Money.parseSignedMinorUnits(text), debt != Int64.min else { return "请输入有效欠款金额。" }
                    target = Money.inputString(-debt)
                } else { target = text }
                if let error = store.recordBalanceAdjustment(accountID: accountID, targetBalanceText: target, note: "",
                       countsAsIncomeExpense: state.counts, balanceCutoff: balanceCutoff) { return error }
                close();return nil
            }
        }.buttonStyle(.plain)
    }
}

@MainActor private final class LoanPaymentState: ObservableObject {
    @Published var amount = ""
    @Published var interest = ""
    @Published var note = ""
    @Published var accountID: UUID?
    @Published var date = ReplicaPreviewClock.now
    @Published var pendingDate = ReplicaPreviewClock.now
    @Published var currency = "CNY"
    @Published var images: [LedgerImageSelection] = []
    @Published var panel: String?
    @Published var error: String?
}

struct ReplicaLoanPayment: View {
    @ObservedObject var store: LedgerStore
    let accountID: UUID
    let close: () -> Void
    var canCommit: () -> Bool = { true }
    @StateObject private var state = LoanPaymentState()
    @Environment(\.colorScheme) private var scheme
    private var account: LedgerAccount? { store.accounts.first { $0.id == accountID } }
    private var debt: Bool { account?.displayType.usesDebtBalance == true }
    private var title: String { debt ? "还款" : "收款" }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17))
                        .frame(width: 34, height: 34)
                        .background(card, in: Circle())
                        .overlay(Circle().stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
                }.accessibilityLabel("取消借贷" + title)
                Spacer()
                ReplicaSaveDisc(label: "保存借贷" + title) { save() }.frame(width: 34, height: 34)
            }.padding(.horizontal, 8).frame(height: 50).overlay { Text(title).font(.system(size: 13, weight: .bold)).offset(y: -1).allowsHitTesting(false) }
            ScrollView {
                VStack(spacing: 7.5) {
                    row("借款人名称") { Text(account?.name ?? "").foregroundStyle(Color.primary.opacity(0.35)).lineLimit(1) }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    VStack(spacing: 0) {
                        Button { state.panel = "amount" } label: { row(title + "金额") { value(state.amount, placeholder: "点击填写金额").offset(x: 7);chevron } }.accessibilityLabel("设置借贷本金")
                        line
                        Button { state.panel = "interest" } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) { Text("利息金额");Text("将同时生成一笔" + (debt ? "利息支出" : "利息收入")).font(.system(size: 9.5)).foregroundStyle(Color.primary.opacity(0.42)) }
                                Spacer();value(state.interest, placeholder: "点击填写金额（可不填）").offset(x: 10);chevron
                            }.padding(.horizontal, 15).frame(height: 50)
                        }.accessibilityLabel("设置借贷利息")
                    }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    VStack(spacing: 0) {
                        Button { state.panel = "note" } label: { row(title + "备注") { value(state.note, placeholder: "点击填写备注（可不填）") } }.accessibilityLabel("填写借贷还款备注")
                        line
                        Button { state.panel = "images" } label: { row(title + "凭证") { value(state.images.isEmpty ? "" : "已选择\(state.images.count)张图片", placeholder: "点击选择图片（可不选）").offset(x: 7);chevron } }.accessibilityLabel("选择借贷还款凭证")
                    }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    VStack(spacing: 0) {
                        Button { state.panel = "account" } label: { row(debt ? "付款账户" : "收款账户") { value(state.accountID.map(store.accountName) ?? "", placeholder: "点击选择账户（如无可不选）").offset(x: 7);chevron } }.accessibilityLabel("选择借贷还款资金账户")
                        line
                        if !debt {
                            Button { state.panel = "book" } label: { row("关联账本") { Text(store.activeBook?.name ?? "账本").offset(x: 7);chevron } }.accessibilityLabel("选择借贷关联账本")
                            line
                        }
                        Button { state.panel = "currency" } label: { row(title + "币种") { Text(state.currency + " (" + state.currency + ")").offset(x: 7.5);chevron } }.accessibilityLabel("选择借贷还款币种")
                    }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    Button { state.pendingDate = state.date;state.panel = "date" } label: { row(title + "时间") { Text(dateText(state.date)).offset(x: 6.5);chevron } }.background(card, in: RoundedRectangle(cornerRadius: 20)).accessibilityLabel("设置借贷还款时间")
                }.padding(.horizontal, 13).padding(.top, 7).padding(.bottom, 15)
            }.scrollIndicators(.hidden)
        }.font(.system(size: 13.5)).buttonStyle(.plain).frame(width: 616, height: 616).background(background)
        .allowsHitTesting(state.panel == nil).accessibilityHidden(state.panel != nil)
        .overlay {
            if let panel = state.panel {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.panel = nil }
                    if panel == "amount" || panel == "interest" {
                        ReplicaAmountPanel(title: "金额", initialText: panel == "amount" ? state.amount : state.interest, initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.75, blue: 0.08), heading: panel == "amount" ? title + "金额" : "利息金额", requiresAccount: false, close: { state.panel = nil }) { text, _ in if panel == "amount" { state.amount = text } else { state.interest = text };state.panel = nil;return nil }
                    } else if panel == "account" {
                        ReplicaAccountPanel(store: store, selectedID: state.accountID, excludesLoans: true, loanStyle: true, close: { state.panel = nil }, add: {}) { id in state.accountID = id;state.panel = nil;return nil }
                    } else if panel == "book" {
                        ReplicaBookPanel(books: store.books, close: { state.panel = nil }) { id in
                            guard id == store.activeBookID else { return "当前收还款暂不支持跨账本记账。" }
                            state.panel = nil
                            return nil
                        }
                    } else if panel == "date" {
                        ReplicaDatePanel(date: $state.pendingDate, close: { state.panel = nil }, confirm: { state.date = state.pendingDate;state.panel = nil })
                    } else if panel == "note" {
                        ReplicaRemarkPanel(text: state.note, close: { state.panel = nil }) { text in guard text.count <= 500 else { return "备注不能超过500个字。" };state.note = text;state.panel = nil;return nil }
                    } else if panel == "images" {
                        ReplicaImagePanel(store: store, images: state.images, close: { state.panel = nil }) { state.images = $0;state.panel = nil;return nil }
                    } else if panel == "currency" {
                        ReplicaCurrencyPanel(selectedCode: state.currency, rate: { store.cachedCurrencyRate($0) }, close: { state.panel = nil }, select: { state.currency = $0;state.panel = nil })
                    }
                }
            }
        }
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
        .background { ReplicaModalEscapeGuard(active: state.error == nil) { if state.panel != nil { state.panel = nil } else { close() } } }
    }
    private func save() {
        guard canCommit() else { state.error = "此资产会话已不可修改，请回到原账本后重试，或关闭并重新打开。"; return }
        guard state.currency == "CNY" else { state.error = "当前还款需使用人民币。";return }
        if let error = store.saveReplicaLoanPayment(accountID: accountID, principalText: state.amount, interestText: state.interest, fundingAccountID: state.accountID, date: state.date, note: state.note, images: state.images) { state.error = error } else { close() }
    }
    private var line: some View {
        let white = scheme == .dark ? (debt ? 0.17 : 0.15) : 0.88
        return Rectangle().fill(Color(.sRGB, white: white, opacity: 1))
            .frame(height: 0.5)
            .padding(.leading, 15)
    }
    private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.35)).offset(x: 5) }
    private func row<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View { HStack(spacing: 5) { Text(label);Spacer(minLength: 15);content() }.padding(.horizontal, 15).frame(height: 40) }
    private func value(_ text: String, placeholder: String) -> some View { Text(text.isEmpty ? placeholder : text).font(.system(size: text.isEmpty ? 12 : 13.5)).foregroundStyle(Color.primary.opacity(text.isEmpty ? 0.25 : 1)).lineLimit(1) }
    private func dateText(_ date: Date) -> String { let f = DateFormatter();f.dateFormat = "yyyy/M/d";return f.string(from: date) }
}
