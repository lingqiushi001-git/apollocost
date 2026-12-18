import ApolloCostCore
import SwiftUI

enum BorrowDirection: String, CaseIterable {
    case borrowed = "借入"
    case lent = "借出"

    var payment: String { self == .borrowed ? "还款" : "收款" }
    var outstanding: String { self == .borrowed ? "待还本金" : "待收本金" }

}

struct BorrowManagerView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @State private var direction: BorrowDirection
    @State private var archived = false
    @State private var creation: Creation?
    @State private var preferenceError: String?

    private struct Creation: Identifiable {
        let id = UUID()
        let bookID: UUID?
        let direction: BorrowDirection
    }

    init(initialDirection: BorrowDirection = .borrowed) {
        _direction = State(initialValue: initialDirection)
    }

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var hideAmounts: Bool { preferences.hidesAssetAmounts ?? false }
    private var ownerEnabled: Bool { preferences.assetOwnerBookEnabled ?? false }
    private var asOfToday: Bool { preferences.assetsOnlyThroughToday ?? true }
    private var showBorrowed: Bool {
        (preferences.showsBorrowShortcuts ?? true) && (preferences.showBorrowedInAssets ?? true)
    }
    private var showLent: Bool {
        (preferences.showsBorrowShortcuts ?? true) && (preferences.showLentInAssets ?? true)
    }
    private var options: LedgerAssetOwnerOptions { AssetPreferences.ownerOptions(store: store, enabled: ownerEnabled) }
    private var cutoff: Date? { LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: asOfToday, now: .now) }
    private var members: [LedgerAccount] {
        store.assetDisplayAccounts(options: options, includesArchived: archived)
            .filter { $0.displayType.id == direction.rawValue && $0.isArchived == archived }
    }

    var body: some View {
        LedgerForm {
            Picker("借贷方向", selection: $direction) {
                ForEach(BorrowDirection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)

            let summary = store.borrowContractSummary(typeID: direction.rawValue, options: options, asOf: cutoff)
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text((asOfToday ? "截至今天 · " : "") + direction.outstanding + "合计")
                        .font(.subheadline).foregroundStyle(theme.muted)
                    Text(borrowMoney(summary.amountMinor, hidden: hideAmounts)).ledgerHero(32)
                    if let reason = summary.unavailableReason {
                        Label(reason, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(theme.muted)
                    }
                }.padding(.vertical, 4)
                Picker("显示范围", selection: Binding(
                    get: { direction == .borrowed ? showBorrowed : showLent },
                    set: { value in
                        preferenceError = store.updateRecordPreferences {
                            if value { $0.showsBorrowShortcuts = true }
                            if direction == .borrowed { $0.showBorrowedInAssets = value }
                            else { $0.showLentInAssets = value }
                        }
                    }
                )) {
                    Text("仅显示在当前页").tag(false)
                    Text("同时显示在资产首页").tag(true)
                }
                .alert("设置未保存", isPresented: Binding(get: { preferenceError != nil }, set: { if !$0 { preferenceError = nil } })) {
                    Button("好", role: .cancel) { preferenceError = nil }
                } message: {
                    Text(preferenceError ?? "")
                }
            } footer: {
                Text("合计包含已归档且仍计入资产的合同。")
            }
            Section {
                Picker("合同状态", selection: $archived) {
                    Text("未归档").tag(false)
                    Text("已归档").tag(true)
                }.pickerStyle(.segmented)
                if members.isEmpty {
                    Text(archived ? "暂无已归档的" + direction.rawValue + "合同" : "暂无" + direction.rawValue + "合同")
                        .font(.subheadline).foregroundStyle(theme.muted)
                }
                ForEach(members) { account in
                    NavigationLink {
                        BorrowContractDetail(accountID: account.id, direction: direction, options: options, cutoff: cutoff)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(account.name)
                                Spacer()
                                Text(borrowMoney(store.assetDisplayBaseBalanceMinor(for: account.id,
                                    options: options, asOf: cutoff), hidden: hideAmounts)).monospacedDigit()
                            }
                            if let due = account.loanDueDate {
                                Text("到期 " + due.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(theme.muted)
                            }
                        }
                    }
                }
            } header: { Text(direction.rawValue + "合同") }
        }
        .navigationTitle("借入借出")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { creation = Creation(bookID: store.activeBookID, direction: direction) } label: {
                    Label("新建" + direction.rawValue + "合同", systemImage: "plus")
                }.disabled(!controller.canWrite(bookID: store.activeBookID))
            }
        }
        .sheet(item: $creation) { request in
            BorrowContractSheet(direction: request.direction, bookID: request.bookID)
        }
    }
}

