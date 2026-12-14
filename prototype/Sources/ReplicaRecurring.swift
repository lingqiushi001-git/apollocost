import SwiftUI
import Combine
import AppKit

/// UI-only cycle plan data. The host owns persistence and supplies the current
/// book's safe options and summaries.
struct ReplicaRecurringDraft: Equatable {
    var originatingBookID: UUID
    var bookID: UUID
    var name: String
    var kind: LedgerRecurringEntryKind
    var amountMinor: Int64
    var accountID: UUID?
    var categoryID: UUID?
    var note: String
    var startDate: Date
    var totalCount: Int
    var rule: LedgerRecurringRule? = nil
    var isUnlimited: Bool = false
    var endDate: Date? = nil
    var timeZoneIdentifier: String? = nil
    var isReimbursable: Bool? = nil
    var excludeFromIncomeExpense: Bool? = nil
    var excludeFromBudget: Bool? = nil
    var tagIDs: [UUID]? = nil
    var foreignAmount: LedgerRecurringForeignAmount? = nil
    var transfer: LedgerRecurringTransfer? = nil
}

struct ReplicaRecurringPlanSummary: Identifiable, Equatable {
    var id: UUID
    var bookID: UUID
    var name: String
    var kind: LedgerRecurringEntryKind
    var amountMinor: Int64
    var accountID: UUID?
    var categoryID: UUID?
    var note: String
    var startDate: Date
    var totalCount: Int
    var remainingCount: Int
    var nextDate: Date?
    var nextOccurrenceToken: UUID?
    var semanticRevision: Int
    var timeZoneIdentifier: String? = TimeZone.current.identifier
    var isPaused: Bool
    var rule: LedgerRecurringRule? = nil
    var isUnlimited: Bool = false
    var endDate: Date? = nil
    var consumedCount: Int = 0
    var isReimbursable: Bool? = nil
    var excludeFromIncomeExpense: Bool? = nil
    var excludeFromBudget: Bool? = nil
    var tagIDs: [UUID]? = nil
    var foreignAmount: LedgerRecurringForeignAmount? = nil
    var transfer: LedgerRecurringTransfer? = nil
}

private enum ReplicaRecurringAccountRole: Hashable {
    case ordinary, source, destination, fee, discount

    func title(for kind: LedgerRecurringEntryKind) -> String {
        switch self {
        case .ordinary: return kind == .income ? "收入账户" : "支出账户"
        case .source: return "转出账户"
        case .destination: return "转入账户"
        case .fee: return "手续费入账账户"
        case .discount: return "优惠入账账户"
        }
    }
}

private enum ReplicaRecurringAmountRole: Hashable {
    case principal, fee, discount

    var title: String {
        switch self {
        case .principal: return "账单金额"
        case .fee: return "手续费"
        case .discount: return "优惠"
        }
    }
}

private struct ReplicaRecurringPendingConfirmation: Equatable {
    var planID: UUID
    var token: UUID
    var revision: Int
    var amountMinor: Int64
    var foreignAmount: LedgerRecurringForeignAmount?
    var accountName: String
    var categoryName: String
    var transfer: LedgerRecurringTransfer?
    var executionRate: String?
    var executionAmountText: String
    var extrasSummary: String?
    var planDate: Date
    var actualDate: Date
    var timeZoneIdentifier: String?
}

private struct ReplicaRecurringFormScrolledKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }
}

private struct ReplicaRecurringFormScrollObserver: ViewModifier {
    let onChange: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 0.5
            } action: { _, hasScrolled in
                onChange(hasScrolled)
            }
        } else {
            content.onPreferenceChange(ReplicaRecurringFormScrolledKey.self, perform: onChange)
        }
    }
}

