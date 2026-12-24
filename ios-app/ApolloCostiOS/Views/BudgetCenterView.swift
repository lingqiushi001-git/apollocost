import ApolloCostCore
import SwiftUI
import UIKit

private enum BudgetSheet: Identifiable {
    case amount(LedgerCategory?), period, rules, carry, breakdown

    var id: String {
        switch self {
        case .amount(let category): "amount-" + (category?.id.uuidString ?? "total")
        case .period: "period"
        case .rules: "rules"
        case .carry: "carry"
        case .breakdown: "breakdown"
        }
    }
}

private enum BudgetPage: Hashable {
    case children(UUID), bills(UUID)
}

private struct ExcludedBudgetRow: Hashable {
    let cycle: LedgerBudgetCycle
    let key: String
    let categoryID: UUID
}

struct BudgetCenterView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.dismiss) private var dismiss
    @State private var cycle: LedgerBudgetCycle
    @State private var date: Date
    @State private var bookID: UUID?
    @State private var path: [BudgetPage] = []
    @State private var sheet: BudgetSheet?
    @State private var sessionExcluded = Set<ExcludedBudgetRow>()
    @State private var showExcluded = false
    @State private var error: String?
    @State private var confirmAction: BudgetAction?

    private enum BudgetAction: String, Identifiable {
        case setDefault = "设为默认预算", reset = "重置为默认预算", clear = "删除本期预算"
        var id: Self { self }
        var message: String {
            switch self {
            case .setDefault: "将本期总额、分类金额及排除设置保存为此周期的默认预算。"
            case .reset: "将本期总额和分类预算恢复为最新默认值。"
            case .clear: "清除本期总额和分类预算，其他周期的预算将保留。"
            }
        }
    }

    init(date: Date = Date(), cycle: LedgerBudgetCycle = .month) {
        _date = State(initialValue: date)
        _cycle = State(initialValue: cycle)
    }

    private var store: LedgerStore { controller.store }
    private var rules: LedgerPeriodRules { store.periodRules }
    private var interval: DateInterval? { cycle.interval(containing: date, rules: rules) }
    private var canWrite: Bool { controller.canWrite(bookID: bookID) }
    private var currency: String { store.activeBook?.currencyCode ?? "CNY" }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    StatisticsChoicePicker(title: "预算周期", selection: $cycle, choices: LedgerBudgetCycle.allCases) { $0.title }
                    periodBar
                    totalCard
                    sectionTitle("一级分类")
                    categoryList(parentID: nil)
                }.padding(16)
            }
            .background(theme.background)
            .navigationTitle("预算中心").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { settingsMenu }
            }
            .navigationDestination(for: BudgetPage.self) { page in
                switch page {
                case .children(let id):
                    if let category = store.categories.first(where: { $0.id == id }) {
                        childPage(category)
                    }
                case .bills(let id):
                    BudgetCategoryBills(categoryID: id, interval: interval)
                }
            }
        }
        .tint(theme.accentText)
        .onAppear { if bookID == nil { bookID = store.activeBookID } }
        .onChange(of: store.activeBookID) { dismiss() }
        .sheet(item: $sheet) { item in
            sheetContent(item)
                .environment(\.ledgerTheme, theme)
                .tint(theme.accentText)
                .presentationBackground(theme.background)
        }
        .alert("预算操作未完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog(confirmAction?.rawValue ?? "", isPresented: Binding(
            get: { confirmAction != nil }, set: { if !$0 { confirmAction = nil } }
        ), titleVisibility: .visible, presenting: confirmAction) { action in
            Button(action.rawValue, role: action == .clear ? .destructive : nil) {
                error = write {
                    switch action {
                    case .setDefault: store.useBudgetAsDefault(cycle: cycle, for: date)
                    case .reset: store.resetBudget(cycle: cycle, for: date)
                    case .clear: store.clearBudget(cycle: cycle, for: date)
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text($0.message) }
    }

    private var periodBar: some View {
        HStack {
            Button { movePeriod(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("上一预算周期")
            Spacer()
            Button { sheet = .period } label: {
                Label(interval.map { BudgetPeriodLabel.compact($0, cycle: cycle) } ?? "选择日期", systemImage: "calendar")
                    .font(dynamicType.isAccessibilitySize ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer()
            Button { movePeriod(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel("下一预算周期")
        }
    }

    private func movePeriod(_ direction: Int) {
        guard let interval else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if direction > 0 { date = interval.end }
        else if let priorDay = Calendar.current.date(byAdding: .day, value: -1, to: interval.start) { date = priorDay }
    }

    private var totalCard: some View {
        let balance = store.budgetBalance(cycle: cycle, for: date)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("本期总预算").font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted)
                Spacer()
                Button { sheet = .breakdown } label: {
                    Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("查看预算与结转明细")
            }
            Button { sheet = .amount(nil) } label: {
                HStack {
                    Text(balance.budget.map(money) ?? "设置预算")
                        .ledgerHero(34).monospacedDigit().foregroundStyle(theme.text)
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Image(systemName: "pencil").font(.subheadline)
                }
            }.disabled(!canWrite).accessibilityLabel("设置本期总预算")
            budgetProgress(balance, includingCarry: true)
            ViewThatFits(in: .horizontal) {
                HStack { Text("支出 " + money(balance.spent)); Spacer(); balanceLabel(balance) }
                VStack(alignment: .leading) { Text("支出 " + money(balance.spent)); balanceLabel(balance) }
            }.font(.footnote).monospacedDigit()
            if let carried = balance.carried, carried != 0 {
                Button { sheet = .breakdown } label: {
                    Label("上期结转 " + signedMoney(carried), systemImage: "arrow.turn.down.right")
                        .font(.footnote.weight(.semibold))
                }
            }
        }.ledgerCard()
    }

    private var settingsMenu: some View {
        Menu {
            Button("设置总预算") { sheet = .amount(nil) }.disabled(!canWrite)
            Button("合计一级分类预算") { error = write { store.sumCategoryBudgets(cycle: cycle, for: date) } }
                .disabled(!canWrite)
            Button("设为默认") { confirmAction = .setDefault }.disabled(!canWrite)
            Button("重置本期预算") { confirmAction = .reset }.disabled(!canWrite)
            Button("删除本期预算", role: .destructive) { confirmAction = .clear }.disabled(!canWrite)
            Divider()
            Button("结转设置") { sheet = .carry }
            Button("周期起始日") { sheet = .rules }
            Toggle("显示已排除分类", isOn: $showExcluded)
        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("更多预算操作")
    }

    private func childPage(_ parent: LedgerCategory) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let interval { Text(BudgetPeriodLabel.text(interval)).font(.footnote).foregroundStyle(theme.muted) }
                categoryRow(parent, drillDown: false).ledgerCard()
                sectionTitle("二级分类")
                categoryList(parentID: parent.id)
            }.padding(16)
        }
        .background(theme.background)
        .navigationTitle(parent.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("合计") { error = write { store.sumCategoryBudgets(cycle: cycle, for: date, parentID: parent.id) } }
                    .disabled(!canWrite || store.isBudgetCategoryExcluded(parent.id, cycle: cycle, for: date))
                    .accessibilityLabel("合计二级预算并写入" + parent.name)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.footnote.weight(.medium)).foregroundStyle(theme.muted).padding(.horizontal, 6)
    }

    private func categories(parentID: UUID?) -> [LedgerCategory] {
        store.categories.filter {
            $0.bookID == bookID && $0.kind == .expense && !$0.isArchived && $0.parentID == parentID
        }.sorted { $0.sortOrder < $1.sortOrder }
    }

    private func sessionKey(_ categoryID: UUID) -> ExcludedBudgetRow {
        ExcludedBudgetRow(cycle: cycle, key: cycle.key(for: date, rules: rules), categoryID: categoryID)
    }

    private func categoryList(parentID: UUID?) -> some View {
        let rows = categories(parentID: parentID).filter {
            showExcluded || sessionExcluded.contains(sessionKey($0.id)) ||
            !store.isBudgetCategoryExcluded($0.id, cycle: cycle, for: date)
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty { Text("暂无可显示的支出分类").font(.footnote).foregroundStyle(theme.muted) }
            ForEach(rows) { category in
                if category.id != rows.first?.id {
                    Rectangle().fill(theme.hairline).frame(height: 0.5).padding(.leading, 38)
                }
                categoryRow(category, drillDown: parentID == nil && !categories(parentID: category.id).isEmpty)
                    .padding(.vertical, 9)
            }
        }.ledgerCard()
    }

    private func categoryRow(_ category: LedgerCategory, drillDown: Bool) -> some View {
        let balance = store.budgetBalance(cycle: cycle, for: date, categoryID: category.id)
        return HStack(alignment: .top, spacing: 8) {
            Group {
                if drillDown {
                    NavigationLink(value: BudgetPage.children(category.id)) {
                        rowBody(category, balance: balance, drillDown: true)
                    }
                } else {
                    Button { sheet = .amount(category) } label: {
                        rowBody(category, balance: balance, drillDown: false)
                    }.disabled(balance.excluded || !canWrite)
                }
            }.buttonStyle(.plain)
            Menu {
                Button("设置金额") { sheet = .amount(category) }.disabled(balance.excluded || !canWrite)
                Button("查看本期分类账单") { path.append(.bills(category.id)) }
                Button(balance.excluded ? "计入预算" : "不计预算") {
                    let result = write { store.setBudgetCategoryExcluded(category.id, excluded: !balance.excluded, cycle: cycle, for: date) }
                    if let result { error = result }
                    else if balance.excluded { sessionExcluded.remove(sessionKey(category.id)) }
                    else { sessionExcluded.insert(sessionKey(category.id)) }
                }.disabled(!canWrite || (category.parentID.map { store.isBudgetCategoryExcluded($0, cycle: cycle, for: date) } ?? false))
            } label: { Image(systemName: "ellipsis").frame(width: 36, height: 44) }
                .accessibilityLabel(category.name + "预算操作")
        }
    }

    private func rowBody(_ category: LedgerCategory, balance: LedgerBudgetBalance, drillDown: Bool) -> some View {
        let tint = ledgerCategoryTint(category.colorHex, dark: theme.dark)
        return HStack(spacing: 10) {
            LedgerCategoryGlyph(category: category, fallback: "tag")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint).frame(width: 28, height: 28)
                .background(tint.opacity(theme.dark ? 0.22 : 0.12), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(category.name).font(.subheadline.weight(.semibold))
                    if balance.excluded {
                        Text("不计入").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                            .foregroundStyle(theme.muted).background(theme.soft, in: Capsule())
                    }
                    Spacer()
                    if drillDown { Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted) }
                }
                if !balance.excluded {
                    if let budget = balance.budget {
                        budgetProgress(balance, includingCarry: false)
                        Text("预算 " + money(budget) + " · 支出 " + money(balance.spent))
                            .font(.caption).foregroundStyle(theme.muted)
                        balanceLabel(balance).font(.caption.weight(.semibold))
                    } else {
                        Text(balance.spent > 0 ? "本期支出 " + money(balance.spent) + " · 未设预算" : "未设预算")
                            .font(.caption).foregroundStyle(theme.muted).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
            }
        }.foregroundStyle(theme.text).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .monospacedDigit()
    }

    private func budgetProgress(_ balance: LedgerBudgetBalance, includingCarry: Bool) -> some View {
        let fraction = balance.usageFraction(includingCarry: includingCarry)
        let value = fraction.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
        return HStack(spacing: 9) {
            ProgressView(value: max(0, min(value, 1)))
                .tint((balance.remaining ?? 0) < 0 ? theme.expense : theme.accent)
            Text(fraction.map { $0.formatted(.percent.precision(.fractionLength(2))) } ?? "—")
                .font(.caption.monospacedDigit()).foregroundStyle(theme.muted)
        }.accessibilityElement(children: .combine).accessibilityLabel("预算使用率")
            .accessibilityValue(fraction.map { $0.formatted(.percent.precision(.fractionLength(2))) } ?? "未设置")
    }

    private func balanceLabel(_ balance: LedgerBudgetBalance) -> some View {
        let over = (balance.remaining ?? 0) < 0
        return Text((over ? "超支 " : "可用 ") + (balance.remaining.map { money($0).replacingOccurrences(of: "-", with: "") } ?? "—"))
            .foregroundStyle(over ? theme.expense : theme.text)
    }

    private func money(_ minor: Int64) -> String { moneyDisplay.currency(minor, code: currency) }
    private func signedMoney(_ minor: Int64) -> String { (minor > 0 ? "+" : "") + money(minor) }

    private func write(_ operation: () -> String?) -> String? {
        guard canWrite else { return "请重新选择当前可写账本。" }
        return operation()
    }

    @ViewBuilder private func sheetContent(_ item: BudgetSheet) -> some View {
        switch item {
        case .amount(let category):
            let balance = store.budgetBalance(cycle: cycle, for: date, categoryID: category?.id)
            BudgetAmountEditor(name: category?.name ?? "本期总预算", currency: currency, current: balance.budget) { text in
                write { store.setBudget(amountText: text, cycle: cycle, for: date, categoryID: category?.id) }
            }
        case .period:
            BudgetDateSheet(date: date, cycle: cycle, rules: rules) { date = $0 }
        case .rules:
            BudgetRulesEditor(rules: rules) { weekday, day in
                let anchor = cycle.storageAnchor(for: date, rules: rules)
                let result = write { store.setBudgetPeriodRules(firstWeekday: weekday, monthStartDay: day) }
                if result == nil, let anchor, let projected = cycle.displayStart(forStorageAnchor: anchor, rules: store.periodRules) {
                    date = projected
                }
                return result
            }
        case .carry:
            BudgetCarryEditor(cycle: cycle, date: date, settings: store.budgetCarrySettings(cycle: cycle), rules: rules) { surplus, deficit, start in
                write {
                    store.setBudgetCarrySettings(cycle: cycle, enabled: surplus || deficit, startDate: start,
                                                 carriesSurplus: surplus, carriesDeficit: deficit)
                }
            }
        case .breakdown:
            let balance = store.budgetBalance(cycle: cycle, for: date)
            NavigationStack {
                LedgerForm {
                    if let interval { Section { Text(BudgetPeriodLabel.text(interval)) } }
                    Section {
                        LabeledContent("本期预算", value: balance.budget.map(money) ?? "未设置")
                        LabeledContent("结转预算", value: balance.carried.map(signedMoney) ?? "—")
                        LabeledContent("本期支出", value: money(balance.spent))
                        LabeledContent("可用余额", value: balance.remaining.map(money) ?? "—")
                    }.monospacedDigit()
                }.navigationTitle("预算与结转明细").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { sheet = nil } } }
            }.presentationDetents([.medium, .large])
        }
    }
}

