import ApolloCostCore
import SwiftUI

struct BudgetAmountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    let name: String
    let currency: String
    let save: (String) -> String?
    @State private var amount: String
    @State private var error: String?

    init(name: String, currency: String, current: Int64?, save: @escaping (String) -> String?) {
        self.name = name
        self.currency = currency
        self.save = save
        _amount = State(initialValue: current.map(Money.inputString) ?? "")
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section(name + " · " + currency) {
                    Text("留空可清除预算，输入 0 可保留零额预算。").font(.caption).foregroundStyle(.secondary)
                    TextField("0.00", text: $amount).keyboardType(.decimalPad)
                        .ledgerHero(32).monospacedDigit().focused($editing).accessibilityLabel("预算金额")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("设置预算").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            error = save(amount)
                            if error == nil { dismiss() }
                        }
                    }
                }
        }.presentationDetents([.medium, .large]).onAppear { editing = true }
    }
}

struct BudgetRulesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var weekday: Int
    @State private var monthDay: Int
    @State private var error: String?
    let save: (Int, Int) -> String?

    init(rules: LedgerPeriodRules, save: @escaping (Int, Int) -> String?) {
        self.save = save
        _weekday = State(initialValue: rules.firstWeekday)
        _monthDay = State(initialValue: rules.monthStartDay)
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Picker("一周起始日", selection: $weekday) {
                    Text("星期日").tag(1)
                    Text("星期一").tag(2)
                }
                Picker("每月起始日", selection: $monthDay) {
                    ForEach(1...28, id: \.self) { day in Text("每月\(day)日").tag(day) }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("周期起始日").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            error = save(weekday, monthDay)
                            if error == nil { dismiss() }
                        }
                    }
                }
        }.presentationDetents([.medium, .large])
    }
}

struct BudgetCarryEditor: View {
    @Environment(\.dismiss) private var dismiss
    let cycle: LedgerBudgetCycle
    let rules: LedgerPeriodRules
    let save: (Bool, Bool, Date?) -> String?
    @State private var surplus: Bool
    @State private var deficit: Bool
    @State private var start: Date
    @State private var error: String?

    init(cycle: LedgerBudgetCycle, date: Date, settings: LedgerBudgetCarrySettings, rules: LedgerPeriodRules,
         save: @escaping (Bool, Bool, Date?) -> String?) {
        self.cycle = cycle
        self.rules = rules
        self.save = save
        _surplus = State(initialValue: settings.carriesSurplus)
        _deficit = State(initialValue: settings.carriesDeficit)
        _start = State(initialValue: settings.startDate ?? date)
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section {
                    Toggle("结转剩余预算", isOn: $surplus)
                    Toggle("结转超支金额", isOn: $deficit)
                }
                Section {
                    DatePicker("开始结转日期", selection: $start, displayedComponents: .date)
                        .environment(\.calendar, rules.weekCalendar())
                } footer: {
                    if let first = cycle.interval(containing: start, rules: rules) {
                        Text("首个参与结转的周期为 " + BudgetPeriodLabel.text(first) + "。该期余额从下一期开始计入。")
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle(cycle.title + "预算结转").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            error = save(surplus, deficit, start)
                            if error == nil { dismiss() }
                        }
                    }
                }
        }.presentationDetents([.medium, .large])
    }
}

struct BudgetDateSheet: View {
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let cycle: LedgerBudgetCycle
    let rules: LedgerPeriodRules
    let select: (Date) -> Void
    let range: ClosedRange<Date>
    @State private var selected: Date

    init(date: Date, cycle: LedgerBudgetCycle, rules: LedgerPeriodRules, select: @escaping (Date) -> Void) {
        self.cycle = cycle
        self.rules = rules
        self.select = select
        _selected = State(initialValue: date)
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let first = cycle == .week ? year - 20 : min(1900, year)
        let last = cycle == .week ? year + 20 : max(2100, year)
        let lower = calendar.date(from: DateComponents(year: first, month: 1, day: 1)) ?? date
        let next = calendar.date(from: DateComponents(year: last + 1, month: 1, day: 1)) ?? date
        self.range = min(date, lower)...max(date, next.addingTimeInterval(-1))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("选择日期", selection: $selected, in: range, displayedComponents: .date)
                    .datePickerStyle(.graphical).environment(\.calendar, rules.weekCalendar())
                    .ledgerCard()
                if let interval = cycle.interval(containing: selected, rules: rules) {
                    Text(BudgetPeriodLabel.text(interval)).font(.footnote.monospacedDigit()).foregroundStyle(theme.muted)
                }
            }.padding(.horizontal).background(theme.background).navigationTitle("选择" + cycle.title + "预算").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("确定") { select(selected); dismiss() } }
                }
        }.presentationDetents([.large])
    }
}
