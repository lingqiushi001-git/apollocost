import Foundation
import Testing
@testable import ApolloCostCore

@Suite("iOS P02 商业化配置、权益状态机、兑换码与任务中心")
struct IOSP02MonetizationTests {
    @Test("默认配置编解码、非法负配额修正与硬免费红线")
    func configValidationAndHardFree() throws {
        let data = try JSONEncoder().encode(LedgerMonetizationConfig.defaultConfig)
        let decoded = try JSONDecoder().decode(LedgerMonetizationConfig.self, from: data)
        #expect(decoded.productSlots.count == 3)
        #expect(decoded.productSlots.first(where: { $0.period == .yearly })?.isRecommended == true)
        #expect(decoded.policy(for: .autoMappingRules) == .quotaLimited(freeLimit: 5))
        #expect(decoded.policy(for: .recurringPlans) == .quotaLimited(freeLimit: 5))
        #expect(decoded.policy(for: .cloudSync) == .planned)

        let badConfig = LedgerMonetizationConfig(
            version: 0,
            productSlots: [],
            featurePolicies: [.autoMappingRules: .quotaLimited(freeLimit: -3)]
        ).validated()
        #expect(badConfig.version == 1)
        #expect(badConfig.productSlots.count == 3)
        #expect(badConfig.policy(for: .autoMappingRules) == .quotaLimited(freeLimit: 0))
        #expect(LedgerHardFreeInvariant.allCases.allSatisfy(LedgerMonetizationConfig.isHardFreeInvariant))
    }

    @Test("权益状态机：买断优先、平台宽限、72h 离线宽限与时钟回拨保护")
    func entitlementStateMachine() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiry = now.addingTimeInterval(-3600)

        let lifetime = LedgerEntitlementRecord(
            lifetimeSource: .appStore,
            subscriptionExpiresAt: expiry,
            subscriptionSource: .appStore
        )
        #expect(LedgerEntitlementEvaluator.evaluate(record: lifetime, now: now).isPro)
        if case .lifetimePro = LedgerEntitlementEvaluator.evaluate(record: lifetime, now: now) {} else {
            Issue.record("Expected lifetimePro")
        }

        // 71 小时离线宽限有效
        let offlineRecord = LedgerEntitlementRecord(
            subscriptionExpiresAt: expiry,
            subscriptionSource: .appStore,
            isInPlatformGrace: false,
            lastTrustedVerifiedAt: expiry.addingTimeInterval(-1000),
            lastObservedClockAt: now
        )
        let at71h = expiry.addingTimeInterval(71 * 3600)
        let at73h = expiry.addingTimeInterval(73 * 3600)
        if case .offlineGracePro = LedgerEntitlementEvaluator.evaluate(record: offlineRecord, now: at71h, isOffline: true) {} else {
            Issue.record("Expected offlineGracePro at 71h")
        }
        #expect(LedgerEntitlementEvaluator.evaluate(record: offlineRecord, now: at73h, isOffline: true) == .free)

        // 平台宽限后不叠加本地 72h 离线宽限
        var platformGrace = offlineRecord
        platformGrace.isInPlatformGrace = true
        #expect(LedgerEntitlementEvaluator.evaluate(record: platformGrace, now: at71h, isOffline: true) == .free)

        // 时钟回拨立即作废离线宽限
        var rollback = offlineRecord
        rollback.lastObservedClockAt = at71h.addingTimeInterval(3600)
        #expect(LedgerEntitlementEvaluator.evaluate(record: rollback, now: at71h, isOffline: true) == .free)

