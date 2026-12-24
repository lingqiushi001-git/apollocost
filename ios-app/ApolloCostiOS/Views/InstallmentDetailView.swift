import ApolloCostCore
import SwiftUI

struct InstallmentDetailView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let bookID: UUID
    let planID: UUID
    @State private var edit: InstallmentEditRequest?
    @State private var operation: InstallmentActionRequest?
    @State private var error: String?

    private var store: LedgerStore { controller.store }
    private var plan: LedgerInstallmentPlan? {
        (store.currentInstallmentPlans + store.archivedInstallmentPlans).first { $0.id == planID && $0.bookID == bookID }
    }

    var body: some View {
        LedgerForm {
            if let plan {
                Section {
                    Text(plan.name).font(.headline)
                    LabeledContent("合同本金") {
                        Text(moneyDisplay.amount(plan.principalMinor)).ledgerHero(28).monospacedDigit()
                    }
                    LabeledContent("合同总利息", value: moneyDisplay.amount(plan.interestMinor)).monospacedDigit()
                    LabeledContent("账户", value: store.accounts.first { $0.id == plan.creditAccountID }?.name ?? "未知账户")
                    LabeledContent("分类", value: store.categories.first { $0.id == plan.categoryID }?.name ?? "未知分类")
                }
                progress(plan)
                if controller.canWrite(bookID: bookID) { actions(plan) }
                configuration(plan)
                Section("各期账单") {
                    ForEach(plan.terms) { term in InstallmentTermRow(term: term, entries: store.entries, zone: plan.timeZoneIdentifier) }
                }
                if let error { Text(error).foregroundStyle(theme.expense) }
            } else {
                ContentUnavailableView("当前账本中找不到计划", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .environment(\.defaultMinListRowHeight, 48)
        .listSectionSpacing(16)
        .navigationTitle("计划详情").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $edit) { InstallmentEditor(request: $0) }
        .sheet(item: $operation, onDismiss: { if plan == nil { dismiss() } }) { request in
            InstallmentActionSheet(request: request)
        }
    }

    private func progress(_ plan: LedgerInstallmentPlan) -> some View {
        let actual = plan.terms.filter(\.hasActualOwnerEntries)
        let pending = plan.terms.filter { !$0.isPosted }
        let projection = try? LedgerInstallmentDomain.debtProjection(for: [plan], accountID: plan.creditAccountID,
            entries: LedgerInstallmentLedger.entrySnapshots(in: store.searchDocument))
        return Section("执行与占额") {
            LabeledContent("实际已入账", value: "\(actual.count) / \(plan.terms.count) 期")
            LabeledContent("已入账本金", value: aggregate(actual, interest: false, exact: plan.precisionDigits == 3))
            LabeledContent("已入账利息", value: aggregate(actual, interest: true, exact: plan.precisionDigits == 3))
            LabeledContent("待入账本金", value: aggregate(pending, interest: false, exact: plan.precisionDigits == 3))
            LabeledContent("待入账利息", value: aggregate(pending, interest: true, exact: plan.precisionDigits == 3))
            LabeledContent("提前计入的待入账欠款", value: projection.map { moneyDisplay.amount($0.virtualDebtMinor) } ?? "不可用")
            LabeledContent("本金占用额度", value: projection.map { moneyDisplay.amount($0.reservedPrincipalMinor) } ?? "不可用")
            LabeledContent("利息占用额度", value: projection.map { moneyDisplay.amount($0.reservedInterestMinor) } ?? "不可用")
            LabeledContent("剩余专项恢复额度", value: projection.map { moneyDisplay.amount($0.remainingRestorationMinor) } ?? "不可用")
        }.monospacedDigit()
    }

    private func aggregate(_ terms: [LedgerInstallmentTerm], interest: Bool, exact: Bool) -> String {
        let amount = try? LedgerInstallmentDomain.contractAmount(for: terms, component: interest ? .interest : .principal,
                                                                precisionDigits: exact ? 3 : 2)
        return amount.map { InstallmentAmount.text($0, moneyDisplay: moneyDisplay) } ?? "不可用"
    }

    private func configuration(_ plan: LedgerInstallmentPlan) -> some View {
        let rounding = plan.roundingMode.hasPrefix("ceil") ? "向上" : plan.roundingMode.hasPrefix("floor") ? "向下" : "四舍五入"
        let tagNames = (plan.tagIDs ?? []).compactMap { id in store.tags(in: bookID).first { $0.id == id }?.name }
        return Section {
            DisclosureGroup("合同设置与账单属性") {
                LabeledContent("计算精度", value: "\(plan.precisionDigits ?? 2) 位")
                if plan.precisionDigits == 0 { LabeledContent("利息取整", value: plan.integerInterestRounding == false ? "关" : "开") }
                LabeledContent("舍入与差额", value: rounding + " · " + (plan.roundingMode.hasSuffix("-last") ? "尾期" : "首期"))
                LabeledContent("利息入账", value: plan.interestBookingMode == "first" ? "首期一次入账" : "分期入账")
                LabeledContent("利息占额", value: plan.interestCreditOccupancyMode == "upfront" ? "创建时全额占用" : "分期占用")
                LabeledContent("本金计欠", value: plan.principalDebtMode == .upfront ? "创建时计入" : "分期计入")
                LabeledContent("利息计欠", value: plan.interestDebtMode == .upfront ? "创建时计入" : "分期计入")
                LabeledContent("合同恢复额度", value: moneyDisplay.amount(plan.creditRestorationMinor ?? 0)).monospacedDigit()
                LabeledContent("可报销", value: plan.isReimbursable == true ? "是" : "否")
                LabeledContent("不计收支", value: plan.excludeFromIncomeExpense == true ? "是" : "否")
                LabeledContent("不计预算", value: plan.excludeFromBudget == true ? "是" : "否")
                if !tagNames.isEmpty { LabeledContent("标签", value: tagNames.joined(separator: "、")) }
                LabeledContent("备注", value: plan.note.isEmpty ? (plan.noteIsExplicitlyEmpty == true ? "已留空" : "未填写") : plan.note)
                if let date = plan.archivedAt { LabeledContent("归档日期", value: date.formatted(date: .abbreviated, time: .omitted)) }
            }
        }
    }

    private func actions(_ plan: LedgerInstallmentPlan) -> some View {
        let completed = plan.terms.allSatisfy(\.isPosted)
        return Section("管理计划") {
            if !completed && plan.archivedAt == nil {
                Button("提前入账") { operation = .init(kind: .post, plan: plan) }
                Button("完结计划") { operation = .init(kind: .finish, plan: plan) }
                if LedgerInstallmentDomain.canReplaceUnpostedCore(plan) { editButton(.core, plan) }
                if plan.terms.allSatisfy({ !$0.isPosted }), (plan.precisionDigits ?? 2) == 2,
                   !LedgerInstallmentDomain.hasNonDefaultDebtSettings(plan) { editButton(.settings, plan) }
                if LedgerInstallmentDomain.canUpdateUnpostedMetadata(plan) { editButton(.metadata, plan) }
            }
            if completed {
                Button(plan.archivedAt == nil ? "归档计划" : "取消归档") {
                    guard self.plan == plan, controller.canWrite(bookID: bookID) else { error = "计划已变化，请重试。"; return }
                    error = store.setInstallmentPlanArchived(planID: plan.id, bookID: bookID, archived: plan.archivedAt == nil, now: Date())
                }
            }
            Button("删除计划", role: .destructive) { operation = .init(kind: .delete, plan: plan) }
                .foregroundStyle(theme.destructive)
        }
    }

    private func editButton(_ track: InstallmentEditTrack, _ plan: LedgerInstallmentPlan) -> some View {
        Button("编辑" + track.rawValue) { edit = .init(track: track, bookID: plan.bookID, plan: plan) }
    }
}

private struct InstallmentTermRow: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerTheme) private var theme
    let term: LedgerInstallmentTerm
    let entries: [LedgerEntry]
    let zone: String

    private var status: String {
        if term.isHistoricalBeforeStart == true { return "历史期" }
        if term.closedWithoutPostingAt != nil { return "直接完结" }
        return term.hasActualOwnerEntries ? "已入账" : "待入账"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent("第 \(term.sequence) 期", value: status).font(.headline)
            Text("本金 \(InstallmentAmount.term(term, interest: false, moneyDisplay: moneyDisplay))　利息 \(InstallmentAmount.term(term, interest: true, moneyDisplay: moneyDisplay))")
                .monospacedDigit()
            let format = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: TimeZone(identifier: zone) ?? .current)
            Text("计划时间　" + term.plannedAt.formatted(format))
            if let date = term.closedWithoutPostingAt { Text("完结时间　" + date.formatted(format)) }
            if let id = term.postedPrincipalEntryID, let entry = entries.first(where: { $0.id == id }) {
                Text("本金账单　" + entry.date.formatted(format) + "　" + moneyDisplay.amount(entry.amountMinor)).monospacedDigit()
            }
            if let id = term.postedInterestEntryID, let entry = entries.first(where: { $0.id == id }) {
                Text("利息账单　" + entry.date.formatted(format) + "　" + moneyDisplay.amount(entry.amountMinor)).monospacedDigit()
            }
        }.font(.subheadline).foregroundStyle(theme.text).padding(.vertical, 3)
    }
}

