import Foundation

/// 账本类型三枚举：默认日常账本（.personal），零侵入存量个人账本。
public enum LedgerBookKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case personal
    case familyShared
    case groupAA

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .personal: return "日常账本"
        case .familyShared: return "家庭共享"
        case .groupAA: return "AA 共享"
        }
    }

    public var shortBadgeTitle: String {
        switch self {
        case .personal: return "日常"
        case .familyShared: return "家庭共享"
        case .groupAA: return "AA 共享"
        }
    }

    public var englishTitle: String {
        switch self {
        case .personal: return "Personal"
        case .familyShared: return "Family Shared"
        case .groupAA: return "Group AA"
        }
    }
}

public enum LedgerProFeature: String, Codable, CaseIterable, Identifiable, Sendable {
    case autoMappingRules
    case recurringPlans
    case premiumThemes
    case premiumNumberFonts
    case customBillIcons
    case alternateAppIcons
    case sharedLedgers
    case cloudSync

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .autoMappingRules: "自动归类规则"
        case .recurringPlans: "周期计划数量"
        case .premiumThemes: "高级主题色板"
        case .premiumNumberFonts: "高级数字字体"
        case .customBillIcons: "账单图标定制"
        case .alternateAppIcons: "桌面图标切换"
        case .sharedLedgers: "共同记账与共享账本"
        case .cloudSync: "多端云同步"
        }
    }

    public var englishTitle: String {
        switch self {
        case .autoMappingRules: "Auto-mapping rules"
        case .recurringPlans: "Recurring plans"
        case .premiumThemes: "Premium palettes"
        case .premiumNumberFonts: "Number fonts"
        case .customBillIcons: "Bill icon styling"
        case .alternateAppIcons: "App icons"
        case .sharedLedgers: "Shared ledgers"
        case .cloudSync: "Cloud sync"
        }
    }

    public var chineseDetail: String {
        switch self {
        case .autoMappingRules: "免费版支持 5 条规则，Pro 解锁无限条关键词自动归类。"
        case .recurringPlans: "免费版支持 5 条计划（含可视化仪表盘），Pro 解锁无限条。"
        case .premiumThemes: "清瓷玉绿永久免费，Pro 解锁钴蓝、暖茶、石墨黑 3 套配色。"
        case .premiumNumberFonts: "默认数字字体永久免费，Pro 解锁其余 7 套精排数字字体。"
        case .customBillIcons: "自定义报销、转账、分期等 23 类系统衍生账单图标。"
        case .alternateAppIcons: "默认清瓷主图标免费，Pro 解锁钴蓝、暖茶、石墨黑桌面图标。"
        case .sharedLedgers: "受邀加入免费；AA 共享免费限开 1 本，家庭共享与多本 AA 为 Pro 专属。"
        case .cloudSync: "iCloud / OneDrive 跨端同步正在规划中，暂未开放。"
        }
    }

    public var englishDetail: String {
        switch self {
        case .autoMappingRules: "Free includes 5 rules; Pro unlocks unlimited keyword rules."
        case .recurringPlans: "Free includes 5 plans with the visual dashboard; Pro is unlimited."
        case .premiumThemes: "Celadon is free forever; Pro unlocks Cobalt, Warm Tea, and Graphite."
        case .premiumNumberFonts: "Default font is free; Pro unlocks 7 additional numeric fonts."
        case .customBillIcons: "Customize 23 system-derived transaction icons."
        case .alternateAppIcons: "Default Celadon icon is free; Pro unlocks 3 alternate app icons."
        case .sharedLedgers: "Joining is free; Free creates 1 lifetime AA ledger, Pro unlocks Family Shared and unlimited AA ledgers."
        case .cloudSync: "iCloud & OneDrive sync are planned and not yet available."
        }
    }

    public var systemImage: String {
        switch self {
        case .autoMappingRules: "wand.and.stars"
        case .recurringPlans: "repeat"
        case .premiumThemes: "paintpalette"
        case .premiumNumberFonts: "textformat.123"
        case .customBillIcons: "square.grid.2x2"
        case .alternateAppIcons: "app.badge"
        case .sharedLedgers: "person.2"
        case .cloudSync: "icloud"
        }
    }
}

