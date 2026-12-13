import SwiftUI
import AppKit

private struct BudgetBalanceAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

private struct BudgetBalanceDetailRow {
    let title: String
    let value: String
    var isNegativeCarry = false
}

@MainActor private final class BudgetNavigation: ObservableObject {
    @Published var cycle: LedgerBudgetCycle = .month
    @Published var date: Date
    @Published var categoryID: UUID?
    @Published var amountCategoryID: UUID?
    @Published var showsAmount = false
    @Published var showsDate = false
    @Published var showsOptions = false
    @Published var showsCarry = false
    @Published var showsCarryDate = false
    @Published var carryEnabled = false
    @Published var carryStart: Date?
    @Published var carryDateDraft: Date = ReplicaPreviewClock.now
    @Published var showsBalanceDetails = false
    @Published var billsCategoryID: UUID?
    @Published var clearCategoryID: UUID?
    @Published var sessionExcludedCategoryIDs: Set<UUID> = []
    @Published var message: String?
    @Published var confirmation: String?
    init(month: Date) { date = month }
    func selectCycle(_ cycle: LedgerBudgetCycle, rules: LedgerPeriodRules) {
        self.cycle = cycle
        if cycle != .year { date = cycle.interval(containing: date, rules: rules)?.start ?? date }
        categoryID = nil
    }
}

