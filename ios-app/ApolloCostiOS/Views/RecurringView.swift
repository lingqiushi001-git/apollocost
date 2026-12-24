import ApolloCostCore
import SwiftUI

extension LedgerRecurringEntryKind {
    var title: String {
        switch self {
        case .expense: "支出"
        case .income: "收入"
        case .transfer: "转账"
        }
    }
}

struct RecurringView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var creating = false
    @State private var notice: String?
    private var store: LedgerStore { controller.store }

    var body: some View {
        NavigationStack {
            LedgerForm {
                if let book = store.activeBook {
                    Section {
                        Toggle("在此设备执行周期记账", isOn: Binding(
                            get: { store.automaticallyExecutingRecurringBooks.contains(book.id) },
                            set: { notice = store.setAutomaticRecurringExecution($0, bookID: book.id) }
                        )).disabled(!controller.canWrite(bookID: book.id))
                    } header: { Text(book.name) }
                    footer: { Text("应用在前台时，自动补齐所有已授权账本的到期账单，按计划日期记账。未授权时可手动入账。") }
                }
                if let summary = store.recurringExecutionMessage {
                    Section("自动补记") {
                        Text(summary)
                        ForEach(store.recurringFailures, id: \.planID) { failure in
                            Text(store.recurringFailureDetail(failure)).font(.caption)
                        }
                        if store.recurringLimitReached {
                            Button("继续补记") {
                                controller.scanRecurring(continuing: true) { UIApplication.shared.applicationState == .active }
                            }
                        }
                    }
                }
                Section("周期计划") {
                    if store.currentRecurringPlans.isEmpty {
                        ContentUnavailableView("暂无周期计划", systemImage: "calendar.badge.clock",
                                               description: Text("点右上角加号，安排一笔重复收支或转账。"))
                    }
                    ForEach(store.currentRecurringPlans) { plan in
                        NavigationLink {
                            RecurringDetailView(planID: plan.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(plan.name).font(.headline)
                                    Spacer()
                                    Text(plan.nominalDisplay(using: moneyDisplay)).ledgerHero(19).monospacedDigit()
                                        .foregroundStyle(theme.color(for: plan.kind.ledgerEntryKind))
                                }
                                Text(plan.stateLabel(now: Date())).font(.caption).foregroundStyle(theme.muted)
                            }.padding(.vertical, 4)
                        }
                    }
                }
                if let notice { Text(notice).foregroundStyle(theme.muted) }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle("周期记账").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { creating = true } label: { Label("新建周期计划", systemImage: "plus") }
                        .disabled(!controller.canWrite(bookID: store.activeBookID))
                }
            }
            .sheet(isPresented: $creating) {
                if let id = store.activeBookID {
                    RecurringEditor(originBookID: id) { notice = "计划已保存到“\($0)”。" }
                }
            }
        }
    }
}

private extension LedgerRecurringPlan {
    func nominalDisplay(using moneyDisplay: LedgerMoneyDisplayOptions) -> String {
        if let foreignAmount { return moneyDisplay.currency(foreignAmount.originalMinor, code: foreignAmount.currencyCode) }
        return moneyDisplay.amount(amountMinor)
    }

    func stateLabel(now: Date) -> String {
        if isFinished { return "已结束 · 已执行 \(completedCount) 次" }
        if isPaused { return "已暂停 · 已执行 \(completedCount) 次" }
        guard let due = nextDueAt else { return "已结束" }
        let date = RecurringSchedule.date(due, zoneID: timeZoneIdentifier)
        if LedgerRecurringDomain.isOverdueForManualExecution(self, now: now) { return "\(date) 已漏期" }
        if LedgerRecurringDomain.isDueForAutomaticExecution(self, now: now) { return "\(date) 当天到期" }
        return "下次 \(date)"
    }
}