public enum LedgerFeatureAccessPolicy: Codable, Equatable, Sendable {
    case free
    case proOnly
    case quotaLimited(freeLimit: Int)
    case planned
}

public enum LedgerHardFreeInvariant: String, CaseIterable, Identifiable, Sendable {
    case coreBookkeeping
    case voiceQuickRecord
    case screenshotOCR
    case billImport
    case statisticsCustomization
    case multiCurrencyAndAssets
    case recurringDashboard
    case exportBackupAndLock

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .coreBookkeeping: "无限笔日常记账、组合付款、退款与报销"
        case .voiceQuickRecord: "语音速记与本机识别预填"
        case .screenshotOCR: "截图 OCR 离线识别"
        case .billImport: "微信 / 支付宝账单导入"
        case .statisticsCustomization: "统计模块自定义排序与显隐"
        case .multiCurrencyAndAssets: "多币种折算与资产卡片字段定制"
        case .recurringDashboard: "周期管理可视化仪表盘"
        case .exportBackupAndLock: "Excel 导出、v3 完整备份恢复与密码保护"
        }
    }
}

public struct SharedLedgerQuotaConfig: Codable, Equatable, Sendable {
    public let freeCreatedSharedBooksLimit: Int
    public let freeSharedBookMaxMembers: Int
    public let proSharedBookMaxMembers: Int
    public let familyTierReservedMaxMembers: Int
    public let familySharedRequiresPro: Bool

    public init(
        freeCreatedSharedBooksLimit: Int = 1,
        freeSharedBookMaxMembers: Int = 6,
        proSharedBookMaxMembers: Int = 12,
        familyTierReservedMaxMembers: Int = 20,
        familySharedRequiresPro: Bool = true
    ) {
        self.freeCreatedSharedBooksLimit = freeCreatedSharedBooksLimit
        self.freeSharedBookMaxMembers = freeSharedBookMaxMembers
        self.proSharedBookMaxMembers = proSharedBookMaxMembers
        self.familyTierReservedMaxMembers = familyTierReservedMaxMembers
        self.familySharedRequiresPro = familySharedRequiresPro
    }

    public static let defaultConfig = SharedLedgerQuotaConfig()

    private enum CodingKeys: String, CodingKey {
        case freeCreatedSharedBooksLimit
        case freeSharedBookMaxMembers
        case proSharedBookMaxMembers
        case familyTierReservedMaxMembers
        case familySharedRequiresPro
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        freeCreatedSharedBooksLimit = try container.decodeIfPresent(Int.self, forKey: .freeCreatedSharedBooksLimit) ?? 1
        freeSharedBookMaxMembers = try container.decodeIfPresent(Int.self, forKey: .freeSharedBookMaxMembers) ?? 6
        proSharedBookMaxMembers = try container.decodeIfPresent(Int.self, forKey: .proSharedBookMaxMembers) ?? 12
        familyTierReservedMaxMembers = try container.decodeIfPresent(Int.self, forKey: .familyTierReservedMaxMembers) ?? 20
        familySharedRequiresPro = try container.decodeIfPresent(Bool.self, forKey: .familySharedRequiresPro) ?? true
    }

    public func validated() -> SharedLedgerQuotaConfig {
        let freeBooks = max(0, freeCreatedSharedBooksLimit)
        let freeMembers = max(1, freeSharedBookMaxMembers)
        let proMembers = max(freeMembers, proSharedBookMaxMembers)
        let familyMembers = max(proMembers, familyTierReservedMaxMembers)
        return SharedLedgerQuotaConfig(
            freeCreatedSharedBooksLimit: freeBooks,
            freeSharedBookMaxMembers: freeMembers,
            proSharedBookMaxMembers: proMembers,
            familyTierReservedMaxMembers: familyMembers,
            familySharedRequiresPro: familySharedRequiresPro
        )
    }
}

public struct LedgerMonetizationConfig: Codable, Equatable, Sendable {
    public enum BillingPeriod: String, Codable, Sendable {
        case monthly
        case yearly
        case lifetime

        public var chineseTitle: String {
            switch self {
            case .monthly: "月卡"
            case .yearly: "年卡"
            case .lifetime: "永久买断"
            }
        }

