import Foundation

public enum LedgerSubscriptionAnalytics {
    public enum PlanFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case expense
        case income
        case transfer

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .all: "全部"
            case .expense: "支出"
            case .income: "收入"
            case .transfer: "转账"
            }
        }
    }

    public enum ForecastDirection: String, CaseIterable, Identifiable, Sendable {
        case expense
        case income
        case transfer

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .expense: "支出"
            case .income: "收入"
            case .transfer: "转账"
            }
        }

        public var entryKind: LedgerRecurringEntryKind {
            switch self {
            case .expense: .expense
            case .income: .income
            case .transfer: .transfer
            }
        }
    }

    public enum BillingCadenceGroup: String, CaseIterable, Identifiable, Sendable {
        case daily
        case weekly
        case monthly
        case quarterly
        case semiannual
        case yearly
        case custom

        public var id: String { rawValue }

        public var sortOrder: Int {
            switch self {
            case .daily: 0
            case .weekly: 1
            case .monthly: 2
            case .quarterly: 3
            case .semiannual: 4
            case .yearly: 5
            case .custom: 6
            }
        }

        public var title: String {
            switch self {
            case .daily: "每日"
            case .weekly: "每周"
            case .monthly: "每月"
            case .quarterly: "每季"
            case .semiannual: "每半年"
            case .yearly: "每年"
            case .custom: "自定义周期"
            }
        }
    }

    public enum SortOrder: String, CaseIterable, Identifiable, Sendable {
        case cadenceShortToLong
        case nextDueSoonest

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .cadenceShortToLong: "周期短→长"
            case .nextDueSoonest: "到期最近"
            }
        }
    }

    public struct SubscriptionItem: Identifiable, Equatable {
        public let plan: LedgerRecurringPlan
        public let meta: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta
        public let cadenceGroup: BillingCadenceGroup
        public let cycleLabel: String
        public let nextDueDate: Date?
        public let daysUntilNextDue: Int?
        public let statusSummary: String
        public let countdownLabel: String?
        public let monthlyEquivalentMinor: Int64
        public let annualizedMinor: Int64
        public let shareOfMonthlyTotal: Double

        public var id: UUID { plan.id }
        public var isActive: Bool { !plan.isPaused && !plan.isFinished }

        public var actionVerb: String {
            Self.actionVerb(for: plan.kind, autoRenew: meta.autoRenew)
        }

        public var modeLabel: String {
            switch plan.kind {
            case .expense: meta.autoRenew ? "自动续费" : "不自动续费"
            case .income: meta.autoRenew ? "固定入账" : "手动确认"
            case .transfer: meta.autoRenew ? "自动划转" : "手动确认"
            }
        }

        public var subtitleLabel: String {
            "\(cycleLabel) · \(modeLabel)"
        }

        public var amountCardTitle: String {
            switch plan.kind {
            case .expense: meta.autoRenew ? "待扣款" : "金额"
            case .income: meta.autoRenew ? "预计入账" : "金额"
            case .transfer: meta.autoRenew ? "待划转" : "金额"
            }
        }

        public var dueDateCardTitle: String {
            switch plan.kind {
            case .expense: meta.autoRenew ? "下次扣款" : "到期日"
            case .income: meta.autoRenew ? "下次入账" : "预计日"
            case .transfer: meta.autoRenew ? "下次划转" : "计划日"
            }
        }

        public static func actionVerb(for kind: LedgerRecurringEntryKind, autoRenew: Bool) -> String {
            switch kind {
            case .expense: autoRenew ? "续费" : "到期"
            case .income: autoRenew ? "入账" : "预计到账"
            case .transfer: autoRenew ? "划转" : "计划划转"
            }
        }
    }

    public struct CadenceBreakdown: Identifiable, Equatable, Sendable {
        public let group: BillingCadenceGroup
        public let count: Int
        public let annualizedMinor: Int64

        public var id: String { group.id }
    }

    public struct MonthlyForecastPoint: Identifiable, Equatable, Sendable {
        public let monthStart: Date
        public let shortLabel: String
        public let fullLabel: String
        public let amountMinor: Int64
        public let isCurrentMonth: Bool
        public let isPeak: Bool

        public var id: Date { monthStart }
    }

    public struct Summary: Equatable {
        public let filter: PlanFilter
        public let forecastDirection: ForecastDirection
        public let activeCount: Int
        public let activeExpenseCount: Int
        public let activeIncomeCount: Int
        public let activeTransferCount: Int
        public let monthlyExpenseMinor: Int64
        public let monthlyIncomeMinor: Int64
        public let monthlyTransferMinor: Int64
        public let monthlyNetCashflowMinor: Int64
        public let annualExpenseMinor: Int64
        public let annualIncomeMinor: Int64
        public let annualTransferMinor: Int64
        public let monthlyTotalMinor: Int64
        public let annualTotalMinor: Int64
        public let currentMonthRemainingMinor: Int64
        public let mostExpensive: SubscriptionItem?
        public let cadenceBreakdown: [CadenceBreakdown]
        public let monthlyForecast: [MonthlyForecastPoint]
        public let peakMonth: MonthlyForecastPoint?
        public let rankedByMonthlyCost: [SubscriptionItem]
        public let items: [SubscriptionItem]
        public let upcomingItems: [SubscriptionItem]
    }

    public static func defaultMeta(for plan: LedgerRecurringPlan) -> LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta {
        LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta(
            isSubscription: true,
            autoRenew: true,
            remindDaysBefore: 3,
            accentHex: nil
        )
    }

    public static func resolveMeta(
        for plan: LedgerRecurringPlan,
        in metaMap: [String: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta]?
    ) -> LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta {
        metaMap?[plan.id.uuidString] ?? defaultMeta(for: plan)
    }

    public static func cadence(for rule: LedgerRecurringRule) -> (group: BillingCadenceGroup, label: String, occurrencesPerYear: Double) {
        switch rule {
        case .daily(let days):
            let safeDays = max(1, days)
            if safeDays == 1 { return (.daily, "每日", 365.0) }
            return (.custom, "每\(safeDays)天", 365.0 / Double(safeDays))
        case .weekly(let weeks, let isoWeekdays):
            let safeWeeks = max(1, weeks)
            let count = max(1, isoWeekdays.count)
            let perYear = (52.0 / Double(safeWeeks)) * Double(count)
            if safeWeeks == 1 && count == 1 { return (.weekly, "每周", perYear) }
            return (.custom, "每\(safeWeeks)周", perYear)
        case .monthly(let months, let monthDays, let includesLastDay):
            let safeMonths = max(1, months)
            let count = max(1, monthDays.count + (includesLastDay ? 1 : 0))
            let perYear = (12.0 / Double(safeMonths)) * Double(count)
            if count == 1 {
                switch safeMonths {
                case 1: return (.monthly, "每月", 12.0)
                case 3: return (.quarterly, "每季", 4.0)
                case 6: return (.semiannual, "每半年", 2.0)
                case 12: return (.yearly, "每年", 1.0)
                default: break
                }
            }
            return (.custom, "每\(safeMonths)个月", perYear)
        }
    }

    public static func buildSummary(
        plans: [LedgerRecurringPlan],
        metaMap: [String: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta]?,
        filter: PlanFilter = .all,
        forecastDirection: ForecastDirection = .expense,
        now: Date = Date(),
        calendar baseCalendar: Calendar = .current
    ) -> Summary {
        var calendar = baseCalendar
        calendar.locale = Locale(identifier: "zh_CN")
        let todayStart = calendar.startOfDay(for: now)

        let filteredPlans = plans.filter { plan in
            switch filter {
            case .all: true
            case .expense: plan.kind == .expense
            case .income: plan.kind == .income
            case .transfer: plan.kind == .transfer
            }
        }

        let resolvedForecastDirection: ForecastDirection = {
            switch filter {
            case .all: forecastDirection
            case .expense: .expense
            case .income: .income
            case .transfer: .transfer
            }
        }()

        let rawItems: [(plan: LedgerRecurringPlan, meta: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta, group: BillingCadenceGroup, label: String, monthly: Int64, annual: Int64, nextDue: Date?, days: Int?, status: String, countdown: String?)] = filteredPlans.map { plan in
            let meta = resolveMeta(for: plan, in: metaMap)
            let info = cadence(for: plan.effectiveRule)
            let annualDouble = Double(plan.amountMinor) * info.occurrencesPerYear
            let annualMinor = safeInt64(annualDouble.rounded())
            let monthlyMinor = safeInt64((Double(annualMinor) / 12.0).rounded())
            let nextDue = (!plan.isPaused && !plan.isFinished) ? plan.nextDueAt : nil
            let days = nextDue.flatMap { due -> Int? in
                let dueStart = calendar.startOfDay(for: due)
                return calendar.dateComponents([.day], from: todayStart, to: dueStart).day
            }
            let verb = SubscriptionItem.actionVerb(for: plan.kind, autoRenew: meta.autoRenew)
            let status: String
            let countdown: String?
            if plan.isFinished {
                status = "已结束"
                countdown = nil
            } else if plan.isPaused {
                status = "已暂停"
                countdown = nil
            } else if let nextDue, let days {
                let dateText = shortMonthDay(nextDue, zoneID: plan.timeZoneIdentifier)
                if days < 0 {
                    status = "已逾期 \(abs(days)) 天 · \(dateText)\(verb)"
                    countdown = "逾期 \(abs(days)) 天"
                } else if days == 0 {
                    status = "今天 · \(dateText)\(verb)"
                    countdown = "今天"
                } else {
                    status = "\(days) 天后 · \(dateText)\(verb)"
                    countdown = "\(days) 天后"
                }
            } else {
                status = "待排期"
                countdown = nil
            }
            return (plan, meta, info.group, info.label, monthlyMinor, annualMinor, nextDue, days, status, countdown)
        }

        let activeRaw = rawItems.filter { !$0.plan.isPaused && !$0.plan.isFinished }

        var activeExpenseCount = 0
        var activeIncomeCount = 0
        var activeTransferCount = 0
        var monthlyExpense: Int64 = 0
        var monthlyIncome: Int64 = 0
        var monthlyTransfer: Int64 = 0
        var annualExpense: Int64 = 0
        var annualIncome: Int64 = 0
        var annualTransfer: Int64 = 0

        for item in activeRaw {
            switch item.plan.kind {
            case .expense:
                activeExpenseCount += 1
                monthlyExpense = safeAdd(monthlyExpense, item.monthly)
                annualExpense = safeAdd(annualExpense, item.annual)
            case .income:
                activeIncomeCount += 1
                monthlyIncome = safeAdd(monthlyIncome, item.monthly)
                annualIncome = safeAdd(annualIncome, item.annual)
            case .transfer:
                activeTransferCount += 1
                monthlyTransfer = safeAdd(monthlyTransfer, item.monthly)
                annualTransfer = safeAdd(annualTransfer, item.annual)
            }
        }

        let monthlyNetCashflow = safeSubtract(monthlyIncome, monthlyExpense)

        func monthlyTotal(for kind: LedgerRecurringEntryKind) -> Int64 {
            switch kind {
            case .expense: monthlyExpense
            case .income: monthlyIncome
            case .transfer: monthlyTransfer
            }
        }

        let items: [SubscriptionItem] = rawItems.map { entry in
            let denominator = monthlyTotal(for: entry.plan.kind)
            let share: Double
            if !entry.plan.isPaused && !entry.plan.isFinished && denominator > 0 {
                share = Double(entry.monthly) / Double(denominator)
            } else {
                share = 0
            }
            return SubscriptionItem(
                plan: entry.plan,
                meta: entry.meta,
                cadenceGroup: entry.group,
                cycleLabel: entry.label,
                nextDueDate: entry.nextDue,
                daysUntilNextDue: entry.days,
                statusSummary: entry.status,
                countdownLabel: entry.countdown,
                monthlyEquivalentMinor: entry.monthly,
                annualizedMinor: entry.annual,
                shareOfMonthlyTotal: share
            )
        }

        let activeItems = items.filter(\.isActive)
        let upcomingItems = activeItems.sorted { lhs, rhs in
            switch (lhs.nextDueDate, rhs.nextDueDate) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.plan.name < rhs.plan.name
            }
        }

        let forecastKind = resolvedForecastDirection.entryKind
        let forecastActiveItems = activeItems.filter { $0.plan.kind == forecastKind }
        let monthlyTotal: Int64
        let annualTotal: Int64
        switch resolvedForecastDirection {
        case .expense:
            monthlyTotal = monthlyExpense
            annualTotal = annualExpense
        case .income:
            monthlyTotal = monthlyIncome
            annualTotal = annualIncome
        case .transfer:
            monthlyTotal = monthlyTransfer
            annualTotal = annualTransfer
        }

        let ranked = forecastActiveItems.sorted {
            if $0.monthlyEquivalentMinor != $1.monthlyEquivalentMinor {
                return $0.monthlyEquivalentMinor > $1.monthlyEquivalentMinor
            }
            return $0.plan.name < $1.plan.name
        }

        let breakdownGroups = Dictionary(grouping: forecastActiveItems, by: \.cadenceGroup)
        let breakdown = breakdownGroups
            .map { group, groupItems in
                CadenceBreakdown(
                    group: group,
                    count: groupItems.count,
                    annualizedMinor: groupItems.reduce(0) { safeAdd($0, $1.annualizedMinor) }
                )
            }
            .sorted { $0.group.sortOrder < $1.group.sortOrder }

        let forecast = buildForecast(
            activeItems: forecastActiveItems,
            now: now,
            calendar: calendar
        )
        let rawPeak = forecast.max { lhs, rhs in
            if lhs.amountMinor != rhs.amountMinor { return lhs.amountMinor < rhs.amountMinor }
            return lhs.monthStart > rhs.monthStart
        }
        let resolvedForecast = forecast.map { point in
            MonthlyForecastPoint(
                monthStart: point.monthStart,
                shortLabel: point.shortLabel,
                fullLabel: point.fullLabel,
                amountMinor: point.amountMinor,
                isCurrentMonth: point.isCurrentMonth,
                isPeak: rawPeak.map { $0.monthStart == point.monthStart && $0.amountMinor > 0 } ?? false
            )
        }
        let peakMonth = resolvedForecast.first { $0.isPeak }
        let currentRemaining = resolvedForecast.first?.amountMinor ?? 0

        return Summary(
            filter: filter,
            forecastDirection: resolvedForecastDirection,
            activeCount: activeItems.count,
            activeExpenseCount: activeExpenseCount,
            activeIncomeCount: activeIncomeCount,
            activeTransferCount: activeTransferCount,
            monthlyExpenseMinor: monthlyExpense,
            monthlyIncomeMinor: monthlyIncome,
            monthlyTransferMinor: monthlyTransfer,
            monthlyNetCashflowMinor: monthlyNetCashflow,
            annualExpenseMinor: annualExpense,
            annualIncomeMinor: annualIncome,
            annualTransferMinor: annualTransfer,
            monthlyTotalMinor: monthlyTotal,
            annualTotalMinor: annualTotal,
            currentMonthRemainingMinor: currentRemaining,
            mostExpensive: ranked.first,
            cadenceBreakdown: breakdown,
            monthlyForecast: resolvedForecast,
            peakMonth: peakMonth,
            rankedByMonthlyCost: ranked,
            items: items,
            upcomingItems: upcomingItems
        )
    }

    public static func grouped(
        _ items: [SubscriptionItem],
        sortOrder: SortOrder
    ) -> [(group: BillingCadenceGroup, items: [SubscriptionItem])] {
        switch sortOrder {
        case .cadenceShortToLong:
            let buckets = Dictionary(grouping: items, by: \.cadenceGroup)
            return buckets.keys
                .sorted { $0.sortOrder < $1.sortOrder }
                .map { group in
                    let sortedItems = (buckets[group] ?? []).sorted { lhs, rhs in
                        switch (lhs.nextDueDate, rhs.nextDueDate) {
                        case let (l?, r?): return l < r
                        case (_?, nil): return true
                        case (nil, _?): return false
                        case (nil, nil): return lhs.plan.name < rhs.plan.name
                        }
                    }
                    return (group: group, items: sortedItems)
                }
        case .nextDueSoonest:
            let sorted = items.sorted { lhs, rhs in
                switch (lhs.nextDueDate, rhs.nextDueDate) {
                case let (l?, r?): return l < r
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return lhs.plan.name < rhs.plan.name
                }
            }
            return sorted.isEmpty ? [] : [(group: .custom, items: sorted)]
        }
    }

    private static func buildForecast(
        activeItems: [SubscriptionItem],
        now: Date,
        calendar: Calendar
    ) -> [MonthlyForecastPoint] {
        guard let currentMonthStart = calendar.dateInterval(of: .month, for: now)?.start else {
            return []
        }
        var monthStarts: [Date] = []
        for offset in 0..<12 {
            if let date = calendar.date(byAdding: .month, value: offset, to: currentMonthStart) {
                monthStarts.append(date)
            }
        }
        guard let horizonEnd = monthStarts.last.flatMap({ calendar.date(byAdding: .month, value: 1, to: $0) }) else {
            return []
        }

        var totals = Array(repeating: Int64(0), count: monthStarts.count)
        for item in activeItems {
            let plan = item.plan
            guard var due = plan.nextDueAt else { continue }
            let planCalendar = (try? LedgerRecurringDomain.calendar(timeZoneIdentifier: plan.timeZoneIdentifier)) ?? calendar
            let endLimit = plan.endDate.map { planCalendar.date(byAdding: .day, value: 1, to: planCalendar.startOfDay(for: $0)) ?? $0 }
            var remainingCount = plan.executionLimit.map { max(0, $0 - plan.completedCount) }
            var safety = 0

            while due < horizonEnd && safety < 400 {
                safety += 1
                if let endLimit, due >= endLimit { break }
                if let remaining = remainingCount, remaining <= 0 { break }
                if due >= currentMonthStart {
                    if let idx = monthIndex(for: due, in: monthStarts, calendar: calendar) {
                        totals[idx] = safeAdd(totals[idx], plan.amountMinor)
                    }
                }
                if let remaining = remainingCount {
                    remainingCount = remaining - 1
                }
                guard let next = nextOccurrence(after: due, rule: plan.effectiveRule, calendar: planCalendar),
                      next > due else { break }
                due = next
            }
        }

        return monthStarts.enumerated().map { index, start in
            let monthNumber = calendar.component(.month, from: start)
            let yearNumber = calendar.component(.year, from: start)
            return MonthlyForecastPoint(
                monthStart: start,
                shortLabel: "\(monthNumber)月",
                fullLabel: "\(yearNumber)年\(monthNumber)月",
                amountMinor: totals[index],
                isCurrentMonth: index == 0,
                isPeak: false
            )
        }
    }

    private static func monthIndex(for date: Date, in starts: [Date], calendar: Calendar) -> Int? {
        let targetYear = calendar.component(.year, from: date)
        let targetMonth = calendar.component(.month, from: date)
        return starts.firstIndex {
            calendar.component(.year, from: $0) == targetYear &&
            calendar.component(.month, from: $0) == targetMonth
        }
    }

    private static func nextOccurrence(after current: Date, rule: LedgerRecurringRule, calendar: Calendar) -> Date? {
        switch rule {
        case .daily(let days):
            return calendar.date(byAdding: .day, value: max(1, days), to: current)
        case .weekly(let weeks, let isoWeekdays):
            let allowed = Set(isoWeekdays)
            guard !allowed.isEmpty else { return nil }
            let startDay = calendar.startOfDay(for: current)
            guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: startDay)?.start else { return nil }
            for offset in 1...7 {
                if let candidate = calendar.date(byAdding: .day, value: offset, to: startDay),
                   candidate > current {
                    let candWeekStart = calendar.dateInterval(of: .weekOfYear, for: candidate)?.start
                    if candWeekStart == weekStart && allowed.contains(isoWeekday(for: candidate, calendar: calendar)) {
                        return candidate
                    }
                }
            }
            let safeWeeks = max(1, weeks)
            guard let targetWeek = calendar.date(byAdding: .weekOfYear, value: safeWeeks, to: weekStart) else { return nil }
            for offset in 0..<7 {
                if let candidate = calendar.date(byAdding: .day, value: offset, to: targetWeek),
                   allowed.contains(isoWeekday(for: candidate, calendar: calendar)) {
                    return candidate
                }
            }
            return nil
        case .monthly(let months, let monthDays, let includesLastDay):
            let currentDay = calendar.component(.day, from: current)
            if let sameMonth = matchingMonthDays(in: current, monthDays: monthDays, includesLastDay: includesLastDay, calendar: calendar)
                .first(where: { $0 > currentDay }) {
                var comps = calendar.dateComponents([.year, .month], from: current)
                comps.day = sameMonth
                comps.hour = calendar.component(.hour, from: current)
                comps.minute = calendar.component(.minute, from: current)
                comps.second = calendar.component(.second, from: current)
                return calendar.date(from: comps)
            }
            guard let nextMonth = calendar.date(byAdding: .month, value: max(1, months), to: current),
                  let firstDay = matchingMonthDays(in: nextMonth, monthDays: monthDays, includesLastDay: includesLastDay, calendar: calendar).first else {
                return nil
            }
            var comps = calendar.dateComponents([.year, .month], from: nextMonth)
            comps.day = firstDay
            comps.hour = calendar.component(.hour, from: current)
            comps.minute = calendar.component(.minute, from: current)
            comps.second = calendar.component(.second, from: current)
            return calendar.date(from: comps)
        }
    }

    private static func matchingMonthDays(in monthAnchor: Date, monthDays: [Int], includesLastDay: Bool, calendar: Calendar) -> [Int] {
        guard let range = calendar.range(of: .day, in: .month, for: monthAnchor) else { return [] }
        let last = range.upperBound - 1
        var days = Set(monthDays.filter { (1...31).contains($0) }.map { min($0, last) })
        if includesLastDay { days.insert(last) }
        return days.sorted()
    }

    private static func isoWeekday(for date: Date, calendar: Calendar) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 ? 7 : weekday - 1
    }

    private static func shortMonthDay(_ date: Date, zoneID: String) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: zoneID) ?? .current
        let month = cal.component(.month, from: date)
        let day = cal.component(.day, from: date)
        return "\(month)月\(day)日"
    }

    private static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }

    private static func safeSubtract(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (diff, overflow) = lhs.subtractingReportingOverflow(rhs)
        if overflow {
            return rhs >= 0 ? Int64.min : Int64.max
        }
        return diff
    }

    private static func safeInt64(_ value: Double) -> Int64 {
        guard value.isFinite, value > 0 else { return 0 }
        if value >= Double(Int64.max) { return Int64.max }
        return Int64(value)
    }
}