private func borrowMoney(_ minor: Int64?, hidden: Bool) -> String {
    guard let minor else { return "—" }
    return hidden ? "••••" : LedgerCurrency.display(minor, code: "CNY")
}

private struct BorrowContractDetail: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    let accountID: UUID
    let direction: BorrowDirection
    let options: LedgerAssetOwnerOptions
    let cutoff: Date?
    @Environment(\.dismiss) private var dismiss
    @State private var bookAtOpening: UUID?
    @State private var wasInRecordScope = false
    @State private var edit: Action?
    @State private var archive: Action?
    @State private var error: String?

    private struct Action: Identifiable {
        let id = UUID()
        let account: LedgerAccount
        let origin: LedgerEntry?
        let bookID: UUID?
        let payment: Bool
    }

    private var store: LedgerStore { controller.store }
    private var hideAmounts: Bool { store.recordPreferencesSnapshot.hidesAssetAmounts ?? false }

    var body: some View {
        LedgerForm {
            if let account = store.assetDisplayAccount(id: accountID, options: options) {
                let origin = store.replicaLoanOrigin(for: account)
                Section("合同") {
                    LabeledContent("合同余额", value: borrowMoney(
                        store.assetDisplayBaseBalanceMinor(for: accountID, options: options, asOf: cutoff), hidden: hideAmounts))
                    if let origin {
                        LabeledContent("合同本金", value: borrowMoney(origin.amountMinor, hidden: hideAmounts))
                        LabeledContent("借款日期", value: origin.date.formatted(date: .abbreviated, time: .omitted))
                        let funding = origin.fromAccountID == accountID ? origin.toAccountID : origin.fromAccountID
                        LabeledContent(direction == .borrowed ? "收款账户" : "付款账户", value: accountName(funding))
                    }
                    if let due = account.loanDueDate {
                        LabeledContent("到期日", value: due.formatted(date: .abbreviated, time: .omitted))
                    }
                    if let note = account.note, !note.isEmpty { LabeledContent("合同备注", value: note) }
                }
                if wasInRecordScope, controller.canWrite(bookID: bookAtOpening), store.accounts.contains(where: { $0.id == accountID }) {
                    Section {
                        if !account.isArchived {
                            Button("登记" + direction.payment) { edit = action(account, origin, payment: true) }
                            Button("编辑合同") { edit = action(account, origin) }
                                .disabled(origin == nil || origin?.bookID != store.activeBookID)
                        }
                        Button(account.isArchived ? "恢复合同" : "归档合同") { archive = action(account, origin) }
                    }
                } else {
                    Text("切换到归属账本可管理这份合同。").font(.footnote).foregroundStyle(theme.muted)
                }
                Section("关联流水") {
                    let rows = store.assetDisplayLedgerRows(for: accountID, options: options)
                    if rows.isEmpty { Text("暂无流水").foregroundStyle(theme.muted) }
                    ForEach(rows, id: \.bookEntryID) { row in
                        transaction(row.entry, originID: origin?.id, account: account)
                    }
                }
            } else {
                ContentUnavailableView("合同暂不可用", systemImage: "doc.text.magnifyingglass")
            }
        }
        .navigationTitle(store.assetDisplayAccount(id: accountID, options: options)?.name ?? "合同详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if bookAtOpening == nil {
                bookAtOpening = store.activeBookID
                wasInRecordScope = store.accounts.contains { $0.id == accountID }
            }
        }
        .onChange(of: store.activeBookID) { dismiss() }
        .sheet(item: $edit) { request in
            BorrowContractSheet(direction: direction, bookID: request.bookID, account: request.account,
                                origin: request.origin, isPayment: request.payment)
        }
        .confirmationDialog(archive?.account.isArchived == true ? "恢复合同？" : "归档合同？",
            isPresented: Binding(get: { archive != nil }, set: { if !$0 { archive = nil } }),
            titleVisibility: .visible, presenting: archive) { request in
            Button(request.account.isArchived ? "恢复" : "归档") {
                guard controller.canWrite(bookID: request.bookID),
                      store.accounts.first(where: { $0.id == accountID }) == request.account else {
                    error = "合同或账本已变化，请重新打开。"
                    return
                }
                error = store.updateManagedAccountArchive(accountID, in: request.bookID, archived: !request.account.isArchived)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("合同的历史流水与资产计入设置都会保留。") }
        .alert("合同操作未完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") {}
        } message: { Text(error ?? "") }
    }

    private func action(_ account: LedgerAccount, _ origin: LedgerEntry?, payment: Bool = false) -> Action {
        Action(account: account, origin: origin, bookID: bookAtOpening, payment: payment)
    }

    private func accountName(_ id: UUID?) -> String {
        guard let id else { return "外部账户" }
        return store.accountForHistoricalDisplay(id)?.name ?? "账户不可用"
    }

    private func transaction(_ entry: LedgerEntry, originID: UUID?, account: LedgerAccount) -> some View {
        let title = entry.id == originID ? direction.rawValue + "本金" : entry.category
        return DisclosureGroup {
            LabeledContent("日期", value: entry.date.formatted(date: .abbreviated, time: .shortened))
            if entry.kind == .transfer {
                LabeledContent("转出账户", value: accountName(entry.fromAccountID))
                LabeledContent("转入账户", value: accountName(entry.toAccountID))
            } else {
                LabeledContent("资金账户", value: accountName(entry.accountID))
            }
            if entry.relatedLoanAccountID == accountID { LabeledContent("关联合同", value: account.name) }
            if !entry.note.isEmpty { LabeledContent("备注", value: entry.note) }
            ForEach(entry.attachmentPaths, id: \.self) { path in
                LedgerPhotoPreview(storage: store.imageStorage, selection: .existing(path)).frame(maxHeight: 200)
                    .accessibilityLabel("流水凭证")
            }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(title)
                    Text(entry.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(theme.muted)
                }
                Spacer()
                Text(borrowMoney(entry.amountMinor, hidden: hideAmounts)).monospacedDigit().foregroundStyle(theme.color(for: entry.kind))
            }
        }
    }
}