struct ReplicaBudgetView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerNumberFonts) private var numberFonts
    @Environment(\.ledgerPeriodRules) private var periodRules
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    var embedded = false
    private var embeddedHome: Bool { embedded && state.categoryID == nil && state.billsCategoryID == nil }
    @StateObject private var state: BudgetNavigation
    @Environment(\.colorScheme) private var scheme
    init(store: LedgerStore, month: Date, close: @escaping () -> Void, embedded: Bool = false) {
        self.store = store; self.close = close; self.embedded = embedded
        _state = StateObject(wrappedValue: BudgetNavigation(month: month))
    }
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var category: LedgerCategory? { store.categories.first { $0.id == state.categoryID } }
    private var amount: Int64 { store.budgetAmount(cycle: state.cycle, for: state.date) ?? 0 }
    private var spent: Int64 { store.budgetSpentMinor(cycle: state.cycle, for: state.date) }
    private var modal: Bool { state.showsAmount || state.showsDate || state.showsCarry }
    var body: some View {
        Group {
        if let billsCategoryID = state.billsCategoryID {
            ReplicaSearchView(store: store, title: store.categories.first { $0.id == billsCategoryID }?.name ?? interface["分类账单"], initialFilter: billFilter(billsCategoryID), close: { state.billsCategoryID = nil })
        } else {
        VStack(spacing: 0) {
            header
            if category == nil { periodHeader }
            ScrollView {
                VStack(spacing: category == nil ? 11.5 : 0) {
                    if let category {
                        categoryRow(category, height: 53.5).background(card, in: RoundedRectangle(cornerRadius: 20))
                        let children = store.categories.filter { $0.parentID == category.id && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
                        if !children.isEmpty {
                            Text(interface["二级分类"]).font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 17.5).padding(.bottom, 7)
                            categoryGroup(children, height: 53.5)
                        }
                    } else {
                        totalCard.padding(.horizontal, 1)
                        categoryGroup(store.categories.filter { $0.kind == .expense && $0.parentID == nil && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }, height: 57.25)
                            .padding(.horizontal, 2.5)
                    }
                }.padding(.horizontal, 13).padding(.top, category == nil ? 3 : 10.5).padding(.bottom, 20)
            }
        }.frame(width: embeddedHome ? nil : 616, height: embeddedHome ? nil : 616)
        .frame(maxWidth: embeddedHome ? .infinity : nil, maxHeight: embeddedHome ? .infinity : nil).background(background).buttonStyle(.plain)
        }
        }
        .allowsHitTesting(!modal).accessibilityHidden(modal)
        .overlay {
            if state.showsAmount {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.showsAmount = false }
                    ReplicaAmountPanel(title: "金额", initialText: state.amountCategoryID.flatMap { store.categoryBudgetAmount($0, cycle: state.cycle, for: state.date) }.map(Money.inputString) ?? (state.amountCategoryID == nil ? Money.inputString(amount) : ""), initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.75, blue: 0.09), heading: "设置预算", requiresAccount: false, emptyClearsAmount: state.amountCategoryID != nil, close: { state.showsAmount = false }) { value, _ in
                        let error = store.setBudget(amountText: value, cycle: state.cycle, for: state.date, categoryID: state.amountCategoryID)
                        if error == nil { state.showsAmount = false }
                        return error
                    }
                }
            } else if state.showsCarry {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { if state.showsCarryDate { state.showsCarryDate = false } else { state.showsCarry = false } }
                    if state.showsCarryDate {
                        if state.cycle == .month {
                            ReplicaMonthPanel(selected: state.carryDateDraft, close: { state.showsCarryDate = false }, select: { state.carryDateDraft = $0; state.carryStart = $0; state.showsCarryDate = false }, title: interface["选择开始结转时间"], trailingTitle: interface["完成"], trailingAction: { state.showsCarryDate = false })
                        } else if state.cycle == .year {
                            BudgetYearPanel(selected: state.carryDateDraft, close: { state.showsCarryDate = false }, select: { state.carryDateDraft = $0; state.carryStart = $0; state.showsCarryDate = false }, title: interface["选择开始结转时间"], trailingTitle: interface["完成"], trailingAction: { state.showsCarryDate = false })
                        } else {
                            BudgetCalendarPanel(selected: state.carryDateDraft, firstWeekday: periodRules.firstWeekday, done: { state.showsCarryDate = false }, close: { state.showsCarryDate = false }) { state.carryStart = $0; state.showsCarryDate = false }
                        }
                    } else { carrySettingsPanel }
                }
            } else if state.showsDate {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.showsDate = false }
                    if state.cycle == .month {
                        ReplicaMonthPanel(selected: state.cycle.interval(containing: state.date, rules: periodRules)?.start ?? state.date, close: { state.showsDate = false }) { state.date = periodRules.startOfNamedMonth($0) ?? $0; state.showsDate = false }
                    } else if state.cycle == .year {
                        BudgetYearPanel(selected: state.date, close: { state.showsDate = false }) { state.date = $0; state.showsDate = false }
                    } else {
                        BudgetCalendarPanel(selected: state.date, scrollDate: Calendar.current.date(byAdding: .day, value: 6, to: state.date), firstWeekday: periodRules.firstWeekday, close: { state.showsDate = false }) { state.date = LedgerBudgetCycle.week.interval(containing: $0, rules: periodRules)?.start ?? $0; state.showsDate = false }
                    }
                }
            }
        }
        .overlayPreferenceValue(BudgetBalanceAnchor.self) { anchor in
            if state.showsBalanceDetails, !modal, state.categoryID == nil, let anchor {
                GeometryReader { geometry in
                    let bounds = geometry[anchor]
                    let rows = balanceDetailRows
                    let width = min(balanceDetailsWidth(rows), max(1, geometry.size.width - 16))
                    let margin = width / 2 + 8
                    let center = bounds.maxX + 7.25 - width / 2
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { state.showsBalanceDetails = false }
                        balanceDetails(rows, width: width)
                            .position(x: min(max(center, margin), geometry.size.width - margin), y: bounds.maxY + 58.5)
                    }
                }
            }
        }
        .background { ReplicaModalEscapeGuard(active: state.billsCategoryID == nil && !state.showsOptions && state.confirmation == nil && state.message == nil && !state.showsDate && !state.showsAmount && !state.showsCarryDate, cancel: handleEscape) }
        .onExitCommand(perform: handleEscape)
        .onChange(of: periodRules) { _ in
            state.showsAmount = false
            state.showsCarry = false
            state.showsCarryDate = false
            state.showsDate = false
            state.showsOptions = false
            state.showsBalanceDetails = false
            state.confirmation = nil
            state.sessionExcludedCategoryIDs.removeAll()
        }
        .alert("", isPresented: $state.showsOptions) {
            Button(interface.format("结转%@预算", cycleTitle(state.cycle))) {
                let settings = store.budgetCarrySettings(cycle: state.cycle)
                state.carryEnabled = settings.enabled; state.carryStart = settings.startDate
                state.showsCarry = true
            }
            Button(interface["重置为默认预算"]) { state.confirmation = "reset" }
            Button(interface["删除当前预算"], role: .destructive) { state.confirmation = "clear" }
            Button(interface["取消"], role: .cancel) {}
        }
        .alert(confirmationTitle, isPresented: Binding(get: { state.confirmation != nil }, set: { if !$0 { state.confirmation = nil } })) {
            Button(interface["取消"], role: .cancel) { state.confirmation = nil }
            Button(interface["确定"]) { performConfirmedAction() }
        } message: { if state.confirmation == "default" { Text(interface["如果没有单独设置，将会使用当前预算作为默认预算"]) } }
        .alert(interface["提示"], isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) {
            Button(interface["好"]) { state.message = nil }
        } message: { Text(state.message ?? "") }
    }
    private func handleEscape() {
        if state.showsBalanceDetails { state.showsBalanceDetails = false; close() }
        else if state.billsCategoryID != nil { state.billsCategoryID = nil }
        else if state.showsAmount { state.showsAmount = false }
        else if state.showsDate { state.showsDate = false }
        else if state.showsCarryDate { state.showsCarryDate = false }
        else if state.showsCarry { state.showsCarry = false }
        else if state.categoryID != nil { state.categoryID = nil }
        else { close() }
    }
    private var header: some View {
        HStack {
            Button { if state.categoryID != nil { state.categoryID = nil } else { close() } } label: {
                Image(systemName: state.categoryID == nil ? "xmark" : "chevron.left").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            }.accessibilityLabel(state.categoryID == nil ? interface["关闭预算"] : interface["返回预算"])
                .opacity(embeddedHome ? 0 : 1).allowsHitTesting(!embeddedHome).accessibilityHidden(embeddedHome)
            Spacer()
            if category != nil {
                Button(interface["合计"]) { state.confirmation = "sum-parent" }
                    .font(.system(size: 13, weight: .bold)).padding(.horizontal, 13).frame(height: 34).background(card, in: Capsule())
            } else {
                Button { state.showsOptions = true } label: { Image(systemName: "ellipsis").font(.system(size: 19)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel(interface["更多预算操作"])
            }
        }.padding(.horizontal, 8).frame(height: 50)
        .overlay {
            if let category { Text(category.name).font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }
            else {
                HStack(spacing: 0) {
                    ForEach(LedgerBudgetCycle.allCases) { cycle in
                        Button { state.selectCycle(cycle, rules: periodRules) } label: { Text(cycleTitle(cycle)).font(.system(size: state.cycle == cycle ? 13 : 11.5, weight: state.cycle == cycle ? .bold : .regular)).foregroundStyle(Color.primary).frame(width: interface.usesEnglish ? 59 : 44, height: 23).background(state.cycle == cycle ? (scheme == .dark ? Color.black : Color.white) : .clear, in: Capsule()) }.accessibilityLabel(interface.format("%@预算", cycleTitle(cycle)))
                    }
                }.padding(3).background(card, in: Capsule()).overlay(Capsule().stroke(Color.primary.opacity(0.09), lineWidth: 0.5))
            }
        }
    }
    private var periodHeader: some View {
        HStack {
            Button { changePeriod(-1) } label: { ReplicaIcon(name: "chart_arrow_left", size: 34, template: false).frame(width: 20, height: 20) }.accessibilityLabel(interface["上一预算周期"])
            Spacer()
            Button { state.showsDate = true } label: { Text(periodTitle).font(.system(size: 11, weight: .bold)).tracking(-0.65) }.foregroundStyle(scheme == .dark ? Color(.sRGB, white: 0.47, opacity: 1) : Color.secondary).accessibilityLabel(interface["选择预算时间"] + periodTitle)
            Spacer()
            Button { changePeriod(1) } label: { ReplicaIcon(name: "chart_arrow_right", size: 34, template: false).frame(width: 20, height: 20) }.accessibilityLabel(interface["下一预算周期"])
        }.padding(.horizontal, 17).frame(height: 34)
    }
    private var totalCard: some View {
        let available = store.availableBudgetMinor(cycle: state.cycle, for: state.date)
        let overrun = (available ?? 0) < 0
        let balanceLabel = overrun ? interface["超支"] : interface["可用"]
        let balanceText = available.map { overrun ? moneyDisplay.amount($0).replacingOccurrences(of: "-", with: "") : moneyDisplay.amount($0) } ?? "—"
        let hasCarry = (store.budgetCarryoverMinor(cycle: state.cycle, for: state.date) ?? 0) != 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(interface["支出总预算"]).font(.system(size: 11.5, weight: .bold)).foregroundStyle(budgetSecondary).offset(y: -1.5)
                Spacer()
                Button(interface["设为默认"]) { state.confirmation = "default" }.accessibilityLabel(interface["设为默认预算"])
                Button(interface["合计预算"]) { state.confirmation = "sum-total" }
            }.buttonStyle(BudgetSmallButtonStyle())
            Button { editAmount(nil) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 4) { Text(moneyDisplay.amount(amount)).font(numberFonts.titleFont(dinSize: 29.5)).offset(y: numberFonts.titleOffset(dinSize: 29.5)); Image(systemName: "pencil.line").font(.system(size: 11)).foregroundStyle(.secondary) }.offset(y: 3.5)
            }.accessibilityLabel(interface["设置支出总预算"])
                .accessibilityValue(moneyDisplay.amount(amount))
            Spacer(minLength: 0)
            HStack(spacing: 15) {
                Text(interface["已用 "] + moneyDisplay.amount(spent))
                Button { if hasCarry { state.showsBalanceDetails = true } } label: {
                    HStack(spacing: 4) {
                        Text(balanceLabel)
                        Text(balanceText)
                            .foregroundStyle(overrun ? Color(red: 0.96, green: 0.37, blue: 0.34) : budgetSecondary)
                        if hasCarry {
                            Image(systemName: "info.circle").font(.system(size: 9.5)).foregroundStyle(budgetSecondary)
                        }
                    }
                }
                    .accessibilityLabel(hasCarry ? interface["可用预算明细"] : balanceLabel)
                    .accessibilityValue(hasCarry ? balanceLabel + " " + balanceText : balanceText)
                    .anchorPreference(key: BudgetBalanceAnchor.self, value: .bounds) { $0 }
            }
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(budgetSecondary)
        }.padding(.horizontal, 15).padding(.vertical, 10).frame(height: 96).background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private var budgetSecondary: Color { Color(.sRGB, white: scheme == .dark ? 0.44 : 0.45, opacity: 1) }
    private func categoryGroup(_ categories: [LedgerCategory], height: CGFloat) -> some View {
        let categories = categories.filter { !store.isBudgetCategoryExcluded($0.id, cycle: state.cycle, for: state.date) || state.sessionExcludedCategoryIDs.contains($0.id) }
        return VStack(spacing: 0) {
            ForEach(categories) { category in
                categoryRow(category, height: height)
                if category.id != categories.last?.id { Rectangle().fill(Color.primary.opacity(scheme == .dark ? 0.18 : 0.1)).frame(height: 0.5).padding(.leading, 15) }
            }
        }.background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func categoryRow(_ category: LedgerCategory, height: CGFloat) -> some View {
        let budget = store.categoryBudgetAmount(category.id, cycle: state.cycle, for: state.date)
        let used = store.budgetSpentMinor(cycle: state.cycle, for: state.date, categoryID: category.id)
        let hasChildren = store.categories.contains { $0.parentID == category.id && !$0.isArchived }
        let excluded = store.isBudgetCategoryExcluded(category.id, cycle: state.cycle, for: state.date)
        let overrun = budget.map { used > $0 } ?? false
        let progressColor = overrun ? Color(red: 0.96, green: 0.37, blue: 0.34) : Color(red: 1, green: 0.55, blue: 0.16)
        let progress = budget.flatMap { $0 > 0 && !excluded ? Double(used) / Double($0) : nil }
        let percentage = progress.map { String(format: "%.2f%%", $0 * 100) }
        let available = progress == nil ? nil : store.availableBudgetMinor(cycle: state.cycle, for: state.date, categoryID: category.id)
        let balanceLabel = (available ?? 0) < 0 ? interface["超支"] : interface["可用"]
        let balanceText = available.map { moneyDisplay.amount($0).replacingOccurrences(of: "-", with: "") }
        let budgetText = interface["预算 "] + (budget.flatMap { $0 == 0 ? nil : moneyDisplay.amount($0) } ?? interface["未设置"])
        let spendingText = interface["支出 "] + moneyDisplay.amount(used)
        let categoryValue = ([budgetText, spendingText] + [percentage, balanceText.map { balanceLabel + " " + $0 }, excluded ? interface["不计入"] : nil].compactMap { $0 })
            .joined(separator: interface.usesEnglish ? ", " : "，")
        let isRootList = state.categoryID == nil
        return Button {
            if state.categoryID == nil && hasChildren { state.categoryID = category.id }
            else if excluded { state.message = interface["该分类已设为不计入预算"] }
            else { editAmount(category.id) }
        } label: {
            HStack(spacing: 12) {
                ReplicaIcon(name: ReplicaAssets.categoryNames[category.name] ?? category.symbolName, size: 15.2).foregroundStyle(.white).frame(width: 27, height: 27).background(Color(red: 1, green: 0.52, blue: 0.12), in: Circle())
                    .overlay(alignment: .bottomTrailing) { if hasChildren { Image(systemName: "ellipsis").font(.system(size: 5, weight: .bold)).foregroundStyle(.black).frame(width: 8, height: 8).background(.white, in: Circle()).offset(x: 1, y: 1) } }
                VStack(alignment: .leading, spacing: isRootList ? 4.5 : 3) {
                    HStack(spacing: 3) {
                        Text(category.name).font(.system(size: 13, weight: .bold))
                        if excluded {
                            Text(interface["不计入"]).font(.system(size: 9, weight: .medium)).foregroundStyle(budgetSecondary)
                                .padding(.horizontal, 5).background(Color.primary.opacity(0.1), in: Capsule())
                                .accessibilityLabel(interface["不计入"])
                        }
                        if let percentage {
                            Text(percentage)
                                .font(.system(size: 13, weight: .bold)).foregroundStyle(overrun ? progressColor : Color.primary)
                        }
                        Spacer(minLength: 2)
                        if let balanceText {
                            HStack(spacing: 3) {
                                Text(balanceLabel).foregroundStyle(budgetSecondary)
                                Text(balanceText).foregroundStyle((available ?? 0) < 0 ? progressColor : budgetSecondary)
                            }.font(.system(size: 10.5, weight: .semibold))
                        }
                    }
                    GeometryReader { geometry in
                        Capsule().fill(Color.primary.opacity(0.035)).overlay(alignment: .leading) {
                            if let progress, progress > 0 { Capsule().fill(progressColor).frame(width: geometry.size.width * min(1, progress)) }
                        }
                    }.frame(height: 2)
                    Text(budgetText + " | " + spendingText).font(.system(size: 10.5)).foregroundStyle(budgetSecondary).lineLimit(1)
                }.offset(y: isRootList ? 0 : -1)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(scheme == .dark && isRootList ? Color(.sRGB, white: 0.37, opacity: 1) : Color.secondary)
                    .padding(.leading, -4)
            }.padding(.leading, 15).padding(.trailing, 10.5).frame(height: height).contentShape(Rectangle())
        }.accessibilityLabel(interface.format("设置%@预算", category.name))
        .accessibilityValue(categoryValue)
        .contextMenu {
            Button(interface["查看账单"]) { state.billsCategoryID = category.id }
            Button(excluded ? interface["计入预算"] : interface["不计预算"]) {
                state.message = store.setBudgetCategoryExcluded(category.id, excluded: !excluded, cycle: state.cycle, for: state.date)
                if state.message == nil {
                    if excluded { state.sessionExcludedCategoryIDs.remove(category.id) }
                    else { state.sessionExcludedCategoryIDs.insert(category.id) }
                }
            }
            Button(interface["清除预算"]) { state.clearCategoryID = category.id; state.confirmation = "clear-category" }
        }
    }
    private func billFilter(_ categoryID: UUID) -> LedgerSearchFilter {
        var filter = LedgerSearchFilter()
        filter.categoryIDs = [categoryID]; filter.kinds = [.expense]
        if let id = store.activeBookID { filter.bookIDs = [id] }
        if let interval = state.cycle.interval(containing: state.date, rules: periodRules) {
            filter.time = .custom; filter.start = interval.start; filter.end = Calendar.current.date(byAdding: .day, value: -1, to: interval.end)
        }
        return filter
    }
    private var carrySettingsPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Button { state.showsCarry = false } label: { ReplicaIcon(name: "filter_record_close", size: 16) }.frame(width: 32, alignment: .leading).accessibilityLabel(interface["取消结转设置"])
                Spacer(); Text(interface.format("结转%@预算", cycleTitle(state.cycle))).font(.system(size: 14, weight: .semibold)); Spacer()
                Button(interface["完成"]) {
                    state.message = store.setBudgetCarrySettings(cycle: state.cycle, enabled: state.carryEnabled, startDate: state.carryStart)
                    if state.message == nil { state.showsCarry = false }
                }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).accessibilityLabel(interface["完成结转设置"])
            }.frame(height: 39)
            HStack {
                Text(interface["结转剩余预算"]).font(.system(size: 14, weight: .semibold)); Spacer()
                Toggle(interface["结转剩余预算"], isOn: $state.carryEnabled).labelsHidden().toggleStyle(RecordSettingsSwitch(thumbWidth: 30))
            }.frame(height: 39)
            Button {
                state.carryDateDraft = state.carryStart ?? ReplicaPreviewClock.now; state.showsCarryDate = true
            } label: {
                HStack {
                    Text(interface["开始结转时间"]).fontWeight(.semibold); Spacer()
                    Text(carryStartTitle).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.secondary)
                }.font(.system(size: 14)).frame(height: 39).contentShape(Rectangle())
            }.accessibilityLabel(interface["开始结转时间"] + carryStartTitle)
        }.padding(.horizontal, 16).padding(.bottom, 8).frame(width: 346).background(card, in: RoundedRectangle(cornerRadius: 20)).buttonStyle(.plain)
    }
    private func cycleTitle(_ cycle: LedgerBudgetCycle) -> String {
        guard interface.usesEnglish else { return cycle.title }
        switch cycle {
        case .week: return interface["周预算周期"]
        case .month: return interface["月预算周期"]
        case .year: return interface["年预算周期"]
        }
    }
    private var carryStartTitle: String {
        guard let date = state.carryStart else { return interface["请选择时间"] }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: interface.usesEnglish ? "en_US" : "zh_Hans_CN")
        if interface.usesEnglish {
            formatter.dateFormat = state.cycle == .year ? "yyyy" : state.cycle == .month ? "MMM yyyy" : "MMM d, yyyy"
        } else {
            formatter.dateFormat = state.cycle == .year ? "yyyy年" : state.cycle == .month ? "yyyy年M月" : "yyyy年M月d日"
        }
        return formatter.string(from: date)
    }
    private var balanceDetailRows: [BudgetBalanceDetailRow] {
        let carry = store.budgetCarryoverMinor(cycle: state.cycle, for: state.date)
        let available = store.availableBudgetMinor(cycle: state.cycle, for: state.date)
        return [
            BudgetBalanceDetailRow(title: interface["本期预算"], value: moneyDisplay.amount(amount)),
            BudgetBalanceDetailRow(title: interface["结转预算"],
                                   value: carry.map { ($0 > 0 ? "+" : "") + moneyDisplay.amount($0) } ?? "—",
                                   isNegativeCarry: (carry ?? 0) < 0),
            BudgetBalanceDetailRow(title: interface["本期支出"], value: moneyDisplay.amount(spent)),
            BudgetBalanceDetailRow(title: interface["可用"], value: available.map { moneyDisplay.amount($0) } ?? "—")
        ]
    }
    private func balanceDetailsWidth(_ rows: [BudgetBalanceDetailRow]) -> CGFloat {
        let titleFont = NSFont.systemFont(ofSize: 11.5)
        let valueFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let titleWidth = rows.map { ($0.title as NSString).size(withAttributes: [.font: titleFont]).width }.max() ?? 0
        let valueWidth = rows.map { ($0.value as NSString).size(withAttributes: [.font: valueFont]).width }.max() ?? 0
        return ceil(titleWidth + valueWidth + 38)
    }
    private func balanceDetails(_ rows: [BudgetBalanceDetailRow], width: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                if index == rows.count - 1 {
                    GeometryReader { geometry in
                        Path { path in
                            let midY = geometry.size.height / 2
                            path.move(to: CGPoint(x: 0, y: midY))
                            path.addLine(to: CGPoint(x: geometry.size.width, y: midY))
                        }
                        .stroke(Color.white.opacity(0.27), style: StrokeStyle(lineWidth: 1, dash: [3.05, 1.6]))
                    }
                    .frame(height: 1)
                    .padding(.vertical, 4.75)
                    .accessibilityHidden(true)
                }
                balanceDetailRow(rows[index])
            }
        }.padding(.leading, 12).padding(.trailing, 11).padding(.vertical, 4).frame(width: width)
            .background(Color(white: scheme == .dark ? 0.11 : 0.12))
            .overlay(alignment: .topTrailing) {
                Path { path in path.move(to: CGPoint(x: 0, y: 5)); path.addLine(to: CGPoint(x: 4, y: 0)); path.addLine(to: CGPoint(x: 8, y: 5)); path.closeSubpath() }
                    .fill(Color(white: scheme == .dark ? 0.11 : 0.12)).frame(width: 8, height: 5).offset(x: -13, y: -5)
            }
            .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
            .accessibilityElement(children: .combine).accessibilityLabel(interface["结转预算说明"])
            .accessibilityValue(interface["本期预算 "] + moneyDisplay.amount(amount) + interface["，结转预算 "] + (store.budgetCarryoverMinor(cycle: state.cycle, for: state.date).map { moneyDisplay.amount($0) } ?? "—") + interface["，本期支出 "] + moneyDisplay.amount(spent) + interface["，可用 "] + (store.availableBudgetMinor(cycle: state.cycle, for: state.date).map { moneyDisplay.amount($0) } ?? "—"))
    }
    private func balanceDetailRow(_ row: BudgetBalanceDetailRow) -> some View {
        HStack(spacing: 3) {
            Text(row.title).font(.system(size: 11.5)).foregroundStyle(Color(white: 0.55)).lineLimit(1)
            Spacer(minLength: 0)
            Text(row.value).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(row.isNegativeCarry ? Color(red: 0.88, green: 0.39, blue: 0.38) : .white)
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(height: 20)
    }
    private func editAmount(_ categoryID: UUID?) { state.amountCategoryID = categoryID; state.showsAmount = true }
    private var confirmationTitle: String {
        switch state.confirmation {
        case "default": return interface["确定设为默认预算吗？"]
        case "reset": return interface["确定重置当前预算为默认预算吗？"]
        case "clear": return interface["确定删除当前预算吗？"]
        case "clear-category": return interface["清除该分类预算？"]
        case "sum-parent": return interface["确定要将二级分类预算合计为一级分类预算吗？"]
        default: return interface["确定要将一级预算合计为总预算吗？"]
        }
    }
    private func performConfirmedAction() {
        let action = state.confirmation
        state.confirmation = nil
        switch action {
        case "default": state.message = store.useBudgetAsDefault(cycle: state.cycle, for: state.date)
        case "reset": state.message = store.resetBudget(cycle: state.cycle, for: state.date)
        case "clear": state.message = store.clearBudget(cycle: state.cycle, for: state.date)
        case "clear-category": if let id = state.clearCategoryID { state.message = store.setBudget(amountText: "", cycle: state.cycle, for: state.date, categoryID: id) }; state.clearCategoryID = nil
        case "sum-parent": state.message = store.sumCategoryBudgets(cycle: state.cycle, for: state.date, parentID: state.categoryID)
        case "sum-total": state.message = store.sumCategoryBudgets(cycle: state.cycle, for: state.date)
        default: break
        }
    }
    private func changePeriod(_ offset: Int) {
        if let start = state.cycle.interval(containing: state.date, rules: periodRules)?.start,
           let next = Calendar.current.date(byAdding: state.cycle.component, value: offset, to: start) { state.date = next }
    }
    private var periodTitle: String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: interface.usesEnglish ? "en_US" : "zh_Hans_CN")
        if state.cycle == .month { formatter.dateFormat = interface.usesEnglish ? "MMM yyyy" : "yyyy年M月"; return formatter.string(from: state.cycle.interval(containing: state.date, rules: periodRules)?.start ?? state.date) }
        if state.cycle == .year { formatter.dateFormat = interface.usesEnglish ? "yyyy" : "yyyy年"; return formatter.string(from: state.date) }
        guard let range = state.cycle.interval(containing: state.date, rules: periodRules), let end = Calendar.current.date(byAdding: .day, value: -1, to: range.end) else { return "" }
        formatter.dateFormat = interface.usesEnglish ? "MMM d" : "MM月dd日"
        let calendar = periodRules.weekCalendar()
        let span = formatter.string(from: range.start) + "-" + formatter.string(from: end)
        return interface.format("%@（第%@周）", span, String(calendar.component(.weekOfYear, from: range.start)))
    }
}

