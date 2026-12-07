import SwiftUI
import Combine

/// The host owns routing and persistence; this view delegates ledger writes
/// through explicit callbacks and the Store's bounded settings API, and reads
/// plans from the observed store.
struct ReplicaInstallmentsView: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    let onCreate: (LedgerInstallmentPlanDraft) -> String?
    let onPost: (_ planID: UUID, _ capturedTermIDs: [UUID], _ now: Date) -> String?
    let onDelete: (_ planID: UUID) -> String?
    let onDeleteKeepingBills: (_ planID: UUID, _ bookID: UUID) -> String?
    let onClosePending: (_ planID: UUID, _ bookID: UUID, _ capturedTermIDs: [UUID], _ now: Date) -> String?
    let onSetArchive: (_ planID: UUID, _ bookID: UUID, _ archived: Bool, _ now: Date) -> String?
    var initialPlanID: UUID? = nil
    var embedded = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var state = ReplicaInstallmentsUIState()
    @StateObject private var clockPreferences = LedgerClockPreferences()

    private var background: Color { colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957) }
    private var card: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    private var accent: Color { Color(red: 0.33, green: 0.68, blue: 0.98) }
    private var activeBookID: UUID? { store.activeBookID }
    private var isEditingSettings: Bool { state.editingPlanSnapshot != nil }
    private var isEditingCore: Bool { isEditingSettings && state.editsCoreFields }
    private var canEditMetadata: Bool {
        state.editingPlanSnapshot.map { LedgerInstallmentDomain.canUpdateUnpostedMetadata($0) } == true
    }
    private var activeBookName: String { store.activeBook?.name ?? "请先选择账本" }
    private var activePlans: [LedgerInstallmentPlan] { store.currentInstallmentPlans }
    private var archivedPlans: [LedgerInstallmentPlan] { store.archivedInstallmentPlans }
    private var plans: [LedgerInstallmentPlan] { activePlans + archivedPlans }
    private var currentPlans: [LedgerInstallmentPlan] {
        guard let activeBookID else { return [] }
        return activePlans.filter { $0.bookID == activeBookID }.sorted {
            let left = $0.terms.first(where: { !isTermPosted($0) })?.plannedAt ?? .distantFuture
            let right = $1.terms.first(where: { !isTermPosted($0) })?.plannedAt ?? .distantFuture
            return left == right ? $0.createdAt > $1.createdAt : left < right
        }
    }
    private var selectedPlan: LedgerInstallmentPlan? {
        guard case .detail(let id) = state.page else { return nil }
        return plans.first(where: { $0.id == id && $0.bookID == activeBookID })
    }
    private var eligibleAccounts: [LedgerAccount] {
        guard let activeBookID else { return [] }
        return store.selectableAccounts().filter {
            $0.bookID == activeBookID && $0.sharedAcrossBooks != true &&
            $0.kind == .credit && $0.displayType.title == "信用卡" &&
            $0.currencyCode == "CNY" && !$0.isArchived && !$0.isHidden &&
            $0.selectableForRecords != false && $0.creditLimitMinor.map({ $0 >= 0 }) == true
        }
    }
    private var eligibleCategories: [LedgerCategory] {
        guard let activeBookID else { return [] }
        return store.categories(in: activeBookID).filter {
            $0.kind == .expense && $0.isOrdinaryEntryCategory && !$0.isArchived
        }.sorted { $0.sortOrder < $1.sortOrder }
    }
    private var rootEscapeIsActive: Bool {
        if state.page == .tagManagement { return false }
        if state.showsRoundingOptions || state.showsRemainderOptions ||
            state.showsInterestBookingOptions || state.showsInterestOccupancyOptions || state.showsPrecisionOptions ||
            state.showsPrincipalDebtOptions || state.showsInterestDebtOptions { return true }
        return state.inputKind == nil && !state.showsAccountPicker &&
        !state.showsCategoryPicker && !state.showsTagPicker && !state.showsDatePicker &&
        !state.showsFormInfo && !state.showsRoundingOptions && !state.showsRemainderOptions &&
        !state.showsInterestBookingOptions && !state.showsInterestOccupancyOptions && !state.showsPrecisionOptions &&
        !state.showsPrincipalDebtOptions && !state.showsInterestDebtOptions &&
        state.pendingDeleteID == nil && state.pendingFinish == nil &&
        state.notice == nil && state.postSuccessMessage == nil && !state.showsRepaymentEditor
    }

    private var selectedRoundingMethod: ReplicaInstallmentRoundingMethod {
        if state.roundingMode.hasPrefix("ceil-") { return .ceil }
        if state.roundingMode.hasPrefix("floor-") { return .floor }
        return .halfUp
    }

    private var selectedRemainderLocation: ReplicaInstallmentRemainderLocation {
        state.roundingMode.hasSuffix("-last") ? .last : .first
    }

    private var selectedInterestBookingTitle: String {
        state.interestBookingMode == "first" ? "全部入账到首期" : "分期入账"
    }

    private var selectedInterestOccupancyTitle: String {
        state.interestCreditOccupancyMode == "upfront" ? "创建时占用" : "分期占用"
    }

    private func composedRoundingMode(method: ReplicaInstallmentRoundingMethod? = nil, remainder: ReplicaInstallmentRemainderLocation? = nil) -> String {
        let method = method ?? selectedRoundingMethod
        let remainder = remainder ?? selectedRemainderLocation
        return "\(method.rawValue)-2dp-remainder-\(remainder.rawValue)"
    }

    private var supportedRoundingModes: Set<String> {
        Set(ReplicaInstallmentRoundingMethod.allCases.flatMap { method in
            ReplicaInstallmentRemainderLocation.allCases.map { remainder in
                composedRoundingMode(method: method, remainder: remainder)
            }
        })
    }

    var body: some View {
        Group {
            if embedded {
                confirmationPresenter(managerPage.frame(maxWidth: .infinity, maxHeight: .infinity).background(background)
                    .sheet(isPresented: Binding(get: { state.page != .manager }, set: { if !$0 { state.resetForBookChange() } })) {
                        standardPage
                    }
                    .alert("消费分期", isPresented: Binding(get: { state.page == .manager && state.notice != nil }, set: { if !$0 { state.notice = nil } })) {
                        Button("好") { state.notice = nil }
                    } message: { Text(state.notice ?? "") }, inSheet: false)
            } else { standardPage }
        }
        .preference(key: ReplicaSettingsPresentationKey.self, value: embedded && (state.page != .manager || state.notice != nil || state.pendingDeleteID != nil || state.pendingFinish != nil))
    }

    private func confirmationPresenter<Content: View>(_ content: Content, inSheet: Bool) -> some View {
        content
            .confirmationDialog(state.pendingFinish != nil ? "分期完结" : deleteConfirmationTitle, isPresented: Binding(
                get: { (!embedded || (state.page != .manager) == inSheet) && (state.pendingFinish != nil || state.pendingDeleteID != nil) },
                set: { if !$0 { state.pendingFinish = nil; clearDeleteRequest() } }
            ), titleVisibility: .visible) {
                if let captured = state.pendingFinish {
                    Button("生成剩余账单") { confirmFinish(captured, directly: false) }
                    Button("直接完结") { confirmFinish(captured, directly: true) }
                } else if let captured = state.pendingDeleteSnapshot {
                    if captured.archivedAt != nil {
                        Button("仅删除分期计划") { deleteKeepingBills(captured) }
                        Button("同时删除分期计划和账单", role: .destructive) { deleteConfirmed(captured) }
                    } else if isPlanCompleted(captured) {
                        Button("删除分期", role: .destructive) { deleteConfirmed(captured) }
                        Button("归档分期") { archiveInsteadOfDelete(captured) }
                    } else {
                        Button("确定删除", role: .destructive) { deleteConfirmed(captured) }
                    }
                }
                Button("取消", role: .cancel) { state.pendingFinish = nil; clearDeleteRequest() }
            } message: {
                if let captured = state.pendingFinish {
                    Text("当前还有 \(captured.termIDs.count) 期分期未执行，是否需要生成剩余账单？")
                } else { Text(deleteConfirmationMessage) }
            }
    }

    private var standardPage: some View {
        confirmationPresenter(page
            .frame(width: 616, height: 616)
            .background(background)
            .coordinateSpace(name: "installment-create-sheet")
            .onPreferenceChange(ReplicaInstallmentOptionAnchorPreferenceKey.self) { anchors in
                if state.optionMenuAnchors != anchors { state.optionMenuAnchors = anchors }
            }
            .overlay { overlays }
            .alert(state.postSuccessMessage == nil ? "消费分期" : "操作成功", isPresented: Binding(
                get: { state.notice != nil || state.postSuccessMessage != nil },
                set: { if !$0 { state.dismissAlert() } }
            )) {
                if state.postSuccessMessage != nil {
                    Button("取消", role: .cancel) { state.dismissPostSuccess() }
                    Button("还款") { openRepaymentEditor() }
                } else {
                    Button("好") { state.notice = nil }
                }
            } message: {
                Text(state.postSuccessMessage.map { moneyDisplay.amountText(in: $0) } ?? state.notice ?? "")
            }
            .onChange(of: store.activeBookID) { _ in
                state.resetForBookChange()
            }
            .onAppear {
                if let initialPlanID {
                    state.detailReturnPage = .external
                    state.page = .detail(initialPlanID)
                }
            }
            .onExitCommand {
                if state.page == .tagManagement { return }
                if state.showsRoundingOptions || state.showsRemainderOptions ||
                    state.showsInterestBookingOptions || state.showsInterestOccupancyOptions || state.showsPrecisionOptions ||
                    state.showsPrincipalDebtOptions || state.showsInterestDebtOptions { return }
                if state.pendingFinish != nil || state.pendingDeleteID != nil || state.notice != nil ||
                    state.postSuccessMessage != nil || state.showsRepaymentEditor { return }
                handleEscape()
            }
            .background {
                ReplicaModalEscapeGuard(active: rootEscapeIsActive, cancel: handleEscape)
            }
            .sheet(isPresented: $state.showsRepaymentEditor, onDismiss: { state.finishRepayment() }) {
                if let planID = state.postSuccessPlanID,
                   let plan = plans.first(where: { $0.id == planID }) {
                    EntryEditorView(
                        store: store,
                        entryID: nil,
                        defaultAccountID: nil,
                        repaymentAccountID: plan.creditAccountID,
                        initialRepaymentAmountMinor: state.postSuccessAmountMinor
                    )
                    .frame(width: 616, height: 616)
                } else {
                    Text("分期计划不可用，无法打开还款草稿。")
                        .frame(width: 616, height: 616)
                }
            }, inSheet: true)
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .manager:
            managerPage
        case .archived:
            archivePage
        case .create:
            createPage
        case .tagManagement:
            ReplicaTagManager(store: store, close: { state.page = .create }, rootBackTitle: "消费分期", defaultGroupTitle: "默认分组")
                .frame(width: 616, height: 616)
        case .amount(let kind):
            installmentAmountPage(kind)
        case .detail:
            if let plan = selectedPlan {
                detailPage(plan)
            } else {
                missingPlanPage
            }
        }
    }

    private var managerPage: some View {
        VStack(spacing: 0) {
            header(title: "消费分期", closeAction: close, hideForSettings: embedded) {
                Button { beginCreate() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(activeBookID == nil)
                .accessibilityLabel("添加消费分期")
            }
            if currentPlans.isEmpty {
                VStack(spacing: 8) {
                    Text("暂无消费分期计划")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(activeBookID == nil ? "请先选择账本。" : "创建计划后，可在此查看每期安排并手动入账。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(currentPlans) { plan in
                            planCard(plan)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 9)
                    .padding(.bottom, 14)
                }
            }
            Button { state.page = .archived } label: {
                HStack(spacing: 5) {
                    Text("已归档分期")
                    Image(systemName: "chevron.right").font(.system(size: 9))
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
            }
            .accessibilityLabel("已归档分期")
            .padding(.bottom, 7)
        }
    }

    private var archivePage: some View {
        ReplicaInstallmentArchivePage(
            rows: archivedPlans.map(planCardValue),
            handlesEscape: false,
            onSelect: { id in openPlanDetail(id, returningTo: .archived) },
            onUnarchive: { id in setArchived(id, archived: false) },
            onDelete: { id in requestDelete(id) },
            onClose: { state.page = .manager }
        )
    }

    private func planCardValue(_ plan: LedgerInstallmentPlan) -> ReplicaInstallmentArchiveRow {
        let amounts = planContractTexts(plan)
        let hasInterest = plan.interestMinor != 0 || (plan.interestMilles ?? 0) != 0
        let executionDescription: String
        if isPlanCompleted(plan) { executionDescription = "不再执行" }
        else if let next = pendingTerms(plan).first { executionDescription = "下一期 \(shortDate(next.plannedAt))（待确认）" }
        else { executionDescription = "状态暂不可用" }
        return ReplicaInstallmentArchiveRow(
            id: plan.id, name: plan.name, category: categoryName(plan.categoryID), account: accountName(plan.creditAccountID),
            principalInterest: amounts.total,
            interestDescription: hasInterest ? "含利息：" + amounts.interest : "无利息",
            pending: pendingAmountText(plan),
            creditRestoration: moneyDisplay.amount(plan.creditRestorationMinor ?? 0),
            debtDescription: plan.principalDebtMode == .upfront ? "创建时计入" : "分期计入",
            executionDescription: executionDescription,
            completed: isPlanCompleted(plan), archived: plan.archivedAt != nil
        )
    }

    private func pendingAmountText(_ plan: LedgerInstallmentPlan) -> String {
        let pending = pendingTerms(plan)
        if usesExactMilles(plan) {
            var parts: [Int64] = []
            for term in pending {
                guard let principal = term.principalMilles, let interest = term.interestMilles else { return "—" }
                parts.append(contentsOf: [principal, interest])
            }
            return checkedTotal(parts).map(exactMoney) ?? "—"
        }
        return checkedTotal(pending.flatMap { [$0.principalMinor, $0.interestMinor] }).map { moneyDisplay.amount($0) } ?? "—"
    }

    private var createPage: some View {
        VStack(spacing: 0) {
            formHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    formRow("分期名称", value: state.name.isEmpty ? "点此设置" : state.name, creationOnly: true, coreEditable: true) {
                        openInput(.name, text: state.name)
                    }
                    sectionTitle("账单信息")
                    formRow("分期本金", value: principalDisplay, creationOnly: true, coreEditable: true) {
                        state.page = .amount(.principal)
                    }
                    .padding(.bottom, 12)
                    formCard {
                        formRow("分期账户", value: accountName(state.accountID), drawsCard: false, creationOnly: true, coreEditable: true, action: { state.showsAccountPicker = true })
                        separator
                        formRow("账单币种", value: "人民币 (CNY)", drawsCard: false)
                    }
                    .padding(.bottom, 12)
                    formCard {
                        formRow("所属账本", value: activeBookName, drawsCard: false)
                        separator
                        formRow("账单分类", value: categoryName(state.categoryID), drawsCard: false, creationOnly: true, coreEditable: true, action: { state.showsCategoryPicker = true })
                        separator
                        formRow("账单备注", value: state.note.isEmpty && !state.noteIsExplicitlyEmpty ? "点此设置" : state.note, drawsCard: false, creationOnly: true, metadataEditable: true) {
                            openInput(.note, text: state.note)
                        }
                    }
                    .padding(.bottom, 12)
                    formCard {
                        metadataSwitchRow("是否报销", isOn: $state.isReimbursable)
                        separator
                        metadataSwitchRow("不计收支", isOn: $state.excludeFromIncomeExpense)
                        separator
                        metadataSwitchRow("不计预算", isOn: $state.excludeFromBudget)
                    }
                    .padding(.bottom, 12)
                    formRow("标签", value: selectedTagNames, creationOnly: true, metadataEditable: true) { state.showsTagPicker = true }
                    sectionTitle("分期设置")
                    formRow("分期总期数", value: state.termCountText.isEmpty ? "点此设置" : "\(state.termCountText)期", creationOnly: true, coreEditable: true) {
                        openInput(.termCount, text: state.termCountText)
                    }
                    .padding(.bottom, 12)
                    formCard {
                        formRow("首期入账时间", subtitle: "一般为信用卡申请分期的时间，非还款时间", value: formDate(state.firstPlannedAt), drawsCard: false, creationOnly: true, coreEditable: true) {
                            state.showsDatePicker = true
                        }
                        separator
                        formRow("开始生成账单的期数", value: state.startTermText.isEmpty ? "点此设置" : "第 \(state.startTermText) 期", drawsCard: false, creationOnly: true, coreEditable: true) {
                            openInput(.startTerm, text: state.startTermText)
                        }
                    }
                    .padding(.bottom, 12)
                    formRow("额度恢复（分期专项额度）", subtitle: "向银行申请分期后立即恢复的额度", value: restorationDisplay, creationOnly: true) {
                        openRestorationInput()
                    }
                    .padding(.bottom, 12)
                    formCard {
                        formRow("欠款计入方式", subtitle: "分期本金计入欠款的方式", value: selectedPrincipalDebtTitle, drawsCard: false, creationOnly: true,
                                action: { state.openOptionMenu(.principalDebt) })
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ReplicaInstallmentOptionAnchorPreferenceKey.self, value: ["principalDebt": proxy.frame(in: .named("installment-create-sheet"))])
                            })
                        if state.principalDebtMode == .upfront {
                            separator
                            formRow("利息计入欠款的方式", value: selectedInterestDebtTitle, drawsCard: false, creationOnly: true,
                                    action: { state.openOptionMenu(.interestDebt) })
                                .background(GeometryReader { proxy in
                                    Color.clear.preference(key: ReplicaInstallmentOptionAnchorPreferenceKey.self, value: ["interestDebt": proxy.frame(in: .named("installment-create-sheet"))])
                                })
                        }
                    }
                    sectionTitle("利息")
                    formCard {
                        formRow("利息总额", value: interestDisplay, drawsCard: false, creationOnly: true, coreEditable: true) {
                            state.page = .amount(.interest)
                        }
                        separator
                        formRow("利息入账方式", value: selectedInterestBookingTitle, drawsCard: false, action: { state.openOptionMenu(.interestBooking) })
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ReplicaInstallmentOptionAnchorPreferenceKey.self, value: ["interestBooking": proxy.frame(in: .named("installment-create-sheet"))])
                            })
                        separator
                        formRow("利息占用额度方式", value: selectedInterestOccupancyTitle, drawsCard: false, action: { state.openOptionMenu(.interestOccupancy) })
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ReplicaInstallmentOptionAnchorPreferenceKey.self, value: ["interestOccupancy": proxy.frame(in: .named("installment-create-sheet"))])
                            })
                    }
                    sectionTitle("余数计算规则")
                    calculationRuleCards
                    Text(allocationPreviewText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 12)

                    if let error = state.validationMessage {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, 15)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
        }
    }

    private func installmentAmountPage(_ kind: ReplicaInstallmentAmountKind) -> some View {
        ZStack {
            createPage
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Color.black.opacity(0.2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ReplicaAmountPanel(
                title: kind.title,
                initialText: amountInputText(kind),
                initialAccountID: nil,
                accounts: [],
                accountTitle: "",
                accent: Color(red: 1, green: 0.75, blue: 0.08),
                heading: kind.title,
                placeholder: kind == .restoration ? "请输入恢复的额度（不能超过分期金额）" : nil,
                requiresAccount: false,
                currencyCode: "CNY",
                close: { state.page = .create },
                confirm: { value, _ in
                    guard let amount = Money.parseMinorUnits(value) else { return "请输入有效金额，最多两位小数。" }
                    switch kind {
                    case .principal: state.principalText = Money.inputString(amount)
                    case .interest: state.interestText = Money.inputString(amount)
                    case .restoration:
                        guard let principal = Money.parseMinorUnits(state.principalText), amount <= principal else {
                            return "恢复额度不能超过分期本金，请先填写有效本金。"
                        }
                        state.creditRestorationText = Money.inputString(amount)
                    }
                    state.validationMessage = nil
                    state.page = .create
                    return nil
                }
            )
        }
        .frame(width: 616, height: 616)
    }

    private var allocationPreviewText: String {
        let confirmation = "需在详情中确认入账，尚未生成实际账单。"
        guard let principal = Money.parseMinorUnits(state.principalText), principal > 0,
              let interest = Money.parseMinorUnits(state.interestText), interest >= 0,
              let termCount = Int(state.termCountText),
              (1...LedgerInstallmentDomain.maximumTermCount).contains(termCount) else {
            return "请填写本金、利息和期数后查看分期金额。\n" + confirmation
        }
        let startTerm = Int(state.startTermText) ?? 1
        guard (1...termCount).contains(startTerm) else {
            return "开始生成账单的期数须在第 1 期至总期数之间。\n" + confirmation
        }
        let placeholderID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        let draft = LedgerInstallmentPlanDraft(
            id: placeholderID,
            bookID: activeBookID ?? placeholderID,
            name: state.name,
            creditAccountID: state.accountID ?? placeholderID,
            categoryID: state.categoryID ?? placeholderID,
            principalMinor: principal,
            termCount: termCount,
            interestMinor: interest,
            roundingMode: state.roundingMode,
            interestBookingMode: state.interestBookingMode,
            interestCreditOccupancyMode: state.interestCreditOccupancyMode,
            debtMode: LedgerInstallmentDomain.supportedDebtMode,
            startTerm: startTerm,
            firstPlannedAt: state.firstPlannedAt,
            note: state.note,
            precisionDigits: state.precisionDigits,
            integerInterestRounding: state.precisionDigits == 0 ? (state.integerInterestRounding ?? true) : nil,
            principalDebtMode: state.principalDebtMode,
            interestDebtMode: state.principalDebtMode == .upfront ? state.interestDebtMode : nil,
            creditRestorationMinor: Money.parseMinorUnits(state.creditRestorationText).flatMap { $0 == 0 ? nil : $0 }
        )
        let usesMilles = state.precisionDigits == 3
        let rows: [(principal: Int64, interest: Int64)]
        if usesMilles {
            guard let exact = try? LedgerInstallmentDomain.previewExactAllocations(from: draft), exact.count == termCount else {
                return "请检查金额、期数和计算选项后查看分期金额。\n" + confirmation
            }
            rows = exact.map { (principal: $0.principalMilles, interest: $0.interestMilles) }
        } else {
            guard let ordinary = try? LedgerInstallmentDomain.previewAllocations(from: draft), ordinary.count == termCount else {
                return "请检查金额、期数和计算选项后查看分期金额。\n" + confirmation
            }
            rows = ordinary.map { (principal: $0.principalMinor, interest: $0.interestMinor) }
        }
        var groups: [(first: Int, last: Int, total: Int64, interest: Int64)] = []
        for (offset, row) in rows.enumerated() {
            let (total, overflow) = row.principal.addingReportingOverflow(row.interest)
            guard !overflow else { return "分期金额暂无法预览，请检查金额与期数。\n" + confirmation }
            if let previous = groups.last, previous.total == total, previous.interest == row.interest {
                let index = groups.count - 1
                groups[index].last = offset + 1
            } else {
                groups.append((first: offset + 1, last: offset + 1, total: total, interest: row.interest))
            }
        }
        var descriptions: [String] = []
        for group in groups {
            let totalMinor: Int64
            let interestMinor: Int64
            if usesMilles {
                // The form rounds the exact combined term total, not the sum
                // of independently projected owner amounts.
                guard let roundedTotal = try? LedgerInstallmentDomain.roundedMinor(fromMilles: group.total),
                      let roundedInterest = try? LedgerInstallmentDomain.roundedMinor(fromMilles: group.interest) else {
                    return "分期金额暂无法预览，请检查金额与期数。\n" + confirmation
                }
                totalMinor = roundedTotal
                interestMinor = roundedInterest
            } else {
                totalMinor = group.total
                interestMinor = group.interest
            }
            let period = group.first == group.last ? "第\(group.first)期" : "第\(group.first)–\(group.last)期"
            descriptions.append("\(period)金额为\(moneyDisplay.amount(totalMinor))（含利息\(moneyDisplay.amount(interestMinor))）")
        }
        let startDateText = LedgerClockDisplay.dated(state.firstPlannedAt, pattern: "yyyy-MM-dd", uses24Hours: clockPreferences.uses24Hours)
        let startNotice = startTerm > 1
            ? "从第\(startTerm)期开始生成实际账单；此前各期按已入账展示，不会生成对应账单。"
            : ""
        return "分期从\(startDateText)开始：\n1. \(descriptions.joined(separator: "；"))。\n2. " + startNotice + confirmation
    }

    private var precisionTitle: String {
        state.precisionDigits == 0 ? "整数" : "小数点后 \(state.precisionDigits) 位"
    }

    private var roundingOptionRow: some View {
        formRow("计算方式", value: selectedRoundingMethod.title, drawsCard: false,
                action: { state.openOptionMenu(.rounding) })
            .background(GeometryReader { proxy in
                Color.clear.preference(key: ReplicaInstallmentOptionAnchorPreferenceKey.self,
                    value: ["rounding": proxy.frame(in: .named("installment-create-sheet"))])
            })
    }

    private var precisionOptionRow: some View {
        formRow("计算精度", value: precisionTitle, drawsCard: false, creationOnly: true,
                action: { state.openOptionMenu(.precision) })
            .background(GeometryReader { proxy in
                Color.clear.preference(key: ReplicaInstallmentOptionAnchorPreferenceKey.self,
                    value: ["precision": proxy.frame(in: .named("installment-create-sheet"))])
            })
    }

    private var remainderOptionRow: some View {
        formRow("分期后差额纳入", value: selectedRemainderLocation.title, drawsCard: false,
                action: { state.openOptionMenu(.remainder) })
            .background(GeometryReader { proxy in
                Color.clear.preference(key: ReplicaInstallmentOptionAnchorPreferenceKey.self,
                    value: ["remainder": proxy.frame(in: .named("installment-create-sheet"))])
            })
    }

    private var integerInterestSwitchRow: some View {
        HStack {
            Text("利息精度保持为整数").font(.system(size: 13))
            Spacer()
            Toggle("利息精度保持为整数", isOn: Binding(
                get: { state.integerInterestRounding ?? true },
                set: { state.integerInterestRounding = $0; state.validationMessage = nil }
            ))
            .labelsHidden()
            .toggleStyle(RecordSettingsSwitch(onColor: .blue, thumbWidth: 29))
            .accessibilityHint("开启时利息按整数分摊，关闭时利息保留两位小数。")
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    @ViewBuilder private var calculationRuleCards: some View {
        if state.precisionDigits == 0 {
            formCard { roundingOptionRow }
                .padding(.bottom, 12)
            formCard {
                precisionOptionRow
                separator
                integerInterestSwitchRow
            }
            .padding(.bottom, 12)
            formCard { remainderOptionRow }
        } else {
            formCard {
                roundingOptionRow
                separator
                precisionOptionRow
                separator
                remainderOptionRow
            }
        }
    }

    private var selectedTagNames: String {
        let names = store.tags.filter { state.tagIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? "点此选择" : names.map { "#" + $0 }.joined(separator: "、")
    }

    private func metadataSwitchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: 13))
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(RecordSettingsSwitch(thumbWidth: 29))
                .disabled(isEditingSettings && !canEditMetadata)
                .help(isEditingSettings && !canEditMetadata ? "这个计划当前不支持修改报销和统计设置。" : "")
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    private func usesExactMilles(_ plan: LedgerInstallmentPlan) -> Bool {
        (plan.precisionDigits ?? 2) == 3
    }

    private func exactMoney(_ milles: Int64) -> String {
        moneyDisplay.amountText(in: "¥" + LedgerInstallmentDomain.formatMilles(milles))
    }

    private func planContractTexts(_ plan: LedgerInstallmentPlan) -> (total: String, interest: String) {
        if usesExactMilles(plan) {
            guard let summary = try? LedgerInstallmentDomain.exactSummary(for: plan) else { return ("—", "—") }
            let (total, overflow) = summary.totalPrincipalMilles.addingReportingOverflow(summary.totalInterestMilles)
            guard !overflow else { return ("—", "—") }
            return (exactMoney(total), exactMoney(summary.totalInterestMilles))
        }
        let (total, overflow) = plan.principalMinor.addingReportingOverflow(plan.interestMinor)
        guard !overflow else { return ("—", "—") }
        return (moneyDisplay.amount(total), moneyDisplay.amount(plan.interestMinor))
    }

    private func detailAmountTexts(_ plan: LedgerInstallmentPlan) -> [String] {
        if usesExactMilles(plan) {
            guard let summary = try? LedgerInstallmentDomain.exactSummary(for: plan) else {
                return Array(repeating: "—", count: 4)
            }
            return [summary.postedPrincipalMilles, summary.postedInterestMilles,
                    summary.pendingPrincipalMilles, summary.pendingInterestMilles].map(exactMoney)
        }
        return [total(plan.terms.filter { isTermPosted($0) && $0.closedWithoutPostingAt == nil }.map(\.principalMinor)),
                total(plan.terms.filter { isTermPosted($0) && $0.closedWithoutPostingAt == nil }.map(\.interestMinor)),
                total(plan.terms.filter { !isTermPosted($0) }.map(\.principalMinor)),
                total(plan.terms.filter { !isTermPosted($0) }.map(\.interestMinor))].map { moneyDisplay.amount($0) }
    }

    private func termAmountTexts(_ term: LedgerInstallmentTerm, exact: Bool) -> [String] {
        if exact {
            guard let principal = term.principalMilles, let interest = term.interestMilles else {
                return Array(repeating: "—", count: 3)
            }
            let (total, overflow) = principal.addingReportingOverflow(interest)
            guard !overflow else { return Array(repeating: "—", count: 3) }
            return [principal, interest, total].map(exactMoney)
        }
        return [term.principalMinor, term.interestMinor, term.principalMinor + term.interestMinor].map { moneyDisplay.amount($0) }
    }

    private func detailPage(_ plan: LedgerInstallmentPlan) -> some View {
        let amounts = detailAmountTexts(plan)
        return VStack(spacing: 0) {
            header(title: "消费分期计划", closeAction: returnFromPlanDetail) {
                Button(action: { openAdvance(plan) }) {
                    Text("提前入账")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle((plan.archivedAt != nil || pendingTerms(plan).isEmpty) ? Color.secondary : Color.primary)
                        .frame(width: 77, height: 34)
                        .background(card, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(plan.archivedAt != nil || pendingTerms(plan).isEmpty)
                .accessibilityLabel("提前入账分期期数")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("消费分期计划，\(plan.name)")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                        summaryCard("已入账本金", amountText: amounts[0])
                        summaryCard("已入账利息", amountText: amounts[1])
                        summaryCard("待入账本金", amountText: amounts[2])
                        summaryCard("待入账利息", amountText: amounts[3])
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 11.5)

                    VStack(spacing: 0) {
                        ForEach(Array(plan.terms.enumerated()), id: \.element.id) { index, term in
                            termRow(term, exact: usesExactMilles(plan))
                            if index < plan.terms.count - 1 { separator.padding(.leading, 15) }
                        }
                    }
                    .background(card, in: RoundedRectangle(cornerRadius: 22))
                    .padding(.horizontal, 16)
                    .padding(.top, 13)

                }
            }
        }
    }

    private var missingPlanReturnTitle: String {
        switch state.detailReturnPage {
        case .manager: return "返回分期列表"
        case .archived: return "返回已归档分期"
        case .external: return "返回账单详情"
        }
    }

    private var missingPlanPage: some View {
        VStack(spacing: 12) {
            Text("找不到这个分期计划")
                .font(.system(size: 14, weight: .semibold))
            Button(missingPlanReturnTitle) { returnFromPlanDetail() }
                .buttonStyle(.plain).foregroundStyle(.blue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var formHeader: some View {
        ZStack {
            HStack {
                Button(action: cancelForm) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isEditingSettings ? "取消编辑消费分期" : "取消创建消费分期")
                Spacer()
                Button(action: createPlan) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.85))
                        .frame(width: 34, height: 34)
                        .background(accent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canCreate)
                .opacity(canCreate ? 1 : 0.55)
                .accessibilityLabel(isEditingCore ? "保存修改分期" : isEditingSettings ? "保存分期设置" : "保存消费分期")
            }
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    Text(isEditingSettings ? "修改分期" : "消费分期").font(.system(size: 13, weight: .semibold))
                    Button { state.showsFormInfo.toggle() } label: {
                        Image(systemName: "questionmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $state.showsFormInfo) {
                        Text(isEditingSettings
                            ? (isEditingCore ? "当前可修改尚未实际入账的默认 2 位小数计划的名称、本金、利息、期数、起始期、日期、账户和分类。精度与欠款设置保持原值。默认规则、从第 1 期开始且尚无实际或历史入账的计划可修改报销、统计设置、已有标签和备注；这些属性须与核心或计算设置分开保存。仅修改计算设置时沿现有设置流程，不能与核心信息同时保存；含历史期的计划暂不支持修改计算设置。保存只更新计划，仍需手动确认才生成实际账单。" : "当前仅能修改尚未入账、2 位小数分期计划的舍入、差额纳入、利息入账和利息占额设置。名称、本金、总利息、期数、账户、分类、日期、备注、精度、报销、统计设置与标签保持原值。保存只重新计算计划金额，仍需在详情中手动确认入账。整数、1 位、3 位、已有实际入账、包含历史期、提前计欠或额度恢复的计划暂不支持编辑。")
                            : "支持整数、1 位、2 位和 3 位小数的有限分期规则。整数、1 位和 3 位仅支持四舍五入、差额纳入首期及利息按期入账和占额；整数可选择利息是否保留两位小数。3 位计划详情和成功提示显示计划精确金额，实际账单逐项四舍五入到分，还款草稿按实际账单金额填写。表单预览保留两位小数。从后续期数开始仅限 2 位小数默认规则，之前各期按已入账展示但不生成实际账单；符合默认 2 位小数规则且尚无实际账单的计划可编辑核心信息，历史期会重新计算。已完结、归档或使用提前计欠/额度恢复的计划不开放核心编辑。提前计入欠款和额度恢复仅支持从第 1 期开始、2 位小数、利息按期入账；额度恢复另限本金按期计欠、利息按期占额，且不能超过本金。提前计欠属于只读余额展示，实际还款暂按已生成账单金额处理。创建时可设置报销、收支统计、预算和已有标签；标签选择完成前仅修改草稿；明确新建或管理标签会即时保存标签定义，取消分期不会回滚这些标签变更。默认 2 位小数、从第 1 期开始、尚无实际或历史入账且未提前计欠的计划可修改这些属性；须与核心或计算设置分开保存。未来待入账期只有手动确认才生成账单，不会自动执行。")
                            .font(.system(size: 11))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .frame(width: 240)
                    }
                    .accessibilityLabel(isEditingSettings ? "修改分期支持范围" : "消费分期支持范围")
                }
                .frame(maxWidth: .infinity, alignment: .center)
                Text(isEditingSettings ? "将按照新的配置重新生成分期账单" : "购买商品时申请的分期")
                    .font(.system(size: 8.5))
                    .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.33 : 0.5))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .frame(height: 50)
    }

    private func header<Right: View>(title: String, closeAction: @escaping () -> Void, hideForSettings: Bool = false, @ViewBuilder right: () -> Right) -> some View {
        ZStack {
            HStack {
            if hideForSettings { Color.clear.frame(width: 34, height: 34) } else {
                Button(action: closeAction) {
                    ReplicaIcon(name: "filter_record_close", size: 28)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭消费分期")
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

    private func planCard(_ plan: LedgerInstallmentPlan) -> some View {
        let postedCount = plan.terms.filter(isTermPosted).count
        let amounts = planContractTexts(plan)
        return Button { openPlanDetail(plan.id, returningTo: .manager) } label: {
            ReplicaInstallmentPlanCard(row: planCardValue(plan))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(plan.name)，\(amounts.total)，含利息\(amounts.interest)，\(postedCount)/\(plan.terms.count)期")
        .contextMenu {
            Button("编辑") { beginSettingsEdit(plan) }
            if isPlanCompleted(plan) {
                Button("归档") { setArchived(plan.id, archived: true) }
            } else {
                Button("完结") { requestFinish(plan) }
            }
            Button("删除", role: .destructive) { requestDelete(plan.id) }
        }
        .accessibilityAction(named: Text("编辑分期设置")) { beginSettingsEdit(plan) }
        .accessibilityAction(named: Text(isPlanCompleted(plan) ? "归档分期计划" : "完结分期计划")) {
            if isPlanCompleted(plan) { setArchived(plan.id, archived: true) }
            else { requestFinish(plan) }
        }
        .accessibilityAction(named: Text("删除分期计划")) { requestDelete(plan.id) }
    }

    private func summaryCard(_ title: String, amountText: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.34 : 0.55))
            Text(amountText)
                .font(.system(size: 13, weight: .regular))
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 53.5, alignment: .leading)
        .background(card, in: RoundedRectangle(cornerRadius: 18))
    }

    private func termRow(_ term: LedgerInstallmentTerm, exact: Bool) -> some View {
        let amounts = termAmountTexts(term, exact: exact)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text("第 \(term.sequence) 期").font(.system(size: 13, weight: .semibold))
                    if isTermPosted(term) {
                        Text(term.closedWithoutPostingAt != nil ? "直接完结（未入账）" : "已入账")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text("本金：\(amounts[0])，利息：\(amounts[1])")
                    .font(.system(size: 10.5)).foregroundStyle(termCaptionColor)
                ForEach(Array(termDateLines(term).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 10.5)).foregroundStyle(termCaptionColor)
                }
            }
            .offset(y: 3.5)
            Spacer(minLength: 8)
            Text(amounts[2])
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
        }
        .padding(.leading, 15)
        .padding(.trailing, 15)
        .frame(maxWidth: .infinity, minHeight: 61.5, alignment: .leading)
    }

    private func termDateLines(_ term: LedgerInstallmentTerm) -> [String] {
        var lines = ["计划入账时间：\(longDate(term.plannedAt))"]
        let references: [(String, UUID)] = [
            term.postedPrincipalEntryID.map { ("本金", $0) },
            term.postedInterestEntryID.map { ("利息", $0) }
        ].compactMap { $0 }
        guard !references.isEmpty else { return lines }
        let dates = references.map { label, id in
            (label, store.entries.first(where: { $0.id == id })?.date)
        }
        if let first = dates.first?.1, dates.allSatisfy({ $0.1 == first }) {
            lines.append("账单日期：\(longDate(first))")
        } else {
            lines.append(contentsOf: dates.map { label, date in
                "\(label)账单日期：\(date.map(longDate) ?? "不可用")"
            })
        }
        return lines
    }

    private func formRow(_ title: String, subtitle: String? = nil, value: String, drawsCard: Bool = true, creationOnly: Bool = false, coreEditable: Bool = false, metadataEditable: Bool = false, action: (() -> Void)? = nil) -> some View {
        let effectiveAction = creationOnly && isEditingSettings && !(isEditingCore && coreEditable) && !(metadataEditable && canEditMetadata) ? nil : action
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14))
                if let subtitle { Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            if let action = effectiveAction {
                Button(action: action) {
                    HStack(spacing: 5) {
                        Text(value).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.43 : 0.72))
                    .frame(maxWidth: 275, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title)，\(value)")
            } else {
                Text(value)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.43 : 0.5))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: subtitle == nil ? (drawsCard ? 40.5 : 40) : 49.5, alignment: .leading)
        .contentShape(Rectangle())
        .background {
            if drawsCard {
                RoundedRectangle(cornerRadius: subtitle == nil ? 20 : 22).fill(card)
            }
        }
    }

    private func formCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(card, in: RoundedRectangle(cornerRadius: 20))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.5))
            .padding(.leading, 1)
            .padding(.top, 12)
            .padding(.bottom, 6)
    }

    private var separator: some View {
        Rectangle().fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)).frame(height: 0.5)
    }

    @ViewBuilder private var overlays: some View {
        if state.showsPrincipalDebtOptions {
            optionPopoverOverlay(
                options: ["分期计入", "创建时一次性计入"], anchorKey: "principalDebt",
                close: { state.showsPrincipalDebtOptions = false },
                select: { title in
                    state.principalDebtMode = title == "创建时一次性计入" ? .upfront : nil
                    if state.principalDebtMode != .upfront { state.interestDebtMode = nil }
                    state.validationMessage = nil
                    state.closeOptionMenus()
                }
            )
        } else if state.showsInterestDebtOptions {
            optionPopoverOverlay(
                options: ["分期计入", "创建时一次性计入"], anchorKey: "interestDebt",
                close: { state.showsInterestDebtOptions = false },
                select: { title in
                    state.interestDebtMode = title == "创建时一次性计入" ? .upfront : nil
                    state.validationMessage = nil
                    state.closeOptionMenus()
                }
            )
        } else if state.showsPrecisionOptions {
            optionPopoverOverlay(
                options: ["整数", "小数点后 1 位", "小数点后 2 位", "小数点后 3 位"],
                anchorKey: "precision",
                close: { state.showsPrecisionOptions = false },
                select: { title in
                    let values = ["整数": 0, "小数点后 1 位": 1, "小数点后 2 位": 2, "小数点后 3 位": 3]
                    guard let precision = values[title] else { return }
                    state.precisionDigits = precision
                    state.validationMessage = nil
                    state.closeOptionMenus()
                }
            )
        } else if state.showsInterestBookingOptions {
            optionPopoverOverlay(
                options: ["分期入账", "全部入账到首期"],
                anchorKey: "interestBooking",
                close: { state.showsInterestBookingOptions = false },
                select: { title in
                    state.interestBookingMode = title == "全部入账到首期" ? "first" : "period"
                    state.showsInterestBookingOptions = false
                }
            )
        } else if state.showsInterestOccupancyOptions {
            optionPopoverOverlay(
                options: ["分期占用", "创建时一次性占用"],
                anchorKey: "interestOccupancy",
                close: { state.showsInterestOccupancyOptions = false },
                select: { title in
                    state.interestCreditOccupancyMode = title == "创建时一次性占用" ? "upfront" : "period"
                    state.showsInterestOccupancyOptions = false
                }
            )
        } else if state.showsRoundingOptions {
            optionPopoverOverlay(
                options: ReplicaInstallmentRoundingMethod.allCases.map(\.title),
                anchorKey: "rounding",
                close: { state.showsRoundingOptions = false },
                select: { title in
                    guard let method = ReplicaInstallmentRoundingMethod.allCases.first(where: { $0.title == title }) else { return }
                    state.roundingMode = composedRoundingMode(method: method)
                    state.showsRoundingOptions = false
                }
            )
        } else if state.showsRemainderOptions {
            optionPopoverOverlay(
                options: ReplicaInstallmentRemainderLocation.allCases.map(\.title),
                anchorKey: "remainder",
                close: { state.showsRemainderOptions = false },
                select: { title in
                    guard let remainder = ReplicaInstallmentRemainderLocation.allCases.first(where: { $0.title == title }) else { return }
                    state.roundingMode = composedRoundingMode(remainder: remainder)
                    state.showsRemainderOptions = false
                }
            )
        } else if let inputKind = state.inputKind {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.closeInput() }
                ReplicaInstallmentTextInputPanel(
                    title: inputTitle(inputKind),
                    placeholder: inputPlaceholder(inputKind),
                    helper: inputHelper(inputKind),
                    text: $state.inputText,
                    error: state.inputError,
                    close: { state.closeInput() },
                    confirm: confirmInput
                )
            }
        } else if state.showsAccountPicker {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.showsAccountPicker = false }
                ReplicaInstallmentAccountPicker(
                    accounts: eligibleAccounts,
                    selectedID: state.accountID,
                    close: { state.showsAccountPicker = false },
                    select: { id in state.accountID = id; state.showsAccountPicker = false }
                )
            }
        } else if state.showsCategoryPicker {
            ZStack {
                Color.black.opacity(0.32).frame(width: 616, height: 616)
                ReplicaCategoryPanel(
                    store: store,
                    kind: .expense,
                    selectedID: state.categoryID,
                    selectedName: categoryName(state.categoryID),
                    bookID: activeBookID,
                    allowsManage: false,
                    presentsParentCategory: false,
                    categoryLabelSize: 9,
                    title: "选择分类",
                    close: { state.showsCategoryPicker = false },
                    manage: {},
                    confirm: { category in state.categoryID = category.id; state.showsCategoryPicker = false; return nil }
                )
            }
        } else if state.showsTagPicker {
            ZStack {
                Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { state.showsTagPicker = false }
                ReplicaTagPanel(
                    store: store, selectedIDs: state.tagIDs,
                    allowsTagCreation: true, allowsTagManagement: true,
                    selectsCreatedTag: false, alwaysShowsGroupHeaders: true,
                    close: { state.showsTagPicker = false },
                    manage: {
                        state.showsTagPicker = false
                        state.page = .tagManagement
                    },
                    confirm: { selected in
                        guard !isEditingSettings || canEditMetadata else { return "这个计划当前不支持修改标签。" }
                        guard let bookID = activeBookID, selected.allSatisfy({ id in
                            store.tags.contains { $0.id == id && $0.isAvailable(in: bookID) && $0.isArchived != true }
                        }) else { return "所选标签已失效，请取消后重新选择。" }
                        state.tagIDs = selected
                        state.validationMessage = nil
                        state.showsTagPicker = false
                        return nil
                    }
                )
            }
        } else if state.showsDatePicker {
            ZStack {
                Color.black.opacity(0.32).frame(width: 616, height: 616)
                ReplicaDatePanel(
                    date: Binding(get: { state.firstPlannedAt }, set: { state.firstPlannedAt = preservingTime(of: state.firstPlannedAt, on: $0) }),
                    close: { state.showsDatePicker = false },
                    confirm: { state.showsDatePicker = false },
                    title: "首期入账时间"
                )
            }
        }
    }

    private func optionPopoverOverlay(options: [String], anchorKey: String, close: @escaping () -> Void, select: @escaping (String) -> Void) -> some View {
        GeometryReader { geometry in
            let panelWidth: CGFloat = 124
            let panelHeight = CGFloat(options.count) * 37 + CGFloat(max(0, options.count - 1)) * 0.5
            let anchor = state.optionMenuAnchors[anchorKey] ?? CGRect(x: 450, y: 420, width: 150, height: 50)
            let preferredTop = anchor.maxY - 8
            let opensBelow = preferredTop + panelHeight + 4 <= geometry.size.height
            let centerY = opensBelow ? preferredTop + panelHeight / 2 : max(panelHeight / 2 + 4, anchor.minY - panelHeight / 2)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                ReplicaInstallmentOptionPopover(options: options, select: select)
                    .frame(width: panelWidth, height: panelHeight)
                    .position(x: geometry.size.width - panelWidth / 2, y: centerY)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private var canCreate: Bool { activeBookID != nil }

    private func formAmountText(_ minor: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: Decimal(minor) / 100)) ?? Money.inputString(minor)
    }

    private var principalDisplay: String {
        guard let value = Money.parseMinorUnits(state.principalText) else { return state.principalText.isEmpty ? "点此设置" : state.principalText }
        return formAmountText(value)
    }

    private var interestDisplay: String {
        guard let amount = Money.parseMinorUnits(state.interestText) else {
            return state.interestText.isEmpty ? "点此设置" : state.interestText
        }
        return amount > 0 || isEditingSettings ? formAmountText(amount) : Money.inputString(amount)
    }

    private var restorationDisplay: String {
        guard let value = Money.parseMinorUnits(state.creditRestorationText) else { return "点此设置(可不填)" }
        return formAmountText(value)
    }

    private var selectedPrincipalDebtTitle: String { state.principalDebtMode == .upfront ? "创建时计入" : "分期计入" }
    private var selectedInterestDebtTitle: String { state.interestDebtMode == .upfront ? "创建时计入" : "分期计入" }

    private func amountInputText(_ kind: ReplicaInstallmentAmountKind) -> String {
        switch kind {
        case .principal: return state.principalText
        case .interest: return state.interestText
        case .restoration: return state.creditRestorationText
        }
    }

    private func openRestorationInput() {
        guard state.precisionDigits == 2, (Int(state.startTermText) ?? 1) == 1,
              state.interestBookingMode == "period", state.interestCreditOccupancyMode == "period",
              state.principalDebtMode != .upfront, state.interestDebtMode != .upfront else {
            state.notice = "额度恢复目前仅支持从第 1 期开始、2 位小数、利息分期入账、欠款与额度均按期计入的计划。"
            return
        }
        state.page = .amount(.restoration)
    }

    private var deleteConfirmationTitle: String {
        guard let plan = state.pendingDeleteSnapshot else { return "确定删除此分期？" }
        return plan.archivedAt != nil || isPlanCompleted(plan) ? "删除分期" : "确定删除此分期？"
    }

    private var deleteConfirmationMessage: String {
        guard let plan = state.pendingDeleteSnapshot else { return "" }
        if plan.archivedAt != nil { return "请选择是否需要保留此计划已自动生成的账单。" }
        let message = "您正在执行分期计划「\(plan.name)」的删除操作，删除此计划会同时删除所有已入账的分期账单。"
        return isPlanCompleted(plan) ? message + "\n\n您也可以选择将分期计划归档，已入账账单不受影响。" : message
    }

    private func coreEditRestriction(_ plan: LedgerInstallmentPlan) -> String? {
        guard plan.bookID == activeBookID, !plan.terms.isEmpty else { return "请在计划所属账本中重新打开编辑。" }
        guard plan.archivedAt == nil, !isPlanCompleted(plan),
              !plan.terms.contains(where: { $0.closedWithoutPostingAt != nil }) else {
            return "已完成、直接完结或归档的计划当前不能修改核心信息。"
        }
        guard plan.terms.allSatisfy({ $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil }) else {
            return "这个计划已有实际账单，当前不能修改核心信息。"
        }
        guard (plan.precisionDigits ?? 2) == 2,
              plan.roundingMode == "half-up-2dp-remainder-first",
              plan.interestBookingMode == "period", plan.interestCreditOccupancyMode == "period" else {
            return "核心信息编辑当前仅支持默认 2 位小数、四舍五入、差额纳入首期及利息按期入账和占额的计划。"
        }
        guard plan.principalDebtMode != .upfront, plan.interestDebtMode != .upfront,
              (plan.creditRestorationMinor ?? 0) == 0 else {
            return "提前计欠或额度恢复的计划当前不能修改核心信息。"
        }
        guard LedgerInstallmentDomain.canReplaceUnpostedCore(plan) else {
            return "这个计划的精度、利息或欠款设置暂不支持核心信息编辑。"
        }
        return nil
    }

    private func settingsEditRestriction(_ plan: LedgerInstallmentPlan) -> String? {
        guard plan.bookID == activeBookID else { return "请在计划所属账本中打开编辑。" }
        guard !plan.terms.isEmpty else { return "这个分期计划暂不可编辑，请保留原计划后检查。" }
        guard plan.archivedAt == nil, !isPlanCompleted(plan), !plan.terms.contains(where: { $0.closedWithoutPostingAt != nil }) else {
            return "已完成、已归档或直接完结的分期计划当前不能修改计算设置。"
        }
        guard plan.principalDebtMode != .upfront, plan.interestDebtMode != .upfront, (plan.creditRestorationMinor ?? 0) == 0 else {
            return "这个分期计划使用了提前计入欠款或额度恢复设置，当前暂不支持修改计算设置。"
        }
        guard (plan.startTerm ?? 1) == 1, !plan.terms.contains(where: { $0.isHistoricalBeforeStart == true }) else {
            return "这个分期计划包含开始期数之前的历史期，当前暂不支持修改计算设置。"
        }
        guard plan.terms.allSatisfy({ $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil }) else {
            return "这个分期计划已有期数入账，当前不能修改计算设置。"
        }
        guard (plan.precisionDigits ?? 2) == 2 else {
            return "当前只支持编辑尚未入账的 2 位小数计划。整数、1 位和 3 位小数计划暂不支持编辑。"
        }
        return nil
    }

    private func beginSettingsEdit(_ selected: LedgerInstallmentPlan) {
        guard let plan = plans.first(where: { $0.id == selected.id && $0.bookID == activeBookID }) else {
            state.notice = "找不到这个分期计划，请重新打开列表。"
            return
        }
        let editsCore = coreEditRestriction(plan) == nil
        if !editsCore, !LedgerInstallmentDomain.canUpdateUnpostedMetadata(plan),
           let reason = settingsEditRestriction(plan) { state.notice = reason; return }
        let returnPage = state.page
        state.clearForm()
        state.editsCoreFields = editsCore
        state.name = plan.name
        state.principalText = Money.inputString(plan.principalMinor)
        state.interestText = Money.inputString(plan.interestMinor)
        state.roundingMode = plan.roundingMode
        state.interestBookingMode = plan.interestBookingMode
        state.interestCreditOccupancyMode = plan.interestCreditOccupancyMode
        state.precisionDigits = plan.precisionDigits ?? 2
        state.integerInterestRounding = plan.integerInterestRounding
        state.principalDebtMode = plan.principalDebtMode
        state.interestDebtMode = plan.interestDebtMode
        state.creditRestorationText = plan.creditRestorationMinor.map(Money.inputString) ?? ""
        state.termCountText = String(plan.terms.count)
        state.startTermText = String(plan.startTerm ?? 1)
        state.note = plan.note
        state.noteIsExplicitlyEmpty = plan.noteIsExplicitlyEmpty == true
        state.noteTouched = false
        state.isReimbursable = plan.isReimbursable ?? false
        state.excludeFromIncomeExpense = plan.excludeFromIncomeExpense ?? false
        state.excludeFromBudget = plan.excludeFromBudget ?? false
        state.tagIDs = Set(plan.tagIDs ?? [])
        state.accountID = plan.creditAccountID
        state.categoryID = plan.categoryID
        state.firstPlannedAt = plan.terms[0].plannedAt
        state.editReturnPage = returnPage
        state.editingPlanSnapshot = plan
        state.page = .create
    }

    private func cancelForm() {
        let returnPage = isEditingSettings ? state.editReturnPage : .manager
        state.clearForm()
        state.page = returnPage
    }

    private func saveSettingsChanges(_ original: LedgerInstallmentPlan) {
        func fail(_ message: String) {
            state.validationMessage = message
            state.notice = message
        }
        guard let current = plans.first(where: { $0.id == original.id && $0.bookID == activeBookID }) else {
            fail("找不到当前账本中的原计划，请取消后重新打开。")
            return
        }
        if let reason = settingsEditRestriction(current) { fail(reason); return }
        guard current == original else {
            fail("分期计划已发生变化，请取消后重新打开编辑。")
            return
        }
        guard state.precisionDigits == 2, supportedRoundingModes.contains(state.roundingMode),
              ["period", "first"].contains(state.interestBookingMode),
              ["period", "upfront"].contains(state.interestCreditOccupancyMode) else {
            fail("当前只能修改 2 位小数计划的舍入、差额纳入和利息设置，请检查选项。")
            return
        }
        if let error = store.updateUnpostedInstallmentSettings(
            planID: original.id,
            roundingMode: state.roundingMode,
            interestBookingMode: state.interestBookingMode,
            interestCreditOccupancyMode: state.interestCreditOccupancyMode
        ) {
            fail(error)
            return
        }
        state.clearForm()
        openPlanDetail(original.id, returningTo: .manager)
    }

    private func metadataMatches(_ plan: LedgerInstallmentPlan) -> Bool {
        state.isReimbursable == (plan.isReimbursable ?? false) &&
        state.excludeFromIncomeExpense == (plan.excludeFromIncomeExpense ?? false) &&
        state.excludeFromBudget == (plan.excludeFromBudget ?? false) &&
        state.tagIDs == Set(plan.tagIDs ?? [])
    }

    private func saveMetadataChanges(_ original: LedgerInstallmentPlan) {
        func fail(_ message: String) {
            state.validationMessage = message
            state.notice = message
        }
        guard activeBookID == original.bookID,
              let current = activePlans.first(where: { $0.id == original.id && $0.bookID == original.bookID }),
              current == original, LedgerInstallmentDomain.canUpdateUnpostedMetadata(current) else {
            fail("当前计划暂不能修改报销、统计、标签或备注，或计划已变化，请取消后重新打开。")
            return
        }
        guard state.name == original.name,
              Money.parseMinorUnits(state.principalText) == original.principalMinor,
              Money.parseMinorUnits(state.interestText) == original.interestMinor,
              state.accountID == original.creditAccountID, state.categoryID == original.categoryID,
              Int(state.termCountText) == original.terms.count,
              Int(state.startTermText) == (original.startTerm ?? 1),
              state.firstPlannedAt == original.terms.first?.plannedAt,
              state.roundingMode == original.roundingMode,
              state.interestBookingMode == original.interestBookingMode,
              state.interestCreditOccupancyMode == original.interestCreditOccupancyMode,
              state.precisionDigits == (original.precisionDigits ?? 2),
              state.integerInterestRounding == original.integerInterestRounding,
              state.principalDebtMode == original.principalDebtMode,
              state.interestDebtMode == original.interestDebtMode,
              (Money.parseMinorUnits(state.creditRestorationText) ?? 0) == (original.creditRestorationMinor ?? 0) else {
            fail("报销、统计、标签和备注须与核心信息、计算设置分开保存；本次没有修改计划。")
            return
        }
        guard state.noteTouched ||
              (state.note == original.note && state.noteIsExplicitlyEmpty == (original.noteIsExplicitlyEmpty == true)) else {
            fail("备注状态已变化，请重新打开备注输入后确认；本次没有修改计划。")
            return
        }
        let metadata = LedgerInstallmentPlanMetadataDraft(
            isReimbursable: state.isReimbursable,
            excludeFromIncomeExpense: state.excludeFromIncomeExpense,
            excludeFromBudget: state.excludeFromBudget,
            tagIDs: state.tagIDs.sorted { $0.uuidString < $1.uuidString },
            note: state.noteTouched ? state.note : nil
        )
        let confirmedAt = ReplicaPreviewClock.now
        if let error = store.updateUnpostedInstallmentMetadata(
            expectedPlan: original, expectedBookID: original.bookID, metadata: metadata, now: confirmedAt
        ) { fail(error); return }
        state.clearForm()
        state.page = .manager
    }

    private func saveCoreChanges(_ original: LedgerInstallmentPlan) {
        func fail(_ message: String) {
            state.validationMessage = message
            state.notice = message
        }
        guard activeBookID == original.bookID,
              let current = activePlans.first(where: { $0.id == original.id && $0.bookID == original.bookID }),
              current == original else {
            fail("账本或分期计划已发生变化，请取消后重新打开编辑。")
            return
        }
        if let reason = coreEditRestriction(current) { fail(reason); return }
        let name = state.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { fail("请输入 1 至 60 个字符的分期名称。"); return }
        guard let accountID = state.accountID, eligibleAccounts.contains(where: { $0.id == accountID }) else {
            fail("请选择当前账本中可用的人民币信用卡。"); return
        }
        guard let categoryID = state.categoryID, eligibleCategories.contains(where: { $0.id == categoryID }) else {
            fail("请选择当前账本中有效的支出分类。"); return
        }
        guard let principal = Money.parseMinorUnits(state.principalText), principal > 0,
              let interest = Money.parseMinorUnits(state.interestText) else {
            fail("请输入有效的正数本金和非负利息金额。"); return
        }
        guard let termCount = Int(state.termCountText), (1...LedgerInstallmentDomain.maximumTermCount).contains(termCount),
              let startTerm = Int(state.startTermText), (1...termCount).contains(startTerm) else {
            fail("请检查总期数和开始期数，开始期数须在第 1 期至总期数之间。"); return
        }
        guard state.note == original.note, state.precisionDigits == (original.precisionDigits ?? 2),
              state.integerInterestRounding == original.integerInterestRounding,
              state.principalDebtMode == original.principalDebtMode, state.interestDebtMode == original.interestDebtMode,
              (Money.parseMinorUnits(state.creditRestorationText) ?? 0) == (original.creditRestorationMinor ?? 0) else {
            fail("本次只开放已支持的核心信息编辑，请保持备注、精度和欠款设置不变。"); return
        }
        let coreChanged = name != original.name || principal != original.principalMinor || interest != original.interestMinor ||
            accountID != original.creditAccountID || categoryID != original.categoryID || termCount != original.terms.count ||
            startTerm != (original.startTerm ?? 1) || state.firstPlannedAt != original.terms[0].plannedAt
        let settingsChanged = state.roundingMode != original.roundingMode || state.interestBookingMode != original.interestBookingMode ||
            state.interestCreditOccupancyMode != original.interestCreditOccupancyMode
        if settingsChanged {
            guard !coreChanged else {
                fail("暂不能同时修改核心信息和计算设置，请分别保存；本次没有修改计划。")
                return
            }
            // Keep the previous GH behavior and guards, including the history
            // restriction, when this is strictly a settings-only edit.
            saveSettingsChanges(original)
            return
        }
        let draft = LedgerInstallmentPlanDraft(
            id: original.id, bookID: original.bookID, name: name,
            creditAccountID: accountID, categoryID: categoryID,
            principalMinor: principal, termCount: termCount, interestMinor: interest,
            roundingMode: original.roundingMode, interestBookingMode: original.interestBookingMode,
            interestCreditOccupancyMode: original.interestCreditOccupancyMode,
            debtMode: LedgerInstallmentDomain.supportedDebtMode, startTerm: startTerm,
            firstPlannedAt: state.firstPlannedAt, note: original.note,
            precisionDigits: original.precisionDigits ?? 2, integerInterestRounding: original.integerInterestRounding,
            principalMilles: original.principalMilles, interestMilles: original.interestMilles,
            principalDebtMode: original.principalDebtMode, interestDebtMode: original.interestDebtMode,
            creditRestorationMinor: original.creditRestorationMinor,
            isReimbursable: original.isReimbursable,
            excludeFromIncomeExpense: original.excludeFromIncomeExpense,
            excludeFromBudget: original.excludeFromBudget, tagIDs: original.tagIDs,
            noteIsExplicitlyEmpty: original.noteIsExplicitlyEmpty
        )
        let confirmedAt = ReplicaPreviewClock.now
        if let error = store.replaceUnpostedInstallmentPlan(
            expectedPlan: original, expectedBookID: original.bookID, draft: draft, now: confirmedAt
        ) { fail(error); return }
        state.clearForm()
        state.page = .manager
    }

    private func beginCreate() {
        guard activeBookID != nil else { return }
        state.beginForm(date: ReplicaPreviewClock.now)
    }

    private func openPlanDetail(_ id: UUID, returningTo origin: ReplicaInstallmentsUIState.DetailReturnPage) {
        guard plans.contains(where: { $0.id == id && $0.bookID == activeBookID }) else {
            state.notice = "找不到当前账本中的分期计划。"; return
        }
        state.detailReturnPage = origin
        state.page = .detail(id)
    }

    private func returnFromPlanDetail() {
        switch state.detailReturnPage {
        case .external: close()
        case .archived: state.page = .archived
        case .manager: state.page = .manager
        }
    }

    private func createPlan() {
        if let original = state.editingPlanSnapshot {
            let metadataChanged = !metadataMatches(original) || state.note != original.note ||
                state.noteIsExplicitlyEmpty != (original.noteIsExplicitlyEmpty == true)
            if metadataChanged { saveMetadataChanges(original); return }
            if isEditingCore { saveCoreChanges(original) }
            else { saveSettingsChanges(original) }
            return
        }
        guard (0...3).contains(state.precisionDigits) else {
            state.validationMessage = "请选择有效的计算精度。"
            state.notice = state.validationMessage
            return
        }
        if state.precisionDigits != 2 &&
            (state.roundingMode != "half-up-2dp-remainder-first" ||
             state.interestBookingMode != "period" || state.interestCreditOccupancyMode != "period") {
            let message = "整数、1 位和 3 位小数目前仅支持四舍五入、差额纳入首期、利息分期入账和分期占用额度。请调整选项后保存。"
            state.validationMessage = message
            state.notice = message
            return
        }
        guard let bookID = activeBookID else { state.validationMessage = "请先选择有效账本。"; return }
        let name = state.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { state.validationMessage = "请输入 1 至 60 个字符的分期名称。"; return }
        guard let accountID = state.accountID, eligibleAccounts.contains(where: { $0.id == accountID }) else {
            state.validationMessage = "请选择当前账本中可用的人民币信用卡。"; return
        }
        guard let categoryID = state.categoryID, eligibleCategories.contains(where: { $0.id == categoryID }) else {
            state.validationMessage = "请选择当前账本中有效的支出分类。"; return
        }
        guard let principal = Money.parseMinorUnits(state.principalText), principal > 0 else {
            state.validationMessage = "请输入有效的正数本金。"; return
        }
        guard let interest = Money.parseMinorUnits(state.interestText) else {
            state.validationMessage = "请输入有效的非负利息金额。"; return
        }
        guard let termCount = Int(state.termCountText), (1...LedgerInstallmentDomain.maximumTermCount).contains(termCount) else {
            state.validationMessage = "期数必须在 1 至 \(LedgerInstallmentDomain.maximumTermCount) 期内。"; return
        }
        guard let startTerm = Int(state.startTermText), (1...termCount).contains(startTerm) else {
            state.validationMessage = "开始生成账单的期数须在第 1 期至总期数之间。"; return
        }
        if startTerm > 1 &&
            (state.precisionDigits != 2 || state.roundingMode != "half-up-2dp-remainder-first" ||
             state.interestBookingMode != "period" || state.interestCreditOccupancyMode != "period") {
            let message = "从后续期数开始目前仅支持 2 位小数、四舍五入、差额纳入首期及利息分期入账和分期占额。请调整选项后保存。"
            state.validationMessage = message
            state.notice = message
            return
        }
        let restorationMinor: Int64
        if state.creditRestorationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { restorationMinor = 0 }
        else if let parsed = Money.parseMinorUnits(state.creditRestorationText), parsed <= principal { restorationMinor = parsed }
        else { state.validationMessage = "恢复额度须为 0 至分期本金之间的金额。"; return }
        let usesGISettings = state.principalDebtMode == .upfront || state.interestDebtMode == .upfront || restorationMinor > 0
        if usesGISettings && (state.precisionDigits != 2 || startTerm != 1 || state.interestBookingMode != "period") {
            let message = "提前计入欠款和额度恢复目前仅支持从第 1 期开始、2 位小数且利息分期入账的计划。请调整选项后保存。"
            state.validationMessage = message; state.notice = message; return
        }
        if state.principalDebtMode != .upfront && state.interestDebtMode == .upfront {
            state.validationMessage = "利息创建时计入欠款须同时选择本金创建时计入。"; return
        }
        if usesGISettings && state.interestCreditOccupancyMode == "upfront" && state.interestDebtMode != .upfront {
            state.validationMessage = "当前提前占用利息额度的组合须同时选择本金和利息创建时计入欠款。"; return
        }
        if restorationMinor > 0 && (state.principalDebtMode == .upfront || state.interestDebtMode == .upfront || state.interestCreditOccupancyMode != "period") {
            state.validationMessage = "额度恢复当前只支持本金与利息按期计入欠款、利息分期占额的计划。"; return
        }
        guard supportedRoundingModes.contains(state.roundingMode) else {
            state.validationMessage = "请选择有效的舍入方式和差额归属。"; return
        }
        guard ["period", "first"].contains(state.interestBookingMode),
              ["period", "upfront"].contains(state.interestCreditOccupancyMode) else {
            state.validationMessage = "请选择有效的利息入账和额度占用方式。"; return
        }
        let draft = LedgerInstallmentPlanDraft(
            bookID: bookID,
            name: name,
            creditAccountID: accountID,
            categoryID: categoryID,
            principalMinor: principal,
            termCount: termCount,
            interestMinor: interest,
            roundingMode: state.roundingMode,
            interestBookingMode: state.interestBookingMode,
            interestCreditOccupancyMode: state.interestCreditOccupancyMode,
            debtMode: LedgerInstallmentDomain.supportedDebtMode,
            startTerm: startTerm,
            firstPlannedAt: state.firstPlannedAt,
            note: state.note,
            precisionDigits: state.precisionDigits,
            integerInterestRounding: state.precisionDigits == 0 ? (state.integerInterestRounding ?? true) : nil,
            principalDebtMode: state.principalDebtMode,
            interestDebtMode: state.principalDebtMode == .upfront ? state.interestDebtMode : nil,
            creditRestorationMinor: Money.parseMinorUnits(state.creditRestorationText).flatMap { $0 == 0 ? nil : $0 },
            isReimbursable: state.isReimbursable,
            excludeFromIncomeExpense: state.excludeFromIncomeExpense,
            excludeFromBudget: state.excludeFromBudget,
            tagIDs: state.tagIDs.sorted { $0.uuidString < $1.uuidString },
            noteIsExplicitlyEmpty: state.noteIsExplicitlyEmpty ? true : nil
        )
        if let error = onCreate(draft) {
            state.validationMessage = error
            return
        }
        state.page = .manager
        state.clearForm()
    }

    private func openAdvance(_ plan: LedgerInstallmentPlan) {
        guard plan.archivedAt == nil else { state.notice = "已归档的分期计划不能提前入账。"; return }
        let pending = pendingTerms(plan)
        guard !pending.isEmpty else { return }
        state.advancePlanID = plan.id
        state.openInput(.advanceCount, text: "1")
    }

    private func postCapturedTerms() {
        guard let planID = state.advancePlanID,
              let plan = plans.first(where: { $0.id == planID }),
              let count = Int(state.inputText), count > 0 else {
            state.inputError = "请输入有效的入账期数。"
            return
        }
        let captured = Array(pendingTerms(plan).prefix(count))
        guard captured.count == count else {
            state.inputError = "入账期数不能超过当前待入账期数（\(pendingTerms(plan).count)）。"
            return
        }
        guard plan.archivedAt == nil else { state.inputError = "已归档的分期计划不能提前入账。"; return }
        let ids = captured.map(\.id)
        guard let totalMinor = checkedTotal(captured.flatMap { [$0.principalMinor, $0.interestMinor] }) else {
            state.inputError = "分期金额超出支持范围。"
            return
        }
        let successAmountText: String
        if usesExactMilles(plan) {
            var exactParts: [Int64] = []
            for term in captured {
                guard let principal = term.principalMilles, let interest = term.interestMilles else {
                    state.inputError = "精确分期金额暂不可用，请重新打开计划后重试。"
                    return
                }
                exactParts.append(contentsOf: [principal, interest])
            }
            guard let totalMilles = checkedTotal(exactParts) else {
                state.inputError = "分期金额超出支持范围。"
                return
            }
            var formatted = LedgerInstallmentDomain.formatMilles(totalMilles)
            if formatted.contains(".") {
                while formatted.last == "0" { formatted.removeLast() }
                if formatted.last == "." { formatted.removeLast() }
            }
            successAmountText = "¥" + formatted
        } else {
            successAmountText = "¥" + Money.inputString(totalMinor)
        }
        if let error = onPost(plan.id, ids, ReplicaPreviewClock.now) {
            state.inputError = error
            return
        }
        state.closeInput()
        state.advancePlanID = nil
        state.postSuccessPlanID = plan.id
        // Repayment uses actual independently rounded owner component amounts.
        state.postSuccessAmountMinor = totalMinor
        state.postSuccessMessage = "已成功入账 \(ids.count) 期账单，总金额为 \(successAmountText)，是否需要还款？"
    }

    private func openRepaymentEditor() {
        guard state.postSuccessPlanID != nil else { state.dismissPostSuccess(); return }
        state.postSuccessMessage = nil
        state.showsRepaymentEditor = true
    }

    private var isShowingPlanDetail: Bool { if case .detail = state.page { return true }; return false }

    private func isPlanCompleted(_ plan: LedgerInstallmentPlan) -> Bool {
        !plan.terms.isEmpty && plan.terms.allSatisfy(\.isPosted)
    }

    private func requestDelete(_ id: UUID) {
        guard let plan = plans.first(where: { $0.id == id && $0.bookID == activeBookID }) else {
            state.notice = "找不到当前账本中的分期计划。"; return
        }
        state.pendingFinish = nil
        state.pendingDeleteSnapshot = plan
        state.pendingDeleteID = id
    }

    private func setArchived(_ id: UUID, archived: Bool) {
        guard let plan = plans.first(where: { $0.id == id && $0.bookID == activeBookID }) else {
            state.notice = "找不到当前账本中的分期计划。"; return
        }
        guard !archived || isPlanCompleted(plan) else {
            state.notice = "请先完成分期计划，再进行归档。"; return
        }
        guard (plan.archivedAt != nil) != archived else {
            state.notice = "分期计划的归档状态已改变，请重新查看。"; return
        }
        if let error = onSetArchive(plan.id, plan.bookID, archived, ReplicaPreviewClock.now) {
            state.notice = error
        }
    }

    private func requestFinish(_ selected: LedgerInstallmentPlan) {
        guard let plan = activePlans.first(where: { $0.id == selected.id && $0.bookID == activeBookID }), !isPlanCompleted(plan) else {
            state.notice = "这个计划已完成或不在当前活动列表中。"; return
        }
        let pending = pendingTerms(plan)
        guard !pending.isEmpty else { state.notice = "没有待执行的分期期数。"; return }
        clearDeleteRequest()
        state.pendingFinish = ReplicaInstallmentFinishCapture(plan: plan, termIDs: pending.map(\.id))
    }

    private func confirmFinish(_ captured: ReplicaInstallmentFinishCapture, directly: Bool) {
        // Button closures own the complete snapshot even if native dismissal
        // clears the presentation binding before the action is delivered.
        state.pendingFinish = nil
        guard activeBookID == captured.plan.bookID,
              let plan = activePlans.first(where: { $0.id == captured.plan.id && $0.bookID == captured.plan.bookID }),
              plan == captured.plan, pendingTerms(plan).map(\.id) == captured.termIDs else {
            state.notice = "账本或分期计划已发生变化，请重新确认完结。"; return
        }
        let now = ReplicaPreviewClock.now
        if directly {
            if let error = directFinishRestriction(plan) { state.notice = error; return }
            if let error = onClosePending(plan.id, plan.bookID, captured.termIDs, now) { state.notice = error }
            // Direct completion only refreshes Store-backed state. No onPost,
            // owner rows, repayment prompt, or optimistic status changes.
        } else {
            // Finish/generate uses one existing atomic post, but unlike Advance
            // does not show the post-success repayment prompt.
            if let error = onPost(plan.id, captured.termIDs, now) { state.notice = error }
        }
    }

    private func directFinishRestriction(_ plan: LedgerInstallmentPlan) -> String? {
        guard (plan.precisionDigits ?? 2) == 2, (plan.startTerm ?? 1) == 1,
              plan.interestBookingMode == "period", plan.interestCreditOccupancyMode == "period",
              plan.principalDebtMode != .upfront, plan.interestDebtMode != .upfront,
              (plan.creditRestorationMinor ?? 0) == 0,
              plan.terms.allSatisfy({ $0.isHistoricalBeforeStart != true && $0.closedWithoutPostingAt == nil }) else {
            return "直接完结目前仅支持从第 1 期开始、2 位小数、按期入账和占额，且没有历史期、提前计欠或额度恢复的计划。已有实际账单会保留，剩余期不生成账单；其他计划可选择生成剩余账单。"
        }
        return nil
    }

    private func clearDeleteRequest() {
        state.pendingDeleteSnapshot = nil
        state.pendingDeleteID = nil
    }

    private func validatedDeletePlan(_ captured: LedgerInstallmentPlan, requiresArchived: Bool) -> LedgerInstallmentPlan? {
        guard activeBookID == captured.bookID,
              let current = plans.first(where: { $0.id == captured.id && $0.bookID == captured.bookID }),
              current == captured, !requiresArchived || current.archivedAt != nil else {
            clearDeleteRequest()
            state.notice = "账本或分期计划已发生变化，请重新确认删除。"
            return nil
        }
        return current
    }

    private func deleteConfirmed(_ captured: LedgerInstallmentPlan) {
        guard let plan = validatedDeletePlan(captured, requiresArchived: false) else { return }
        if let error = onDelete(plan.id) {
            clearDeleteRequest()
            state.notice = error
            return
        }
        finishDeletion(message: "分期计划及其已入账账单已删除。")
    }

    private func archiveInsteadOfDelete(_ captured: LedgerInstallmentPlan) {
        guard let plan = validatedDeletePlan(captured, requiresArchived: false) else { return }
        guard plan.archivedAt == nil, isPlanCompleted(plan) else {
            clearDeleteRequest()
            state.notice = "分期计划的完成或归档状态已改变，请重新确认。"
            return
        }
        let error = onSetArchive(plan.id, plan.bookID, true, ReplicaPreviewClock.now)
        clearDeleteRequest()
        if let error { state.notice = error }
    }

    private func deleteKeepingBills(_ captured: LedgerInstallmentPlan) {
        guard let plan = validatedDeletePlan(captured, requiresArchived: true) else { return }
        if let error = onDeleteKeepingBills(plan.id, plan.bookID) {
            clearDeleteRequest()
            state.notice = error
            return
        }
        finishDeletion(message: "分期计划已删除，已生成的账单已保留。")
    }

    private func finishDeletion(message: String) {
        clearDeleteRequest()
        if case .detail = state.page, state.detailReturnPage == .external {
            close()
        } else {
            if state.page == .archived || (state.detailReturnPage == .archived && isShowingPlanDetail) {
                state.page = .archived
            } else {
                state.page = .manager
            }
        }
    }

    private func confirmInput() {
        guard let input = state.inputKind else { return }
        switch input {
        case .name:
            state.name = state.inputText
        case .termCount:
            state.termCountText = state.inputText
        case .startTerm:
            state.startTermText = state.inputText
        case .note:
            state.note = state.inputText
            state.noteIsExplicitlyEmpty = state.inputText.isEmpty
            state.noteTouched = true
        case .advanceCount:
            postCapturedTerms()
            return
        }
        state.validationMessage = nil
        state.closeInput()
    }

    private func openInput(_ kind: ReplicaInstallmentInputKind, text: String) {
        state.openInput(kind, text: text)
    }

    private func inputTitle(_ kind: ReplicaInstallmentInputKind) -> String {
        switch kind {
        case .name: return "分期名称"
        case .termCount: return "分期总期数"
        case .startTerm: return "开始生成账单的期数"
        case .note: return "填写备注"
        case .advanceCount: return "提前入账"
        }
    }

    private func inputPlaceholder(_ kind: ReplicaInstallmentInputKind) -> String {
        switch kind {
        case .name: return "请输入分期名称"
        case .termCount: return "请输入期数"
        case .startTerm: return "请输入开始期数"
        case .note: return "请输入账单备注"
        case .advanceCount: return "请输入要入账的期数"
        }
    }

    private func inputHelper(_ kind: ReplicaInstallmentInputKind) -> String? {
        switch kind {
        case .name: return "最长 60 个字符。"
        case .termCount: return "首版最多支持 60 期。"
        case .startTerm: return "填写第 1 期至总期数；开始期之前按已入账展示，不生成对应的实际账单。"
        case .note: return nil
        case .advanceCount:
            guard let id = state.advancePlanID, let plan = plans.first(where: { $0.id == id }) else { return nil }
            return "当前待入账 \(pendingTerms(plan).count) 期；本次只处理选中的连续期数。"
        }
    }

    private func pendingTerms(_ plan: LedgerInstallmentPlan) -> [LedgerInstallmentTerm] {
        plan.terms.filter { !isTermPosted($0) }.sorted { $0.sequence < $1.sequence }
    }

    private func isTermPosted(_ term: LedgerInstallmentTerm) -> Bool {
        term.isPosted
    }

    private func checkedTotal(_ values: [Int64]) -> Int64? {
        var result: Int64 = 0
        for value in values {
            let (next, overflow) = result.addingReportingOverflow(value)
            guard !overflow else { return nil }
            result = next
        }
        return result
    }

    private func total(_ values: [Int64]) -> Int64 {
        checkedTotal(values) ?? 0
    }

    private func accountName(_ id: UUID?) -> String {
        guard let id, let account = store.accounts.first(where: { $0.id == id }) else { return "点此选择" }
        return account.name
    }

    private func categoryName(_ id: UUID?) -> String {
        guard let id, let category = store.categories.first(where: { $0.id == id }) else { return "点此选择" }
        return category.name
    }

    private func shortDate(_ date: Date) -> String {
        LedgerClockDisplay.dated(date, pattern: "yyyy/MM/dd", uses24Hours: clockPreferences.uses24Hours)
    }

    private var termCaptionColor: Color {
        colorScheme == .dark ? .primary.opacity(0.64) : .secondary
    }

    private func longDate(_ date: Date) -> String {
        LedgerClockDisplay.dated(date, pattern: "yyyy年MM月dd日", uses24Hours: clockPreferences.uses24Hours)
    }

    private func formDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter.string(from: date)
    }

    private func preservingTime(of current: Date, on selectedDate: Date) -> Date {
        let calendar = Calendar.current
        let time = calendar.dateComponents([.hour, .minute, .second], from: current)
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: selectedDate) ?? selectedDate
    }

    private func handleEscape() {
        if state.showsPrincipalDebtOptions { state.showsPrincipalDebtOptions = false }
        else if state.showsInterestDebtOptions { state.showsInterestDebtOptions = false }
        else if state.showsPrecisionOptions { state.showsPrecisionOptions = false }
        else if state.showsInterestBookingOptions { state.showsInterestBookingOptions = false }
        else if state.showsInterestOccupancyOptions { state.showsInterestOccupancyOptions = false }
        else if state.inputKind != nil { state.closeInput() }
        else if state.showsRoundingOptions { state.showsRoundingOptions = false }
        else if state.showsRemainderOptions { state.showsRemainderOptions = false }
        else if state.showsAccountPicker { state.showsAccountPicker = false }
        else if state.showsCategoryPicker { state.showsCategoryPicker = false }
        else if state.page == .tagManagement { state.page = .create }
        else if state.showsTagPicker { state.showsTagPicker = false }
        else if state.showsDatePicker { state.showsDatePicker = false }
        else if state.showsFormInfo { state.showsFormInfo = false }
        else if state.pendingDeleteID != nil { clearDeleteRequest() }
        else if state.pendingFinish != nil { state.pendingFinish = nil }
        else if case .amount = state.page { state.page = .create }
        else if case .detail = state.page { returnFromPlanDetail() }
        else if state.page == .archived { state.page = .manager }
        else if state.page != .manager { cancelForm() }
        else { close() }
    }
}

