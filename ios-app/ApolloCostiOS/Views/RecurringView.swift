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
    private enum ViewMode: String, CaseIterable {
        case visual = "可视化"
        case list = "列表"
    }

    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var viewMode: ViewMode = .visual
    @State private var filter: LedgerSubscriptionAnalytics.PlanFilter = .all
    @State private var forecastDirection: LedgerSubscriptionAnalytics.ForecastDirection = .expense
    @State private var sortOrder: LedgerSubscriptionAnalytics.SortOrder = .cadenceShortToLong
    @State private var carouselIndex = 0
    @State private var selectedItem: LedgerSubscriptionAnalytics.SubscriptionItem?
    @State private var detailPushPlanID: UUID?
    @State private var creating = false
    @State private var notice: String?

    private var store: LedgerStore { controller.store }

    var body: some View {
        let summary = LedgerSubscriptionAnalytics.buildSummary(
            plans: store.currentRecurringPlans,
            metaMap: store.recordPreferencesSnapshot.recurringSubscriptionMeta,
            filter: filter,
            forecastDirection: forecastDirection
        )
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    topControls
                    if let message = store.recurringExecutionMessage {
                        executionMessageCard(message)
                    }
                    if viewMode == .visual {
                        visualView(summary)
                    } else {
                        listView(summary)
                    }
                    if let notice {
                        Text(notice)
                            .font(.footnote)
                            .foregroundStyle(theme.muted)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .background(theme.background)
            .navigationTitle("周期管理")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $detailPushPlanID) { id in
                RecurringDetailView(planID: id)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    settingsMenu
                    Button {
                        guard monetization.requireAccess(for: .recurringPlans, currentCount: store.currentRecurringPlans.count) else { return }
                        creating = true
                    } label: { Label("新建周期计划", systemImage: "plus") }
                        .disabled(!controller.canWrite(bookID: store.activeBookID))
                }
            }
            .sheet(isPresented: $creating) {
                if let id = store.activeBookID {
                    RecurringEditor(originBookID: id) { notice = "计划已保存到“\($0)”。" }
                }
            }
            .sheet(item: $selectedItem) { item in
                RecurringItemDetailSheet(
                    item: item,
                    onOpenFullDetail: {
                        selectedItem = nil
                        detailPushPlanID = item.plan.id
                    }
                )
            }
            .onChange(of: summary.upcomingItems.count) { _, count in
                if count == 0 { carouselIndex = 0 }
                else if carouselIndex >= count { carouselIndex = count - 1 }
            }
            .onChange(of: filter) { _, _ in
                carouselIndex = 0
            }
        }
    }

    private var topControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatisticsChoicePicker(title: "视图", selection: $viewMode, choices: ViewMode.allCases)
            HStack(spacing: 4) {
                ForEach(LedgerSubscriptionAnalytics.PlanFilter.allCases) { option in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            filter = option
                        }
                    } label: {
                        Text(option.title)
                            .font(.subheadline.weight(filter == option ? .semibold : .medium))
                            .foregroundStyle(filter == option ? theme.accentText : theme.muted)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .background(filter == option ? theme.card : Color.clear, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }
            .padding(3)
            .background(theme.soft.opacity(0.65), in: Capsule())

            if !monetization.isPro, let limit = monetization.freeLimit(for: .recurringPlans) {
                HStack(spacing: 6) {
                    Text("免费额度 \(store.currentRecurringPlans.count) / \(limit) 条 · 可视化仪表盘全免费")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(theme.muted)
                    Spacer()
                    Button {
                        monetization.presentPaywall(for: .recurringPlans)
                    } label: {
                        ProBadgeView(style: .pro, customText: "Pro 无限")
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private var settingsMenu: some View {
        Menu {
            if let book = store.activeBook {
                let isEnabled = store.automaticallyExecutingRecurringBooks.contains(book.id)
                Button {
                    notice = store.setAutomaticRecurringExecution(!isEnabled, bookID: book.id)
                } label: {
                    Label(
                        isEnabled ? "在此设备自动执行（已开启）" : "在此设备自动执行（已关闭）",
                        systemImage: isEnabled ? "checkmark.circle.fill" : "circle"
                    )
                }
                .disabled(!controller.canWrite(bookID: book.id))
            }
            if store.recurringLimitReached {
                Button {
                    controller.scanRecurring(continuing: true) { UIApplication.shared.applicationState == .active }
                } label: {
                    Label("继续补记到期账单", systemImage: "arrow.clockwise")
                }
            }
            Divider()
            Picker("列表排序", selection: $sortOrder) {
                ForEach(LedgerSubscriptionAnalytics.SortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body)
        }
        .accessibilityLabel("周期设置")
    }

    private func executionMessageCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accentText)
                Text("自动补记")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.text)
                Spacer()
                if store.recurringLimitReached {
                    Button("继续补记") {
                        controller.scanRecurring(continuing: true) { UIApplication.shared.applicationState == .active }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accentText)
                }
            }
            Text(message)
                .font(.caption)
                .foregroundStyle(theme.muted)
            ForEach(store.recurringFailures, id: \.planID) { failure in
                Text(store.recurringFailureDetail(failure))
                    .font(.caption2)
                    .foregroundStyle(theme.expense)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
    }

    @ViewBuilder
    private func visualView(_ summary: LedgerSubscriptionAnalytics.Summary) -> some View {
        if summary.items.isEmpty {
            emptyStateCard
        } else {
            if !summary.upcomingItems.isEmpty {
                upcomingCarousel(summary.upcomingItems)
            }
            RecurringVisualDashboard(
                summary: summary,
                forecastDirection: $forecastDirection,
                onSelectItem: { selectedItem = $0 }
            )
        }
    }

    @ViewBuilder
    private func listView(_ summary: LedgerSubscriptionAnalytics.Summary) -> some View {
        let grouped = LedgerSubscriptionAnalytics.grouped(summary.items, sortOrder: sortOrder)
        if summary.items.isEmpty {
            emptyStateCard
        } else {
            HStack {
                Text(filter == .all ? "所有计划" : "所有\(filter.title)计划")
                    .font(.headline)
                    .foregroundStyle(theme.text)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        sortOrder = sortOrder == .cadenceShortToLong ? .nextDueSoonest : .cadenceShortToLong
                    }
                } label: {
                    Label(sortOrder.title, systemImage: "arrow.up.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .background(theme.soft, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            ForEach(grouped, id: \.group.id) { section in
                VStack(alignment: .leading, spacing: 8) {
                    if sortOrder == .cadenceShortToLong {
                        Text("\(section.group.title) · \(section.items.count)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(theme.muted)
                            .padding(.horizontal, 4)
                    }
                    VStack(spacing: 8) {
                        ForEach(section.items) { item in
                            recurringRowCard(item)
                        }
                    }
                }
            }
        }
    }

    private var emptyStateCard: some View {
        ContentUnavailableView {
            Label(filter == .all ? "暂无周期计划" : "暂无周期\(filter.title)计划", systemImage: "sparkles.rectangle.stack")
        } description: {
            Text("点右上角加号创建支出/订阅、固定收入或周期转账，即可使用叠卡轮播、可视化统计与到期提醒。")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
    }

    private func upcomingCarousel(_ items: [LedgerSubscriptionAnalytics.SubscriptionItem]) -> some View {
        let safeIndex = min(max(carouselIndex, 0), items.count - 1)
        let current = items[safeIndex]
        let accent = recurringCardColor(for: current, theme: theme)
        let cardSubtitle = filter == .all ? "\(current.plan.kind.title) · \(current.subtitleLabel)" : current.subtitleLabel
        return VStack(alignment: .leading, spacing: 10) {
            Text("即将到期").font(.headline).foregroundStyle(theme.text)
            ZStack(alignment: .bottom) {
                if items.count > 2 {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(theme.soft.opacity(0.7))
                        .frame(height: 36)
                        .padding(.horizontal, 20)
                        .offset(y: 12)
                }
                if items.count > 1 {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(accent.opacity(0.28))
                        .frame(height: 36)
                        .padding(.horizontal, 10)
                        .offset(y: 6)
                }
                Button {
                    selectedItem = current
                } label: {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: recurringSystemIcon(for: current))
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Color.white.opacity(0.20), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(current.plan.name)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(cardSubtitle)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.86))
                                    .lineLimit(1)
                            }
                            Spacer()
                            if let badge = current.countdownLabel {
                                Text(badge)
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.28), in: Capsule())
                            }
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(current.amountCardTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.82))
                                Text(current.plan.nominalDisplay(using: moneyDisplay))
                                    .font(.title3.bold().monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(current.dueDateCardTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.82))
                                Text(current.nextDueDate.map { RecurringSchedule.date($0, zoneID: current.plan.timeZoneIdentifier) } ?? "—")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(alignment: .topTrailing) {
                        ZStack(alignment: .topTrailing) {
                            Circle()
                                .stroke(Color.white.opacity(0.14), lineWidth: 1.2)
                                .frame(width: 130, height: 130)
                                .offset(x: 42, y: -24)
                            Circle()
                                .stroke(Color.white.opacity(0.10), lineWidth: 1.2)
                                .frame(width: 185, height: 185)
                                .offset(x: 68, y: -50)
                        }
                        .allowsHitTesting(false)
                    }
                    .background(
                        LinearGradient(
                            colors: [accent, accent.opacity(0.80)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(theme.dark ? 0.25 : 0.12), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            guard items.count > 1 else { return }
                            if value.translation.width < -36 {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                    carouselIndex = min(items.count - 1, safeIndex + 1)
                                }
                            } else if value.translation.width > 36 {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                    carouselIndex = max(0, safeIndex - 1)
                                }
                            }
                        }
                )
            }
            .padding(.bottom, items.count > 1 ? 10 : 0)

            if items.count > 1 {
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            carouselIndex = max(0, safeIndex - 1)
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                            .frame(width: 26, height: 26)
                            .foregroundStyle(safeIndex == 0 ? theme.muted.opacity(0.4) : theme.text)
                    }
                    .disabled(safeIndex == 0)

                    HStack(spacing: 5) {
                        ForEach(0..<min(items.count, 8), id: \.self) { index in
                            Capsule()
                                .fill(index == safeIndex % 8 ? theme.text : theme.muted.opacity(0.32))
                                .frame(width: index == safeIndex % 8 ? 16 : 6, height: 6)
                        }
                    }

                    Text("\(safeIndex + 1) / \(items.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.muted)

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            carouselIndex = min(items.count - 1, safeIndex + 1)
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .frame(width: 26, height: 26)
                            .foregroundStyle(safeIndex == items.count - 1 ? theme.muted.opacity(0.4) : theme.text)
                    }
                    .disabled(safeIndex == items.count - 1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(theme.card, in: Capsule())
                .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.05), radius: 5, y: 2)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func recurringRowCard(_ item: LedgerSubscriptionAnalytics.SubscriptionItem) -> some View {
        let accent = recurringCardColor(for: item, theme: theme)
        let kindTint = theme.color(for: item.plan.kind.ledgerEntryKind)
        return Button {
            selectedItem = item
        } label: {
            HStack(spacing: 12) {
                Image(systemName: recurringSystemIcon(for: item))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 38, height: 38)
                    .background(accent.opacity(theme.dark ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.plan.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                        if filter == .all {
                            Text(item.plan.kind.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(kindTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(kindTint.opacity(theme.dark ? 0.20 : 0.11), in: Capsule())
                        }
                    }
                    Text(item.statusSummary)
                        .font(.caption)
                        .foregroundStyle(item.isActive ? theme.muted : theme.muted.opacity(0.75))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(item.plan.nominalDisplay(using: moneyDisplay))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(item.plan.kind == .income ? theme.income : theme.text)
                    Text(item.cycleLabel)
                        .font(.caption2)
                        .foregroundStyle(theme.muted)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.muted.opacity(0.65))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct RecurringItemDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let item: LedgerSubscriptionAnalytics.SubscriptionItem
    let onOpenFullDetail: () -> Void

    private var modeRowLabel: String {
        switch item.plan.kind {
        case .expense: "续费方式"
        case .income: "入账方式"
        case .transfer: "划转方式"
        }
    }

    private var shareRowLabel: String {
        switch item.plan.kind {
        case .expense: "占月均支出"
        case .income: "占月均收入"
        case .transfer: "占月均划转"
        }
    }

    var body: some View {
        let accent = recurringCardColor(for: item, theme: theme)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: recurringSystemIcon(for: item))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.20), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.plan.name)
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                        Text("\(item.plan.kind.title) · \(item.statusSummary)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.86))
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.black.opacity(0.26), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                }
                .padding(18)
                .background(alignment: .topTrailing) {
                    Circle()
                        .stroke(Color.white.opacity(0.14), lineWidth: 1.2)
                        .frame(width: 140, height: 140)
                        .offset(x: 46, y: -32)
                        .allowsHitTesting(false)
                }
                .background(
                    LinearGradient(colors: [accent, accent.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.amountCardTitle)
                            .font(.caption).foregroundStyle(theme.muted)
                        Text(item.plan.nominalDisplay(using: moneyDisplay))
                            .ledgerHero(32).monospacedDigit().foregroundStyle(theme.text)
                    }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("折合每月").font(.caption).foregroundStyle(theme.muted)
                            Text(moneyDisplay.amount(item.monthlyEquivalentMinor))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(theme.soft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text("折合每年").font(.caption).foregroundStyle(theme.muted)
                            Text(moneyDisplay.amount(item.annualizedMinor))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(theme.soft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    VStack(spacing: 10) {
                        detailRow(item.dueDateCardTitle,
                                  item.nextDueDate.map { RecurringSchedule.date($0, zoneID: item.plan.timeZoneIdentifier) } ?? "—")
                        detailRow(modeRowLabel, "\(item.modeLabel) · \(item.cycleLabel)")
                        if let days = item.meta.remindDaysBefore {
                            detailRow("本地提醒", "提前 \(days) 天 09:00")
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(shareRowLabel).font(.subheadline).foregroundStyle(theme.muted)
                                Spacer()
                                let pct = Int((item.shareOfMonthlyTotal * 100).rounded())
                                Text("\(pct)% · \(moneyDisplay.amount(item.monthlyEquivalentMinor))/月")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                            }
                            ProgressView(value: min(1, max(0, item.shareOfMonthlyTotal)))
                                .tint(accent)
                        }
                    }

                    if !item.plan.note.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("备注").font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
                            Text(item.plan.note).font(.subheadline).foregroundStyle(theme.text)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(theme.soft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Button {
                        onOpenFullDetail()
                    } label: {
                        Text("管理计划 / 核对入账")
                            .font(.subheadline.bold())
                            .foregroundStyle(theme.accentForeground)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .background(theme.background)
        .presentationDetents([.medium, .large])
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(theme.muted)
            Spacer()
            Text(value).font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(theme.text)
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
    @EnvironmentObject private var monetization: MonetizationCoordinator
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
                                    SubscriptionReminderScheduler.syncReminders(
                                        plans: store.currentRecurringPlans,
                                        metaMap: store.recordPreferencesSnapshot.recurringSubscriptionMeta
                                    )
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
                if let error = store.deleteRecurringPlan(planID) { message = error }
                else {
                    SubscriptionReminderScheduler.syncReminders(
                        plans: store.currentRecurringPlans,
                        metaMap: store.recordPreferencesSnapshot.recurringSubscriptionMeta
                    )
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("已生成的历史流水会保留。") }
        .sheet(item: $pending) { item in confirmationSheet(item) }
        .alert("周期管理", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { if plan == nil { dismiss() } }
        } message: { Text(message ?? "") }
    }

    private func resume(_ mode: LedgerRecurringResumeMode) {
        message = store.setRecurringPlanPaused(planID, paused: false, mode: mode)
        if message == nil {
            SubscriptionReminderScheduler.syncReminders(
                plans: store.currentRecurringPlans,
                metaMap: store.recordPreferencesSnapshot.recurringSubscriptionMeta
            )
            if mode == .catchUp {
                controller.scanRecurring { UIApplication.shared.applicationState == .active }
            }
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
            SubscriptionReminderScheduler.syncReminders(
                plans: store.currentRecurringPlans,
                metaMap: store.recordPreferencesSnapshot.recurringSubscriptionMeta
            )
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
