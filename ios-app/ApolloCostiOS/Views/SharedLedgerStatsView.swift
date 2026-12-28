import ApolloCostCore
import SwiftUI

private enum SharedStatsPerspective: String, CaseIterable, Hashable {
    case team = "看团队花费"
    case myShare = "只看我的花费"
}

private enum SharedStatsPeriod: String, CaseIterable, Hashable {
    case all = "活动全周期"
    case month = "本月"
    case year = "本年"
}

struct SharedLedgerStatsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var selectedPerspective: SharedStatsPerspective = .team
    @State private var selectedPeriod: SharedStatsPeriod = .month
    @State private var selectedMemberID: String?
    @State private var showsBooks = false

    private var hidden: Bool {
        controller.store.recordPreferencesSnapshot.hidesAssetAmounts ?? false
    }
    private var state: SharedLedgerBookState? { sharedLedger.activeState }
    private var currencyCode: String { state?.book.baseCurrencyCode ?? "CNY" }
    private var isGroupAA: Bool { state?.book.bookKind == .groupAA }

    private var monthPeriod: DateInterval {
        controller.store.periodRules.monthInterval(containing: controller.month)
            ?? DateInterval(start: controller.month, duration: 0)
    }

    private var yearPeriod: DateInterval {
        Calendar.current.dateInterval(of: .year, for: controller.month)
            ?? DateInterval(start: controller.month, duration: 0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                periodPicker
                if selectedPeriod != .all {
                    periodStepper
                }
                if isGroupAA {
                    StatisticsChoicePicker(
                        title: "统计视角",
                        selection: $selectedPerspective,
                        choices: SharedStatsPerspective.allCases,
                        label: { $0.rawValue }
                    )
                }
                overviewCard
                if !isGroupAA || selectedPerspective == .team {
                    memberDistributionCard
                }
                categoryDistributionCard
                poolBalanceCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(theme.background)
        .foregroundStyle(theme.text)
        .onAppear(perform: syncDefaultsForBook)
        .onChange(of: sharedLedger.activeSharedBookID) { _, _ in
            syncDefaultsForBook()
        }
        .sheet(isPresented: $showsBooks) { LedgerBookPicker() }
    }

    private func syncDefaultsForBook() {
        selectedMemberID = nil
        selectedPerspective = .team
        switch state?.book.budgetCycle ?? .monthly {
        case .event: selectedPeriod = .all
        case .monthly: selectedPeriod = .month
        case .yearly: selectedPeriod = .year
        }
    }

    private var header: some View {
        HStack {
            Button { showsBooks = true } label: {
                HStack(spacing: 6) {
                    Circle().fill(theme.accent).frame(width: 7, height: 7)
                    Text(state?.book.name ?? "共享账本")
                        .font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(theme.muted)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                _ = controller.store.updateRecordPreferences {
                    $0.hidesAssetAmounts = !($0.hidesAssetAmounts ?? false)
                }
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(hidden ? "显示金额" : "隐藏金额")
        }
    }

    private var periodPicker: some View {
        StatisticsChoicePicker(
            title: "统计周期",
            selection: $selectedPeriod,
            choices: SharedStatsPeriod.allCases,
            label: { $0.rawValue }
        )
    }

    private var periodStepper: some View {
        HStack {
            Button { shiftStatsPeriod(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36)
            }
            .accessibilityLabel(selectedPeriod == .year ? "上一年" : "上个月")
            Spacer()
            Button { controller.month = Date() } label: {
                if selectedPeriod == .year {
                    Text(controller.month, format: .dateTime.year())
                        .font(.subheadline.bold()).monospacedDigit()
                } else {
                    Text(monthPeriod.start, format: .dateTime.year().month())
                        .font(.subheadline.bold()).monospacedDigit()
                }
            }
            Spacer()
            Button { shiftStatsPeriod(1) } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 36)
            }
            .accessibilityLabel(selectedPeriod == .year ? "下一年" : "下个月")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(theme.card, in: Capsule())
        .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
    }

    private func shiftStatsPeriod(_ step: Int) {
        let component: Calendar.Component = selectedPeriod == .year ? .year : .month
        let base = selectedPeriod == .year ? controller.month : monthPeriod.start
        if let date = Calendar.current.date(byAdding: component, value: step, to: base) {
            controller.month = date
        }
    }

    private var overviewCard: some View {
        if isGroupAA && selectedPerspective == .myShare {
            let myTotal = myShareTotal
            let teamTotal = teamFlowTotals.expense
            let pct: Int = {
                guard teamTotal > 0, myTotal > 0 else { return 0 }
                let product = UInt64(myTotal).multipliedFullWidth(by: 100)
                if product.high >= UInt64(teamTotal) { return Int.max }
                let (q, _) = UInt64(teamTotal).dividingFullWidth(product)
                return Int(min(q, UInt64(Int.max)))
            }()
            return AnyView(
                VStack(alignment: .leading, spacing: 10) {
                    Text("我的实际分摊").font(.headline)
                    HStack(alignment: .firstTextBaseline) {
                        Text(display(myTotal))
                            .ledgerHero(dynamicType.isAccessibilitySize ? 24 : 32)
                            .foregroundStyle(theme.accentText)
                            .monospacedDigit()
                        Spacer()
                        if teamTotal > 0 {
                            Text("占团队 \(pct)%")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accentText)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(theme.soft, in: Capsule())
                        }
                    }
                    Text("团队总支出 \(display(teamTotal)) · 结清与公费划拨不计入消费。")
                        .font(.caption)
                        .foregroundStyle(theme.muted)
                }
                .ledgerCard()
            )
        } else {
            let totals = teamFlowTotals
            return AnyView(
                VStack(alignment: .leading, spacing: 12) {
                    Text(isGroupAA ? "团队收支概览" : "收支概览").font(.headline)
                    if dynamicType.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            metric("支出", totals.expense, theme.expense)
                            metric("收入", totals.income, theme.income)
                            metric("结余", totals.net, theme.accentText)
                        }
                    } else {
                        HStack {
                            metric("支出", totals.expense, theme.expense)
                            metric("收入", totals.income, theme.income)
                            metric("结余", totals.net, theme.accentText)
                        }
                    }
                    Text("结清、转入公费与余款退回不计入收支或预算。")
                        .font(.caption)
                        .foregroundStyle(theme.muted)
                }
                .ledgerCard()
            )
        }
    }

    private var memberDistributionCard: some View {
        let rows = memberExpenseRows
        let maxAmount = max(rows.map(\.amount).max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 12) {
            Text("按成员垫付支出").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterCapsule("全部", selected: selectedMemberID == nil) { selectedMemberID = nil }
                    ForEach(state?.members ?? []) { member in
                        filterCapsule(member.displayNameWithStatus, selected: selectedMemberID == member.actorID) {
                            selectedMemberID = member.actorID
                        }
                    }
                }
            }
            if rows.isEmpty {
                Text("当前周期暂无成员支出").font(.footnote).foregroundStyle(theme.muted)
            } else {
                ForEach(rows, id: \.actorID) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(row.label).font(.subheadline)
                            Spacer()
                            Text(display(row.amount)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                        GeometryReader { geometry in
                            Capsule()
                                .fill(theme.soft)
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(theme.accent)
                                        .frame(width: geometry.size.width * CGFloat(row.amount) / CGFloat(maxAmount))
                                }
                        }
                        .frame(height: 8)
                    }
                }
            }
        }
        .ledgerCard()
    }

    private var categoryDistributionCard: some View {
        let rows = categoryRows
        let total = max(Money.saturatedSum(rows.map(\.amount)), 1)
        return VStack(alignment: .leading, spacing: 12) {
            Text(isGroupAA && selectedPerspective == .myShare ? "我的分类占比" : "分类分布").font(.headline)
            if rows.isEmpty {
                Text("当前周期暂无分类支出").font(.footnote).foregroundStyle(theme.muted)
            } else {
                ForEach(rows, id: \.name) { row in
                    HStack {
                        Text(row.name).font(.subheadline)
                        Spacer()
                        Text(display(row.amount)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    GeometryReader { geometry in
                        Capsule()
                            .fill(theme.soft)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(theme.accent.opacity(0.85))
                                    .frame(width: geometry.size.width * CGFloat(row.amount) / CGFloat(total))
                            }
                    }
                    .frame(height: 8)
                }
            }
        }
        .ledgerCard()
    }

    private var poolBalanceCard: some View {
        let pools = poolRows
        return VStack(alignment: .leading, spacing: 12) {
            Text(isGroupAA ? "公费池余额" : "共用账户余额").font(.headline)
            if pools.isEmpty {
                Text("当前账本尚未设置共享账户").font(.footnote).foregroundStyle(theme.muted)
            } else {
                ForEach(pools, id: \.pool.id) { item in
                    HStack {
                        Text(item.pool.name).font(.subheadline)
                        Spacer()
                        Text(display(item.balance))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                }
            }
        }
        .ledgerCard()
    }

    private func metric(_ title: String, _ amount: Int64, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(theme.muted)
            Text(display(amount))
                .ledgerHero(dynamicType.isAccessibilitySize ? 18 : 22)
                .monospacedDigit()
                .foregroundStyle(color)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func filterCapsule(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? theme.accentText : theme.muted)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(selected ? theme.soft : theme.card, in: Capsule())
                .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
        }
        .buttonStyle(.plain)
    }

    private var visibleEntries: [SharedLedgerEntry] {
        (state?.entries ?? []).filter { entry in
            guard sharedLedger.canView(entry: entry),
                  entry.kind == .expense || entry.kind == .income else { return false }
            switch selectedPeriod {
            case .all: return true
            case .month: return monthPeriod.contains(entry.date)
            case .year: return yearPeriod.contains(entry.date)
            }
        }
    }

    private func matchesSelectedMember(_ entry: SharedLedgerEntry) -> Bool {
        guard let selectedMemberID else { return true }
        let payer = entry.payerActorID ?? entry.createdByActorID
        return entry.sharedPoolID == nil ? payer == selectedMemberID : entry.createdByActorID == selectedMemberID
    }

    private var teamFlowTotals: (expense: Int64, income: Int64, net: Int64) {
        var expense: Int64 = 0
        var income: Int64 = 0
        for entry in visibleEntries where selectedPerspective == .myShare || matchesSelectedMember(entry) {
            switch entry.kind {
            case .expense: expense = Money.saturatedSum([expense, entry.baseAmountMinor])
            case .income: income = Money.saturatedSum([income, entry.baseAmountMinor])
            case .poolTransfer, .poolRefund, .settlement: break
            }
        }
        return (expense, income, Money.saturatedSubtract(income, expense))
    }

    private var myShareTotal: Int64 {
        let me = sharedLedger.currentActorID
        var total: Int64 = 0
        for entry in visibleEntries where entry.kind == .expense {
            if let share = entry.splitAllocations.first(where: { $0.actorID == me })?.amountMinor {
                total = Money.saturatedSum([total, share])
            }
        }
        return total
    }

    private var memberExpenseRows: [(actorID: String, label: String, amount: Int64)] {
        var totals: [String: Int64] = [:]
        var poolTotal: Int64 = 0
        for entry in visibleEntries where entry.kind == .expense {
            if entry.sharedPoolID != nil {
                if selectedMemberID == nil {
                    poolTotal = Money.saturatedSum([poolTotal, entry.baseAmountMinor])
                }
                continue
            }
            let actor = entry.payerActorID ?? entry.createdByActorID
            if let selectedMemberID, actor != selectedMemberID { continue }
            totals[actor, default: 0] = Money.saturatedSum([totals[actor, default: 0], entry.baseAmountMinor])
        }
        var rows = totals.map { (actorID: $0.key, label: sharedLedger.memberName($0.key), amount: $0.value) }
        if poolTotal > 0 {
            rows.append((actorID: "__pool__", label: isGroupAA ? "公费池支出" : "共用账户支出", amount: poolTotal))
        }
        return rows.sorted { $0.amount > $1.amount }
    }

    private var categoryRows: [(name: String, amount: Int64)] {
        var totals: [String: Int64] = [:]
        let me = sharedLedger.currentActorID
        for entry in visibleEntries where entry.kind == .expense {
            let amount: Int64
            if isGroupAA && selectedPerspective == .myShare {
                guard let share = entry.splitAllocations.first(where: { $0.actorID == me })?.amountMinor, share > 0 else {
                    continue
                }
                amount = share
            } else {
                guard matchesSelectedMember(entry) else { continue }
                amount = entry.baseAmountMinor
            }
            totals[entry.categoryName, default: 0] = Money.saturatedSum([
                totals[entry.categoryName, default: 0],
                amount
            ])
        }
        return totals.map { (name: $0.key, amount: $0.value) }.sorted { $0.amount > $1.amount }
    }

    private var poolRows: [(pool: SharedPoolAccount, balance: Int64)] {
        guard let state else { return [] }
        let summary = SharedLedgerSettlementEngine.bookFlowSummary(in: state)
        return sharedLedger.visiblePools(in: state).map { pool in
            (pool, summary.poolBalancesMinor[pool.id] ?? pool.openingBalanceMinor)
        }
    }

    private func display(_ minor: Int64) -> String {
        hidden ? "••••" : SharedLedgerCurrency.display(minor, code: currencyCode)
    }
}