        // 撤销回落 Free
        var revoked = lifetime
        revoked.isRevoked = true
        #expect(LedgerEntitlementEvaluator.evaluate(record: revoked, now: now) == .free)
    }

    @Test("配额门禁：默认 5 条与动态配置 10 条即时生效")
    func quotaAccessEvaluation() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .autoMappingRules, currentCount: 4, entitlement: .free, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .autoMappingRules, currentCount: 5, entitlement: .free, config: config) == .locked(feature: .autoMappingRules, freeLimit: 5))
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .recurringPlans, currentCount: 5, entitlement: .lifetimePro(source: .appStore), config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .cloudSync, currentCount: 0, entitlement: .lifetimePro(source: .appStore), config: config) == .comingSoon(feature: .cloudSync))

        let remoteOverride = LedgerMonetizationConfig(
            version: 2,
            productSlots: config.productSlots,
            featurePolicies: [.recurringPlans: .quotaLimited(freeLimit: 10)]
        )
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .recurringPlans, currentCount: 7, entitlement: .free, config: remoteOverride) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .recurringPlans, currentCount: 10, entitlement: .free, config: remoteOverride) == .locked(feature: .recurringPlans, freeLimit: 10))
    }

    @Test("兑换码激活月卡、年卡叠加、永久买断及防乱输防重放")
    func redeemCodeLifecycle() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var record = LedgerEntitlementRecord()

        let monthRes = LedgerRedeemCodeEngine.redeem(rawCode: LedgerRedeemCodeEngine.debugMonthlyCode.lowercased(), into: &record, now: now)
        #expect(monthRes == .success(.monthly))
        #expect(record.subscriptionExpiresAt == now.addingTimeInterval(30 * 86_400))

        // 重复兑换被拦截
        let dupRes = LedgerRedeemCodeEngine.redeem(rawCode: LedgerRedeemCodeEngine.debugMonthlyCode, into: &record, now: now)
        #expect(dupRes == .failure(.alreadyRedeemed))

        // 叠加年卡顺延 365 天
        let yearRes = LedgerRedeemCodeEngine.redeem(rawCode: LedgerRedeemCodeEngine.debugYearlyCode, into: &record, now: now)
        #expect(yearRes == .success(.yearly))
        #expect(record.subscriptionExpiresAt == now.addingTimeInterval(395 * 86_400))

        // 非法校验和拦截
        let badChecksum = LedgerRedeemCodeEngine.redeem(rawCode: "APOLLO-M30-ABCD-0000", into: &record, now: now)
        #expect(badChecksum == .failure(.invalidChecksum))

        // 永久买断覆盖优先
        let lifeRes = LedgerRedeemCodeEngine.redeem(rawCode: LedgerRedeemCodeEngine.debugLifetimeCode, into: &record, now: now)
        #expect(lifeRes == .success(.lifetime))
        #expect(LedgerEntitlementEvaluator.evaluate(record: record, now: now) == .lifetimePro(source: .redeemCode))
    }

    @Test("任务中心：每日签到连签 7 天奖励、记账打卡与积分兑换限时 Pro")
    func taskCenterAndPromoRedemption() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))!
        var tasks = LedgerTaskCenterState()
        var entitlement = LedgerEntitlementRecord()

        // 当日签到与防重
        #expect(LedgerTaskCenterEngine.claimDailyCheckIn(state: &tasks, now: day1, calendar: cal) == .success(10))
        #expect(LedgerTaskCenterEngine.claimDailyCheckIn(state: &tasks, now: day1, calendar: cal) == .failure(.alreadyClaimed))

        // 连续签到到第 7 天获额外 +20
        for offset in 1...5 {
            let d = cal.date(byAdding: .day, value: offset, to: day1)!
            #expect(LedgerTaskCenterEngine.claimDailyCheckIn(state: &tasks, now: d, calendar: cal) == .success(10))
        }
        let day7 = cal.date(byAdding: .day, value: 6, to: day1)!
        #expect(LedgerTaskCenterEngine.claimDailyCheckIn(state: &tasks, now: day7, calendar: cal) == .success(30))
        #expect(tasks.points == 90)

        // 记账打卡需要今日有流水
        #expect(LedgerTaskCenterEngine.claimDailyBookkeeping(state: &tasks, hasEntryToday: false, now: day7, calendar: cal) != .success(15))
        #expect(LedgerTaskCenterEngine.claimDailyBookkeeping(state: &tasks, hasEntryToday: true, now: day7, calendar: cal) == .success(15))
        #expect(tasks.points == 105)

        // 积分兑换 3 天体验卡（80 分），不足 150 分兑换 7 天拦截
        let sevenDay = LedgerTaskRedemptionItem.catalog[2]
        #expect(LedgerTaskCenterEngine.redeemProTrial(item: sevenDay, taskState: &tasks, entitlement: &entitlement, now: day7) == .failure(.insufficientPoints(needed: 150, current: 105)))

        let threeDay = LedgerTaskRedemptionItem.catalog[1]
        let redeemed = LedgerTaskCenterEngine.redeemProTrial(item: threeDay, taskState: &tasks, entitlement: &entitlement, now: day7)
        #expect(redeemed == .success(day7.addingTimeInterval(3 * 86_400)))
        #expect(tasks.points == 25)
        if case .promotionalPro = LedgerEntitlementEvaluator.evaluate(record: entitlement, now: day7) {} else {
            Issue.record("Expected promotionalPro")
        }
    }
}
