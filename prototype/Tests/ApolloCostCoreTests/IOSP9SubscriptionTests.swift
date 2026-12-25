import Foundation
import Testing
@testable import ApolloCostCore

@Suite("iOS P9 周期管理与统一投影")
struct IOSP9SubscriptionTests {
    private func makeSnapshot(_ configure: (inout LedgerLocalPreferenceSnapshot.RecordValues) -> Void) -> LedgerLocalPreferenceSnapshot {
        var values = LedgerLocalPreferenceSnapshot.RecordValues()
        configure(&values)
        return LedgerLocalPreferenceSnapshot(recordPreferences: values)
    }

    private func makePlan(
        name: String,
        kind: LedgerRecurringEntryKind = .expense,
        amountMinor: Int64,
        rule: LedgerRecurringRule,
        nextDueAt: Date,
        isPaused: Bool = false,
        endDate: Date? = nil,
        totalOccurrences: Int = 0
    ) -> LedgerRecurringPlan {
        LedgerRecurringPlan(
            id: UUID(),
            bookID: UUID(),
            name: name,
            kind: kind,
            accountID: kind == .transfer ? nil : UUID(),
            categoryID: kind == .transfer ? nil : UUID(),
            amountMinor: amountMinor,
            note: "",
            startAt: nextDueAt,
            endDate: endDate,
            intervalDays: 1,
            totalOccurrences: totalOccurrences,
            isPaused: isPaused,
            timeZoneIdentifier: "Asia/Shanghai",
            createdAt: nextDueAt,
            updatedAt: nextDueAt,
            nextDueAt: nextDueAt,
            pendingOccurrenceID: nil,
            occurrences: [],
            rule: rule,
            isUnlimited: totalOccurrences == 0 ? true : nil,
            transfer: kind == .transfer ? .init(fromAccountID: UUID(), toAccountID: UUID()) : nil
        )
    }

    @Test("订阅元数据偏好编解码与非法值拦截")
    func metaPreferenceValidation() throws {
        let validID = UUID().uuidString
        let snapshot = makeSnapshot {
            $0.recurringSubscriptionMeta = [
                validID: .init(isSubscription: true, autoRenew: false, remindDaysBefore: 7, accentHex: "#1D9D8E")
            ]
        }
        let encoded = try snapshot.encoded()
        let decoded = try LedgerLocalPreferenceSnapshot.decode(encoded)
        let meta = decoded.recordPreferences.recurringSubscriptionMeta?[validID]
        #expect(meta?.isSubscription == true)
        #expect(meta?.autoRenew == false)
        #expect(meta?.remindDaysBefore == 7)
        #expect(meta?.accentHex == "#1D9D8E")

        let badKey = makeSnapshot {
            $0.recurringSubscriptionMeta = ["not-a-uuid": .init()]
        }
        #expect(throws: Error.self) { try badKey.validate() }

        let badRemind = makeSnapshot {
            $0.recurringSubscriptionMeta = [validID: .init(remindDaysBefore: 5)]
        }
        #expect(throws: Error.self) { try badRemind.validate() }

        let badColor = makeSnapshot {
            $0.recurringSubscriptionMeta = [validID: .init(accentHex: "123456")]
        }
        #expect(throws: Error.self) { try badColor.validate() }
    }