        public var englishTitle: String {
            switch self {
            case .monthly: "Monthly"
            case .yearly: "Yearly"
            case .lifetime: "Lifetime"
            }
        }

        public var chinesePeriodSuffix: String {
            switch self {
            case .monthly: "/ 月"
            case .yearly: "/ 年"
            case .lifetime: "一次买断"
            }
        }
    }

    public struct ProductSlot: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let period: BillingPeriod
        public let fallbackPriceDisplay: String
        public let fallbackMonthlyNote: String?
        public let trialDays: Int?
        public let isRecommended: Bool

        public init(
            id: String,
            period: BillingPeriod,
            fallbackPriceDisplay: String,
            fallbackMonthlyNote: String? = nil,
            trialDays: Int? = nil,
            isRecommended: Bool = false
        ) {
            self.id = id
            self.period = period
            self.fallbackPriceDisplay = fallbackPriceDisplay
            self.fallbackMonthlyNote = fallbackMonthlyNote
            self.trialDays = trialDays
            self.isRecommended = isRecommended
        }
    }

    public let version: Int
    public let productSlots: [ProductSlot]
    public let featurePolicies: [String: LedgerFeatureAccessPolicy]
    public let sharedLedgerQuota: SharedLedgerQuotaConfig

    public init(
        version: Int = 1,
        productSlots: [ProductSlot],
        featurePolicies: [LedgerProFeature: LedgerFeatureAccessPolicy],
        sharedLedgerQuota: SharedLedgerQuotaConfig = .defaultConfig
    ) {
        self.version = version
        self.productSlots = productSlots
        var map: [String: LedgerFeatureAccessPolicy] = [:]
        for (key, value) in featurePolicies {
            map[key.rawValue] = value
        }
        self.featurePolicies = map
        self.sharedLedgerQuota = sharedLedgerQuota
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case productSlots
        case featurePolicies
        case sharedLedgerQuota
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        productSlots = try container.decode([ProductSlot].self, forKey: .productSlots)
        featurePolicies = try container.decode([String: LedgerFeatureAccessPolicy].self, forKey: .featurePolicies)
        sharedLedgerQuota = try container.decodeIfPresent(SharedLedgerQuotaConfig.self, forKey: .sharedLedgerQuota) ?? .defaultConfig
    }

    public static let defaultConfig = LedgerMonetizationConfig(
        version: 1,
        productSlots: [
            ProductSlot(
                id: "local.apollo.apollocost.pro.monthly.490",
                period: .monthly,
                fallbackPriceDisplay: "¥4.90",
                fallbackMonthlyNote: "按月自动续费",
                trialDays: nil,
                isRecommended: false
            ),
            ProductSlot(
                id: "local.apollo.apollocost.pro.yearly.2990",
                period: .yearly,
                fallbackPriceDisplay: "¥29.90",
                fallbackMonthlyNote: "折合 ¥2.49 / 月 · 省 49%",
                trialDays: 7,
                isRecommended: true
            ),
            ProductSlot(
                id: "local.apollo.apollocost.pro.lifetime.5990",
                period: .lifetime,
                fallbackPriceDisplay: "¥59.90",
                fallbackMonthlyNote: "一次购买，永久享有",
                trialDays: nil,
                isRecommended: false
            )
        ],
        featurePolicies: [
            .autoMappingRules: .quotaLimited(freeLimit: 5),
            .recurringPlans: .quotaLimited(freeLimit: 5),
            .premiumThemes: .proOnly,
            .premiumNumberFonts: .proOnly,
            .customBillIcons: .proOnly,
            .alternateAppIcons: .proOnly,
            .sharedLedgers: .quotaLimited(freeLimit: 1),
            .cloudSync: .planned
        ],
        sharedLedgerQuota: .defaultConfig
    )

    public func policy(for feature: LedgerProFeature) -> LedgerFeatureAccessPolicy {
        if let raw = featurePolicies[feature.rawValue] {
            if case .quotaLimited(let limit) = raw {
                return .quotaLimited(freeLimit: max(0, limit))
            }
            return raw
        }
        return Self.defaultConfig.featurePolicies[feature.rawValue] ?? .proOnly
    }

    public func validated() -> LedgerMonetizationConfig {
        let safeSlots = productSlots.isEmpty ? Self.defaultConfig.productSlots : productSlots
        var safePolicies: [LedgerProFeature: LedgerFeatureAccessPolicy] = [:]
        for feature in LedgerProFeature.allCases {
            safePolicies[feature] = policy(for: feature)
        }
        return LedgerMonetizationConfig(
            version: max(1, version),
            productSlots: safeSlots,
            featurePolicies: safePolicies,
            sharedLedgerQuota: sharedLedgerQuota.validated()
        )
    }

    public static func isHardFreeInvariant(_ invariant: LedgerHardFreeInvariant) -> Bool {
        true
    }
}