struct ReplicaRecurringView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @ObservedObject var store: LedgerStore
    let plans: [ReplicaRecurringPlanSummary]
    let close: () -> Void
    let onCreate: (ReplicaRecurringDraft) -> String?
    let onUpdate: (_ id: UUID, _ draft: ReplicaRecurringDraft) -> String?
    let onPause: (_ id: UUID) -> String?
    let onResume: (_ id: UUID, _ mode: LedgerRecurringResumeMode) -> String?
    let onDelete: (_ id: UUID) -> String?
    let onConfirmOccurrence: (_ planID: UUID, _ token: UUID, _ revision: Int, _ confirmedAt: Date, _ confirmedRate: String?) async -> String?
    var embedded = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var state = ReplicaRecurringUIState()

    private var background: Color { colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957) }
    private var card: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    private var recurringBlue: Color { Color(.sRGB, red: 88.0 / 255, green: 182.0 / 255, blue: 1, opacity: 1) }
    private var activeBookID: UUID? { store.activeBookID }
    private var eligibleBooks: [LedgerBook] { store.books.filter { !$0.isArchived && $0.currencyCode == "CNY" } }
    private var targetBook: LedgerBook? { eligibleBooks.first { $0.id == state.bookID } }

    private func draftCurrencyRate(_ code: String) -> String {
        guard let bookID = targetBook?.id else { return "" }
        return store.cachedCurrencyRate(code, in: bookID)
    }
    private var cycleTimeZone: TimeZone {
        TimeZone(identifier: state.timeZoneIdentifier) ?? TimeZone.current
    }
    private var cycleCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = cycleTimeZone
        return calendar
    }
    private var currentPlans: [ReplicaRecurringPlanSummary] {
        guard let activeBookID else { return [] }
        return plans.filter { $0.bookID == activeBookID }
    }
    private var eligibleAccounts: [LedgerAccount] {
        targetBook.map { store.recurringSelectableAccounts(in: $0.id, currencyCode: state.kind == .transfer ? "CNY" : state.currencyCode) } ?? []
    }
    private var selectedCurrency: String { state.currencyCode ?? "CNY" }
    private var currencyDisplay: String {
        guard let code = state.currencyCode else { return interface["点此选择"] }
        return interface[LedgerCurrency.name(code)] + " (\(code))"
    }
    private var usesNativeForeignAccount: Bool {
        eligibleAccounts.contains { $0.id == state.accountID && $0.currencyCode != "CNY" }
    }
    private var eligibleCategories: [LedgerCategory] {
        guard let bookID = targetBook?.id else { return [] }
        return store.categories(in: bookID).filter {
            $0.kind == state.kind.ledgerEntryKind && $0.parentID == nil && $0.isOrdinaryEntryCategory && !$0.isArchived
        }.sorted { $0.sortOrder < $1.sortOrder }
    }
    private var eligibleTags: [LedgerTag] { targetBook.map { store.tags(in: $0.id) } ?? [] }
    private var editingOriginalBook: Bool { targetBook?.id == activeBookID }
    private var overlayIsOpen: Bool {
        state.page == .tagManagement || state.inputKind != nil || state.showsRemark || state.showsTagPicker || state.accountPicker != nil ||
        state.showsCategoryPicker || state.showsBookPicker || state.showsCurrencyPicker || state.pendingCurrency != nil ||
        state.showsDatePicker || state.showsEndDatePicker ||
        state.showsIntervalPicker || state.showsCountOptions || state.showsEndDateOptions || state.showsKindOptions
    }

    private func cadenceText(_ cadence: ReplicaRecurringCadence, count: Int) -> String {
        interface.format("每%@%@", String(count), cadenceUnit(cadence, count: count))
    }

    private func cadenceUnit(_ cadence: ReplicaRecurringCadence, count: Int) -> String {
        guard interface.usesEnglish else { return cadence.unitTitle }
        switch cadence {
        case .daily: return interface[count == 1 ? "日频单数" : "日频单位"]
        case .weekly: return interface[count == 1 ? "周频单数" : "周频单位"]
        case .monthly: return interface[count == 1 ? "月频单数" : "月频单位"]
        }
    }

    private func ruleDescription(_ rule: LedgerRecurringRule?) -> String {
        switch rule ?? .daily(everyDays: 1) {
        case .daily(let everyDays):
            return cadenceText(.daily, count: everyDays)
        case .weekly(let everyWeeks, let isoWeekdays):
            let labels = Dictionary(uniqueKeysWithValues: weekdayOptions.map { ($0.isoDay, $0.label) })
            let days = isoWeekdays.sorted().compactMap { labels[$0] }.joined(separator: interface.usesEnglish ? ", " : ",")
            return cadenceText(.weekly, count: everyWeeks) + "(" + (days.isEmpty ? interface["未设置星期"] : days) + ")"
        case .monthly(let everyMonths, let monthDays, let includesLastDay):
            var days = monthDays.sorted().map { String($0) }
            if includesLastDay { days.append(interface["最后一天"]) }
            let details = days.isEmpty ? interface["未设置日期"] : days.joined(separator: interface.usesEnglish ? ", " : ",")
            return cadenceText(.monthly, count: everyMonths) + "(" + details + ")"
        }
    }

    private func countDescription(_ plan: ReplicaRecurringPlanSummary) -> String {
        plan.isUnlimited ? interface["不限次数"] : interface.format("剩余%@次", String(max(0, plan.remainingCount)))
    }

    private func endDateDescription(_ date: Date?, timeZoneIdentifier: String?) -> String? {
        date.map { interface.format("在 %@ 后结束", dateOnly($0, timeZoneIdentifier: timeZoneIdentifier)) }
    }

    private func isFinished(_ plan: ReplicaRecurringPlanSummary) -> Bool {
        plan.nextDate == nil || (!plan.isUnlimited && plan.remainingCount <= 0)
    }

    var body: some View {
        Group {
            if embedded {
                managerPage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(background)
                    .sheet(isPresented: Binding(get: { state.page != .manager }, set: { if !$0 { state.page = .manager; state.clearDraft() } })) {
                        standardPage
                    }
                    .alert(interface["提示"], isPresented: Binding(get: { state.page == .manager && state.notice != nil }, set: { if !$0 { state.notice = nil } })) {
                        Button(interface["好"]) { state.notice = nil }
                    } message: { Text(interface[state.notice ?? ""]) }
            } else { standardPage }
        }
            .confirmationDialog("如何恢复暂停的周期计划？", isPresented: Binding(
                get: { state.pendingResume != nil }, set: { if !$0 { state.pendingResume = nil } }
            ), titleVisibility: .visible, presenting: state.pendingResume) { plan in
                Button("补齐暂停期间到期账单") { state.notice = onResume(plan.id, .catchUp) }
                Button("从下一个未来到期日起续排") { state.notice = onResume(plan.id, .skipToNextFuture) }
                Button("取消", role: .cancel) {}
            } message: { _ in Text("跳过的期次计入次数上限，不生成流水。未授权账本需手动补记。") }
            .confirmationDialog(
                state.pendingOccurrence == nil ? interface["确定删除此周期？"] : interface["确认入账下一笔？"],
                isPresented: Binding(
                    get: { state.pendingOccurrence != nil || state.pendingDeleteID != nil },
                    set: { if !$0 { state.pendingOccurrence = nil; state.pendingDeleteID = nil } }
                ),
                titleVisibility: .visible
            ) {
                if state.pendingOccurrence != nil {
                    Button(interface["确认入账"], action: confirmOccurrence)
                        .disabled(state.isConfirmingOccurrence)
                    Button(interface["取消"], role: .cancel) { state.pendingOccurrence = nil }
                } else {
                    Button(interface["删除"], role: .destructive) { deleteConfirmed() }
                    Button(interface["取消"], role: .cancel) { state.pendingDeleteID = nil }
                }
            } message: {
                if let pending = state.pendingOccurrence {
                    Text(confirmationText(pending))
                } else {
                    Text(interface["仅删除周期计划；已经入账的账单会保留。"])
                }
            }
        .preference(key: ReplicaSettingsPresentationKey.self, value: embedded && (state.page != .manager || state.notice != nil || state.pendingDeleteID != nil || state.pendingOccurrence != nil))
    }

    private func confirmationText(_ pending: ReplicaRecurringPendingConfirmation) -> String {
        let details = interface.format("金额：%@；账户：%@；分类：%@；记账日期：%@；执行日期：%@。确认时将重新检查计划是否仍可入账。",
            pending.executionAmountText, pending.accountName, pending.categoryName,
            dateOnly(pending.planDate, timeZoneIdentifier: pending.timeZoneIdentifier),
            dateOnly(pending.actualDate, timeZoneIdentifier: pending.timeZoneIdentifier))
        let rate = pending.executionRate.map { interface["汇率"] + " " + $0 }
        return [details, rate, pending.extrasSummary].compactMap { $0 }.joined(separator: "\n")
    }

    private func historyText(_ occurrence: LedgerRecurringOccurrence) -> String {
        var text = occurrence.scheduledDayKey + " · 执行于 " + occurrence.postedAt.formatted()
        if let rate = occurrence.executionExchangeRate, let source = occurrence.rateSource {
            text += " · \(source.rawValue) \(rate)"
        }
        return text
    }

    private var standardPage: some View {
        page
            .frame(width: 616, height: 616)
            .background(background)
            .overlay { overlays }
            .alert(interface["提示"], isPresented: Binding(
                get: { state.notice != nil },
                set: { if !$0 { state.notice = nil } }
            )) {
                Button(interface["好"]) { state.notice = nil }
            } message: {
                Text(interface[state.notice ?? ""])
            }
            .onChange(of: store.activeBookID) { _ in state.resetForBookChange() }
            .onExitCommand(perform: handleEscape)
            .background {
                ReplicaModalEscapeGuard(active: !overlayIsOpen && state.pendingDeleteID == nil && state.pendingOccurrence == nil && state.notice == nil && !state.isConfirmingOccurrence) {
                    handleEscape()
                }
            }
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .manager:
            managerPage
        case .form:
            formPage
        case .tagManagement:
            ReplicaTagManager(
                store: store, close: { state.page = .form },
                rootBackTitle: state.editingID == nil ? interface["新增周期入账"] : interface["修改周期入账"],
                defaultGroupTitle: "默认分组"
            )
            .frame(width: 616, height: 616)
        case .amount(let role):
            amountPage(role)
        }
    }

    private var managerPage: some View {
        VStack(spacing: 0) {
            header(title: interface["周期入账"], closeAction: close, hideForSettings: embedded) {
                Button { beginCreate() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(activeBookID == nil)
                .accessibilityLabel(interface["添加周期入账"])
            }

            if embedded { deviceExecutionBoundary }

            if currentPlans.isEmpty {
                VStack(spacing: 8) {
                    Text(activeBookID == nil ? interface["请先选择账本"] : interface["暂无周期入账"])
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(activeBookID == nil ? interface["选择账本后可管理周期方案。"] : interface["添加周期方案后，可在此暂停、继续、修改或删除。"])
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(currentPlans) { plan in
                            planRow(plan)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 9)
                    .padding(.bottom, 8)
                }
            }

            if !embedded { deviceExecutionBoundary }
        }
    }

    private var deviceExecutionBoundary: some View {
        let bookID = activeBookID
        let isEnabled = bookID.map(store.automaticallyExecutingRecurringBooks.contains) ?? false
        let binding = Binding(get: { isEnabled }, set: { enabled in
            guard let bookID else { return }
            state.notice = store.setAutomaticRecurringExecution(enabled, bookID: bookID)
        })
        return VStack(spacing: 5) {
            Toggle(interface["在此设备执行周期记账"], isOn: binding)
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(bookID == nil || LedgerBackupRestore.isRestoredCopy(store.fileURL))
                .help(interface["仅为当前账本启用。"])
            Text(interface["应用在前台时，自动补齐所有已授权账本的到期账单，按计划日期记账。未授权时可手动入账。"])
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let error = store.recurringExecutionMessage {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.orange)
                    if store.recurringLimitReached {
                        Button("继续补记") {
                            Task { await store.runForegroundRecurringPlans(now: ReplicaPreviewClock.now, continuing: true) { NSApp.isActive } }
                        }
                    }
                }
                if !store.recurringFailures.isEmpty {
                    DisclosureGroup("查看失败明细") {
                        ForEach(store.recurringFailures, id: \.planID) { failure in
                            Text(store.recurringFailureDetail(failure)).font(.caption)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(card)
        .accessibilityElement(children: .contain)
    }

    private func planRow(_ plan: ReplicaRecurringPlanSummary) -> some View {
        let category = planCategoryName(plan)
        let account = planAccountName(plan)
        let ruleText = ruleDescription(plan.rule)
        let countText = countDescription(plan)
        let endText = endDateDescription(plan.endDate, timeZoneIdentifier: plan.timeZoneIdentifier)
        let nextText: String
        if isFinished(plan) {
            nextText = interface["已完成"]
        } else if plan.isPaused {
            nextText = interface["已暂停"]
        } else if let nextDate = plan.nextDate {
            nextText = interface.format("下一次计划日期：%@", dateOnly(nextDate, timeZoneIdentifier: plan.timeZoneIdentifier))
        } else {
            nextText = interface["等待下一次计划日期"]
        }
        let categoryLabel = plan.kind == .transfer ? account : interface.format(plan.kind == .income ? "收入-%@" : "支出-%@", category)
        let displayedAmount = recurringAmount(plan.amountMinor, foreign: plan.foreignAmount, includesBase: false)
        let accessibilityAmount = recurringAmount(plan.amountMinor, foreign: plan.foreignAmount, includesBase: true)
        let accessibilityText = ([categoryLabel, ruleText, countText] + (endText.map { [$0] } ?? []) + [nextText, plan.name, accessibilityAmount]).joined(separator: interface.usesEnglish ? ", " : "，")
        let canConfirm = isOccurrenceDue(plan)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(categoryLabel)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(displayedAmount)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
            }
            Text(([ruleText, countText] + (endText.map { [$0] } ?? []) + [nextText]).joined(separator: " · "))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(plan.kind == .transfer ? plan.name : "\(plan.name) · \(account)")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let source = store.currentRecurringPlans.first(where: { $0.id == plan.id }), source.consumedCount > 0 {
                DisclosureGroup("执行记录") {
                    ForEach(source.occurrences.reversed()) { occurrence in
                        Text(historyText(occurrence))
                    }
                    ForEach(source.skippedPeriods ?? [], id: \.firstDueAt) { period in
                        Text(dateOnly(period.firstDueAt, timeZoneIdentifier: source.timeZoneIdentifier)
                            + " 至 " + dateOnly(period.lastDueAt, timeZoneIdentifier: source.timeZoneIdentifier)
                            + " · 跳过 \(period.skippedCount) 期")
                    }
                }.font(.caption)
            }
            if canConfirm {
                Button(interface["确认入账下一笔"]) { beginOccurrenceConfirmation(plan) }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.blue)
                    .buttonStyle(.plain)
                    .disabled(state.isConfirmingOccurrence)
                    .accessibilityLabel(interface.format("确认入账下一笔，金额%@，账户%@，分类%@，计划日期%@",
                        accessibilityAmount, account, category,
                        plan.nextDate.map { dateOnly($0, timeZoneIdentifier: plan.timeZoneIdentifier) } ?? interface["未知"]))
            } else if !isFinished(plan), !plan.isPaused, plan.nextDate != nil {
                Text(interface["到计划日期后可手动确认"])
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card, in: RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityText)
        .contextMenu {
            if plan.isPaused {
                Button(interface["继续执行"]) {
                    guard let current = store.currentRecurringPlans.first(where: { $0.id == plan.id }) else { return }
                    if LedgerRecurringDomain.hasDueDate(current, now: ReplicaPreviewClock.now) {
                        state.pendingResume = current
                    } else {
                        state.notice = onResume(plan.id, .catchUp)
                    }
                }
                    .disabled(isFinished(plan))
            } else {
                Button(interface["暂停执行"]) { runAction(onPause, id: plan.id, success: interface["周期已暂停。"]) }
                    .disabled(isFinished(plan))
            }
            Button(interface["编辑"]) { beginEdit(plan) }
                .disabled(plan.consumedCount > 0)
                .help(plan.consumedCount > 0 ? interface["已有入账或跳期记录的计划暂不可编辑。"] : interface["编辑周期方案"])
            Button(interface["删除"], role: .destructive) { state.pendingDeleteID = plan.id }
        }
    }

    private var formPage: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    formRow(interface["周期名称"], value: state.name.isEmpty ? interface["点此设置"] : state.name) {
                        openInput(.name, state.name)
                    }
                    sectionTitle(interface["账单信息"])
                    formRow(interface["账单类型"], value: interface[state.kind.ledgerEntryKind.title]) {
                        state.showsKindOptions = true
                    }
                    .popover(isPresented: $state.showsKindOptions, arrowEdge: .trailing) {
                        ReplicaRecurringChoicePopover(title: interface["账单类型"],
                            choices: LedgerRecurringEntryKind.allCases.map { $0.ledgerEntryKind.title },
                            close: { state.showsKindOptions = false },
                            choose: { choice in
                                state.showsKindOptions = false
                                if let kind = LedgerRecurringEntryKind.allCases.first(where: { $0.ledgerEntryKind.title == choice }) {
                                    state.selectKind(kind)
                                }
                            })
                    }
                    .padding(.bottom, 8)
                    formCard {
                        formRow(interface["关联账本"], value: targetBook?.name ?? interface["点此选择"], drawsCard: false) {
                            state.showsBookPicker = true
                        }
                        if state.kind != .transfer {
                            separator
                            formRow(interface["分类"], value: categoryName(state.categoryID), drawsCard: false, action: { state.showsCategoryPicker = true })
                        }
                    }
                    .padding(.bottom, 8)
                    formCard {
                        if state.kind == .transfer {
                            accountRow(.source)
                            separator
                            accountRow(.destination)
                        } else {
                            accountRow(.ordinary)
                        }
                        separator
                        formRow(interface["账单金额"], value: amountDisplay, drawsCard: false) {
                            if state.kind == .transfer || selectedCurrency == "CNY" { state.page = .amount(.principal) }
                            else { state.pendingCurrency = selectedCurrency }
                        }
                        separator
                        formRow(interface["账单币种"], value: currencyDisplay, drawsCard: false) { state.showsCurrencyPicker = true }
                    }
                    .padding(.bottom, 8)
                    formCard {
                        formRow(interface["账单备注"], value: state.note.isEmpty ? interface["点此填写"] : state.note, drawsCard: false, action: { state.showsRemark = true })
                        if state.kind == .expense && !usesNativeForeignAccount {
                            separator
                            metadataSwitchRow(interface["是否报销"], isOn: $state.isReimbursable)
                        }
                        if state.kind != .transfer {
                            separator
                            metadataSwitchRow(interface["不计收支"], isOn: $state.excludeFromIncomeExpense)
                        }
                        if state.kind == .expense {
                            separator
                            metadataSwitchRow(interface["不计预算"], isOn: $state.excludeFromBudget)
                        }
                    }
                    .padding(.bottom, 8)
                    if state.kind == .transfer {
                        transferAdjustmentCard(.fee, accountRole: .fee)
                        transferAdjustmentCard(.discount, accountRole: .discount)
                    }
                    formRow(interface["标签"], value: selectedTagNames, action: { state.showsTagPicker = true })

                    sectionTitle(interface["执行条件"])
                    formCard {
                        formRow(interface["开始时间"], subtitle: interface["从此时间开始执行（包含当天）"], value: dateOnly(state.startDate, timeZoneIdentifier: state.timeZoneIdentifier), drawsCard: false, action: { state.showsDatePicker = true })
                        ruleSeparator
                        endDateRow
                        ruleSeparator
                        executionCountRow
                    }

                    sectionTitle(interface["重复"])
                    recurrenceCard

                    if let error = state.validationMessage {
                        Text(interface[error])
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top, 52.5)
                .padding(.bottom, 20)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: ReplicaRecurringFormScrolledKey.self,
                            value: geometry.frame(in: .named("recurring-form-scroll")).minY < -0.5)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .modifier(ReplicaRecurringFormScrollObserver { state.formHasScrolled = $0 })

            formHeader
                .background {
                    if state.formHasScrolled {
                        Rectangle().fill(.ultraThinMaterial)
                            .overlay(colorScheme == .dark
                                ? Color(.sRGB, white: 33.0 / 255, opacity: 0.90)
                                : background.opacity(0.35))
                    } else {
                        background
                    }
                }
                .overlay(alignment: .bottom) {
                    if state.formHasScrolled {
                        Rectangle().fill(colorScheme == .dark
                            ? Color(.sRGB, white: 54.0 / 255, opacity: 1) : Color.primary.opacity(0.12))
                            .frame(height: 0.5)
                            .allowsHitTesting(false)
                    }
                }
        }
        .coordinateSpace(name: "recurring-form-scroll")
        .onDisappear { state.formHasScrolled = false }
    }

    private var recurrenceCard: some View {
        VStack(spacing: 0) {
            recurrenceOption(.daily, interval: $state.dailyInterval) { EmptyView() }
            ruleSeparator
            recurrenceOption(.weekly, interval: $state.weeklyInterval) { weekdayChips }
            ruleSeparator
            recurrenceOption(.monthly, interval: $state.monthlyInterval) { monthdayChips }
        }
        .background(card, in: RoundedRectangle(cornerRadius: 20))
    }

    private func recurrenceOption<Detail: View>(_ cadence: ReplicaRecurringCadence, interval: Binding<Int>, @ViewBuilder detail: () -> Detail) -> some View {
        let selected = state.cadence == cadence
        return VStack(spacing: 0) {
            HStack(spacing: 4.5) {
                Button { state.cadence = cadence; state.validationMessage = nil } label: {
                    HStack(spacing: 8) {
                        recurrenceIndicator(selected)
                        Text(interface["每"]).font(.system(size: 13))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { openIntervalPicker(cadence) } label: {
                    HStack(spacing: 4) {
                        Text("\(interval.wrappedValue)")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 3)
                            .frame(minWidth: 17)
                            .frame(height: 14)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.09),
                                        in: RoundedRectangle(cornerRadius: 4))
                        Text(cadenceUnit(cadence, count: interval.wrappedValue)).font(.system(size: 13))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(interface.format("设置每%@间隔，当前%@", cadenceUnit(cadence, count: 1), String(interval.wrappedValue)))
                Spacer()
                Button { openIntervalPicker(cadence) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.35))
                        .frame(width: 24, height: 32)
                        .contentShape(Rectangle())
                        .offset(x: 7.5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(interface.format("选择每%@间隔", cadenceUnit(cadence, count: 1)))
            }
            .padding(.horizontal, 11)
            .frame(height: 40.5)
            if cadence != .daily {
                detail()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, cadence == .monthly ? 28 : 34)
                    .padding(.trailing, cadence == .monthly ? 5 : 15)
                    .padding(.bottom, cadence == .weekly ? 14 : 12.5)
                    .offset(y: cadence == .weekly ? 3 : 0)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(cadenceText(cadence, count: interval.wrappedValue))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var ruleSeparator: some View {
        separator.padding(.leading, 15)
    }

    private var recurrenceSelection: Color {
        colorScheme == .dark ? Color(.sRGB, red: 0.08, green: 0.43, blue: 0.96, opacity: 1) : .blue
    }

    private func recurrenceIndicator(_ selected: Bool) -> some View {
        ZStack {
            if selected {
                Circle().fill(recurrenceSelection)
                Image(systemName: "checkmark").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white)
            } else {
                Circle().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.64 : 0.35), lineWidth: 1)
            }
        }.frame(width: 17, height: 17)
    }

    private var weekdayChips: some View {
        HStack(spacing: 11) {
            ForEach(0..<weekdayOptions.count, id: \.self) { index in
                let option = weekdayOptions[index]
                let isSelected = state.cadence == .weekly && state.selectedWeekdays.contains(option.isoDay)
                Button {
                    if state.cadence != .weekly {
                        state.cadence = .weekly
                        state.selectedWeekdays.insert(option.isoDay)
                    } else if state.selectedWeekdays.contains(option.isoDay) {
                        state.selectedWeekdays.remove(option.isoDay)
                    } else {
                        state.selectedWeekdays.insert(option.isoDay)
                    }
                    state.validationMessage = nil
                } label: {
                    Text(option.label)
                        .font(.system(size: 12))
                        .frame(width: interface.usesEnglish ? 31 : 22, height: 22)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(isSelected ? recurrenceSelection : Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.accessibilityLabel)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityHint(state.cadence == .weekly ? interface["切换此星期"] : interface["自动切换到每周并选择此星期"])
            }
        }
    }

    private var weekdayOptions: [(label: String, isoDay: Int, accessibilityLabel: String)] {
        if interface.usesEnglish {
            return [("Sun", 7, "Sunday"), ("Mon", 1, "Monday"), ("Tue", 2, "Tuesday"),
                    ("Wed", 3, "Wednesday"), ("Thu", 4, "Thursday"), ("Fri", 5, "Friday"), ("Sat", 6, "Saturday")]
        }
        return [("日", 7, "星期日"), ("一", 1, "星期一"), ("二", 2, "星期二"),
                ("三", 3, "星期三"), ("四", 4, "星期四"), ("五", 5, "星期五"), ("六", 6, "星期六")]
    }

    private var monthdayChips: some View {
        VStack(spacing: 5) {
            monthdayRow(Array(1...16))
            monthdayRow(Array(17...31))
            let lastDayIsSelected = state.cadence == .monthly && state.includesLastDay
            Button {
                if state.cadence != .monthly {
                    state.cadence = .monthly
                    state.includesLastDay = true
                } else {
                    state.includesLastDay.toggle()
                }
                state.validationMessage = nil
            } label: {
                Text(interface["最后一天"])
                    .font(.system(size: 12))
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .foregroundStyle(lastDayIsSelected ? Color.white : Color.primary)
                    .background(lastDayIsSelected ? recurrenceSelection : Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(lastDayIsSelected ? .isSelected : [])
            .accessibilityHint(state.cadence == .monthly ? interface["切换最后一天"] : interface["自动切换到每月并选择最后一天"])
            .padding(.leading, 6.5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func monthdayRow(_ values: [Int]) -> some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                let isSelected = state.cadence == .monthly && state.selectedMonthDays.contains(value)
                Button {
                    if state.cadence != .monthly {
                        state.cadence = .monthly
                        state.selectedMonthDays.insert(value)
                    } else if state.selectedMonthDays.contains(value) {
                        state.selectedMonthDays.remove(value)
                    } else {
                        state.selectedMonthDays.insert(value)
                    }
                    state.validationMessage = nil
                } label: {
                    Text("\(value)")
                        .font(.system(size: 12))
                        .frame(width: interface.usesEnglish ? 31 : 22, height: 22)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(isSelected ? recurrenceSelection : Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(interface.format("每月%@日", String(value)))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityHint(state.cadence == .monthly ? interface["切换此日期"] : interface["自动切换到每月并选择此日期"])
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func accountRow(_ role: ReplicaRecurringAccountRole) -> some View {
        formRow(interface[role.title(for: state.kind)], value: accountName(state.accountIDs[role]), drawsCard: false) {
            state.accountPicker = role
        }
    }

    private func transferAdjustmentCard(_ role: ReplicaRecurringAmountRole, accountRole: ReplicaRecurringAccountRole) -> some View {
        formCard {
            formRow(interface[role.title], value: state.amounts[role].map(enteredAmountText) ??
                interface[role == .discount ? "点此设置" : "点此填写"], drawsCard: false) {
                state.page = .amount(role)
            }
            separator
            accountRow(accountRole)
        }
        .padding(.bottom, 8)
    }

    private func amountPage(_ role: ReplicaRecurringAmountRole) -> some View {
        ZStack {
            background
            ReplicaAmountPanel(
                title: role.title,
                initialText: state.amounts[role].map(Money.inputString) ?? "",
                initialAccountID: nil,
                accounts: [],
                accountTitle: "",
                accent: Color(red: 1, green: 0.75, blue: 0.08),
                heading: state.kind == .transfer ? "请输入金额" : role.title,
                requiresAccount: false,
                currencyCode: selectedCurrency,
                close: { state.page = .form },
                confirm: { value, _ in
                    guard let amount = Money.parseMinorUnits(value), amount > 0 || role != .principal else {
                        return interface[selectedCurrency != "CNY"
                            ? "请输入大于零的有效金额。" : "请输入大于零的人民币金额。"]
                    }
                    if role == .principal, state.foreignAmount?.originalMinor != amount { state.foreignAmount = nil }
                    state.amounts[role] = amount > 0 ? amount : nil
                    if amount == 0 {
                        state.accountIDs[role == .fee ? .fee : .discount] = nil
                    }
                    state.validationMessage = nil
                    state.page = .form
                    return nil
                }
            )
        }
        .frame(width: 616, height: 616)
    }

    private func enteredAmountText(_ minor: Int64) -> String {
        "\(minor / 100)." + String(format: "%02lld", minor % 100)
    }

    private var executionCountRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(interface["执行次数"]).font(.system(size: 14))
                Text(interface["该周期剩余执行的次数"])
                    .font(.system(size: 10))
                    .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.55))
            }
            Spacer(minLength: 8)
            Button { state.showsCountOptions = true } label: {
                HStack(spacing: 5) {
                    Text(countSelectionLabel)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .medium))
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.44 : 0.72))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(interface["执行次数"] + (interface.usesEnglish ? ", " : "，") + countSelectionLabel)
            .help(interface["可选择不限制次数或填写限制次数。"])
            .popover(isPresented: $state.showsCountOptions, arrowEdge: .trailing) {
                ReplicaRecurringChoicePopover(
                    title: interface["执行次数"],
                    choices: ["不限制", "填写限制次数"],
                    close: { state.showsCountOptions = false },
                    choose: { choice in
                        state.showsCountOptions = false
                        if choice == "不限制" {
                            state.isUnlimited = true
                            state.totalCountText = ""
                            state.validationMessage = nil
                        } else {
                            state.isUnlimited = false
                            openInput(.totalCount, state.totalCountText)
                        }
                    }
                )
            }
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 49.75, alignment: .leading)
        .help(interface["可选择不限制次数或填写限制次数。"])
    }

    private var countSelectionLabel: String {
        if state.isUnlimited { return interface["不限制"] }
        return state.totalCountText.isEmpty ? interface["填写限制次数"] : interface.format("%@次", state.totalCountText)
    }

    private var endDateRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(interface["结束时间"]).font(.system(size: 14))
                Text(interface["可选择具体结束时间"])
                    .font(.system(size: 10))
                    .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.55))
            }
            Spacer(minLength: 8)
            Button { state.showsEndDateOptions = true } label: {
                HStack(spacing: 5) {
                    Text(state.endDate.map { dateOnly($0, timeZoneIdentifier: state.timeZoneIdentifier) } ?? interface["永不结束"])
                        .lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.44 : 0.72))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(interface["结束时间"] + (interface.usesEnglish ? ", " : "，") + (state.endDate.map { dateOnly($0, timeZoneIdentifier: state.timeZoneIdentifier) } ?? interface["永不结束"]))
            .popover(isPresented: $state.showsEndDateOptions, arrowEdge: .trailing) {
                ReplicaRecurringChoicePopover(
                    title: interface["结束时间"],
                    choices: ["永不结束", "选择具体时间"],
                    close: { state.showsEndDateOptions = false },
                    choose: { choice in
                        state.showsEndDateOptions = false
                        if choice == "永不结束" {
                            state.endDate = nil
                            state.validationMessage = nil
                        } else {
                            state.pendingEndDate = state.endDate ?? state.startDate
                            state.showsEndDatePicker = true
                        }
                    }
                )
            }
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 49.75, alignment: .leading)
    }

    private var formHeader: some View {
        ZStack {
            HStack {
                Button { state.page = .manager; state.clearDraft() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .regular))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(formCloseFillOpacity), in: Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(interface["取消周期方案"])
                Spacer()
                ReplicaSaveDisc(label: state.editingID == nil ? interface["保存周期方案"] : interface["保存周期修改"],
                    tint: colorScheme == .dark ? recurringBlue : nil,
                    action: commit)
            }
            Text(state.editingID == nil ? interface["新增周期入账"] : interface["修改周期入账"])
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .offset(y: -1)
        .frame(height: 50)
    }

    private var formCloseFillOpacity: Double {
        if colorScheme == .dark { return state.formHasScrolled ? 0 : 0.06 }
        return 0.025
    }

    private func header<Right: View>(title: String, closeAction: @escaping () -> Void, hideForSettings: Bool = false, @ViewBuilder right: () -> Right) -> some View {
        ZStack {
            HStack {
            if hideForSettings { Color.clear.frame(width: 34, height: 34) } else {
                Button(action: closeAction) {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .regular))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(interface["关闭周期入账"])
                .opacity(hideForSettings ? 0 : 1).allowsHitTesting(!hideForSettings).accessibilityHidden(hideForSettings)
            }
                Spacer()
                right()
            }
            Text(hideForSettings ? "" : title).font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .frame(height: 50)
        .preference(key: ReplicaSettingsHeaderTitleKey.self, value: hideForSettings ? title : "")
    }

    @ViewBuilder private func formRow(_ title: String, subtitle: String? = nil, value: String, supported: Bool = true, drawsCard: Bool = true, help: String? = nil, action: (() -> Void)? = nil) -> some View {
        let row = HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.55))
                }
            }
            Spacer(minLength: 8)
            if action != nil {
                HStack(spacing: 5) {
                    Text(value).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.44 : 0.72))
                .frame(maxWidth: 275, alignment: .trailing)
            } else {
                Text(value)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.44 : (supported ? 0.5 : 0.38)))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: subtitle == nil ? 42 : 49.75, alignment: .leading)
        .contentShape(Rectangle())
        .background {
            if drawsCard { RoundedRectangle(cornerRadius: subtitle == nil ? 20 : 22).fill(card) }
        }

        if let action {
            Button(action: action) { row }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title)，\(value)")
                .accessibilityHint(subtitle ?? "")
                .help(help ?? "")
        } else {
            row.help(help ?? "")
        }
    }

    private var selectedTagNames: String {
        let names = eligibleTags.filter { state.tagIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? interface["点此选择"] : names.map { "#" + $0 }.joined(separator: "、")
    }

    private func metadataSwitchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: 14))
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(RecordSettingsSwitch(onColor: Color(red: 92.0 / 255, green: 184.0 / 255, blue: 1), thumbWidth: 28, thumbHeight: 20, offColor: colorScheme == .dark ? Color(white: 141.0 / 255) : nil))
                .offset(x: 1)

        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
    }

    private func formCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(card, in: RoundedRectangle(cornerRadius: 20))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.55))
            .padding(.leading, 1)
            .padding(.top, 12)
            .padding(.bottom, 6)
    }

    private var separator: some View {
        // Give the stroke a full point without changing the measured row spacing.
        Rectangle()
            .fill(colorScheme == .dark ? Color(.sRGB, white: 38.0 / 255, opacity: 1) : Color.primary.opacity(0.04))
            .frame(height: 1)
            .frame(height: 0.5)
    }

    @ViewBuilder private var overlays: some View {
        if state.showsBookPicker {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.showsBookPicker = false }
                ReplicaBookPanel(books: eligibleBooks, title: interface["我的账本"],
                    close: { state.showsBookPicker = false },
                    select: { id in
                        if id != state.bookID {
                            state.bookID = id
                            state.accountIDs.removeAll()
                            state.categoryID = nil
                            if state.kind == .transfer { state.foreignAmount = nil }
                            let availableTags = store.tags(in: id).filter { $0.isArchived != true }
                            state.tagIDs.formIntersection(availableTags.map(\.id))
                            state.validationMessage = nil
                        }
                        state.showsBookPicker = false
                        return nil
                    })
            }
        } else if state.showsCurrencyPicker {
            ZStack {
                Color.black.opacity(0.32)
                ReplicaCurrencyPanel(selectedCode: selectedCurrency, showsSelection: state.currencyCode != nil, rate: { code in
                    let rate = draftCurrencyRate(code)
                    return rate.isEmpty ? "—" : rate
                }, close: { state.showsCurrencyPicker = false }, select: { code in
                    state.showsCurrencyPicker = false
                    if state.currencyCode != code {
                        state.currencyCode = code
                        state.foreignAmount = nil
                        clearIncompatibleAccount()
                    }
                })
            }
        } else if let code = state.pendingCurrency {
            ZStack {
                Color.black.opacity(0.32)
                let previous = state.foreignAmount?.currencyCode == code ? state.foreignAmount : nil
                ReplicaExchangePanel(code: code, amount: state.nominalAmountMinor.map(Money.inputString) ?? "",
                    rate: previous?.exchangeRate ?? draftCurrencyRate(code),
                    close: { state.pendingCurrency = nil }, confirm: { amount, rate in
                        guard let original = Money.parseMinorUnits(amount),
                              let base = LedgerCurrency.convert(original, rate: rate), base > 0 else {
                            return interface["请输入有效金额和汇率。"]
                        }
                        state.nominalAmountMinor = original
                        state.foreignAmount = LedgerRecurringForeignAmount(currencyCode: code, originalMinor: original, exchangeRate: rate)
                        state.pendingCurrency = nil
                        clearIncompatibleAccount()
                        return nil
                    })
            }
        } else if let role = state.accountPicker {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.accountPicker = nil }
                ReplicaRecurringAccountPicker(
                    accounts: eligibleAccounts.filter {
                        if role == .source { return $0.id != state.accountIDs[.destination] }
                        if role == .destination { return $0.id != state.accountIDs[.source] }
                        return true
                    },
                    selectedID: state.accountIDs[role],
                    showsClear: state.kind == .transfer,
                    balanceMinor: { id in targetBook.flatMap {
                        store.recurringAccountBalance(for: id, in: $0.id, currencyCode: state.currencyCode)
                    } },
                    close: { state.accountPicker = nil },
                    select: { id in
                        state.accountIDs[role] = id
                        if usesNativeForeignAccount { state.isReimbursable = false }
                        state.accountPicker = nil
                    }
                )
            }
        } else if state.showsCategoryPicker {
            ZStack {
                Color.black.opacity(0.32).frame(width: 616, height: 616)
                ReplicaRecurringCategoryPicker(
                    categories: eligibleCategories,
                    selectedID: state.categoryID,
                    close: { state.showsCategoryPicker = false },
                    select: { id in state.categoryID = id; state.showsCategoryPicker = false }
                )
            }
        } else if state.showsDatePicker {
            ZStack {
                Color.black.opacity(0.32).frame(width: 616, height: 616)
                ReplicaDatePanel(
                    date: Binding(get: { state.startDate }, set: { state.startDate = preservingTime(of: state.startDate, on: $0) }),
                    close: { state.showsDatePicker = false },
                    confirm: { state.showsDatePicker = false },
                    title: interface["选择时间"],
                    calendar: cycleCalendar
                )
            }
        } else if state.showsEndDatePicker {
            ZStack {
                Color.black.opacity(0.32).frame(width: 616, height: 616)
                ReplicaDatePanel(
                    date: Binding(get: { state.pendingEndDate }, set: { state.pendingEndDate = preservingTime(of: state.pendingEndDate, on: $0) }),
                    close: { state.showsEndDatePicker = false },
                    confirm: {
                        state.endDate = state.pendingEndDate
                        state.validationMessage = nil
                        state.showsEndDatePicker = false
                    },
                    title: interface["选择时间"],
                    calendar: cycleCalendar
                )
            }
        } else if state.showsIntervalPicker {
            ZStack {
                Color.black.opacity(0.32).frame(width: 616, height: 616)
                ReplicaRecurringIntervalPanel(
                    value: $state.pendingInterval,
                    unitIndex: $state.pendingCadenceIndex,
                    close: { state.showsIntervalPicker = false },
                    confirm: confirmIntervalPicker
                )
            }
        } else if state.showsTagPicker {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.showsTagPicker = false }
                ReplicaTagPanel(
                    store: store, selectedIDs: state.tagIDs,
                    allowsTagCreation: editingOriginalBook, allowsTagManagement: editingOriginalBook,
                    selectsCreatedTag: false, alwaysShowsGroupHeaders: true,
                    selectionBookID: targetBook?.id,
                    close: { state.showsTagPicker = false },
                    manage: {
                        state.showsTagPicker = false
                        state.page = .tagManagement
                    },
                    confirm: { selected in
                        let retainsOriginalTags = state.editingID.flatMap { editingID in
                            currentPlans.first(where: { $0.id == editingID }).map { Set($0.tagIDs ?? []) == selected }
                        } ?? false
                        guard selected.allSatisfy({ id in
                            eligibleTags.contains { $0.id == id && (retainsOriginalTags || $0.isArchived != true) }
                        }) else { return interface["所选标签已失效，请取消后重新选择。"] }
                        state.tagIDs = selected
                        state.validationMessage = nil
                        state.showsTagPicker = false
                        return nil
                    }
                )
            }
        } else if state.showsRemark {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.showsRemark = false }
                ReplicaRemarkPanel(title: interface["账单备注"], text: state.note, close: { state.showsRemark = false }) { value in
                    state.note = value
                    state.showsRemark = false
                    return nil
                }
            }
        } else if let inputKind = state.inputKind {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.closeInput() }
                ReplicaRecurringTextInputPanel(
                    kind: inputKind,
                    text: $state.inputText,
                    close: { state.closeInput() },
                    confirm: confirmInput
                )
            }
        }
    }

    private var amountDisplay: String {
        guard let amount = state.nominalAmountMinor, amount > 0 else { return interface["点此填写"] }
        return enteredAmountText(amount)
    }

    private func recurringAmount(_ amount: Int64, foreign: LedgerRecurringForeignAmount?, includesBase: Bool) -> String {
        guard let foreign else { return moneyDisplay.amount(amount) }
        let original = moneyDisplay.currency(foreign.originalMinor, code: foreign.currencyCode)
        return includesBase ? original + " ≈ " + moneyDisplay.amount(amount) : original
    }

    private func clearIncompatibleAccount() {
        if let accountID = state.accountID, !eligibleAccounts.contains(where: { $0.id == accountID }) {
            state.accountID = nil
        }
        state.validationMessage = nil
    }

    private func beginCreate() {
        guard let activeBookID else { state.notice = interface["请先选择账本。"]; return }
        guard !eligibleBooks.isEmpty else { state.notice = interface["当前仅支持在人民币账本中创建周期方案。"]; return }
        state.beginCreate(date: ReplicaPreviewClock.now, originatingBookID: activeBookID,
            initialBookID: eligibleBooks.first { $0.id == activeBookID }?.id)
    }

    private func beginEdit(_ plan: ReplicaRecurringPlanSummary) {
        guard plan.consumedCount == 0 else {
            state.notice = interface["已有入账或跳期记录的计划暂不可编辑。"]
            return
        }
        state.beginEdit(plan)
    }

    private func commit() {
        guard let origin = state.originatingBookID, origin == activeBookID,
              let selectedBook = targetBook else { showValidationFailure(interface["请先选择账本。"]); return }
        let name = state.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { showValidationFailure(interface["请输入周期名称。"]); return }
        guard let nominal = state.nominalAmountMinor, nominal > 0 else { showValidationFailure(interface["请输入大于零的有效金额。"]); return }
        let amount: Int64
        if selectedCurrency == "CNY" {
            amount = nominal
        } else {
            guard let foreign = state.foreignAmount, foreign.currencyCode == selectedCurrency, foreign.originalMinor == nominal,
                  let base = LedgerCurrency.convert(nominal, rate: foreign.exchangeRate), base > 0 else {
                state.pendingCurrency = selectedCurrency
                return
            }
            amount = base
        }
        let transfer: LedgerRecurringTransfer?
        if state.kind == .transfer {
            let source = state.accountIDs[.source]
            let destination = state.accountIDs[.destination]
            guard source != nil || destination != nil else {
                showValidationFailure(interface["转出和转入不能同时为外部账户。"])
                return
            }
            let fee = state.amounts[.fee] ?? 0
            let discount = state.amounts[.discount] ?? 0
            transfer = LedgerRecurringTransfer(fromAccountID: source, toAccountID: destination,
                feeMinor: fee, feeAccountID: fee > 0 ? state.accountIDs[.fee] : nil,
                discountMinor: discount, discountAccountID: discount > 0 ? state.accountIDs[.discount] : nil)
        } else {
            guard let accountID = state.accountID, eligibleAccounts.contains(where: { $0.id == accountID }) else {
                let message = selectedCurrency == "CNY"
                    ? "请选择关联账本可用的人民币普通账户。" : "请选择人民币账户或与账单同币种的账户。"
                showValidationFailure(interface[message])
                return
            }
            guard let categoryID = state.categoryID, eligibleCategories.contains(where: { $0.id == categoryID }) else {
                let message = state.kind == .income ? "请选择当前账本可用的一级收入分类。" : "请选择当前账本可用的一级支出分类。"
                showValidationFailure(interface[message])
                return
            }
            transfer = nil
        }
        let count: Int
        if state.isUnlimited {
            count = 0
        } else {
            guard let finiteCount = Int(state.totalCountText), (1...10_000).contains(finiteCount) else {
                showValidationFailure(interface["请输入 1 至 10000 次的执行次数，或选择“不限制”。"])
                return
            }
            count = finiteCount
        }
        guard (1...365).contains(state.currentInterval) else { showValidationFailure(interface["间隔需在 1 至 365 之间。"]); return }
        if state.cadence == .weekly, state.selectedWeekdays.isEmpty {
            showValidationFailure(interface["每周规则至少选择一天。"])
            return
        }
        if state.cadence == .monthly, state.selectedMonthDays.isEmpty && !state.includesLastDay {
            showValidationFailure(interface["每月规则至少选择一个日期或“最后一天”。"])
            return
        }
        if let endDate = state.endDate,
           cycleCalendar.startOfDay(for: endDate) < cycleCalendar.startOfDay(for: state.startDate) {
            showValidationFailure(interface["结束时间不能早于开始时间。"])
            return
        }

        let retainsOriginalTags = state.editingID.flatMap { editingID in
            currentPlans.first(where: { $0.id == editingID }).map { Set($0.tagIDs ?? []) == state.tagIDs }
        } ?? false
        guard state.tagIDs.allSatisfy({ id in
            eligibleTags.contains { $0.id == id && (retainsOriginalTags || $0.isArchived != true) }
        }) else { showValidationFailure(interface["所选标签已失效，请重新选择当前账本中的可用标签。"]); return }

        let draft = ReplicaRecurringDraft(
            originatingBookID: origin,
            bookID: selectedBook.id,
            name: name,
            kind: state.kind,
            amountMinor: amount,
            accountID: state.accountID,
            categoryID: state.categoryID,
            note: state.note,
            startDate: state.startDate,
            totalCount: count,
            rule: state.selectedRule,
            isUnlimited: state.isUnlimited,
            endDate: state.endDate,
            timeZoneIdentifier: state.timeZoneIdentifier,
            isReimbursable: state.isReimbursable ? true : nil,
            excludeFromIncomeExpense: state.excludeFromIncomeExpense ? true : nil,
            excludeFromBudget: state.excludeFromBudget ? true : nil,
            tagIDs: state.tagIDs.isEmpty ? nil : state.tagIDs.sorted { $0.uuidString < $1.uuidString },
            foreignAmount: state.foreignAmount, transfer: transfer
        )
        let error = state.editingID.map { onUpdate($0, draft) } ?? onCreate(draft)
        if let error {
            showValidationFailure(error)
            return
        }
        state.page = .manager
        state.clearDraft()
        state.notice = selectedBook.id == origin
            ? interface["周期方案已保存。"] : interface.format("周期方案已保存到%@。", selectedBook.name)
    }

    private func showValidationFailure(_ message: String) {
        state.validationMessage = message
        state.notice = message
    }

    private func runAction(_ action: (UUID) -> String?, id: UUID, success: String) {
        if let error = action(id) { state.notice = error }
        else { state.notice = success }
    }

    private func deleteConfirmed() {
        guard let id = state.pendingDeleteID else { return }
        if let error = onDelete(id) { state.notice = error }
        else { state.notice = interface["周期方案已删除。"] }
        state.pendingDeleteID = nil
    }

    private func openInput(_ kind: ReplicaRecurringInputKind, _ text: String) {
        state.openInput(kind, text: text)
    }

    private func confirmInput() {
        guard let kind = state.inputKind else { return }
        switch kind {
        case .name: state.name = state.inputText
        case .totalCount: state.totalCountText = state.inputText
        }
        state.validationMessage = nil
        state.closeInput()
    }

    private func openIntervalPicker(_ cadence: ReplicaRecurringCadence) {
        state.intervalPickerCadence = cadence
        state.pendingInterval = state.interval(for: cadence)
        state.pendingCadenceIndex = cadence.rawValue
        state.showsIntervalPicker = true
    }

    private func confirmIntervalPicker() {
        let cadence = ReplicaRecurringCadence(rawValue: state.pendingCadenceIndex) ?? state.intervalPickerCadence
        state.cadence = cadence
        state.setInterval(state.pendingInterval, for: cadence)
        state.showsIntervalPicker = false
        state.validationMessage = nil
    }

    private func handleEscape() {
        // The existing tag manager owns Escape for its nested editors/pages.
        if state.page == .tagManagement { return }
        if state.isConfirmingOccurrence { return }
        if state.pendingOccurrence != nil { state.pendingOccurrence = nil }
        else if state.pendingDeleteID != nil { state.pendingDeleteID = nil }
        else if state.showsCountOptions { state.showsCountOptions = false }
        else if state.showsKindOptions { state.showsKindOptions = false }
        else if state.showsEndDateOptions { state.showsEndDateOptions = false }
        else if state.inputKind != nil { state.closeInput() }
        else if state.showsTagPicker { state.showsTagPicker = false }
        else if state.showsRemark { state.showsRemark = false }
        else if state.accountPicker != nil { state.accountPicker = nil }
        else if state.showsBookPicker { state.showsBookPicker = false }
        else if state.showsCurrencyPicker { state.showsCurrencyPicker = false }
        else if state.pendingCurrency != nil { state.pendingCurrency = nil }
        else if state.showsCategoryPicker { state.showsCategoryPicker = false }
        else if state.showsIntervalPicker { state.showsIntervalPicker = false }
        else if state.showsEndDatePicker { state.showsEndDatePicker = false }
        else if state.showsDatePicker { state.showsDatePicker = false }
        else if case .amount = state.page { state.page = .form }
        else if state.page == .form { state.page = .manager; state.clearDraft() }
        else { close() }
    }

    private func preservingTime(of current: Date, on selectedDate: Date) -> Date {
        let calendar = cycleCalendar
        let pick = abs(selectedDate.timeIntervalSinceNow) < 1 ? ReplicaPreviewClock.now : selectedDate
        let time = calendar.dateComponents([.hour, .minute, .second], from: current)
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: pick) ?? pick
    }

    private func accountName(_ id: UUID?) -> String {
        guard let id, let account = eligibleAccounts.first(where: { $0.id == id }) else { return interface["点此选择"] }
        return account.name
    }

    private func categoryName(_ id: UUID?) -> String {
        guard let id, let category = eligibleCategories.first(where: { $0.id == id }) else { return interface["点此选择"] }
        return category.name
    }

    private func savedAccountName(_ id: UUID?) -> String {
        store.accounts.first(where: { $0.id == id })?.name ?? interface["账户不可用"]
    }

    private func planAccountName(_ plan: ReplicaRecurringPlanSummary) -> String {
        guard let transfer = plan.transfer else { return savedAccountName(plan.accountID) }
        let external = "[" + interface["外部账户"] + "]"
        let source = transfer.fromAccountID.map(savedAccountName) ?? external
        let destination = transfer.toAccountID.map(savedAccountName) ?? external
        return source + " ➜ " + destination
    }

    private func planCategoryName(_ plan: ReplicaRecurringPlanSummary) -> String {
        if plan.kind == .transfer { return interface["转账"] }
        return store.categories(in: plan.bookID).first(where: { $0.id == plan.categoryID })?.name ?? interface["分类不可用"]
    }

    private func transferExtrasSummary(_ transfer: LedgerRecurringTransfer, foreign: LedgerRecurringForeignAmount?) -> String? {
        let adjustments: [(ReplicaRecurringAmountRole, Int64, UUID?)] = [
            (.fee, transfer.feeMinor, transfer.feeAccountID),
            (.discount, transfer.discountMinor, transfer.discountAccountID)
        ]
        let lines = adjustments.compactMap { role, minor, id -> String? in
            guard minor > 0, let base = LedgerRecurringTransfer.postingMinor(minor, foreign: foreign) else { return nil }
            let amount = foreign.map {
                LedgerRecurringForeignAmount(currencyCode: $0.currencyCode, originalMinor: minor, exchangeRate: $0.exchangeRate)
            }
            return interface[role.title] + " " + recurringAmount(base, foreign: amount, includesBase: true) + " · " + savedAccountName(id)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private func isOccurrenceDue(_ plan: ReplicaRecurringPlanSummary) -> Bool {
        guard (plan.isUnlimited || plan.remainingCount > 0), !plan.isPaused,
              let nextDate = plan.nextDate,
              plan.nextOccurrenceToken != nil else { return false }
        return ReplicaPreviewClock.now >= nextDate
    }

    private func beginOccurrenceConfirmation(_ plan: ReplicaRecurringPlanSummary) {
        guard isOccurrenceDue(plan), let token = plan.nextOccurrenceToken, let planDate = plan.nextDate else { return }
        let executionRate = plan.foreignAmount.map { store.recurringExecutionRate($0, bookID: plan.bookID, now: ReplicaPreviewClock.now) }
        let executionForeign = plan.foreignAmount?.usingRate(executionRate)
        guard let principal = LedgerRecurringTransfer.postingMinor(executionForeign?.originalMinor ?? plan.amountMinor,
                                                                   foreign: executionForeign) else {
            state.notice = interface["周期本金折算后超出可保存范围。"]
            return
        }
        if let transfer = plan.transfer {
            guard LedgerRecurringTransfer.postingMinor(transfer.feeMinor, foreign: executionForeign) != nil,
                  LedgerRecurringTransfer.postingMinor(transfer.discountMinor, foreign: executionForeign) != nil else {
                state.notice = interface["手续费或优惠折算后超出可保存范围。"]
                return
            }
        }
        state.pendingOccurrence = ReplicaRecurringPendingConfirmation(
            planID: plan.id,
            token: token, revision: plan.semanticRevision,
            amountMinor: plan.amountMinor,
            foreignAmount: plan.foreignAmount,
            accountName: planAccountName(plan),
            categoryName: planCategoryName(plan),
            transfer: plan.transfer,
            executionRate: executionRate,
            executionAmountText: recurringAmount(principal, foreign: executionForeign, includesBase: true),
            extrasSummary: plan.transfer.flatMap { transferExtrasSummary($0, foreign: executionForeign) },
            planDate: planDate,
            actualDate: ReplicaPreviewClock.now,
            timeZoneIdentifier: plan.timeZoneIdentifier
        )
    }

    private func confirmOccurrence() {
        guard !state.isConfirmingOccurrence, let pending = state.pendingOccurrence else { return }
        let confirmedAt = ReplicaPreviewClock.now
        guard let current = currentPlans.first(where: { $0.id == pending.planID }),
              isOccurrenceDue(current),
              current.nextOccurrenceToken == pending.token, current.semanticRevision == pending.revision,
              current.amountMinor == pending.amountMinor,
              current.foreignAmount == pending.foreignAmount,
              current.transfer == pending.transfer,
              current.nextDate == pending.planDate else {
            state.pendingOccurrence = nil
            state.notice = interface["周期计划已变化，请重新核对后确认入账。"]
            return
        }
        guard dateOnly(confirmedAt, timeZoneIdentifier: pending.timeZoneIdentifier)
                == dateOnly(pending.actualDate, timeZoneIdentifier: pending.timeZoneIdentifier) else {
            state.pendingOccurrence = nil
            state.notice = interface["执行日期已变化，请重新确认。"]
            return
        }
        state.pendingOccurrence = nil
        state.isConfirmingOccurrence = true
        Task { @MainActor in
            let error = await onConfirmOccurrence(pending.planID, pending.token, pending.revision, confirmedAt, pending.executionRate)
            state.isConfirmingOccurrence = false
            state.notice = error.map { interface[$0] } ?? interface["本期周期账单已入账。"]
        }
    }

    private func dateOnly(_ date: Date, timeZoneIdentifier: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: interface.usesEnglish ? "en_US" : "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? TimeZone.current
        formatter.dateFormat = interface.usesEnglish ? "MMM d, yyyy" : "yyyy/MM/dd"
        return formatter.string(from: date)
    }
}

private enum ReplicaRecurringInputKind: Equatable {
    case name
    case totalCount

    var title: String { self == .name ? "周期名称" : "执行次数" }
    var placeholder: String { self == .name ? "请输入周期名称" : "请输入限制次数" }
}

private enum ReplicaRecurringCadence: Int, CaseIterable, Equatable {
    case daily = 0
    case weekly = 1
    case monthly = 2

    var unitTitle: String {
        switch self {
        case .daily: return "天"
        case .weekly: return "周"
        case .monthly: return "月"
        }
    }
}

@MainActor private final class ReplicaRecurringUIState: ObservableObject {
    enum Page: Equatable { case manager, form, tagManagement, amount(ReplicaRecurringAmountRole) }

    @Published var page: Page = .manager
    @Published var formHasScrolled = false
    @Published var editingID: UUID?
    @Published var originatingBookID: UUID?
    @Published var bookID: UUID?
    @Published var name = ""
    @Published var pendingResume: LedgerRecurringPlan?
    @Published var kind = LedgerRecurringEntryKind.expense
    @Published var amounts: [ReplicaRecurringAmountRole: Int64] = [:]
    @Published var currencyCode: String?
    @Published var foreignAmount: LedgerRecurringForeignAmount?
    @Published var showsCurrencyPicker = false
    @Published var pendingCurrency: String?
    @Published var accountIDs: [ReplicaRecurringAccountRole: UUID] = [:]
    @Published var categoryID: UUID?
    @Published var note = ""
    @Published var isReimbursable = false
    @Published var excludeFromIncomeExpense = false
    @Published var excludeFromBudget = false
    @Published var tagIDs: Set<UUID> = []
    @Published var startDate = ReplicaPreviewClock.now
    @Published var timeZoneIdentifier = TimeZone.current.identifier
    @Published var totalCountText = ""
    @Published var isUnlimited = true
    @Published var endDate: Date?
    @Published var pendingEndDate = ReplicaPreviewClock.now
    @Published var cadence: ReplicaRecurringCadence = .daily
    @Published var dailyInterval = 1
    @Published var weeklyInterval = 1
    @Published var monthlyInterval = 1
    @Published var selectedWeekdays: Set<Int> = [1]
    @Published var selectedMonthDays: Set<Int> = []
    @Published var includesLastDay = false
    @Published var showsIntervalPicker = false
    @Published var showsCountOptions = false
    @Published var showsKindOptions = false
    @Published var showsEndDateOptions = false
    @Published var intervalPickerCadence: ReplicaRecurringCadence = .daily
    @Published var pendingInterval = 1
    @Published var pendingCadenceIndex = ReplicaRecurringCadence.daily.rawValue
    @Published var inputKind: ReplicaRecurringInputKind?
    @Published var inputText = ""
    @Published var showsTagPicker = false
    @Published var showsRemark = false
    @Published var accountPicker: ReplicaRecurringAccountRole?
    @Published var showsBookPicker = false
    @Published var showsCategoryPicker = false
    @Published var showsDatePicker = false
    @Published var showsEndDatePicker = false
    @Published var validationMessage: String?
    @Published var notice: String?
    @Published var pendingDeleteID: UUID?
    @Published var pendingOccurrence: ReplicaRecurringPendingConfirmation?
    @Published var isConfirmingOccurrence = false

    var nominalAmountMinor: Int64? {
        get { amounts[.principal] }
        set { amounts[.principal] = newValue }
    }

    var accountID: UUID? {
        get { accountIDs[.ordinary] }
        set { accountIDs[.ordinary] = newValue }
    }

    var currentInterval: Int { interval(for: cadence) }

    var selectedRule: LedgerRecurringRule {
        switch cadence {
        case .daily:
            return .daily(everyDays: dailyInterval)
        case .weekly:
            return .weekly(everyWeeks: weeklyInterval, isoWeekdays: selectedWeekdays.sorted())
        case .monthly:
            return .monthly(everyMonths: monthlyInterval, monthDays: selectedMonthDays.sorted(), includesLastDay: includesLastDay)
        }
    }

    func interval(for cadence: ReplicaRecurringCadence) -> Int {
        switch cadence {
        case .daily: return dailyInterval
        case .weekly: return weeklyInterval
        case .monthly: return monthlyInterval
        }
    }

    func setInterval(_ interval: Int, for cadence: ReplicaRecurringCadence) {
        let bounded = min(max(interval, 1), 365)
        switch cadence {
        case .daily: dailyInterval = bounded
        case .weekly: weeklyInterval = bounded
        case .monthly: monthlyInterval = bounded
        }
    }

    func beginCreate(date: Date, originatingBookID: UUID, initialBookID: UUID?) {
        clearDraft()
        self.originatingBookID = originatingBookID
        bookID = initialBookID
        startDate = date
        page = .form
    }

    func beginEdit(_ plan: ReplicaRecurringPlanSummary) {
        clearDraft()
        editingID = plan.id
        originatingBookID = plan.bookID
        bookID = plan.bookID
        name = plan.name
        kind = plan.kind
        nominalAmountMinor = plan.foreignAmount?.originalMinor ?? plan.amountMinor
        currencyCode = plan.foreignAmount?.currencyCode ?? "CNY"
        foreignAmount = plan.foreignAmount
        accountID = plan.accountID
        if let transfer = plan.transfer {
            accountIDs[.source] = transfer.fromAccountID
            accountIDs[.destination] = transfer.toAccountID
            accountIDs[.fee] = transfer.feeAccountID
            accountIDs[.discount] = transfer.discountAccountID
            amounts[.fee] = transfer.feeMinor > 0 ? transfer.feeMinor : nil
            amounts[.discount] = transfer.discountMinor > 0 ? transfer.discountMinor : nil
        }
        categoryID = plan.categoryID
        note = plan.note
        isReimbursable = plan.isReimbursable ?? false
        excludeFromIncomeExpense = plan.excludeFromIncomeExpense ?? false
        excludeFromBudget = plan.excludeFromBudget ?? false
        tagIDs = Set(plan.tagIDs ?? [])
        startDate = plan.startDate
        timeZoneIdentifier = plan.timeZoneIdentifier ?? TimeZone.current.identifier
        isUnlimited = plan.isUnlimited
        totalCountText = plan.isUnlimited ? "" : "\(plan.totalCount)"
        endDate = plan.endDate
        switch plan.rule ?? .daily(everyDays: 1) {
        case .daily(let everyDays):
            cadence = .daily
            dailyInterval = everyDays
        case .weekly(let everyWeeks, let isoWeekdays):
            cadence = .weekly
            weeklyInterval = everyWeeks
            selectedWeekdays = Set(isoWeekdays)
        case .monthly(let everyMonths, let monthDays, let includesLastDay):
            cadence = .monthly
            monthlyInterval = everyMonths
            selectedMonthDays = Set(monthDays)
            self.includesLastDay = includesLastDay
        }
        validationMessage = nil
        page = .form
    }

    func selectKind(_ value: LedgerRecurringEntryKind) {
        guard value != kind else { return }
        if kind == .transfer || value == .transfer {
            accountIDs.removeAll()
            amounts[.fee] = nil
            amounts[.discount] = nil
        }
        if value == .transfer {
            excludeFromIncomeExpense = false
        }
        kind = value
        categoryID = nil
        if value != .expense {
            isReimbursable = false
            excludeFromBudget = false
        }
        validationMessage = nil
    }

    func clearDraft() {
        editingID = nil
        originatingBookID = nil
        bookID = nil
        name = ""
        kind = .expense
        amounts.removeAll()
        currencyCode = nil
        foreignAmount = nil
        showsCurrencyPicker = false
        pendingCurrency = nil
        accountIDs.removeAll()
        accountPicker = nil
        categoryID = nil
        note = ""
        isReimbursable = false
        excludeFromIncomeExpense = false
        excludeFromBudget = false
        tagIDs = []
        showsTagPicker = false
        showsBookPicker = false
        startDate = ReplicaPreviewClock.now
        timeZoneIdentifier = TimeZone.current.identifier
        totalCountText = ""
        isUnlimited = true
        endDate = nil
        pendingEndDate = ReplicaPreviewClock.now
        cadence = .daily
        dailyInterval = 1
        weeklyInterval = 1
        monthlyInterval = 1
        selectedWeekdays = [1]
        selectedMonthDays = []
        includesLastDay = false
        showsIntervalPicker = false
        showsCountOptions = false
        showsKindOptions = false
        showsEndDateOptions = false
        intervalPickerCadence = .daily
        pendingInterval = 1
        pendingCadenceIndex = ReplicaRecurringCadence.daily.rawValue
        validationMessage = nil
        inputKind = nil
        inputText = ""
    }

    func resetForBookChange() {
        if page != .manager { page = .manager }
        clearDraft()
        showsRemark = false
        showsCategoryPicker = false
        showsDatePicker = false
        showsEndDatePicker = false
        showsIntervalPicker = false
        showsCountOptions = false
        showsEndDateOptions = false
        pendingOccurrence = nil
        pendingDeleteID = nil
    }

    func openInput(_ kind: ReplicaRecurringInputKind, text: String) {
        inputKind = kind
        inputText = text
    }

    func closeInput() {
        inputKind = nil
        inputText = ""
    }
}

private struct ReplicaRecurringTextInputPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let kind: ReplicaRecurringInputKind
    @Binding var text: String
    let close: () -> Void
    let confirm: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 18) }
                    .frame(width: 32, alignment: .leading)
                    .accessibilityLabel(interface.format("取消%@", interface[kind.title]))
                Spacer()
                Text(interface[kind.title]).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(interface["完成"], action: confirm)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.blue)
                    .frame(width: interface.usesEnglish ? 52 : 32, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 46)
            TextField(interface[kind.placeholder], text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 12)
                .focused($focused)
                .accessibilityLabel(interface[kind.title])
                .onSubmit(confirm)
            Spacer(minLength: 10)
        }
        .padding(.bottom, 12)
        .frame(width: 346, height: 114)
        .background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

