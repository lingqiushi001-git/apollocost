import ApolloCostCore
import SwiftUI

private struct InstallmentFormValues {
    var name = ""
    var principal = ""
    var interest = "0"
    var accountID: UUID?
    var categoryID: UUID?
    var count = 3
    var start = 1
    var date = Date()
    var digits = 2
    var round = "half-up"
    var remainder = "first"
    var booking = "period"
    var occupancy = "period"
    var integerInterest = true
    var principalUpfront = false
    var interestUpfront = false
    var restoration = ""
    var reimbursable = false
    var excludeTotals = false
    var excludeBudget = false
    var tags: Set<UUID> = []
    var note = ""
    var explicitBlank = false
    var roundingMode: String { "\(round)-2dp-remainder-\(remainder)" }

    init(_ request: InstallmentEditRequest) {
        accountID = request.initialAccountID
        guard let plan = request.plan else { return }
        name = plan.name
        principal = Money.inputString(plan.principalMinor)
        interest = Money.inputString(plan.interestMinor)
        accountID = plan.creditAccountID
        categoryID = plan.categoryID
        count = plan.terms.count
        start = plan.startTerm ?? 1
        date = plan.terms.first?.plannedAt ?? plan.createdAt
        digits = plan.precisionDigits ?? 2
        round = plan.roundingMode.components(separatedBy: "-2dp-").first ?? "half-up"
        remainder = plan.roundingMode.hasSuffix("-last") ? "last" : "first"
        booking = plan.interestBookingMode
        occupancy = plan.interestCreditOccupancyMode
        integerInterest = plan.integerInterestRounding ?? true
        principalUpfront = plan.principalDebtMode == .upfront
        interestUpfront = plan.interestDebtMode == .upfront
        restoration = plan.creditRestorationMinor.map(Money.inputString) ?? ""
        reimbursable = plan.isReimbursable == true
        excludeTotals = plan.excludeFromIncomeExpense == true
        excludeBudget = plan.excludeFromBudget == true
        tags = Set(plan.tagIDs ?? [])
        note = plan.note
        explicitBlank = plan.noteIsExplicitlyEmpty == true
    }

    func draft(_ request: InstallmentEditRequest) throws -> LedgerInstallmentPlanDraft {
        guard let principal = Money.parseMinorUnits(principal), principal > 0 else {
            throw LedgerInstallmentDomainError.invalid("请输入大于零的本金，最多两位小数。")
        }
        guard let interest = Money.parseMinorUnits(interest) else {
            throw LedgerInstallmentDomainError.invalid("请输入非负利息，最多两位小数。")
        }
        guard let accountID, let categoryID else { throw LedgerInstallmentDomainError.invalid("请选择信用卡和支出分类。") }
        guard let restorationMinor = restoration.isEmpty ? 0 : Money.parseMinorUnits(restoration) else {
            throw LedgerInstallmentDomainError.invalid("请输入有效的恢复额度。")
        }
        let original = request.plan
        let coreEdit = request.track == .core
        return LedgerInstallmentPlanDraft(
            id: original?.id ?? request.id, bookID: request.bookID, name: name,
            creditAccountID: accountID, categoryID: categoryID, principalMinor: principal,
            termCount: count, interestMinor: interest, roundingMode: roundingMode,
            interestBookingMode: booking, interestCreditOccupancyMode: occupancy,
            startTerm: start, firstPlannedAt: date, note: note, precisionDigits: digits,
            integerInterestRounding: digits == 0 ? integerInterest : nil,
            principalMilles: original?.principalMilles, interestMilles: original?.interestMilles,
            principalDebtMode: principalUpfront ? .upfront : original?.principalDebtMode,
            interestDebtMode: interestUpfront ? .upfront : original?.interestDebtMode,
            creditRestorationMinor: restorationMinor > 0 ? restorationMinor : original?.creditRestorationMinor,
            isReimbursable: coreEdit ? original?.isReimbursable : reimbursable,
            excludeFromIncomeExpense: coreEdit ? original?.excludeFromIncomeExpense : excludeTotals,
            excludeFromBudget: coreEdit ? original?.excludeFromBudget : excludeBudget,
            tagIDs: coreEdit ? original?.tagIDs : tags.sorted { $0.uuidString < $1.uuidString },
            noteIsExplicitlyEmpty: note.isEmpty && explicitBlank ? true : nil
        )
    }
}