public protocol RemoteMonetizationConfigProvider: Sendable {
    func fetchLatestConfig() async throws -> LedgerMonetizationConfig
}

public enum LedgerEntitlementSource: String, Codable, Equatable, Sendable {
    case appStore
    case redeemCode
    case taskPoints
}

public struct LedgerEntitlementRecord: Codable, Equatable, Sendable {
    public var lifetimeSource: LedgerEntitlementSource?
    public var subscriptionExpiresAt: Date?
    public var subscriptionSource: LedgerEntitlementSource?
    public var isInPlatformGrace: Bool
    public var isRevoked: Bool
    public var lastTrustedVerifiedAt: Date?
    public var lastObservedClockAt: Date?
    public var promotionalProUntil: Date?
    public var redeemedCodes: [String]

    public init(
        lifetimeSource: LedgerEntitlementSource? = nil,
        subscriptionExpiresAt: Date? = nil,
        subscriptionSource: LedgerEntitlementSource? = nil,
        isInPlatformGrace: Bool = false,
        isRevoked: Bool = false,
        lastTrustedVerifiedAt: Date? = nil,
        lastObservedClockAt: Date? = nil,
        promotionalProUntil: Date? = nil,
        redeemedCodes: [String] = []
    ) {
        self.lifetimeSource = lifetimeSource
        self.subscriptionExpiresAt = subscriptionExpiresAt
        self.subscriptionSource = subscriptionSource
        self.isInPlatformGrace = isInPlatformGrace
        self.isRevoked = isRevoked
        self.lastTrustedVerifiedAt = lastTrustedVerifiedAt
        self.lastObservedClockAt = lastObservedClockAt
        self.promotionalProUntil = promotionalProUntil
        self.redeemedCodes = redeemedCodes
    }
}

public enum LedgerEntitlementState: Equatable, Sendable {
    case free
    case promotionalPro(expiresAt: Date)
    case offlineGracePro(until: Date)
    case subscribedPro(expiresAt: Date, source: LedgerEntitlementSource, isInPlatformGrace: Bool)
    case lifetimePro(source: LedgerEntitlementSource)

    public var isPro: Bool {
        switch self {
        case .free: false
        case .promotionalPro, .offlineGracePro, .subscribedPro, .lifetimePro: true
        }
    }

    public var isPromotional: Bool {
        if case .promotionalPro = self { return true }
        return false
    }

    public var displayTitle: String {
        switch self {
        case .free: "免费版"
        case .promotionalPro: "Pro 体验中"
        case .offlineGracePro: "Pro 离线宽限"
        case .subscribedPro(_, _, let grace): grace ? "Pro（账单宽限中）" : "Pro 会员"
        case .lifetimePro: "永久 Pro 会员"
        }
    }
}

public enum LedgerFeatureAccessResult: Equatable, Sendable {
    case allowed
    case locked(feature: LedgerProFeature, freeLimit: Int?)
    case comingSoon(feature: LedgerProFeature)
}

public enum LedgerEntitlementEvaluator {
    public static let offlineGraceDuration: TimeInterval = 72 * 3600
    public static let maxTrustedVerificationAge: TimeInterval = 7 * 24 * 3600
    public static let clockRollbackTolerance: TimeInterval = 300