struct BorrowContractSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let direction: BorrowDirection
    let bookID: UUID?
    let account: LedgerAccount?
    let origin: LedgerEntry?
    let isPayment: Bool
    let onSaved: (() -> Void)?

    @State private var name: String
    @State private var principal: String
    @State private var interest = ""
    @State private var fundingID: UUID?
    @State private var date: Date
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var note: String
    @State private var attachments: [LedgerImageSelection]
    @StateObject private var files = DraftImageFiles()
    @State private var loading = false
    @State private var saved = false
    @State private var error: String?

    init(direction: BorrowDirection, bookID: UUID?, account: LedgerAccount? = nil,
         origin: LedgerEntry? = nil, isPayment: Bool = false, onSaved: (() -> Void)? = nil) {
        self.direction = direction
        self.bookID = bookID
        self.account = account
        self.origin = origin
        self.isPayment = isPayment
        self.onSaved = onSaved
        let start = isPayment ? Date.now : origin?.date ?? .now
        _date = State(initialValue: start)
        _name = State(initialValue: account?.name ?? "")
        _principal = State(initialValue: isPayment ? "" : origin.map { Money.inputString($0.amountMinor) } ?? "")
        _fundingID = State(initialValue: origin.flatMap { $0.fromAccountID == account?.id ? $0.toAccountID : $0.fromAccountID })
        _hasDueDate = State(initialValue: account?.loanDueDate != nil)
        _dueDate = State(initialValue: account?.loanDueDate ?? start)
        _note = State(initialValue: isPayment ? "" : account?.note ?? "")
        _attachments = State(initialValue: isPayment ? [] : origin?.attachmentPaths.map(LedgerImageSelection.existing) ?? [])
    }

    private var store: LedgerStore { controller.store }
    private var title: String {
        if isPayment { return "登记" + direction.payment }
        return (account == nil ? "新建" : "编辑") + direction.rawValue + "合同"
    }
    private var fundingAccounts: [LedgerAccount] {
        store.selectableAccounts(in: bookID).filter { $0.kind != .loan && $0.currencyCode == "CNY" }
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section(isPayment ? direction.payment : "合同") {
                    if isPayment { LabeledContent("合同名称", value: name) }
                    else { TextField("合同名称 / 往来人", text: $name) }
                    LabeledContent("本金（元）") {
                        TextField("0.00", text: $principal).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                            .accessibilityLabel("本金")
                    }
                    if isPayment {
                        LabeledContent("利息（元）") {
                            TextField("0.00", text: $interest).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                                .accessibilityLabel("利息")
                        }
                        Text(direction == .borrowed ? "利息将单独记为利息支出。" : "利息将单独记为利息收入。")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }
                    Picker((direction == .borrowed) == isPayment ? "付款账户" : "收款账户", selection: $fundingID) {
                        Text("外部账户").tag(UUID?.none)
                        ForEach(fundingAccounts) { Text($0.name).tag(Optional($0.id)) }
                        if let fundingID, !fundingAccounts.contains(where: { $0.id == fundingID }) {
                            Text(store.accountName(fundingID) + "（原账户）").tag(Optional(fundingID))
                        }
                    }
                    DatePicker(isPayment ? direction.payment + "时间" : "借款时间", selection: $date)
                    if !isPayment {
                        Toggle("设置到期日", isOn: $hasDueDate)
                        if hasDueDate {
                            DatePicker("到期日", selection: $dueDate, displayedComponents: .date)
                        }
                    }
                }
                Section("备注") { TextField("选填", text: $note, axis: .vertical).lineLimit(1...5) }
                LedgerImageFields(attachments: $attachments, loading: $loading, files: files)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(loading || saved) }
            }
        }.interactiveDismissDisabled(loading)
        .onChange(of: store.activeBookID) { dismiss() }
        .onAppear {
            if isPayment, let fundingID, !fundingAccounts.contains(where: { $0.id == fundingID }) { self.fundingID = nil }
        }
        .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") {}
        } message: { Text(error ?? "") }
    }

    private func save() {
        guard !saved else { return }
        guard !loading, controller.canWrite(bookID: bookID) else { error = "账本已变化，请重新打开。"; return }
        if let account {
            guard !account.isArchived, store.accounts.first(where: { $0.id == account.id }) == account,
                  store.replicaLoanOrigin(for: account) == origin else {
                error = "合同或起始流水已变化，请重新打开。"
                return
            }
        }
        if isPayment {
            guard let account else { error = "请选择可用合同。"; return }
            error = store.saveReplicaLoanPayment(accountID: account.id, principalText: principal, interestText: interest,
                fundingAccountID: fundingID, date: date, note: note, images: attachments)
        } else {
            if account != nil, origin == nil || origin?.bookID != bookID { error = "请在起始流水所属账本编辑合同。"; return }
            let previous = origin?.attachmentPaths.map(LedgerImageSelection.existing) ?? []
            error = store.saveReplicaLoanAccount(id: account?.id, name: name, note: note, typeID: direction.rawValue,
                amountText: principal, fundingAccountID: fundingID, date: date, dueDate: hasDueDate ? dueDate : nil,
                currencyCode: "CNY", ownerBookID: bookID, includesInAssets: account?.includesInAssets != false,
                selectableForRecords: account?.selectableForRecords != false, iconName: account?.customIconName,
                images: attachments == previous ? nil : attachments, preservingOwnerScope: account != nil)
        }
        guard error == nil else { return }
        saved = true
        files.clear()
        dismiss()
        onSaved?()
    }
}