struct RecurringDetailView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let planID: UUID
    @State private var editing = false
    @State private var deleting = false
    @State private var resuming = false
    @State private var pending: RecurringConfirmation?
    @State private var confirmationError: String?
    @State private var posting = false
    @State private var message: String?
    private var store: LedgerStore { controller.store }
    private var plan: LedgerRecurringPlan? { store.currentRecurringPlans.first { $0.id == planID } }

    var body: some View {
        Group {
            if let plan {
                LedgerForm {
                    Section(plan.name) {
                        LabeledContent(plan.kind.title) {
                            Text(plan.nominalDisplay(using: moneyDisplay)).ledgerHero(23).monospacedDigit()
                                .foregroundStyle(theme.color(for: plan.kind.ledgerEntryKind))
                        }
                        if let foreign = plan.foreignAmount {
                            LabeledContent("计划汇率", value: foreign.exchangeRate)
                            LabeledContent("计划折算金额", value: moneyDisplay.amount(plan.amountMinor))
                        }
                        if let transfer = plan.transfer {
                            LabeledContent("转出账户", value: accountName(transfer.fromAccountID))
                            LabeledContent("转入账户", value: accountName(transfer.toAccountID))
                            if transfer.feeMinor > 0 {
                                LabeledContent("手续费", value: amountWithAccount(transfer.feeMinor, account: transfer.feeAccountID, plan: plan))
                            }
                            if transfer.discountMinor > 0 {
                                LabeledContent("优惠", value: amountWithAccount(transfer.discountMinor, account: transfer.discountAccountID, plan: plan))
                            }
                        } else {
                            LabeledContent("账户", value: accountName(plan.accountID))
                            let category = store.categories(in: plan.bookID).first { $0.id == plan.categoryID }
                            let categoryStyle = LedgerCategoryDisplayStyle.resolve(from: store.recordPreferencesSnapshot.categoryDisplayStyle)
                            LabeledContent("分类", value: store.formattedCategoryName(
                                for: category, fallbackName: "分类不可用", in: plan.bookID, style: categoryStyle
                            ))
                        }
                        if !plan.note.isEmpty { LabeledContent("备注", value: plan.note) }
                        if let tagIDs = plan.tagIDs {
                            let tags = store.tags(in: plan.bookID).filter { tagIDs.contains($0.id) }
                            LabeledContent("标签", value: tags.map { $0.name + ($0.isArchived == true ? "（已归档）" : "") }.joined(separator: "、"))
                        }
                        if plan.isReimbursable == true { Text("待报销") }
                        if plan.excludeFromIncomeExpense == true { Text("不计入收支") }
                        if plan.excludeFromBudget == true { Text("不计入预算") }
                    }
                    Section("执行安排") {
                        LabeledContent("状态", value: plan.stateLabel(now: Date()))
                        LabeledContent("周期", value: RecurringSchedule.describe(plan.effectiveRule))
                        LabeledContent("开始日期", value: RecurringSchedule.date(plan.startAt, zoneID: plan.timeZoneIdentifier))
                        LabeledContent("结束日期", value: plan.endDate.map { RecurringSchedule.date($0, zoneID: plan.timeZoneIdentifier) } ?? "永不结束")
                        LabeledContent("执行次数", value: "\(plan.completedCount) / " + (plan.executionLimit.map(String.init) ?? "不限"))
                        LabeledContent("时区", value: plan.timeZoneIdentifier)
                    }
                    Section {
                        TimelineView(.periodic(from: .now, by: 30)) { clock in
                            Button("核对并入账") { prepareConfirmation(plan) }
                                .disabled(!canPost(plan, now: clock.date) || posting)
                        }
                        if !plan.isFinished {
                            Button(plan.isPaused ? "继续计划" : "暂停计划") {
                                if plan.isPaused && LedgerRecurringDomain.hasDueDate(plan, now: Date()) {
                                    resuming = true
                                } else {
                                    message = store.setRecurringPlanPaused(plan.id, paused: !plan.isPaused)
                                }
                            }
                        }
                        Button("编辑计划") { editing = true }.disabled(plan.consumedCount != 0)
                        Button("删除计划", role: .destructive) { deleting = true }
                            .foregroundStyle(theme.destructive)
                    } footer: {
                        if plan.consumedCount > 0 { Text("此计划已有入账或跳期记录，金额和执行安排已锁定。") }
                    }.disabled(!controller.canWrite(bookID: plan.bookID))
                    if let skips = plan.skippedPeriods {
                        Section("跳期记录") {
                            ForEach(skips, id: \.firstDueAt) { skip in
                                Text(RecurringSchedule.date(skip.firstDueAt, zoneID: plan.timeZoneIdentifier)
                                    + " 至 " + RecurringSchedule.date(skip.lastDueAt, zoneID: plan.timeZoneIdentifier)
                                    + " · 跳过 \(skip.skippedCount) 期")
                            }
                        }
                    }
                    if !plan.occurrences.isEmpty {
                        Section("执行记录") {
                            ForEach(plan.occurrences.reversed()) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("第 \(item.sequence) 次 · " + RecurringSchedule.date(item.scheduledAt, zoneID: plan.timeZoneIdentifier))
                                    Text("执行于 " + RecurringSchedule.date(item.postedAt, zoneID: plan.timeZoneIdentifier, includeTime: true))
                                        .font(.caption).foregroundStyle(theme.muted)
                                    if let rate = item.executionExchangeRate,
                                       let amounts = plan.postingAmounts(at: rate) {
                                        Text("\(moneyDisplay.amount(amounts.principal)) · 执行参考汇率 \(rate) · \(item.rateSource?.rawValue ?? "")").font(.caption).monospacedDigit()
                                    }
                                }.padding(.vertical, 2)
                            }
                        }
                    }
                }
                .environment(\.defaultMinListRowHeight, 48)
                .listSectionSpacing(16)
                .sheet(isPresented: $editing) {
                    RecurringEditor(originBookID: plan.bookID, plan: plan) { destination in
                        message = "计划已保存到“\(destination)”。"
                    }
                }
            } else {
                ContentUnavailableView("当前账本中没有此计划", systemImage: "calendar")
            }
        }
        .navigationTitle("周期计划详情").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("如何恢复暂停的周期计划？", isPresented: $resuming, titleVisibility: .visible) {
            Button("补齐暂停期间到期账单") { resume(.catchUp) }
            Button("从下一个未来到期日起续排") { resume(.skipToNextFuture) }
            Button("取消", role: .cancel) {}
        } message: { Text("跳过的期次计入次数上限，不生成流水。未授权账本需手动补记。") }
        .confirmationDialog("删除此周期计划？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除计划", role: .destructive) {
                if let error = store.deleteRecurringPlan(planID) { message = error } else { dismiss() }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("已生成的历史流水会保留。") }
        .sheet(item: $pending) { item in confirmationSheet(item) }
        .alert("周期记账", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { if plan == nil { dismiss() } }
        } message: { Text(message ?? "") }
    }

    private func resume(_ mode: LedgerRecurringResumeMode) {
        message = store.setRecurringPlanPaused(planID, paused: false, mode: mode)
        if message == nil, mode == .catchUp {
            controller.scanRecurring { UIApplication.shared.applicationState == .active }
        }
    }

    private func accountName(_ id: UUID?) -> String { id.map { store.accountName($0) } ?? "外部账户" }

    private func amountWithAccount(_ minor: Int64, account: UUID?, plan: LedgerRecurringPlan) -> String {
        moneyDisplay.currency(minor, code: plan.foreignAmount?.currencyCode ?? "CNY") + " · " + accountName(account)
    }

    private func canPost(_ plan: LedgerRecurringPlan, now: Date) -> Bool {
        LedgerRecurringDomain.isOverdueForManualExecution(plan, now: now) || LedgerRecurringDomain.isDueForAutomaticExecution(plan, now: now)
    }

    private func prepareConfirmation(_ plan: LedgerRecurringPlan) {
        guard !posting, pending == nil, canPost(plan, now: Date()), let token = plan.pendingOccurrenceID,
              let due = plan.nextDueAt else { return }
        let rate = plan.foreignAmount.map { store.recurringExecutionRate($0, bookID: plan.bookID) }
        guard let amounts = plan.postingAmounts(at: rate) else {
            message = "当前汇率折算后的本金、手续费或优惠超出可记账范围。"
            return
        }
        confirmationError = nil
        pending = RecurringConfirmation(id: token, plan: plan, due: due, rate: rate, amounts: amounts)
    }

    private func confirmationSheet(_ item: RecurringConfirmation) -> some View {
        NavigationStack {
            LedgerForm {
                Section(item.plan.name) {
                    LabeledContent("记账日期", value: RecurringSchedule.date(item.due, zoneID: item.plan.timeZoneIdentifier))
                    LabeledContent("本次执行日", value: RecurringSchedule.date(Date(), zoneID: item.plan.timeZoneIdentifier))
                    if let transfer = item.plan.transfer {
                        LabeledContent("转出", value: accountName(transfer.fromAccountID))
                        LabeledContent("转入", value: accountName(transfer.toAccountID))
                    } else {
                        LabeledContent("账户", value: accountName(item.plan.accountID))
                    }
                    if let rate = item.rate {
                        LabeledContent("原币金额", value: item.plan.nominalDisplay(using: moneyDisplay))
                        LabeledContent("本次执行汇率", value: rate)
                    }
                    LabeledContent("入账本金", value: moneyDisplay.amount(item.amounts.principal))
                    if item.amounts.fee > 0 {
                        LabeledContent("手续费", value: moneyDisplay.amount(item.amounts.fee) + " · " + accountName(item.plan.transfer?.feeAccountID))
                    }
                    if item.amounts.discount > 0 {
                        LabeledContent("优惠", value: moneyDisplay.amount(item.amounts.discount) + " · " + accountName(item.plan.transfer?.discountAccountID))
                    }
                }
                if let confirmationError { Text(confirmationError).foregroundStyle(theme.expense) }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle("确认本次入账").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { pending = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认入账") { confirm(item) }.disabled(posting || pending?.id != item.id || confirmationError != nil)
                }
            }
        }.presentationDetents([.medium, .large])
    }

    private func confirm(_ item: RecurringConfirmation) {
        guard !posting, pending?.id == item.id, confirmationError == nil else { return }
        posting = true
        defer { posting = false }
        let now = Date()
        guard let current = plan, current.pendingOccurrenceID == item.id,
              current == item.plan, canPost(current, now: now) else {
            confirmationError = "计划状态已变化，请返回详情后重新核对待执行日期。"
            return
        }
        if let error = store.postRecurringOccurrence(planID: current.id, capturedOccurrenceID: item.id, capturedRevision: item.plan.semanticRevision,
                                                     now: now, confirmedRate: item.rate) {
            confirmationError = error
        } else {
            pending = nil
        }
    }
}

private struct RecurringConfirmation: Identifiable {
    let id: UUID
    let plan: LedgerRecurringPlan
    let due: Date
    let rate: String?
    let amounts: LedgerRecurringPostingAmounts
}