    public static func evaluate(
        record: LedgerEntitlementRecord,
        now: Date = Date(),
        isOffline: Bool = false
    ) -> LedgerEntitlementState {
        // 1. 终身买断优先级最高（已撤销除外）
        if !record.isRevoked, let lifetime = record.lifetimeSource {
            return .lifetimePro(source: lifetime)
        }

        // 检测时钟回拨：一旦发现显著回拨，禁用离线宽限并保守校验
        let clockRolledBack: Bool = {
            guard let lastObserved = record.lastObservedClockAt else { return false }
            return now.timeIntervalSince(lastObserved) < -clockRollbackTolerance
        }()

        // 2. 有效订阅或兑换码月/年卡（含 Apple 账单宽限期）
        if !record.isRevoked,
           let expiry = record.subscriptionExpiresAt,
           let source = record.subscriptionSource {
            if now <= expiry {
                return .subscribedPro(expiresAt: expiry, source: source, isInPlatformGrace: record.isInPlatformGrace)
            }
        }

        // 3. 积分兑换限时体验 Pro
        if !clockRolledBack, let promoUntil = record.promotionalProUntil, now <= promoUntil {
            return .promotionalPro(expiresAt: promoUntil)
        }

        // 4. 72 小时本地离线宽限（不叠加在平台宽限之上，且受限于最后可信核验 + 7 天）
        if isOffline,
           !record.isRevoked,
           !record.isInPlatformGrace,
           !clockRolledBack,
           let expiry = record.subscriptionExpiresAt,
           let lastVerified = record.lastTrustedVerifiedAt,
           lastVerified <= expiry {
            let offlineDeadline = min(
                expiry.addingTimeInterval(offlineGraceDuration),
                lastVerified.addingTimeInterval(maxTrustedVerificationAge)
            )
            if now > expiry && now <= offlineDeadline {
                return .offlineGracePro(until: offlineDeadline)
            }
        }

        return .free
    }

    public static func evaluateAccess(
        feature: LedgerProFeature,
        currentCount: Int = 0,
        entitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig
    ) -> LedgerFeatureAccessResult {
        switch config.policy(for: feature) {
        case .free:
            return .allowed
        case .planned:
            return .comingSoon(feature: feature)
        case .proOnly:
            return entitlement.isPro ? .allowed : .locked(feature: feature, freeLimit: nil)
        case .quotaLimited(let freeLimit):
            if entitlement.isPro { return .allowed }
            return currentCount < freeLimit
                ? .allowed
                : .locked(feature: feature, freeLimit: freeLimit)
        }
    }

    public static func evaluateSharedLedgerJoin() -> LedgerFeatureAccessResult {
        .allowed
    }

    public static func evaluateSharedLedgerReadAndSettle() -> LedgerFeatureAccessResult {
        .allowed
    }

    public static func evaluateSharedLedgerCreate(
        existingOwnedActiveCount: Int,
        entitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig = .defaultConfig
    ) -> LedgerFeatureAccessResult {
        evaluateSharedLedgerCreate(
            kind: .groupAA,
            existingLifetimeGroupAACount: existingOwnedActiveCount,
            entitlement: entitlement,
            config: config
        )
    }

    /// v3.0 商业化门禁（4B）：
    /// - 日常免费无限；
    /// - 家庭共享 = 仅付费/买断 Pro 专属（promotionalPro 体验卡不可创建永久家庭本）；
    /// - AA 共享 = 免费按「有效核销额度」限 1 本，Pro 无限。
    public static func evaluateSharedLedgerCreate(
        kind: LedgerBookKind,
        existingLifetimeGroupAACount: Int,
        entitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig = .defaultConfig
    ) -> LedgerFeatureAccessResult {
        let quota = config.validated().sharedLedgerQuota
        switch kind {
        case .personal:
            return .allowed
        case .familyShared:
            if (entitlement.isPro && !entitlement.isPromotional) || !quota.familySharedRequiresPro {
                return .allowed
            }
            return .locked(feature: .sharedLedgers, freeLimit: nil)
        case .groupAA:
            if entitlement.isPro { return .allowed }
            let limit = quota.freeCreatedSharedBooksLimit
            return max(0, existingLifetimeGroupAACount) < limit
                ? .allowed
                : .locked(feature: .sharedLedgers, freeLimit: limit)
        }
    }