private struct ReplicaRecurringChoicePopover: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let title: String
    let choices: [String]
    let close: () -> Void
    let choose: (String) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .medium)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(interface.format("关闭%@选项", title))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)

            ForEach(choices, id: \.self) { choice in
                Button { choose(choice) } label: {
                    HStack {
                        Text(interface[choice]).font(.system(size: 12))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 188)
        .background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onExitCommand(perform: close)
    }
}

private struct ReplicaRecurringIntervalPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Binding var value: Int
    @Binding var unitIndex: Int
    let close: () -> Void
    let confirm: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    private var unitLabels: [Int: String] { interface.usesEnglish ? [0: "Days", 1: "Weeks", 2: "Months"] : [0: "天", 1: "周", 2: "月"] }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }
                    .accessibilityLabel(interface["取消选择间隔"])
                    .frame(width: 32, alignment: .leading)
                Spacer()
                Text(interface["选择时间"]).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(interface["完成"], action: confirm)
                    .foregroundStyle(.blue)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: interface.usesEnglish ? 52 : 32, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 46)

            HStack(spacing: 4) {
                ReplicaWheel(selection: $value, values: Array(1...365), suffix: "", viewportHeight: 180, perspectiveRadius: 78)
                    .frame(width: 74)
                    .accessibilityLabel(interface["间隔数值"])
                ReplicaWheel(selection: $unitIndex, values: [0, 1, 2], suffix: "", labels: unitLabels, viewportHeight: 180, perspectiveRadius: 78)
                    .frame(width: 74)
                    .accessibilityLabel(interface["间隔单位"])
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .background {
                Capsule()
                    .fill(colorScheme == .dark ? Color(.sRGB, red: 0.197, green: 0.193, blue: 0.212, opacity: 1) : Color.primary.opacity(0.08))
                    .frame(height: 26)
                    .padding(.horizontal, 12.5)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 8)
        .frame(width: 346, height: 260)
        .background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onExitCommand(perform: close)
    }
}