private enum ReplicaInstallmentInputKind: Equatable {
    case name
    case termCount
    case startTerm
    case note
    case advanceCount
}

private enum ReplicaInstallmentAmountKind: Equatable {
    case principal
    case interest
    case restoration

    var title: String {
        switch self {
        case .principal: return "分期本金"
        case .interest: return "利息总额"
        case .restoration: return "额度恢复"
        }
    }
}

private enum ReplicaInstallmentRoundingMethod: CaseIterable, Equatable {
    case halfUp
    case ceil
    case floor

    var rawValue: String {
        switch self {
        case .halfUp: return "half-up"
        case .ceil: return "ceil"
        case .floor: return "floor"
        }
    }

    var title: String {
        switch self {
        case .halfUp: return "四舍五入"
        case .ceil: return "向上进位"
        case .floor: return "向下舍去"
        }
    }
}

private enum ReplicaInstallmentRemainderLocation: CaseIterable, Equatable {
    case first
    case last

    var rawValue: String { self == .first ? "first" : "last" }
    var title: String { self == .first ? "首期" : "尾期" }
}

private struct ReplicaInstallmentOptionPopover: View {
    let options: [String]
    let select: (String) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<options.count, id: \.self) { index in
                let option = options[index]
                Button { select(option) } label: {
                    Text(option)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .padding(.leading, 13)
                        .padding(.trailing, 4)
                        .frame(maxWidth: .infinity, minHeight: 37, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option)
                if index < options.count - 1 {
                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.08))
                        .frame(height: 0.5)
                }
            }
        }
        .frame(width: 124)
        .background(colorScheme == .dark ? Color(white: 0.12) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ReplicaInstallmentOptionAnchorPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private struct ReplicaInstallmentFinishCapture {
    let plan: LedgerInstallmentPlan
    let termIDs: [UUID]
}

@MainActor private final class ReplicaInstallmentsUIState: ObservableObject {
    enum Page: Equatable {
        case manager
        case archived
        case create
        case tagManagement
        case amount(ReplicaInstallmentAmountKind)
        case detail(UUID)
    }

    enum DetailReturnPage: Equatable { case manager, archived, external }

    @Published var page: Page = .manager
    var detailReturnPage: DetailReturnPage = .manager
    @Published var pendingFinish: ReplicaInstallmentFinishCapture?
    @Published var editingPlanSnapshot: LedgerInstallmentPlan? = nil
    var editsCoreFields = false
    var editReturnPage: Page = .manager
    @Published var name = ""
    @Published var principalText = ""
    @Published var interestText = "0"
    @Published var roundingMode = "half-up-2dp-remainder-first"
    @Published var precisionDigits = 2
    @Published var integerInterestRounding: Bool? = nil
    @Published var interestBookingMode = "period"
    @Published var interestCreditOccupancyMode = "period"
    @Published var principalDebtMode: LedgerInstallmentDebtMode? = nil
    @Published var interestDebtMode: LedgerInstallmentDebtMode? = nil
    @Published var creditRestorationText = ""
    @Published var termCountText = ""
    @Published var startTermText = ""
    @Published var note = ""
    @Published var noteIsExplicitlyEmpty = false
    var noteTouched = false
    @Published var isReimbursable = false
    @Published var excludeFromIncomeExpense = false
    @Published var excludeFromBudget = false
    @Published var tagIDs: Set<UUID> = []
    @Published var accountID: UUID?
    @Published var categoryID: UUID?
    @Published var firstPlannedAt = ReplicaPreviewClock.now
    @Published var inputKind: ReplicaInstallmentInputKind?
    @Published var inputText = ""
    @Published var inputError: String?
    @Published var validationMessage: String?
    @Published var notice: String?
    @Published var postSuccessMessage: String?
    @Published var postSuccessPlanID: UUID?
    @Published var postSuccessAmountMinor: Int64 = 0
    @Published var showsRepaymentEditor = false
    @Published var advancePlanID: UUID?
    @Published var pendingDeleteID: UUID?
    var pendingDeleteSnapshot: LedgerInstallmentPlan?
    @Published var showsAccountPicker = false
    @Published var showsTagPicker = false
    @Published var showsCategoryPicker = false
    @Published var showsDatePicker = false
    @Published var showsFormInfo = false
    @Published var showsRoundingOptions = false
    @Published var showsPrecisionOptions = false
    @Published var showsRemainderOptions = false
    @Published var showsInterestBookingOptions = false
    @Published var showsInterestOccupancyOptions = false
    @Published var showsPrincipalDebtOptions = false
    @Published var showsInterestDebtOptions = false
    @Published var optionMenuAnchors: [String: CGRect] = [:]

    func beginForm(date: Date) {
        clearForm()
        firstPlannedAt = date
        page = .create
    }

    func clearForm() {
        editingPlanSnapshot = nil
        editsCoreFields = false
        editReturnPage = .manager
        name = ""
        principalText = ""
        interestText = "0"
        roundingMode = "half-up-2dp-remainder-first"
        precisionDigits = 2
        integerInterestRounding = nil
        interestBookingMode = "period"
        interestCreditOccupancyMode = "period"
        principalDebtMode = nil
        interestDebtMode = nil
        creditRestorationText = ""
        termCountText = ""
        startTermText = ""
        note = ""
        noteIsExplicitlyEmpty = false
        noteTouched = false
        isReimbursable = false
        excludeFromIncomeExpense = false
        excludeFromBudget = false
        tagIDs = []
        showsTagPicker = false
        accountID = nil
        categoryID = nil
        firstPlannedAt = ReplicaPreviewClock.now
        validationMessage = nil
        inputError = nil
        closeOptionMenus()
    }

    enum OptionMenu {
        case rounding, remainder, interestBooking, interestOccupancy, precision, principalDebt, interestDebt
    }

    func closeOptionMenus() {
        showsRoundingOptions = false
        showsRemainderOptions = false
        showsInterestBookingOptions = false
        showsInterestOccupancyOptions = false
        showsPrincipalDebtOptions = false
        showsInterestDebtOptions = false
        showsPrecisionOptions = false
    }

    func openOptionMenu(_ menu: OptionMenu) {
        closeOptionMenus()
        switch menu {
        case .rounding: showsRoundingOptions = true
        case .remainder: showsRemainderOptions = true
        case .interestBooking: showsInterestBookingOptions = true
        case .interestOccupancy: showsInterestOccupancyOptions = true
        case .precision: showsPrecisionOptions = true
        case .principalDebt: showsPrincipalDebtOptions = true
        case .interestDebt: showsInterestDebtOptions = true
        }
    }

    func openInput(_ kind: ReplicaInstallmentInputKind, text: String) {
        inputKind = kind
        inputText = text
        inputError = nil
    }

    func closeInput() {
        inputKind = nil
        inputError = nil
        advancePlanID = nil
    }

    func dismissPostSuccess() {
        postSuccessMessage = nil
        postSuccessPlanID = nil
        postSuccessAmountMinor = 0
    }

    func dismissAlert() {
        postSuccessMessage = nil
        notice = nil
    }

    func finishRepayment() {
        postSuccessPlanID = nil
        postSuccessAmountMinor = 0
        showsRepaymentEditor = false
    }

    func resetForBookChange() {
        page = .manager
        showsAccountPicker = false
        showsCategoryPicker = false
        showsDatePicker = false
        pendingDeleteID = nil
        pendingDeleteSnapshot = nil
        pendingFinish = nil
        detailReturnPage = .manager
        closeInput()
        clearForm()
    }
}

private struct ReplicaInstallmentTextInputPanel: View {
    let title: String
    let placeholder: String
    let helper: String?
    @Binding var text: String
    let error: String?
    let close: () -> Void
    let confirm: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 18) }
                    .frame(width: 30, alignment: .leading)
                    .accessibilityLabel("取消输入")
                Spacer()
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("完成", action: confirm)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.blue)
                    .frame(width: 40, alignment: .trailing)
                    .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 38)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit(confirm)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 12)
            if let helper {
                Text(helper).font(.system(size: 10)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13)
            }
            if let error {
                Text(error).font(.system(size: 10)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13)
            }
        }
        .padding(.vertical, 8)
        .frame(width: 346)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