    /// 4B 有效核销额度判定：草稿删除可退还，一旦产生真实协作（>=2 真实注册成员 / >=5 笔有效流水 / 结清 / 归档）则永久核销。
    public static func isQualifiedAAUsage(
        registeredMemberCount: Int,
        nonDeletedEntryCount: Int,
        hasSettlement: Bool,
        isArchived: Bool
    ) -> Bool {
        registeredMemberCount >= 2 || nonDeletedEntryCount >= 5 || hasSettlement || isArchived
    }

    /// 4B Pro 到期动作真值表判定。
    public enum SharedLedgerProAction: Sendable {
        case viewAndExport
        case settleAndRefund
        case archiveOrLeave
        case recordEntry
        case inviteMember
        case addPool
        case unarchiveExcessBook
        case createBook
    }

    public static func evaluateSharedLedgerAction(
        _ action: SharedLedgerProAction,
        bookKind: LedgerBookKind,
        isExcessBook: Bool,
        ownerEntitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig = .defaultConfig
    ) -> LedgerFeatureAccessResult {
        switch action {
        case .viewAndExport, .settleAndRefund, .archiveOrLeave, .recordEntry:
            return .allowed
        case .inviteMember, .addPool, .unarchiveExcessBook, .createBook:
            if ownerEntitlement.isPro && (bookKind != .familyShared || !ownerEntitlement.isPromotional) {
                return .allowed
            }
            if bookKind == .familyShared || isExcessBook {
                let limit = bookKind == .groupAA ? config.validated().sharedLedgerQuota.freeCreatedSharedBooksLimit : nil
                return .locked(feature: .sharedLedgers, freeLimit: limit)
            }
            return .allowed
        }
    }

    public static func evaluateSharedLedgerInvite(
        currentActiveMemberCount: Int,
        ownerEntitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig = .defaultConfig
    ) -> LedgerFeatureAccessResult {
        let quota = config.validated().sharedLedgerQuota
        let limit = ownerEntitlement.isPro
            ? quota.proSharedBookMaxMembers
            : quota.freeSharedBookMaxMembers
        return max(0, currentActiveMemberCount) < limit
            ? .allowed
            : .locked(feature: .sharedLedgers, freeLimit: limit)
    }
}

public enum LedgerRedeemGrant: String, Codable, Equatable, Sendable {
    case monthly
    case yearly
    case lifetime

    public var chineseTitle: String {
        switch self {
        case .monthly: "Pro 月卡（+30 天）"
        case .yearly: "Pro 年卡（+365 天）"
        case .lifetime: "永久 Pro 买断"
        }
    }

    var prefixToken: String {
        switch self {
        case .monthly: "M30"
        case .yearly: "Y365"
        case .lifetime: "LIFE"
        }
    }

    var durationDays: Int? {
        switch self {
        case .monthly: 30
        case .yearly: 365
        case .lifetime: nil
        }
    }
}

public enum LedgerRedeemError: LocalizedError, Equatable, Sendable {
    case empty
    case invalidFormat
    case invalidChecksum
    case alreadyRedeemed
    case offlineRedemptionUnavailable

    public var errorDescription: String? {
        switch self {
        case .empty: "请输入兑换码。"
        case .invalidFormat: "兑换码格式不正确，应为 APOLLO-M30/Y365/LIFE-XXXX-CCCC。"
        case .invalidChecksum: "兑换码校验失败，请核对后重试。"
        case .alreadyRedeemed: "该兑换码已在本设备激活过，不能重复使用。"
        case .offlineRedemptionUnavailable: "正式版暂不支持离线兑换码校验，请联网核销或通过 App Store 订阅。"
        }
    }
}

public protocol RemoteRedeemCodeVerifier: Sendable {
    func verify(code: String) async throws -> LedgerRedeemGrant
}

public enum LedgerRedeemCodeEngine {
    public static let debugMonthlyCode: String = generateCode(grant: .monthly, seed: "DEMO")
    public static let debugYearlyCode: String = generateCode(grant: .yearly, seed: "DEMO")
    public static let debugLifetimeCode: String = generateCode(grant: .lifetime, seed: "DEMO")

