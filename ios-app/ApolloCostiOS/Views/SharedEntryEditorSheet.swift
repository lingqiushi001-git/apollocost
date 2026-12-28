import ApolloCostCore
import SwiftUI

private enum SharedEditorKind: String, CaseIterable, Hashable {
    case expense = "支出"
    case income = "收入"
    case pool = "转入公费"

    var entryKind: SharedEntryKind {
        switch self {
        case .expense: return .expense
        case .income: return .income
        case .pool: return .poolTransfer
        }
    }
}

private enum SharedPaymentSource: String, CaseIterable, Hashable {
    case pool = "共享账户"
    case personal = "我的私账"
}

private enum SharedSplitChoice: String, CaseIterable, Hashable {
    case equalAll = "全员均摊"
    case selected = "指定成员"
    case exact = "按金额"
    case weighted = "按份数"
}

struct SharedEntryEditorSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let existing: SharedLedgerEntry?

    @State private var kind: SharedEditorKind = .expense
    @State private var amountText = ""
    @State private var categoryName = "餐饮"
    @State private var date = Date()
    @State private var note = ""
    @State private var paymentSource: SharedPaymentSource = .personal
    @State private var selectedPoolID: UUID?
    @State private var selectedAccountID: UUID?
    @State private var selectedGuestPayerID: String?
    @State private var showsSplitOptions = false
    @State private var splitChoice: SharedSplitChoice = .equalAll
    @State private var selectedSplitIDs: Set<String> = []
    @State private var weights: [String: Int] = [:]
    @State private var exactTexts: [String: String] = [:]
    @State private var error: String?

    private var state: SharedLedgerBookState? { sharedLedger.activeState }
    private var currencyCode: String { state?.book.baseCurrencyCode ?? "CNY" }
    private var amountMinor: Int64? { SharedLedgerCurrency.parseMinorUnits(amountText, code: currencyCode) }
    private var splitMembers: [SharedLedgerMember] {
        (state?.members ?? []).filter { $0.status == .active && $0.role != .viewer }
    }
    private var guestMembers: [SharedLedgerMember] {
        sharedLedger.guestMembers
    }
    private var recordablePools: [SharedPoolAccount] {
        guard let state else { return [] }
        return sharedLedger.recordablePools(in: state)
    }
    private var isGroupAA: Bool { state?.book.bookKind == .groupAA }
    private var poolTransferTitle: String { isGroupAA ? "转入公费" : "存钱进家用卡" }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section {
                    StatisticsChoicePicker(
                        title: "记账类型",
                        selection: $kind,
                        choices: SharedEditorKind.allCases,
                        label: { $0 == .pool ? poolTransferTitle : $0.rawValue }
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    if kind == .pool {
                        Text("从你的个人账户转入公共账户，不计入消费支出与预算。")
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                    }
                }

                Section("金额与分类") {
                    TextField(SharedLedgerCurrency.decimalDigits(for: currencyCode) == 0 ? "金额（整数）" : "金额", text: $amountText)
                        .keyboardType(SharedLedgerCurrency.decimalDigits(for: currencyCode) == 0 ? .numberPad : .decimalPad)
                        .monospacedDigit()
                    Picker("分类", selection: $categoryName) {
                        ForEach(categoryChoices, id: \.self) { Text($0).tag($0) }
                    }
                    DatePicker("日期", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    TextField("备注", text: $note)
                }

                Section(kind == .pool ? "目标共享账户" : "付款来源") {
                    if kind != .pool {
                        StatisticsChoicePicker(
                            title: "付款来源",
                            selection: $paymentSource,
                            choices: availablePaymentSources,
                            label: { $0.rawValue }
                        )
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }

                    if kind == .pool || paymentSource == .pool {
                        Picker(isGroupAA ? "公费池" : "家庭共用账户", selection: $selectedPoolID) {
                            Text("请选择").tag(Optional<UUID>.none)
                            ForEach(recordablePools) { pool in
                                Text(pool.name).tag(Optional(pool.id))
                            }
                        }
                    }

                    if !guestMembers.isEmpty && (kind == .pool || paymentSource == .personal) {
                        Picker(kind == .pool ? "出资人" : "付款人", selection: $selectedGuestPayerID) {
                            Text(kind == .pool ? "我（本人出资）" : "我（本人付款）").tag(Optional<String>.none)
                            ForEach(guestMembers) { guest in
                                Text("代记：\(guest.displayNameSnapshot)").tag(Optional(guest.actorID))
                            }
                        }
                    }

                    if (kind == .pool || paymentSource == .personal) && selectedGuestPayerID == nil {
                        if personalAccounts.isEmpty {
                            Text(SharedLedgerCurrency.decimalDigits(for: currencyCode) != 2
                                 ? "个人主账本暂不支持联动\(SharedLedgerCurrency.chineseName(currencyCode))，本笔仅记录于当前共享账本。"
                                 : "暂无同币种（\(currencyCode)）个人账户，本笔仅记录于当前共享账本。")
                                .font(.caption)
                                .foregroundStyle(theme.muted)
                        } else {
                            Picker("扣款个人账户（可选）", selection: $selectedAccountID) {
                                Text("暂不关联").tag(Optional<UUID>.none)
                                ForEach(personalAccounts) { account in
                                    Text(account.name).tag(Optional(account.id))
                                }
                            }
                            Text("你的个人账户名与余额始终对其他成员保密。")
                                .font(.caption)
                                .foregroundStyle(theme.muted)
                        }
                    } else if selectedGuestPayerID != nil {
                        Text("代协同成员记账仅计入本账本分摊或出资，不会扣减任何人的个人账户。")
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                    }
                }

                if isGroupAA, kind == .expense {
                    Section("AA 分摊") {
                        DisclosureGroup(isExpanded: $showsSplitOptions) {
                            StatisticsChoicePicker(
                                title: "分摊方式",
                                selection: $splitChoice,
                                choices: SharedSplitChoice.allCases,
                                label: { $0.rawValue }
                            )
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            splitDetailRows
                            splitPreviewRows
                        } label: {
                            HStack {
                                Text(splitChoice.rawValue)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text(compactSplitSummary)
                                    .font(.caption)
                                    .foregroundStyle(theme.muted)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                if let existing {
                    Section("记录信息") {
                        Text("由 \(sharedLedger.memberName(existing.createdByActorID)) 创建 · 最近更新 \(existing.updatedAt.formatted(.dateTime.month().day().hour().minute()))")
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                    }
                }

                if let error {
                    Section {
                        Text(error).foregroundStyle(theme.expense)
                    }
                }
            }
            .navigationTitle(existing == nil ? "记一笔共享" : "编辑共享流水")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .onAppear(perform: populate)
            .onChange(of: kind) { _, _ in
                if !categoryChoices.contains(categoryName) {
                    categoryName = categoryChoices.first ?? "餐饮"
                }
            }
        }
        .tint(theme.accentText)
    }

    private var availablePaymentSources: [SharedPaymentSource] {
        if recordablePools.isEmpty {
            return [.personal]
        }
        return SharedPaymentSource.allCases
    }

    private var personalAccounts: [LedgerAccount] {
        guard SharedLedgerCurrency.decimalDigits(for: currencyCode) == 2 else { return [] }
        return controller.store.accounts.filter {
            !$0.isArchived
                && $0.selectableForRecords != false
                && $0.currencyCode.uppercased() == currencyCode.uppercased()
        }
    }

    private var categoryChoices: [String] {
        switch kind {
        case .expense: return ["餐饮", "交通", "住宿", "娱乐", "住房", "购物", "日用"]
        case .income: return ["报销", "退款", "返现", "其他收入"]
        case .pool: return [poolTransferTitle, "日常备款"]
        }
    }

    private var compactSplitSummary: String {
        guard let amountMinor, amountMinor > 0, let mode = buildSplitMode(),
              case .success(let items) = SharedLedgerSplitEngine.allocate(
                totalMinor: amountMinor,
                mode: mode,
                activeMemberIDs: splitMembers.map(\.actorID)
              ),
              let first = items.first else {
            return "\(splitMembers.count) 人"
        }
        if splitChoice == .equalAll {
            return "\(items.count) 人 · 人均 \(SharedLedgerCurrency.display(first.amountMinor, code: currencyCode))"
        }
        return "\(items.count) 人参与"
    }

    @ViewBuilder private var splitDetailRows: some View {
        switch splitChoice {
        case .equalAll:
            Text("当前参与成员：\(splitMembers.map(\.displayNameSnapshot).joined(separator: "、"))")
                .font(.footnote).foregroundStyle(theme.muted)
        case .selected:
            ForEach(splitMembers) { member in
                let isSelected = selectedSplitIDs.contains(member.actorID)
                Button {
                    if isSelected { selectedSplitIDs.remove(member.actorID) }
                    else { selectedSplitIDs.insert(member.actorID) }
                } label: {
                    HStack {
                        Text(member.displayNameSnapshot).foregroundStyle(theme.text)
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? theme.accentText : theme.muted)
                    }
                }
            }
        case .weighted:
            ForEach(splitMembers) { member in
                Stepper(
                    "\(member.displayNameSnapshot)：\(weights[member.actorID, default: 1]) 份",
                    value: Binding(
                        get: { weights[member.actorID, default: 1] },
                        set: { weights[member.actorID] = max(1, $0) }
                    ),
                    in: 1...20
                )
            }
        case .exact:
            ForEach(splitMembers) { member in
                HStack {
                    Text(member.displayNameSnapshot)
                    Spacer()
                    TextField("0", text: Binding(
                        get: { exactTexts[member.actorID, default: "0"] },
                        set: { exactTexts[member.actorID] = $0 }
                    ))
                    .keyboardType(SharedLedgerCurrency.decimalDigits(for: currencyCode) == 0 ? .numberPad : .decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 110)
                }
            }
        }
    }

    @ViewBuilder private var splitPreviewRows: some View {
        if let amountMinor, amountMinor > 0, let mode = buildSplitMode() {
            switch SharedLedgerSplitEngine.allocate(
                totalMinor: amountMinor,
                mode: mode,
                activeMemberIDs: splitMembers.map(\.actorID)
            ) {
            case .success(let items):
                ForEach(items, id: \.actorID) { item in
                    HStack {
                        Text(sharedLedger.memberName(item.actorID)).font(.footnote)
                        Spacer()
                        Text(SharedLedgerCurrency.display(item.amountMinor, code: currencyCode))
                            .font(.footnote.weight(.semibold)).monospacedDigit()
                    }
                }
                Text("分不尽的零头会自动配平，合计严格等于实付金额。")
                    .font(.caption2).foregroundStyle(theme.muted)
            case .failure(let failure):
                Text(failure.localizedMessage(currencyCode: currencyCode)).font(.footnote).foregroundStyle(theme.expense)
            }
        }
    }

    private func populate() {
        selectedSplitIDs = Set(splitMembers.map(\.actorID))
        for member in splitMembers {
            weights[member.actorID] = 1
            exactTexts[member.actorID] = "0"
        }
        guard let existing else {
            selectedPoolID = recordablePools.first?.id
            selectedAccountID = nil
            selectedGuestPayerID = nil
            paymentSource = recordablePools.isEmpty ? .personal : .pool
            categoryName = "餐饮"
            return
        }
        kind = existing.kind == .income ? .income : existing.kind == .poolTransfer ? .pool : .expense
        amountText = SharedLedgerCurrency.inputString(existing.amountMinor, code: currencyCode)
        categoryName = categoryChoices.contains(existing.categoryName) ? existing.categoryName : (categoryChoices.first ?? "餐饮")
        date = existing.date
        note = existing.note
        selectedPoolID = existing.sharedPoolID
        selectedAccountID = sharedLedger.personalAccountID(for: existing.id)
        if let payerID = existing.payerActorID, guestMembers.contains(where: { $0.actorID == payerID }) {
            selectedGuestPayerID = payerID
        }
        paymentSource = existing.sharedPoolID != nil ? .pool : .personal
        if let mode = existing.splitMode {
            switch mode {
            case .equalAll:
                splitChoice = .equalAll
            case .equalSelected(let ids):
                splitChoice = .selected
                selectedSplitIDs = Set(ids)
                showsSplitOptions = true
            case .weighted(let shares):
                splitChoice = .weighted
                for share in shares { weights[share.actorID] = share.weight }
                showsSplitOptions = true
            case .exactAmounts(let items):
                splitChoice = .exact
                for item in items { exactTexts[item.actorID] = SharedLedgerCurrency.inputString(item.amountMinor, code: currencyCode) }
                showsSplitOptions = true
            }
        }
    }

    private func buildSplitMode() -> SharedSplitMode? {
        guard isGroupAA, kind == .expense else { return nil }
        switch splitChoice {
        case .equalAll:
            return .equalAll
        case .selected:
            return .equalSelected(actorIDs: Array(selectedSplitIDs))
        case .weighted:
            return .weighted(shares: splitMembers.map {
                SharedMemberShare(actorID: $0.actorID, weight: weights[$0.actorID, default: 1])
            })
        case .exact:
            let items = splitMembers.compactMap { member -> SharedExactAllocation? in
                guard let minor = SharedLedgerCurrency.parseMinorUnits(exactTexts[member.actorID, default: "0"], code: currencyCode) else { return nil }
                return SharedExactAllocation(actorID: member.actorID, amountMinor: minor)
            }
            guard items.count == splitMembers.count else { return nil }
            return .exactAmounts(items: items)
        }
    }

    private func save() {
        guard let amountMinor, amountMinor > 0 else {
            error = "请输入有效金额。"
            return
        }
        let usePool = (kind == .pool || paymentSource == .pool)
        if usePool && selectedPoolID == nil {
            error = "请选择共享账户或公费池。"
            return
        }
        let poolID = usePool ? selectedPoolID : nil
        let isProxyGuest = ((kind == .pool || paymentSource == .personal) && selectedGuestPayerID != nil)
        let accountID = isProxyGuest ? nil : ((kind == .pool || paymentSource == .personal) ? selectedAccountID : nil)
        let payerID = isProxyGuest ? selectedGuestPayerID : sharedLedger.currentActorID
        let splitMode = buildSplitMode()
        if isGroupAA, kind == .expense, splitMode == nil {
            error = "请核对 AA 分摊金额。"
            return
        }
        let message = sharedLedger.saveEntry(
            kind: kind.entryKind,
            amountMinor: amountMinor,
            date: date,
            categoryID: nil,
            categoryName: categoryName,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            payerActorID: (kind == .pool) ? (selectedGuestPayerID ?? sharedLedger.currentActorID) : (paymentSource == .pool ? nil : payerID),
            sharedPoolID: poolID,
            personalAccountID: accountID,
            splitMode: splitMode,
            existingID: existing?.id
        )
        if let message {
            error = message
        } else {
            dismiss()
        }
    }
}