struct InstallmentEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let request: InstallmentEditRequest
    @State private var fields: InstallmentFormValues
    @State private var error: String?

    init(request: InstallmentEditRequest) {
        self.request = request
        _fields = State(initialValue: InstallmentFormValues(request))
    }

    private var store: LedgerStore { controller.store }
    private var creating: Bool { request.track == .create }
    private var accounts: [LedgerAccount] {
        let eligible = LedgerInstallmentLedger.accountSnapshots(in: store.searchDocument)
            .filter { $0.isEligible(in: request.bookID) }
        let ids = Set(eligible.map(\.id))
        return store.selectableAccounts(in: request.bookID).filter { ids.contains($0.id) }
    }
    private var categories: [LedgerCategory] {
        store.categories(in: request.bookID).filter { $0.kind == .expense && $0.isOrdinaryEntryCategory && !$0.isArchived }
    }
    private var tags: [LedgerTag] { store.tags(in: request.bookID).filter { $0.isArchived != true } }

    var body: some View {
        NavigationStack {
            LedgerForm {
                if creating || request.track == .core { coreSection }
                if creating || request.track == .settings { calculationSection }
                if creating {
                    Section {
                        DisclosureGroup("欠款与额度") { debtFields }
                        DisclosureGroup("本金账单属性与备注") { metadataFields }
                    }
                } else if request.track == .metadata {
                    Section("本金账单属性") { metadataFields }
                }
                if request.track != .metadata {
                    Section {
                        NavigationLink("预览各期金额") { InstallmentPreview(result: Result { try fields.draft(request) }) }
                    }
                }
                if let error { Text(error).foregroundStyle(theme.expense).accessibilityIdentifier("installment.error") }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(request.track.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(!controller.canWrite(bookID: request.bookID))
                }
            }
        }
    }

    private var coreSection: some View {
        Section("合同") {
            TextField("分期名称", text: $fields.name)
            Picker("信用卡", selection: $fields.accountID) {
                Text("请选择").tag(UUID?.none)
                ForEach(accounts) { Text($0.name).tag(Optional($0.id)) }
            }
            if accounts.isEmpty { Text("请先在当前账本添加设有额度的人民币信用卡。").font(.footnote).foregroundStyle(theme.muted) }
            if let accountID = fields.accountID, let available = store.estimatedCreditAvailableMinor(for: accountID) {
                LabeledContent("当前可用额度", value: moneyDisplay.amount(available)).monospacedDigit()
            }
            Picker("本金支出分类", selection: $fields.categoryID) {
                Text("请选择").tag(UUID?.none)
                ForEach(categories) { category in
                    Text(category.parentID.flatMap { id in categories.first { $0.id == id }?.name }.map { "\($0) · " + category.name } ?? category.name)
                        .tag(Optional(category.id))
                }
            }
            amountField("分期本金", text: $fields.principal)
            amountField("总利息", text: $fields.interest)
            Stepper("总期数　\(fields.count)", value: $fields.count, in: 1...LedgerInstallmentDomain.maximumTermCount)
                .onChange(of: fields.count) { _, count in fields.start = min(fields.start, count) }
            Stepper("从第 \(fields.start) 期生成账单", value: $fields.start, in: 1...max(fields.count, 1))
            if fields.start > 1 { Text("前 \(fields.start - 1) 期作为历史期，不生成账单。").font(.footnote).foregroundStyle(theme.muted) }
            DatePicker("首期计划时间", selection: $fields.date)
                .environment(\.timeZone, request.plan.flatMap { TimeZone(identifier: $0.timeZoneIdentifier) } ?? .current)
        }
    }

    private func amountField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField("0.00", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                .monospacedDigit().accessibilityLabel(title)
        }
    }

    private var calculationSection: some View {
        Section("计算设置") {
            if creating {
                Picker("分摊精度", selection: $fields.digits) {
                    Text("整数").tag(0)
                    ForEach(1...3, id: \.self) { Text("\($0) 位小数").tag($0) }
                }
                if fields.digits == 0 { Toggle("利息取整", isOn: $fields.integerInterest) }
            }
            Picker("平均数舍入", selection: $fields.round) {
                Text("四舍五入").tag("half-up")
                Text("向上取整").tag("ceil")
                Text("向下取整").tag("floor")
            }
            Picker("差额归属", selection: $fields.remainder) {
                Text("首期").tag("first")
                Text("尾期").tag("last")
            }
            Picker("利息入账", selection: $fields.booking) {
                Text("分期入账").tag("period")
                Text("首期一次入账").tag("first")
            }
            Picker("利息占用额度", selection: $fields.occupancy) {
                Text("分期占用").tag("period")
                Text("创建时全额占用").tag("upfront")
            }
        }
    }

    private var debtFields: some View {
        Group {
            Toggle("创建时计入本金欠款", isOn: $fields.principalUpfront)
                .onChange(of: fields.principalUpfront) { _, enabled in if !enabled { fields.interestUpfront = false } }
            Toggle("创建时计入利息欠款", isOn: $fields.interestUpfront).disabled(!fields.principalUpfront)
            amountField("专项恢复额度", text: $fields.restoration)
        }
    }

    private var metadataFields: some View {
        Group {
            Toggle("可报销", isOn: $fields.reimbursable)
            Toggle("不计收支", isOn: $fields.excludeTotals)
            Toggle("不计预算", isOn: $fields.excludeBudget)
            NavigationLink {
                LedgerForm {
                    if tags.isEmpty { ContentUnavailableView("暂无可选标签", systemImage: "tag") }
                    ForEach(tags) { tag in
                        Button {
                            if fields.tags.contains(tag.id) { fields.tags.remove(tag.id) } else { fields.tags.insert(tag.id) }
                        } label: {
                            HStack { Text(tag.name); Spacer(); if fields.tags.contains(tag.id) { Image(systemName: "checkmark") } }
                        }
                        .accessibilityAddTraits(fields.tags.contains(tag.id) ? .isSelected : [])
                    }
                }.navigationTitle("标签")
            } label: { LabeledContent("标签", value: "\(fields.tags.count) 项") }
            TextField("备注", text: $fields.note, axis: .vertical)
                .onChange(of: fields.note) { _, text in fields.explicitBlank = text.isEmpty }
            if fields.note.isEmpty && (creating || (request.plan?.note.isEmpty == true && request.plan?.noteIsExplicitlyEmpty != true)) {
                Toggle("账单备注留空", isOn: $fields.explicitBlank)
            }
        }
    }

    private func save() {
        guard controller.canWrite(bookID: request.bookID) else { error = "账本已切换或只读，请重新打开计划。"; return }
        do {
            if creating || request.track == .core {
                let draft = try fields.draft(request)
                if let original = request.plan {
                    error = store.replaceUnpostedInstallmentPlan(expectedPlan: original, expectedBookID: request.bookID, draft: draft, now: Date())
                } else { error = store.createInstallmentPlan(draft) }
            } else if let original = request.plan {
                if request.track == .settings {
                    error = store.updateUnpostedInstallmentSettings(planID: original.id, roundingMode: fields.roundingMode,
                        interestBookingMode: fields.booking, interestCreditOccupancyMode: fields.occupancy, expectedPlan: original)
                } else {
                    let noteChanged = fields.note != original.note || fields.explicitBlank != (original.noteIsExplicitlyEmpty == true)
                    let metadata = LedgerInstallmentPlanMetadataDraft(isReimbursable: fields.reimbursable,
                        excludeFromIncomeExpense: fields.excludeTotals, excludeFromBudget: fields.excludeBudget,
                        tagIDs: fields.tags.sorted { $0.uuidString < $1.uuidString }, note: noteChanged ? fields.note : nil)
                    error = store.updateUnpostedInstallmentMetadata(expectedPlan: original, expectedBookID: request.bookID,
                                                                     metadata: metadata, now: Date())
                }
            }
            if error == nil { dismiss() }
        } catch { self.error = error.localizedDescription }
    }
}

private struct InstallmentPreview: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let result: Result<LedgerInstallmentPlanDraft, Error>

    private struct Row: Identifiable {
        let id: Int
        let principal: String
        let interest: String
        let total: String
        let historical: Bool
    }

    private func rows() throws -> [Row] {
        let draft = try result.get()
        return try LedgerInstallmentDomain.previewAmounts(from: draft).enumerated().map { index, component in
            Row(id: index + 1, principal: InstallmentAmount.text(component.principal),
                interest: InstallmentAmount.text(component.interest), total: moneyDisplay.amount(component.combinedMinor),
                historical: index + 1 < draft.startTerm)
        }
    }

    var body: some View {
        LedgerForm {
            switch Result(catching: rows) {
            case .success(let rows):
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent("第 \(row.id) 期" + (row.historical ? " · 历史期" : ""), value: row.total)
                            .font(.headline)
                        Text("本金 \(row.principal)　利息 \(row.interest)").font(.subheadline)
                    }.monospacedDigit()
                }
            case .failure(let error): Text(error.localizedDescription)
            }
        }.navigationTitle("分期预览")
    }
}