    public static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    public static func generateCode(grant: LedgerRedeemGrant, seed: String) -> String {
        let cleaned = seed.uppercased().filter { $0.isLetter || $0.isNumber }
        let padded = String((cleaned + "XXXX").prefix(4))
        let check = checksum(prefix: grant.prefixToken, payload: padded)
        return "APOLLO-\(grant.prefixToken)-\(padded)-\(check)"
    }

    public static func redeem(
        rawCode: String,
        into record: inout LedgerEntitlementRecord,
        now: Date = Date()
    ) -> Result<LedgerRedeemGrant, LedgerRedeemError> {
        #if !DEBUG
        return .failure(.offlineRedemptionUnavailable)
        #else
        let code = normalize(rawCode)
        guard !code.isEmpty else { return .failure(.empty) }
        let parts = code.split(separator: "-").map(String.init)
        guard parts.count == 4, parts[0] == "APOLLO",
              parts[2].count == 4, parts[3].count == 4,
              parts[2].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              parts[3].allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            return .failure(.invalidFormat)
        }

        let grant: LedgerRedeemGrant
        switch parts[1] {
        case "M30": grant = .monthly
        case "Y365": grant = .yearly
        case "LIFE": grant = .lifetime
        default: return .failure(.invalidFormat)
        }

        guard checksum(prefix: grant.prefixToken, payload: parts[2]) == parts[3] else {
            return .failure(.invalidChecksum)
        }
        guard !record.redeemedCodes.contains(code) else {
            return .failure(.alreadyRedeemed)
        }

        record.redeemedCodes.append(code)
        record.isRevoked = false
        record.lastObservedClockAt = now
        record.lastTrustedVerifiedAt = now

        if let days = grant.durationDays {
            let base: Date
            if let existing = record.subscriptionExpiresAt, existing > now {
                base = existing
            } else {
                base = now
            }
            record.subscriptionExpiresAt = base.addingTimeInterval(TimeInterval(days * 86_400))
            record.subscriptionSource = .redeemCode
            record.isInPlatformGrace = false
        } else {
            record.lifetimeSource = .redeemCode
        }
        return .success(grant)
        #endif
    }

    private static func checksum(prefix: String, payload: String) -> String {
        let input = "APOLLO-COST-P02:\(prefix):\(payload)"
        var hash: UInt32 = 2166136261
        for byte in input.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16777619
        }
        let short = hash & 0xFFFF
        return String(format: "%04X", short)
    }
}

public struct LedgerTaskRedemptionItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let chineseTitle: String
    public let pointsCost: Int
    public let grantDays: Int

    public static let catalog: [LedgerTaskRedemptionItem] = [
        .init(id: "promo.1d", chineseTitle: "1 天 Pro 体验卡", pointsCost: 30, grantDays: 1),
        .init(id: "promo.3d", chineseTitle: "3 天 Pro 体验卡", pointsCost: 80, grantDays: 3),
        .init(id: "promo.7d", chineseTitle: "7 天 Pro 体验卡", pointsCost: 150, grantDays: 7)
    ]
}

public struct LedgerTaskRedemptionRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let itemTitle: String
    public let pointsSpent: Int
    public let grantDays: Int
    public let redeemedAt: Date

    public init(id: UUID = UUID(), itemTitle: String, pointsSpent: Int, grantDays: Int, redeemedAt: Date) {
        self.id = id
        self.itemTitle = itemTitle
        self.pointsSpent = pointsSpent
        self.grantDays = grantDays
        self.redeemedAt = redeemedAt
    }
}

public struct LedgerTaskCenterState: Codable, Equatable, Sendable {
    public var points: Int
    public var lastCheckInDayKey: String?
    public var checkInStreak: Int
    public var lastBookkeepingClaimDayKey: String?
    public var lastReceiptClaimWeekKey: String?
    public var redemptionHistory: [LedgerTaskRedemptionRecord]

    public init(
        points: Int = 0,
        lastCheckInDayKey: String? = nil,
        checkInStreak: Int = 0,
        lastBookkeepingClaimDayKey: String? = nil,
        lastReceiptClaimWeekKey: String? = nil,
        redemptionHistory: [LedgerTaskRedemptionRecord] = []
    ) {
        self.points = points
        self.lastCheckInDayKey = lastCheckInDayKey
        self.checkInStreak = checkInStreak
        self.lastBookkeepingClaimDayKey = lastBookkeepingClaimDayKey
        self.lastReceiptClaimWeekKey = lastReceiptClaimWeekKey
        self.redemptionHistory = redemptionHistory
    }
}