enum BudgetPeriodLabel {
    static func compact(_ interval: DateInterval, cycle: LedgerBudgetCycle) -> String {
        let calendar = Calendar.current
        let start = interval.start
        let end = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? start
        let sameYear = calendar.isDate(start, equalTo: end, toGranularity: .year)
        let style = Date.FormatStyle.dateTime.locale(Locale(identifier: "zh_CN"))
        switch cycle {
        case .month:
            if calendar.dateInterval(of: .month, for: start) == interval {
                return start.formatted(style.year().month())
            }
            if !sameYear { return text(interval) }
        case .year:
            if calendar.dateInterval(of: .year, for: start) == interval {
                return start.formatted(style.year())
            }
            return start.formatted(style.year().month()) + " – " + end.formatted(style.year().month())
        case .week:
            if !sameYear {
                func numeric(_ date: Date) -> String {
                    "\(calendar.component(.year, from: date)).\(calendar.component(.month, from: date)).\(calendar.component(.day, from: date))"
                }
                return numeric(start) + " – " + numeric(end)
            }
        }
        return start.formatted(style.month().day()) + " – " + end.formatted(style.month().day())
    }

    static func text(_ interval: DateInterval) -> String {
        let end = Calendar.current.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start
        let style = Date.FormatStyle.dateTime.locale(Locale(identifier: "zh_CN")).year().month().day()
        return interval.start.formatted(style) + " – " + end.formatted(style)
    }
}

