import ApolloCostCore
import SwiftUI
import UIKit

struct LedgerHomeView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var sheet: HomeSheet?
    @Binding var quickActionsOpen: Bool
    @State private var showScreenshotOptions = false
    @State private var screenshotSource: ScreenshotOCRInitialAction?
    @State private var addButtonHeight: CGFloat = 46
    let onRecord: () -> Void
    @State private var detail: TransactionRow?
    @State private var batchSelection: Set<LedgerSearchEntryIdentity>?
    @State private var preferenceError: String?
    @State private var selectedDay: Date?
    @State private var duplicate: LedgerRecordPresentation?
    @State private var refundSource: LedgerEntry?
    @State private var swipeDeletion: SwipeDeletionConfirmation?

    private enum HomeSheet: String, Identifiable {
        case books, search, voice, budget, installments, recurring
        var id: Self { self }
    }

    private struct SwipeDeletionConfirmation: Identifiable {
        let id = UUID()
        let entry: LedgerEntry
        let selection: LedgerSearchBatchSelection
        let refundCount: Int
        let members: [LedgerEntry]
    }

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var currency: String {
        let code = preferences.homeSummaryDisplayCurrencyCode ?? "CNY"
        return LedgerCurrency.codes.contains(code) ? code : "CNY"
    }
    private var assetsEnabled: Bool { preferences.assetsEnabled ?? true }
    private var dockConfig: LedgerIOSDockConfiguration {
        LedgerIOSDockConfiguration.resolve(values: preferences, assetsEnabled: assetsEnabled)
    }
    private var showsFloatingButton: Bool { batchSelection == nil && !dockConfig.showsRecordButtonInDock }
    private var period: DateInterval {
        store.periodRules.monthInterval(containing: controller.month) ?? DateInterval(start: controller.month, duration: 0)
    }
    private func groups(_ rows: [TransactionRow]) -> [(date: Date, rows: [TransactionRow])] {
        Dictionary(grouping: rows) { Calendar.current.startOfDay(for: $0.entry.accountingDate) }
            .map { (date: $0.key, rows: $0.value) }.sorted { $0.date > $1.date }
    }

    var body: some View {
        if sharedLedger.activeSharedBookID != nil && !controller.isViewingRestoredCopy {
            SharedLedgerHomeView()
        } else {
            personalLedgerHome
        }
    }

    @ViewBuilder
    private var personalLedgerHome: some View {
        let monthRows = TransactionRow.overview(in: period, store: store)
        let visibleRows = selectedDay.map { day in
            monthRows.filter { Calendar.current.isDate($0.entry.accountingDate, inSameDayAs: day) }
        } ?? monthRows
        let selectable = BatchEditSupport.selectableIdentities(in: visibleRows, activeBookID: store.activeBookID)
        let days = groups(visibleRows)
        let showsCalendar = preferences.showsHomeCalendarHeatmap ?? true
        let showsPending = preferences.showsHomePendingReimbursement == true && (preferences.reimbursementEnabled ?? true)

        VStack(spacing: 0) {
            header
            List {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        LedgerDailyReminderBanner()
                        summary
                        if showsCalendar {
                            HomeCalendarHeatmapView(selectedDay: $selectedDay, currencyCode: currency, formatMoney: display)
                        }
                        PlanDueBanners { sheet = $0 == .installments ? .installments : .recurring }
                        if showsPending {
                            ReimbursementPendingMetric().ledgerCard()
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                if days.isEmpty {
                    Section {
                        if selectedDay != nil {
                            ContentUnavailableView {
                                Label("当天暂无流水", systemImage: "calendar")
                            } description: {
                                Text("点击「显示整月」或切换日历日期查看其他记录。")
                            } actions: {
                                Button("显示整月") { selectedDay = nil }
                            }
                            .padding(.vertical, 16)
                        } else {
                            ContentUnavailableView("本月暂无流水", systemImage: "list.bullet.rectangle", description: Text("点「记一笔」录入第一笔收支。"))
                                .padding(.vertical, 24)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(days, id: \.date) { day in
                        Section {
                            PaymentRows(
                                rows: day.rows,
                                entries: store.entries,
                                selection: $batchSelection,
                                selectable: selectable,
                                onLongPressEnterBatch: { identity in
                                    if batchSelection == nil, selectable.contains(identity) {
                                        batchSelection = [identity]
                                    }
                                },
                                open: { detail = $0 }
                            ) { entry in
                                swipeButtons(for: entry)
                            }
                        } header: {
                            dayHeader(day.date)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .listSectionSeparator(.hidden)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, showsFloatingButton ? addButtonHeight + 24 : 8, for: .scrollContent)
            .background(theme.background)
        }
        .background(theme.background).foregroundStyle(theme.text)
        .accessibilityHidden(quickActionsOpen)
        .overlay(alignment: .bottomTrailing) {
            if showsFloatingButton {
                ZStack(alignment: .bottomTrailing) {
                    if quickActionsOpen {
                        QuickActionScrim(isOpen: $quickActionsOpen)
                            .zIndex(0)
                    }
                    quickActions
                        .zIndex(1)
                }
            }
        }
        .confirmationDialog("截图记账", isPresented: $showScreenshotOptions, titleVisibility: .visible) {
            Button("上传票据") { screenshotSource = .photos }
            Button("从文件上传文件") { screenshotSource = .files }
            Button("拍照识别") { screenshotSource = .camera }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: showsFloatingButton) { if !showsFloatingButton { quickActionsOpen = false } }
        .sheet(item: $screenshotSource) { ScreenshotOCRView(initialAction: $0) }
        .modifier(BatchEditSupport(selection: $batchSelection, selectable: selectable))
        .onChange(of: controller.month) { _, _ in selectedDay = nil }
        .onChange(of: store.activeBookID) { _, _ in selectedDay = nil }
        .sheet(item: $sheet) { item in
            switch item {
            case .books: LedgerBookPicker()
            case .search: LedgerSearchView()
            case .voice: VoiceQuickRecordSheet()
            case .installments: InstallmentsView()
            case .recurring: RecurringView()
            case .budget: BudgetCenterView(date: controller.month)
            }
        }
        .sheet(item: $detail) { TransactionDestination(row: $0) }
        .fullScreenCover(item: $duplicate) { QuickRecordSheet(presentation: $0) }
        .sheet(item: $refundSource) { RefundSheet(source: $0) }
        .confirmationDialog(
            swipeDeletion?.entry.kind == .refund ? "撤销本笔退款？" : "删除这笔账单？",
            isPresented: Binding(get: { swipeDeletion != nil }, set: { if !$0 { swipeDeletion = nil } }),
            titleVisibility: .visible,
            presenting: swipeDeletion
        ) { confirmation in
            if confirmation.entry.isSplitGroupMember {
                Button("删除整组", role: .destructive) { executeSwipeDeletion(confirmation, entireGroup: true) }
            }
            Button(
                confirmation.entry.isSplitGroupMember ? "仅删此笔"
                : confirmation.entry.kind == .refund ? "撤销本笔退款" : "删除账单",
                role: .destructive
            ) {
                executeSwipeDeletion(confirmation)
            }
            Button("取消", role: .cancel) {}
        } message: { confirmation in
            if let group = store.splitSummary(for: confirmation.entry) {
                Text(group.summary + "。有退款或报销凭证的子单须先撤销凭证。")
            } else if confirmation.entry.kind == .expense, confirmation.refundCount > 0 {
                Text("关联的 \(confirmation.refundCount) 笔退款也将一并删除。")
            } else {
                Text("删除后无法恢复。")
            }
        }
        .alert("操作提示", isPresented: Binding(get: { preferenceError != nil }, set: { if !$0 { preferenceError = nil } })) {
            Button("好") { preferenceError = nil }
        } message: { Text(preferenceError ?? "") }
    }

    private func dayHeader(_ date: Date) -> some View {
        let dayTotals = store.dailyIncomeExpenseSummary(for: date)
        return HStack {
            Text(date, format: .dateTime.month().day().weekday(.wide))
            Spacer()
            if let dayTotals, dayTotals.expense > 0 || dayTotals.income > 0 {
                HStack(spacing: 8) {
                    if dayTotals.expense > 0 {
                        Text("支 " + display(dayTotals.expense))
                    }
                    if dayTotals.income > 0 {
                        Text("收 " + display(dayTotals.income))
                    }
                }
                .monospacedDigit()
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(theme.muted)
        .textCase(nil)
    }

    @ViewBuilder
    private func swipeButtons(for entry: LedgerEntry) -> some View {
        if controller.canWrite(bookID: entry.bookID) {
            if allowsStandardChanges(entry) {
                Button(role: .destructive) {
                    confirmSwipeDeletion(of: entry)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
            if store.canDuplicate(entry) {
                Button("再来一笔", systemImage: "doc.on.doc") {
                    controller.presentDuplicate(entry, presentation: &duplicate, error: &preferenceError)
                }
                .tint(theme.accent)
            }
            if store.canRecordRefund(for: entry), preferences.refundsEnabled ?? true {
                Button {
                    refundSource = entry
                } label: {
                    Label("退款", systemImage: "arrowshape.turn.up.backward")
                }
                .tint(theme.transfer)
            }
            if store.canTogglePendingReimbursement(for: entry), preferences.reimbursementEnabled ?? true {
                Button {
                    let remaining = store.remainingReimbursementMinor(for: entry.id)
                    preferenceError = store.setPendingReimbursement(!entry.isReimbursable, confirming: entry, expectedRemainingMinor: remaining)
                } label: {
                    Label(entry.isReimbursable ? "取消待报" : "标待报", systemImage: "doc.text")
                }
                .tint(theme.accent)
            }
        }
    }

    private func allowsStandardChanges(_ entry: LedgerEntry) -> Bool {
        entry.kind != .balanceAdjustment && !entry.isInstallmentOwned && !entry.isRecurringOwned
            && entry.claimSourceIDs.isEmpty && entry.reimbursementAdjustmentReceiptID == nil
    }

    private func confirmSwipeDeletion(of entry: LedgerEntry) {
        let identity = LedgerSearchEntryIdentity(entry)
        guard controller.canWrite(bookID: identity.bookID),
              let snapshot = LedgerSearchBatchSelection(
                identities: [identity],
                activeBookID: store.activeBookID,
                entries: store.entries,
                includesRelated: true
              ) else {
            preferenceError = "账单或关联凭证已变化，请刷新后再试。"
            return
        }
        let refundCount = store.entries.filter {
            $0.kind == .refund && $0.sourceExpenseID == entry.id && $0.bookID == entry.bookID
        }.count
        swipeDeletion = SwipeDeletionConfirmation(
            entry: entry,
            selection: snapshot,
            refundCount: refundCount,
            members: store.splitMembers(of: entry)
        )
    }

    private func executeSwipeDeletion(_ confirmation: SwipeDeletionConfirmation, entireGroup: Bool = false) {
        let identity = LedgerSearchEntryIdentity(confirmation.entry)
        guard controller.canWrite(bookID: identity.bookID),
              confirmation.selection.writeIDs(
                visibleSelection: [identity],
                activeBookID: store.activeBookID,
                entries: store.entries
              ) == [identity.entryID] else {
            preferenceError = "账单或关联凭证已变化，请重新核对后再删除。"
            return
        }
        if confirmation.entry.isSplitGroupMember {
            guard confirmation.members == store.splitMembers(of: confirmation.entry) else {
                preferenceError = "组合付款已变化，请重新核对。"
                return
            }
            preferenceError = store.deleteSplitPayment(confirming: confirmation.entry, entireGroup: entireGroup)
            return
        }
        store.pendingDeleteID = identity.entryID
        store.deletePendingEntry()
        if store.entries.contains(where: { $0.id == identity.entryID && $0.bookID == identity.bookID }) {
            preferenceError = store.storageMessage ?? "删除未完成。"
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            if !dynamicType.isAccessibilitySize {
                HStack(spacing: 4) {
                    bookButton
                    Spacer(minLength: 0)
                    monthNavigation
                    Spacer(minLength: 0)
                    headerActions
                }
            }
            VStack(spacing: 2) {
                HStack { bookButton; Spacer(); headerActions }
                monthNavigation
            }
        }.buttonStyle(.plain).padding(.horizontal, 12)
    }

    private var bookButton: some View {
        Button { sheet = .books } label: {
            HStack(spacing: 5) {
                Circle().fill(theme.accent).frame(width: 7, height: 7)
                Text(store.activeBook?.name ?? "选择账本")
                    .font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .padding(.horizontal, 9).frame(minHeight: 32)
            .frame(maxWidth: dynamicType.isAccessibilitySize ? nil : 132, alignment: .leading)
            .background(theme.card, in: Capsule())
            .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
            .frame(minHeight: 44)
        }.accessibilityIdentifier("ledger.books")
    }

    private var monthNavigation: some View {
        HStack(spacing: 0) {
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left").frame(width: 28, height: 44) }
                .accessibilityLabel("上个月")
            Button { controller.month = Date() } label: {
                Text(period.start, format: .dateTime.year().month())
                    .font(.subheadline.bold()).monospacedDigit().fixedSize().frame(minHeight: 44)
            }.accessibilityHint("回到本月")
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right").frame(width: 28, height: 44) }
                .accessibilityLabel("下个月")
        }
    }

    @ViewBuilder private var headerActions: some View {
        if batchSelection != nil {
            Button("退出") { batchSelection = nil }.frame(minWidth: 44, minHeight: 44)
        } else {
            Button { sheet = .search } label: { headerIcon("magnifyingglass") }
                .accessibilityLabel("搜索账单")
                .accessibilityIdentifier("ledger.search")
        }
    }

    private var quickActions: some View {
        VStack(alignment: .trailing, spacing: 12) {
            if quickActionsOpen {
                quickAction("语音记账", icon: "mic.fill", id: "voice") { sheet = .voice }
                quickAction("截图记账", icon: "doc.text.viewfinder", id: "screenshot") { showScreenshotOptions = true }
                quickAction("手工记账", icon: "square.and.pencil", id: "manual", action: onRecord)
            }
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(QuickActionScrim.spring) { quickActionsOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").rotationEffect(.degrees(quickActionsOpen ? 45 : 0))
                    Text(quickActionsOpen ? "收起" : "记一笔")
                }
                .font(.subheadline.bold())
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(minHeight: 46)
                .foregroundStyle(theme.accentForeground)
                .background(theme.accent, in: Capsule())
                .shadow(color: .black.opacity(theme.dark ? 0.28 : 0.14), radius: 10, y: 4)
                .contentShape(Capsule())
            }
            .accessibilityLabel(quickActionsOpen ? "收起快捷记账" : "记一笔")
            .accessibilityIdentifier("ledger.add")
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { addButtonHeight = $0 }
        }
        .buttonStyle(.plain)
        .padding(.trailing, 16)
        .padding(.bottom, 10)
    }

    private func quickAction(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(QuickActionScrim.spring) { quickActionsOpen = false }
            action()
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accentText)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .frame(minHeight: 46)
                .background(theme.card, in: Capsule())
                .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.5) }
                .shadow(color: .black.opacity(theme.dark ? 0.18 : 0.08), radius: 6, y: 2)
                .contentShape(Capsule())
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier("ledger.quickAction." + id)
        .transition(.scale(scale: 0.75, anchor: .bottomTrailing).combined(with: .opacity).combined(with: .move(edge: .bottom)))
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name).font(.subheadline.weight(.semibold))
            .frame(width: 32, height: 32).background(theme.card, in: Circle())
            .overlay { Circle().strokeBorder(theme.hairline, lineWidth: 0.7) }
            .frame(width: 36, height: 44)
    }

    private var summary: some View {
        let totals = store.homeSummaryTotals(from: period.start, to: period.end)
        let netBalance = totals.netBalance
        let metric = LedgerHomeSummaryMetric(rawValue: preferences.homeSummaryPrimaryMetric ?? "") ?? .expense
        let budgetEnabled = preferences.budgetEnabled ?? true
        let balance = store.budgetBalance(cycle: .month, for: controller.month)
        let ratio = balance.usageFraction(includingCarry: true)

        let heroTitle: String
        let heroMinor: Int64
        let heroColor: Color
        switch metric {
        case .expense:
            heroTitle = "本月支出"
            heroMinor = totals.expense
            heroColor = theme.expense
        case .income:
            heroTitle = "本月收入"
            heroMinor = totals.income
            heroColor = theme.income
        case .balance:
            heroTitle = "本月结余"
            heroMinor = netBalance
            heroColor = netBalance >= 0 ? theme.income : theme.expense
        }

        return VStack(alignment: .leading, spacing: 12) {
            summaryHeader(heroTitle: heroTitle, budgetEnabled: budgetEnabled, balance: balance, ratio: ratio)
            Text(display(heroMinor)).ledgerHero(38).minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(heroColor)
                .monospacedDigit()

            if budgetEnabled {
                if balance.budget == nil {
                    Button { sheet = .budget } label: {
                        HStack(spacing: 6) {
                            Text("设置月预算")
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentText)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("设置月预算")
                } else {
                    Button { sheet = .budget } label: {
                        ProgressView(value: min(max(NSDecimalNumber(decimal: ratio ?? 0).doubleValue, 0), 1))
                            .tint((balance.remaining ?? 0) < 0 ? theme.expense : theme.accent)
                            .frame(minHeight: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看月预算进度")
                }
            }

            summaryFooter(metric: metric, totals: totals, netBalance: netBalance, budgetEnabled: budgetEnabled, balance: balance)
        }
        .ledgerCard()
    }

    @ViewBuilder
    private func summaryHeader(
        heroTitle: String,
        budgetEnabled: Bool,
        balance: LedgerBudgetBalance,
        ratio: Decimal?
    ) -> some View {
        let titleView = Text(heroTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.muted)

        let badgeView: AnyView? = {
            guard budgetEnabled, balance.budget != nil else { return nil }
            return AnyView(
                Button { sheet = .budget } label: {
                    Text(ratio.map { "已用 " + $0.formatted(.percent.precision(.fractionLength(2))) } ?? "月预算")
                        .font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(theme.accentText).background(theme.soft, in: Capsule())
                }.buttonStyle(.plain)
            )
        }()

        if dynamicType.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                titleView
                if let badgeView { badgeView }
            }
        } else {
            HStack {
                titleView
                Spacer()
                if let badgeView { badgeView }
            }
        }
    }

    @ViewBuilder
    private func summaryFooter(
        metric: LedgerHomeSummaryMetric,
        totals: (income: Int64, expense: Int64, netBalance: Int64),
        netBalance: Int64,
        budgetEnabled: Bool,
        balance: LedgerBudgetBalance
    ) -> some View {
        let trailingText: Text? = {
            if budgetEnabled, balance.budget != nil, let remaining = balance.remaining {
                return Text(remaining < 0 ? "超支 " : "余预算 ") + Text(display(remaining).replacingOccurrences(of: "-", with: "")).bold()
            } else if metric != .balance {
                return Text("结余 ") + Text(display(netBalance)).bold()
            }
            return nil
        }()

        Group {
            if dynamicType.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    secondaryMetricView(metric: metric, totals: totals)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let trailingText {
                        trailingText
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            } else {
                HStack {
                    secondaryMetricView(metric: metric, totals: totals)
                    Spacer()
                    if let trailingText {
                        trailingText
                    }
                }
            }
        }
        .font(.caption)
        .monospacedDigit()
    }

    @ViewBuilder
    private func secondaryMetricView(metric: LedgerHomeSummaryMetric, totals: (income: Int64, expense: Int64, netBalance: Int64)) -> some View {
        switch metric {
        case .expense:
            Text("收入 ") + Text(display(totals.income)).foregroundColor(theme.income).bold()
        case .income:
            Text("支出 ") + Text(display(totals.expense)).foregroundColor(theme.expense).bold()
        case .balance:
            if dynamicType.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    (Text("收入 ") + Text(display(totals.income)).foregroundColor(theme.income).bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    (Text("支出 ") + Text(display(totals.expense)).foregroundColor(theme.expense).bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            } else {
                HStack(spacing: 10) {
                    Text("收入 ") + Text(display(totals.income)).foregroundColor(theme.income).bold()
                    Text("支出 ") + Text(display(totals.expense)).foregroundColor(theme.expense).bold()
                }
            }
        }
    }

    private func shiftMonth(_ step: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let date = Calendar.current.date(byAdding: .month, value: step, to: period.start) { controller.month = date }
    }
    private func display(_ minor: Int64) -> String {
        if currency == "CNY" { return Money.display(minor) }
        guard let rate = LedgerCurrency.reciprocalRate(controller.rate(currency)),
              let foreign = LedgerCurrency.convertSigned(minor, rate: rate) else { return "—" }
        return LedgerCurrency.display(foreign, code: currency)
    }
}

struct LedgerBookPicker: View {
    var managesBooks = false
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var message: String?
    @State private var renaming: LedgerBook?
    @State private var editedName = ""
    @State private var sharedSheet: SharedBookSheet?
    @State private var showArchived = false
    @State private var pendingArchiveSharedBook: SharedLedgerBook?
    @State private var archiveWarningText: String?
    @State private var localPaywall: PaywallPresentation?

    private enum SharedBookSheet: String, Identifiable {
        case create, join
        var id: Self { self }
    }

    private var activePersonalBooks: [LedgerBook] {
        controller.store.books.filter { !$0.isArchived }
    }
    private var archivedPersonalBooks: [LedgerBook] {
        controller.store.books.filter { $0.isArchived }
    }
    private var totalArchivedCount: Int {
        archivedPersonalBooks.count + sharedLedger.archivedBooks.count
    }

    var body: some View {
        NavigationStack {
            List {
                #if DEBUG
                Section {
                    Button {
                        sharedLedger.loadDemoSharedLedgers()
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.2.badge.plus.fill")
                                .font(.title3)
                                .foregroundStyle(theme.accentText)
                                .frame(width: 34, height: 34)
                                .background(theme.soft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("载入共享演示账本")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.accentText)
                                Text("一键生成「家庭日常」与「冲绳出游 AA」示例")
                                    .font(.caption)
                                    .foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(theme.muted)
                        }
                        .padding(.vertical, 2)
                    }
                    .accessibilityIdentifier("books.loadSharedDemo")
                }
                #endif

                Section("日常账本") {
                    ForEach(activePersonalBooks) { book in
                        personalBookRow(book)
                    }
                }

                Section("共享账本") {
                    if sharedLedger.activeBooks.isEmpty {
                        Text("还没有活跃的共享账本").foregroundStyle(theme.muted)
                    } else {
                        ForEach(sharedLedger.activeBooks) { book in
                            Button {
                                sharedLedger.selectSharedBook(book.id)
                                dismiss()
                            } label: {
                                HStack {
                                    Label(book.name, systemImage: book.bookKind == .groupAA ? "airplane" : "person.2.fill")
                                        .foregroundStyle(theme.text)
                                    bookBadge(book.bookKind.shortBadgeTitle)
                                    Spacer()
                                    Text("\(sharedLedger.memberCount(for: book.id))人")
                                        .font(.caption)
                                        .foregroundStyle(theme.muted)
                                    if book.id == sharedLedger.activeSharedBookID {
                                        Image(systemName: "checkmark").foregroundStyle(theme.accentText)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if sharedLedger.canArchiveOrUnarchiveBook(book) {
                                    Button("归档", systemImage: "archivebox", role: .destructive) {
                                        archiveWarningText = sharedLedger.preArchiveWarning(for: book.id)
                                        pendingArchiveSharedBook = book
                                    }.tint(theme.destructive)
                                }
                            }
                        }
                    }
                }

                Section {
                    Button { sharedSheet = .create } label: { Label("新建账本（日常 / 家庭 / AA）", systemImage: "plus") }
                    #if DEBUG
                    Button { sharedSheet = .join } label: { Label("通过邀请码加入共享账本（本地调试）", systemImage: "person.badge.plus") }
                    #endif
                } footer: {
                    Text("家庭共享与 AA 共享当前支持本机多人协同代记与 AA 清账；多设备实时云同步将随 iCloud 同步上线。")
                }

                if totalArchivedCount > 0 {
                    Section {
                        DisclosureGroup("已归档账本（\(totalArchivedCount)）", isExpanded: $showArchived) {
                            ForEach(archivedPersonalBooks) { book in
                                HStack {
                                    Label(book.name, systemImage: "archivebox").foregroundStyle(theme.muted)
                                    bookBadge("日常")
                                    Spacer()
                                    Button("恢复") {
                                        controller.store.setBookArchived(book.id, archived: false)
                                        message = controller.store.bookMessage
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.accentText)
                                }
                            }
                            ForEach(sharedLedger.archivedBooks) { book in
                                HStack {
                                    Button {
                                        sharedLedger.selectSharedBook(book.id)
                                        dismiss()
                                    } label: {
                                        HStack {
                                            Label(book.name, systemImage: "archivebox").foregroundStyle(theme.muted)
                                            bookBadge(book.isDissolved ? "已解散" : book.bookKind.shortBadgeTitle)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                    if sharedLedger.canArchiveOrUnarchiveBook(book) {
                                        Button("恢复") {
                                            let result = sharedLedger.setBookArchived(
                                                false,
                                                bookID: book.id,
                                                ownerEntitlement: monetization.entitlementState,
                                                config: monetization.config
                                            )
                                            switch result {
                                            case .allowed:
                                                message = nil
                                            case .permissionDenied(let reason):
                                                message = reason
                                            case .locked(let feature, let limit, let hint):
                                                localPaywall = PaywallPresentation(
                                                    feature: feature,
                                                    freeLimit: limit ?? monetization.freeLimit(for: feature),
                                                    contextHint: hint
                                                )
                                            case .comingSoon:
                                                message = "云同步将在后续开放。"
                                            }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.accentText)
                                    }
                                }
                            }
                        }
                    }
                }

                if let message { Text(message).foregroundStyle(theme.expense) }
            }
            .navigationTitle(managesBooks ? "多账本管理" : "账本").navigationBarTitleDisplayMode(.inline)
            .alert("重命名账本", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                   presenting: renaming) { book in
                TextField("账本名称", text: $editedName)
                Button("保存") {
                    message = controller.store.updateBook(book.id, name: editedName, symbolName: book.symbolName, colorHex: book.colorHex)
                }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(
                archiveWarningText == nil ? "归档该共享账本？" : "仍有未结清项或余款",
                isPresented: Binding(get: { pendingArchiveSharedBook != nil }, set: { if !$0 { pendingArchiveSharedBook = nil } }),
                titleVisibility: .visible,
                presenting: pendingArchiveSharedBook
            ) { book in
                if archiveWarningText != nil {
                    Button("打开账本去清账结算") {
                        sharedLedger.selectSharedBook(book.id)
                        dismiss()
                    }
                }
                Button(archiveWarningText == nil ? "确认归档" : "仍直接归档", role: .destructive) {
                    let result = sharedLedger.setBookArchived(
                        true,
                        bookID: book.id,
                        ownerEntitlement: monetization.entitlementState,
                        config: monetization.config
                    )
                    if case .permissionDenied(let reason) = result {
                        message = reason
                    }
                    pendingArchiveSharedBook = nil
                }
                .foregroundStyle(theme.destructive)
                Button("取消", role: .cancel) { pendingArchiveSharedBook = nil }
            } message: { _ in
                if let archiveWarningText {
                    Text("\(archiveWarningText)。建议先完成清账结算再归档。")
                } else {
                    Text("归档后仅转为只读封存，历史流水与余额完整保留，随时可恢复。")
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .sheet(item: $sharedSheet) { item in
                SharedLedgerCreateOrJoinSheet(startsOnJoin: item == .join)
            }
            .sheet(item: $localPaywall) { presentation in
                ProPaywallView(presentation: presentation)
            }
        }.tint(theme.accentText)
    }

    @ViewBuilder private func personalBookRow(_ book: LedgerBook) -> some View {
        Button {
            sharedLedger.returnToPersonalLedger()
            controller.store.selectBook(book.id)
            if controller.store.activeBookID == book.id { dismiss() }
            else { message = controller.store.storageMessage ?? "未能切换账本。" }
        } label: {
            HStack {
                Label(book.name, systemImage: "book.closed.fill").foregroundStyle(theme.text)
                bookBadge("日常")
                Spacer()
                if sharedLedger.activeSharedBookID == nil, book.id == controller.store.activeBookID {
                    Image(systemName: "checkmark").foregroundStyle(theme.accentText)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if managesBooks {
                Button("重命名", systemImage: "pencil") {
                    renaming = book
                    editedName = book.name
                }.tint(theme.accent)
            }
            if activePersonalBooks.count > 1 {
                Button("归档", systemImage: "archivebox", role: .destructive) {
                    controller.store.setBookArchived(book.id, archived: true)
                    message = controller.store.bookMessage
                }.tint(theme.destructive)
            }
        }
    }

    private func bookBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(theme.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(theme.soft, in: Capsule())
    }
}

struct QuickActionScrim: View {
    @Environment(\.ledgerTheme) private var theme
    @Binding var isOpen: Bool
    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.78)

    var body: some View {
        Color.black.opacity(theme.dark ? 0.42 : 0.22).ignoresSafeArea()
            .onTapGesture { withAnimation(Self.spring) { isOpen = false } }
            .accessibilityHidden(true)
    }
}

extension AppLedgerController {
    func presentDuplicate(_ entry: LedgerEntry, presentation: inout LedgerRecordPresentation?, error: inout String?) {
        guard canWrite(bookID: entry.bookID) else {
            error = "请在原账单所属的可写账本中操作。"
            return
        }
        let preferences = store.recordPreferencesSnapshot
        let result = store.makeDuplicateDraft(from: entry, usesCurrentTime: preferences.usesCurrentTimeWhenCopying ?? true)
        guard let draft = result.draft else {
            error = result.unavailableReason
            return
        }
        presentation = LedgerRecordPresentation(draft: draft,
            assetSession: .init(assetsEnabledAtOpening: preferences.assetsEnabled ?? true, isOrdinaryNew: true),
            usesOrdinaryPreferences: false)
    }
}