private struct ReplicaRecurringAccountPicker: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let accounts: [LedgerAccount]
    let selectedID: UUID?
    var showsClear = false
    let balanceMinor: (UUID) -> Int64?
    let close: () -> Void
    let select: (UUID?) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var state = ReplicaRecurringPickerState()
    @FocusState private var focused: Bool

    private var matches: [LedgerAccount] {
        accounts.filter { state.query.isEmpty || $0.name.localizedCaseInsensitiveContains(state.query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }
                    .frame(width: 60, alignment: .leading).accessibilityLabel(interface["关闭选择账户"])
                Spacer()
                Text(interface["选择账户"]).font(.system(size: 14, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 60)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 46)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 14))
                TextField(interface["请输入账户名称"], text: $state.query)
                    .textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            ScrollView {
                if showsClear && state.query.isEmpty {
                    Button { select(nil) } label: {
                        Text(interface.usesEnglish ? interface["清除账户选择"] : "不选择账户")
                            .font(.system(size: 13))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if matches.isEmpty {
                    Text(interface["当前账本没有可用的人民币普通账户。"])
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(matches) { account in
                            Button { select(account.id) } label: {
                                HStack(spacing: 10) {
                                    ReplicaAccountGlyph(account: account, size: 26)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account.name).font(.system(size: 13, weight: .semibold))
                                        Text(interface[account.displayType.title]).font(.system(size: 11)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(balanceMinor(account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—")
                                        .font(.system(size: 12)).monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    if selectedID == account.id {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(interface.format("选择账户%@，余额%@", account.name,
                                balanceMinor(account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—"))
                            if account.id != matches.last?.id { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 12) }
                        }
                    }
                }
            }
        }
        .frame(width: 385, height: 443)
        .background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

private struct ReplicaRecurringCategoryPicker: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let categories: [LedgerCategory]
    let selectedID: UUID?
    let close: () -> Void
    let select: (UUID) -> Void
    @Environment(\.colorScheme) private var colorScheme
    private var surface: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 16) }
                    .frame(width: 32, alignment: .leading).accessibilityLabel(interface["取消选择分类"])
                Spacer()
                Text(interface["选择一级分类"]).font(.system(size: 13, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 32)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 46)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 7), count: 6), spacing: 4) {
                    ForEach(categories) { category in
                        Button { select(category.id) } label: {
                            VStack(spacing: 1) {
                                ReplicaIcon(name: ReplicaAssets.categoryNames[category.name] ?? "icon_2", size: 17)
                                    .foregroundStyle(selectedID == category.id || colorScheme == .dark ? Color.white : Color.primary.opacity(0.78))
                                    .frame(width: 35, height: 35)
                                    .background(Circle().fill(selectedID == category.id ? Color.orange : Color.primary.opacity(0.05)).frame(width: selectedID == category.id ? 35 : 30, height: selectedID == category.id ? 35 : 30))
                                Text(category.name).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.6)
                            }
                            .frame(width: 56, height: 50, alignment: .top)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(interface.format("选择一级分类%@", category.name))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            }
            .frame(height: CGFloat(max(1, min(5, (categories.count + 5) / 6))) * 54 - 4)
            if categories.isEmpty {
                Text(interface["当前账本没有可用的一级分类。"])
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 10)
            }
        }
        .padding(.bottom, 16)
        .frame(width: 385)
        .background(surface, in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
    }
}

@MainActor private final class ReplicaRecurringPickerState: ObservableObject {
    @Published var query = ""
}