private struct InstallmentActionRequest: Identifiable {
    enum Kind: String { case post = "提前入账", finish = "完结计划", delete = "删除计划" }
    let id = UUID()
    let kind: Kind
    let plan: LedgerInstallmentPlan
}

private struct InstallmentActionSheet: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    private enum DeleteConfirmation: String {
        case keepBills = "仅删除计划，保留账单"
        case deleteAll = "删除计划及其账单"
    }

    let request: InstallmentActionRequest
    @State private var pendingDeletion: DeleteConfirmation?
    @State private var count = 1
    @State private var error: String?
    @State private var postedMinor: Int64?
    @State private var postedMilles: Int64?
    @State private var repayment: LedgerRecordPresentation?
    private var plan: LedgerInstallmentPlan { request.plan }
    private var store: LedgerStore { controller.store }
    private var pending: [LedgerInstallmentTerm] { plan.terms.filter { !$0.isPosted } }

    var body: some View {
        NavigationStack {
            LedgerForm {
                if let postedMinor {
                    Section("已成功入账 \(count) 期") {
                        if let postedMilles {
                            LabeledContent("合同精确本息", value: InstallmentAmount.text(.milles(postedMilles), moneyDisplay: moneyDisplay)).monospacedDigit()
                        }
                        LabeledContent("实际入账本息", value: moneyDisplay.amount(postedMinor)).monospacedDigit()
                        Button("去还款") {
                            guard controller.canWrite(bookID: plan.bookID) else { error = "账本已变化，请重新打开。"; return }
                            repayment = .init(draft: store.makeRepaymentDraft(accountID: plan.creditAccountID, initialAmountMinor: postedMinor))
                        }
                        Button("完成") { dismiss() }
                    }
                } else {
                    Section(plan.name) {
                        switch request.kind {
                        case .post:
                            Stepper("本次入账 \(count) 期", value: $count, in: 1...max(1, pending.count))
                            if let total = try? LedgerInstallmentDomain.postingAmountMinor(for: Array(pending.prefix(count))) {
                                LabeledContent("实际入账本息", value: moneyDisplay.amount(total)).monospacedDigit()
                            }
                            Button("确认入账") { post(advance: true) }
                        case .finish:
                            Text("剩余 \(pending.count) 期。生成账单会同步更新信用卡余额，直接完结会关闭剩余期数。")
                            Button("生成剩余全部账单") { post(advance: false) }
                            Button("直接完结，不生成剩余账单", role: .destructive) {
                                guard isCurrent() else { return }
                                finish(store.closePendingInstallmentTerms(planID: plan.id, bookID: plan.bookID,
                                                                          capturedTermIDs: pending.map(\.id), now: Date()))
                            }
                            .foregroundStyle(theme.destructive)
                        case .delete:
                            Text(plan.archivedAt != nil ? "选择是否保留已入账的本金和利息流水。" : "删除计划将同时删除已生成的本金和利息流水。")
                            if plan.archivedAt != nil {
                                Button("仅删除计划，保留账单", role: .destructive) {
                                    pendingDeletion = .keepBills
                                }
                                .foregroundStyle(theme.destructive)
                            } else if pending.isEmpty {
                                Button("归档并保留计划") {
                                    guard isCurrent() else { return }
                                    finish(store.setInstallmentPlanArchived(planID: plan.id, bookID: plan.bookID, archived: true, now: Date()))
                                }
                            }
                            Button("删除计划及其账单", role: .destructive) {
                                pendingDeletion = .deleteAll
                            }
                            .foregroundStyle(theme.destructive)
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(theme.expense) }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle(request.kind.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(postedMinor == nil ? "取消" : "关闭") { dismiss() } } }
            .sheet(item: $repayment, onDismiss: { dismiss() }) { QuickRecordSheet(presentation: $0) }
        }
        .confirmationDialog("删除分期计划「\(plan.name)」？", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { choice in
            Button(choice.rawValue, role: .destructive) {
                guard isCurrent() else { return }
                switch choice {
                case .keepBills:
                    finish(store.deleteArchivedInstallmentPlanKeepingBills(planID: plan.id, bookID: plan.bookID))
                case .deleteAll:
                    finish(store.deleteInstallmentPlan(plan.id))
                }
            }
            Button("取消", role: .cancel) {}
        } message: { choice in
            Text(choice == .keepBills ? "已入账的本金和利息账单将保留，计划删除后无法恢复。" : "已生成的本金和利息账单将一并删除，此操作无法撤销。")
        }
    }

    private func isCurrent() -> Bool {
        let live = (store.currentInstallmentPlans + store.archivedInstallmentPlans).first { $0.id == plan.id }
        guard controller.canWrite(bookID: plan.bookID), live == plan else {
            error = "账本或分期计划已变化，请重新确认。"
            return false
        }
        return true
    }

    private func post(advance: Bool) {
        guard postedMinor == nil, isCurrent() else { return }
        let terms = advance ? Array(pending.prefix(count)) : pending
        do {
            let total = try LedgerInstallmentDomain.postingAmountMinor(for: terms)
            let exact = advance && plan.precisionDigits == 3 ? try LedgerInstallmentDomain.exactContractTotalMilles(for: terms) : nil
            if let message = store.postInstallmentTerms(planID: plan.id, capturedTermIDs: terms.map(\.id), now: Date()) {
                error = message
            } else if advance {
                error = nil
                postedMilles = exact
                postedMinor = total
            }
            else { dismiss() }
        } catch { self.error = error.localizedDescription }
    }

    private func finish(_ message: String?) {
        error = message
        if message == nil { dismiss() }
    }
}