public enum LedgerTaskError: LocalizedError, Equatable, Sendable {
    case alreadyClaimed
    case conditionNotMet(String)
    case insufficientPoints(needed: Int, current: Int)

    public var errorDescription: String? {
        switch self {
        case .alreadyClaimed: "当前周期已完成领取，请稍后再来。"
        case .conditionNotMet(let message): message
        case .insufficientPoints(let needed, let current): "积分不足（需要 \(needed) 分，当前 \(current) 分）。"
        }
    }
}

public enum LedgerTaskCenterEngine {
    public static let checkInBasePoints = 10
    public static let checkInSevenDayBonus = 20
    public static let dailyBookkeepingPoints = 15
    public static let weeklyReceiptPoints = 10

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    public static func weekKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", comps.yearForWeekOfYear ?? 0, comps.weekOfYear ?? 0)
    }

    public static func claimDailyCheckIn(
        state: inout LedgerTaskCenterState,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Result<Int, LedgerTaskError> {
        let today = dayKey(for: now, calendar: calendar)
        guard state.lastCheckInDayKey != today else { return .failure(.alreadyClaimed) }

        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
            .map { dayKey(for: $0, calendar: calendar) }
        if state.lastCheckInDayKey == yesterday {
            state.checkInStreak += 1
        } else {
            state.checkInStreak = 1
        }
        state.lastCheckInDayKey = today
        let bonus = (state.checkInStreak % 7 == 0) ? checkInSevenDayBonus : 0
        let earned = checkInBasePoints + bonus
        state.points += earned
        return .success(earned)
    }

    public static func claimDailyBookkeeping(
        state: inout LedgerTaskCenterState,
        hasEntryToday: Bool,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Result<Int, LedgerTaskError> {
        let today = dayKey(for: now, calendar: calendar)
        guard state.lastBookkeepingClaimDayKey != today else { return .failure(.alreadyClaimed) }
        guard hasEntryToday else {
            return .failure(.conditionNotMet("今日还没有新增流水，先记一笔再回来领取吧。"))
        }
        state.lastBookkeepingClaimDayKey = today
        state.points += dailyBookkeepingPoints
        return .success(dailyBookkeepingPoints)
    }

    public static func claimWeeklyReceipt(
        state: inout LedgerTaskCenterState,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Result<Int, LedgerTaskError> {
        let week = weekKey(for: now, calendar: calendar)
        guard state.lastReceiptClaimWeekKey != week else { return .failure(.alreadyClaimed) }
        state.lastReceiptClaimWeekKey = week
        state.points += weeklyReceiptPoints
        return .success(weeklyReceiptPoints)
    }

    public static func redeemProTrial(
        item: LedgerTaskRedemptionItem,
        taskState: inout LedgerTaskCenterState,
        entitlement: inout LedgerEntitlementRecord,
        now: Date = Date()
    ) -> Result<Date, LedgerTaskError> {
        guard taskState.points >= item.pointsCost else {
            return .failure(.insufficientPoints(needed: item.pointsCost, current: taskState.points))
        }
        taskState.points -= item.pointsCost
        let base: Date
        if let existing = entitlement.promotionalProUntil, existing > now {
            base = existing
        } else {
            base = now
        }
        let newExpiry = base.addingTimeInterval(TimeInterval(item.grantDays * 86_400))
        entitlement.promotionalProUntil = newExpiry
        entitlement.lastObservedClockAt = now
        taskState.redemptionHistory.insert(
            LedgerTaskRedemptionRecord(
                itemTitle: item.chineseTitle,
                pointsSpent: item.pointsCost,
                grantDays: item.grantDays,
                redeemedAt: now
            ),
            at: 0
        )
        if taskState.redemptionHistory.count > 20 {
            taskState.redemptionHistory = Array(taskState.redemptionHistory.prefix(20))
        }
        return .success(newExpiry)
    }
}