@MainActor private final class ReplicaInstallmentAccountPickerState: ObservableObject {
    @Published var query = ""
}

private struct ReplicaInstallmentAccountPicker: View {
    let accounts: [LedgerAccount]
    let selectedID: UUID?
    let close: () -> Void
    let select: (UUID) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var state = ReplicaInstallmentAccountPickerState()
    private var surface: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    private var filteredAccounts: [LedgerAccount] {
        accounts.filter { state.query.isEmpty || $0.name.localizedCaseInsensitiveContains(state.query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 18) }
                    .frame(width: 30, alignment: .leading)
                    .accessibilityLabel("关闭选择信用卡")
                Spacer()
                Text("选择分期账户").font(.system(size: 14, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 30)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 42)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("请输入账户名称", text: $state.query).textFieldStyle(.plain).font(.system(size: 12))
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .padding(.horizontal, 10)
            .padding(.bottom, 5)
            if filteredAccounts.isEmpty {
                Text(accounts.isEmpty ? "当前账本没有可用的人民币信用卡。" : "没有匹配的账户。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(filteredAccounts) { account in
                            Button { select(account.id) } label: {
                                HStack(spacing: 10) {
                                    ReplicaAccountGlyph(account: account, size: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        Text("信用卡 · 人民币 (CNY)").font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if account.id == selectedID {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 50)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(Color.primary.opacity(0.05)).frame(height: 0.5).padding(.leading, 14)
                        }
                    }
                }
            }
        }
        .frame(width: 385, height: 443)
        .background(surface, in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onExitCommand(perform: close)
    }
}