private struct BudgetSmallButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.vertical, 1.5).background(Color.primary.opacity(configuration.isPressed ? 0.1 : 0.035), in: RoundedRectangle(cornerRadius: 4))
    }
}

struct BudgetYearPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let selected: Date
    let close: () -> Void
    let select: (Date) -> Void
    var title: String = "选择时间"
    var trailingTitle: String = "今年"
    var trailingAction: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    private var selectedYear: Int { Calendar.current.component(.year, from: selected) }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.frame(width: interface.usesEnglish ? 88 : 32, alignment: .leading).accessibilityLabel(interface["取消选择年份"])
                Spacer(); Text(interface[title]).font(.system(size: 14, weight: .semibold)); Spacer()
                Button(interface[trailingTitle]) { if let trailingAction { trailingAction() } else { select(ReplicaPreviewClock.now) } }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).frame(width: interface.usesEnglish ? 88 : 32, alignment: .trailing)
            }.padding(.horizontal, 16).frame(height: 39).offset(y: 3)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 11.5) {
                        ForEach(1900...2100, id: \.self) { year in
                            Button {
                                if let month = Calendar.current.date(from: DateComponents(year: year, month: Calendar.current.component(.month, from: selected), day: 1)) { select(ReplicaDate.preservingDay(of: selected, inMonth: month, calendar: .current)) }
                            } label: {
                                Text(interface.yearTitle(year)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(year == selectedYear ? Color.blue : .primary).frame(maxWidth: .infinity).frame(height: 38.5).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
                            }.id(year).accessibilityLabel(interface.format("选择%@", interface.yearTitle(year)))
                        }
                    }.padding(.horizontal, 14).padding(.vertical, 1)
                }.scrollIndicators(.hidden).onAppear { DispatchQueue.main.async { proxy.scrollTo(selectedYear, anchor: UnitPoint(x: 0.5, y: 0.41)) } }
            }.frame(height: 403)
        }.frame(width: 385).background(scheme == .dark ? Color(white: 0.11) : .white, in: RoundedRectangle(cornerRadius: 20)).buttonStyle(.plain)
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }.onExitCommand(perform: close)
    }
}