private struct BudgetCategoryBills: View {
    @Environment(\.ledgerTheme) private var theme
    @EnvironmentObject private var controller: AppLedgerController
    let categoryID: UUID
    let interval: DateInterval?
    @State private var selected: LedgerEntry?

    private var rows: [LedgerEntry] {
        let store = controller.store
        guard let bookID = store.activeBookID, let interval else { return [] }
        var filter = LedgerSearchFilter()
        filter.bookIDs = [bookID]
        filter.categoryIDs = [categoryID]
        filter.kinds = [.expense]
        filter.time = .custom
        filter.start = interval.start
        filter.end = Calendar.current.date(byAdding: .day, value: -1, to: interval.end)
        return LedgerSearchEngine.filter(store.searchDocument, using: filter, asOf: interval.start,
                                         showsHidden: store.showsHiddenAccountsAndBills, periodRules: store.periodRules)
    }

    var body: some View {
        let rows = rows
        List(rows) { entry in
            Button { selected = entry } label: { LedgerBillRow(entry: entry, showDate: true) }
                .buttonStyle(.plain).listRowBackground(theme.card)
        }.scrollContentBackground(.hidden).background(theme.background)
            .overlay { if rows.isEmpty { ContentUnavailableView("本期没有分类账单", systemImage: "list.bullet") } }
            .navigationTitle("本期分类账单").navigationBarTitleDisplayMode(.inline)
            .sheet(item: $selected) {
                LedgerBillDetail(entryID: $0.id, bookID: $0.bookID)
                    .environment(\.ledgerTheme, theme)
                    .tint(theme.accentText)
                    .presentationBackground(theme.background)
            }
    }
}