    @Test("月付/季付/年付折合月均、年化、占比及续费到期双文案")
    func costMathAndDualStatusWording() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10))!
        let dueMonthly = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10))!
        let dueQuarterly = cal.date(from: DateComponents(year: 2027, month: 2, day: 8, hour: 10))!
        let dueYearly = cal.date(from: DateComponents(year: 2027, month: 1, day: 26, hour: 10))!

        let monthlyPlan = makePlan(name: "AI 会员", amountMinor: 6_500, rule: .monthly(everyMonths: 1, monthDays: [30], includesLastDay: false), nextDueAt: dueMonthly)
        let quarterlyPlan = makePlan(name: "网络加速", amountMinor: 9_000, rule: .monthly(everyMonths: 3, monthDays: [8], includesLastDay: false), nextDueAt: dueQuarterly)
        let yearlyPlan = makePlan(name: "开发者账号", amountMinor: 68_800, rule: .monthly(everyMonths: 12, monthDays: [26], includesLastDay: false), nextDueAt: dueYearly)

        let metaMap: [String: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta] = [
            monthlyPlan.id.uuidString: .init(isSubscription: true, autoRenew: true, remindDaysBefore: 3),
            quarterlyPlan.id.uuidString: .init(isSubscription: true, autoRenew: false, remindDaysBefore: 7),
            yearlyPlan.id.uuidString: .init(isSubscription: true, autoRenew: true, remindDaysBefore: 3)
        ]

        let summary = LedgerSubscriptionAnalytics.buildSummary(plans: [monthlyPlan, quarterlyPlan, yearlyPlan], metaMap: metaMap, now: now, calendar: cal)
        #expect(summary.activeCount == 3)
        #expect(summary.annualTotalMinor == 78_000 + 36_000 + 68_800)
        #expect(summary.mostExpensive?.plan.id == monthlyPlan.id)

        let monthlyItem = summary.items.first { $0.plan.id == monthlyPlan.id }
        let quarterlyItem = summary.items.first { $0.plan.id == quarterlyPlan.id }
        let yearlyItem = summary.items.first { $0.plan.id == yearlyPlan.id }
        #expect(monthlyItem?.statusSummary.contains("续费") == true)
        #expect(quarterlyItem?.statusSummary.contains("到期") == true)
        #expect(quarterlyItem?.monthlyEquivalentMinor == 3_000)
        #expect(yearlyItem?.monthlyEquivalentMinor == 5_733)
        #expect(summary.upcomingItems.first?.plan.id == monthlyPlan.id)
    }

    @Test("未来 12 个月扣款预测、峰值月与暂停/截止边界")
    func twelveMonthForecastAndBoundaries() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!
        let monthlyDue = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9))!
        let peakDue = cal.date(from: DateComponents(year: 2027, month: 10, day: 30, hour: 9))!
        let pausedDue = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9))!

        let monthly = makePlan(name: "音乐会员", amountMinor: 2_000, rule: .monthly(everyMonths: 1, monthDays: [15], includesLastDay: false), nextDueAt: monthlyDue, totalOccurrences: 3)
        let yearlyPeak = makePlan(name: "宽带年费", amountMinor: 168_000, rule: .monthly(everyMonths: 12, monthDays: [30], includesLastDay: false), nextDueAt: peakDue)
        let paused = makePlan(name: "暂停项", amountMinor: 99_900, rule: .monthly(everyMonths: 1, monthDays: [20], includesLastDay: false), nextDueAt: pausedDue, isPaused: true)

        let summary = LedgerSubscriptionAnalytics.buildSummary(plans: [monthly, yearlyPeak, paused], metaMap: nil, now: now, calendar: cal)
        #expect(summary.activeCount == 2)
        #expect(summary.monthlyForecast.count == 12)
        #expect(summary.monthlyForecast[0].amountMinor == 2_000)
        #expect(summary.monthlyForecast[1].amountMinor == 2_000)
        #expect(summary.monthlyForecast[2].amountMinor == 2_000)
        #expect(summary.monthlyForecast[3].amountMinor == 0)
        #expect(summary.peakMonth?.amountMinor == 168_000)
        #expect(summary.peakMonth?.isPeak == true)
    }

    @Test("全类型统一汇总：净现金流不含转账且预测方向切换不混算")
    func unifiedAllKindsAndForecastIsolation() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!
        let dueExpense = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9))!
        let dueIncome = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9))!
        let dueTransfer = cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 9))!

        let expense = makePlan(name: "房租支出", kind: .expense, amountMinor: 300_000, rule: .monthly(everyMonths: 1, monthDays: [15], includesLastDay: false), nextDueAt: dueExpense)
        let income = makePlan(name: "月度工资", kind: .income, amountMinor: 1_800_000, rule: .monthly(everyMonths: 1, monthDays: [20], includesLastDay: false), nextDueAt: dueIncome)
        let transfer = makePlan(name: "指数定投", kind: .transfer, amountMinor: 500_000, rule: .monthly(everyMonths: 1, monthDays: [25], includesLastDay: false), nextDueAt: dueTransfer)
        let plans = [expense, income, transfer]

        let allExpense = LedgerSubscriptionAnalytics.buildSummary(
            plans: plans, metaMap: nil, filter: .all, forecastDirection: .expense, now: now, calendar: cal
        )
        #expect(allExpense.items.count == 3)
        #expect(allExpense.upcomingItems.count == 3)
        #expect(allExpense.activeExpenseCount == 1)
        #expect(allExpense.activeIncomeCount == 1)
        #expect(allExpense.activeTransferCount == 1)
        #expect(allExpense.monthlyExpenseMinor == 300_000)
        #expect(allExpense.monthlyIncomeMinor == 1_800_000)
        #expect(allExpense.monthlyTransferMinor == 500_000)
        #expect(allExpense.monthlyNetCashflowMinor == 1_500_000)
        #expect(allExpense.forecastDirection == .expense)
        #expect(allExpense.rankedByMonthlyCost.map(\.plan.id) == [expense.id])
        #expect(allExpense.monthlyForecast[0].amountMinor == 300_000)

        let allIncome = LedgerSubscriptionAnalytics.buildSummary(
            plans: plans, metaMap: nil, filter: .all, forecastDirection: .income, now: now, calendar: cal
        )
        #expect(allIncome.forecastDirection == .income)
        #expect(allIncome.rankedByMonthlyCost.map(\.plan.id) == [income.id])
        #expect(allIncome.monthlyForecast[0].amountMinor == 1_800_000)
        #expect(allIncome.monthlyTotalMinor == 1_800_000)
    }

    @Test("收入与转账筛选及类型感知文案")
    func incomeAndTransferFilteringAndWording() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!
        let dueIncomeAuto = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9))!
        let dueIncomeManual = cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9))!
        let dueTransferAuto = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9))!
        let dueTransferManual = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 9))!

        let incomeAuto = makePlan(name: "工资", kind: .income, amountMinor: 1_000_000, rule: .monthly(everyMonths: 1, monthDays: [15], includesLastDay: false), nextDueAt: dueIncomeAuto)
        let incomeManual = makePlan(name: "顾问费", kind: .income, amountMinor: 200_000, rule: .monthly(everyMonths: 1, monthDays: [18], includesLastDay: false), nextDueAt: dueIncomeManual)
        let transferAuto = makePlan(name: "储蓄划转", kind: .transfer, amountMinor: 300_000, rule: .monthly(everyMonths: 1, monthDays: [20], includesLastDay: false), nextDueAt: dueTransferAuto)
        let transferManual = makePlan(name: "基金申购", kind: .transfer, amountMinor: 100_000, rule: .monthly(everyMonths: 1, monthDays: [22], includesLastDay: false), nextDueAt: dueTransferManual)

        let metaMap: [String: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta] = [
            incomeAuto.id.uuidString: .init(isSubscription: true, autoRenew: true, remindDaysBefore: 3),
            incomeManual.id.uuidString: .init(isSubscription: true, autoRenew: false, remindDaysBefore: 3),
            transferAuto.id.uuidString: .init(isSubscription: true, autoRenew: true, remindDaysBefore: 3),
            transferManual.id.uuidString: .init(isSubscription: true, autoRenew: false, remindDaysBefore: 3)
        ]

        let incomeSummary = LedgerSubscriptionAnalytics.buildSummary(
            plans: [incomeAuto, incomeManual, transferAuto, transferManual],
            metaMap: metaMap, filter: .income, forecastDirection: .expense, now: now, calendar: cal
        )
        #expect(incomeSummary.items.count == 2)
        #expect(incomeSummary.forecastDirection == .income)
        #expect(incomeSummary.items.first { $0.plan.id == incomeAuto.id }?.statusSummary.contains("入账") == true)
        #expect(incomeSummary.items.first { $0.plan.id == incomeAuto.id }?.modeLabel == "固定入账")
        #expect(incomeSummary.items.first { $0.plan.id == incomeManual.id }?.statusSummary.contains("预计到账") == true)
        #expect(incomeSummary.items.first { $0.plan.id == incomeManual.id }?.modeLabel == "手动确认")

        let transferSummary = LedgerSubscriptionAnalytics.buildSummary(
            plans: [incomeAuto, incomeManual, transferAuto, transferManual],
            metaMap: metaMap, filter: .transfer, forecastDirection: .expense, now: now, calendar: cal
        )
        #expect(transferSummary.items.count == 2)
        #expect(transferSummary.forecastDirection == .transfer)
        #expect(transferSummary.items.first { $0.plan.id == transferAuto.id }?.statusSummary.contains("划转") == true)
        #expect(transferSummary.items.first { $0.plan.id == transferAuto.id }?.modeLabel == "自动划转")
        #expect(transferSummary.items.first { $0.plan.id == transferManual.id }?.statusSummary.contains("计划划转") == true)
        #expect(transferSummary.items.first { $0.plan.id == transferManual.id }?.modeLabel == "手动确认")

        #expect(LedgerSubscriptionAnalytics.defaultMeta(for: incomeAuto).isSubscription == true)
        #expect(LedgerSubscriptionAnalytics.defaultMeta(for: transferAuto).isSubscription == true)
    }
}