@MainActor private final class BudgetCalendarState: ObservableObject {
    let date: Date
    @Published var visibleYear: Int
    @Published var scrollTarget: Date
    @Published var scrollRequest = 0
    init(_ date: Date, focus: Date) {
        self.date = date; scrollTarget = focus
        visibleYear = Calendar.current.component(.year, from: focus)
    }
}
struct BudgetCalendarPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let close: () -> Void
    let select: (Date) -> Void
    let done: (() -> Void)?
    let firstWeekday: Int
    @StateObject private var state: BudgetCalendarState
    @Environment(\.colorScheme) private var scheme
    init(selected: Date, scrollDate: Date? = nil, firstWeekday: Int = 1, done: (() -> Void)? = nil, close: @escaping () -> Void, select: @escaping (Date) -> Void) {
        self.close = close; self.select = select; self.done = done; self.firstWeekday = firstWeekday
        _state = StateObject(wrappedValue: BudgetCalendarState(selected, focus: scrollDate ?? selected))
    }
    private var weekdayLabels: [String] {
        let sorted = interface.usesEnglish ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] : ["日", "一", "二", "三", "四", "五", "六"]
        return firstWeekday == 1 ? sorted : Array(sorted.dropFirst()) + [sorted[0]]
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Button(interface["今天"]) { state.scrollTarget = ReplicaPreviewClock.now; state.scrollRequest += 1; state.visibleYear = Calendar.current.component(.year, from: ReplicaPreviewClock.now) }.foregroundStyle(.blue)
                    Spacer(); Text(interface.yearTitle(state.visibleYear)); Spacer()
                    Button(interface["完成"]) { if let done { done() } else { select(state.date) } }.foregroundStyle(.blue)
                }.font(.system(size: 14, weight: .semibold)).padding(.horizontal, 14).frame(height: 39).offset(y: 2)
                HStack(spacing: 0) { ForEach(weekdayLabels, id: \.self) { Text($0).font(.system(size: 8.5, weight: .semibold)).frame(maxWidth: .infinity) } }.frame(height: 15).offset(y: 1.25)
                Rectangle().fill(Color.primary.opacity(0.2)).frame(height: 0.5)
            }.background(scheme == .dark ? Color(white: 0.11) : .white)
            BudgetCalendarGrid(focus: state.scrollTarget, request: state.scrollRequest, today: ReplicaPreviewClock.now, firstWeekday: firstWeekday, dark: scheme == .dark, interface: interface, yearChanged: { state.visibleYear = $0 }, select: select)
                .id(firstWeekday).frame(width: 616, height: 561.5)
        }.frame(width: 616, height: 616).background(scheme == .dark ? Color(white: 0.067) : .white).clipShape(RoundedRectangle(cornerRadius: 16)).buttonStyle(.plain)
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }.onExitCommand(perform: close)
    }
}

// The calendar uses one native scrolling surface. Drawing and hit targets share
// the same date rectangles, avoiding recycled SwiftUI cell/frame mismatches.
private struct BudgetCalendarGrid: NSViewRepresentable {
    let focus: Date
    let request: Int
    let today: Date
    let firstWeekday: Int
    let dark: Bool
    let interface: LedgerInterfaceText
    let yearChanged: (Int) -> Void
    let select: (Date) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> CalendarScroll {
        let scroll = CalendarScroll()
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false; scroll.verticalScrollElasticity = .none
        let document = CalendarDocument(year: Calendar.current.component(.year, from: focus), firstWeekday: firstWeekday)
        scroll.documentView = document
        context.coordinator.scroll = scroll
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.onLayout = { [weak coordinator = context.coordinator] in coordinator?.positionIfNeeded() }
        context.coordinator.observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak coordinator = context.coordinator] _ in MainActor.assumeIsolated { coordinator?.didScroll() } }
        return scroll
    }
    func updateNSView(_ scroll: CalendarScroll, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let document = scroll.documentView as? CalendarDocument else { return }
        document.dark = dark; document.today = today; document.select = select; document.interface = interface
        if coordinator.lastRequest != request { coordinator.needsPosition = true }
        coordinator.positionIfNeeded(); document.refreshButtons(); document.needsDisplay = true
    }
    static func dismantleNSView(_ view: CalendarScroll, coordinator: Coordinator) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
    }
    @MainActor final class Coordinator {
        var parent: BudgetCalendarGrid
        weak var scroll: CalendarScroll?
        var observer: NSObjectProtocol?
        var lastRequest: Int?
        var needsPosition = true
        var positioning = false
        init(_ parent: BudgetCalendarGrid) { self.parent = parent }
        func positionIfNeeded() {
            guard needsPosition, !positioning, let scroll, scroll.contentView.bounds.height > 1, let document = scroll.documentView as? CalendarDocument,
                  let month = document.months.first(where: { document.calendar.isDate($0.date, equalTo: parent.focus, toGranularity: .month) }) else { return }
            positioning = true; needsPosition = false; lastRequest = parent.request
            let y = max(0, min(document.bounds.height - scroll.contentView.bounds.height, month.y - (scroll.contentView.bounds.height - 35) * 0.655))
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
            document.refreshButtons(); document.needsDisplay = true; positioning = false
        }
        func didScroll() {
            guard let scroll, let document = scroll.documentView as? CalendarDocument else { return }
            document.refreshButtons(); document.needsDisplay = true
            guard !positioning, let month = document.months.last(where: { $0.y <= scroll.contentView.bounds.maxY - 100 }) else { return }
            let year = document.calendar.component(.year, from: month.date)
            DispatchQueue.main.async { [weak self] in self?.parent.yearChanged(year) }
        }
    }
    final class CalendarScroll: NSScrollView {
        var onLayout: (() -> Void)?
        override func layout() { super.layout(); onLayout?() }
    }
    final class DateButton: NSButton {
        var date = Date()
        override func draw(_ dirtyRect: NSRect) { }
    }
    final class CalendarDocument: NSView {
        struct Month { let date: Date; let y: CGFloat; let offset: Int; let days: Int; let height: CGFloat }
        let calendar: Calendar
        let headerHeight: CGFloat = 34
        let weekHeight: CGFloat = 42.5
        var months: [Month] = []
        var today = Date(), dark = true
        var interface = LedgerInterfaceText(mode: .system)
        var select: ((Date) -> Void)?
        private var buttons: [Date: DateButton] = [:]
        override var isFlipped: Bool { true }
        init(year: Int, firstWeekday: Int) {
            calendar = LedgerPeriodRules(firstWeekday: firstWeekday).weekCalendar()
            super.init(frame: .zero)
            var y: CGFloat = 0
            for value in (year - 20)...(year + 20) {
                for number in 1...12 {
                    guard let date = calendar.date(from: DateComponents(year: value, month: number, day: 1)) else { continue }
                    let offset = (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7, days = calendar.range(of: .day, in: .month, for: date)!.count
                    let height = headerHeight + CGFloat((offset + days + 6) / 7) * weekHeight
                    months.append(Month(date: date, y: y, offset: offset, days: days, height: height)); y += height
                }
            }
            frame = NSRect(x: 0, y: 0, width: 616, height: y)
            setAccessibilityElement(false); setAccessibilityRole(.group)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        func refreshButtons() {
            setAccessibilityLabel(interface["预算日期"])
            let visible = visibleRect.insetBy(dx: 0, dy: -weekHeight)
            var retained = Set<Date>()
            for month in months where NSRect(x: 0, y: month.y, width: 616, height: month.height).intersects(visible) {
                for day in 1...month.days {
                    let index = month.offset + day - 1
                    let rect = NSRect(x: CGFloat(index % 7) * 88, y: month.y + headerHeight + CGFloat(index / 7) * weekHeight, width: 88, height: weekHeight)
                    guard rect.intersects(visible), let date = calendar.date(byAdding: .day, value: day - 1, to: month.date) else { continue }
                    retained.insert(date)
                    let button = buttons[date] ?? DateButton(frame: rect)
                    if buttons[date] == nil {
                        button.title = ""; button.isBordered = false; button.focusRingType = .none; button.date = date; button.target = self; button.action = #selector(chooseDate(_:))
                        buttons[date] = button; addSubview(button)
                    }
                    button.setAccessibilityLabel(interface["选择预算日期"] + date.formatted(.dateTime.year().month().day().locale(interface.usesEnglish ? Locale(identifier: "en_US") : .current)))
                    button.frame = rect
                }
            }
            for date in Array(buttons.keys) where !retained.contains(date) { buttons.removeValue(forKey: date)?.removeFromSuperview() }
        }
        @objc private func chooseDate(_ sender: DateButton) { select?(sender.date) }
        override func draw(_ dirtyRect: NSRect) {
            let ink = dark ? NSColor.white : .black, line = ink.withAlphaComponent(0.08)
            (dark ? NSColor(white: 0.067, alpha: 1) : .white).setFill(); dirtyRect.fill()
            func text(_ value: String, rect: NSRect, size: CGFloat, bold: Bool, color: NSColor) {
                let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: bold ? .bold : .light), .foregroundColor: color, .paragraphStyle: paragraph]
                let height = (value as NSString).size(withAttributes: attributes).height
                (value as NSString).draw(in: NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height), withAttributes: attributes)
            }
            for month in months where NSRect(x: 0, y: month.y, width: 616, height: month.height).intersects(dirtyRect) {
                text(interface.monthTitle(calendar.component(.month, from: month.date)), rect: NSRect(x: CGFloat(month.offset) * 88, y: month.y, width: 88, height: headerHeight), size: 16.5, bold: true, color: calendar.isDate(month.date, equalTo: today, toGranularity: .month) ? .systemBlue : ink)
                line.setFill(); NSRect(x: CGFloat(month.offset) * 88, y: month.y + headerHeight - 0.5, width: 616 - CGFloat(month.offset) * 88, height: 0.5).fill()
                for day in 1...month.days {
                    let index = month.offset + day - 1
                    let rect = NSRect(x: CGFloat(index % 7) * 88, y: month.y + headerHeight + CGFloat(index / 7) * weekHeight, width: 88, height: weekHeight)
                    guard rect.intersects(dirtyRect), let date = calendar.date(byAdding: .day, value: day - 1, to: month.date) else { continue }
                    line.setFill(); NSRect(x: rect.minX, y: rect.minY, width: 88, height: 0.5).fill()
                    text(String(day), rect: rect.offsetBy(dx: 0, dy: -5), size: 14, bold: false, color: calendar.isDate(date, inSameDayAs: today) ? .systemBlue : ink)
                }
            }
        }
    }
}
