import ApolloCostCore
import Foundation
import StoreKit
import UIKit

enum ApolloAlternateAppIcon: String, CaseIterable, Identifiable {
    case celadon = "default"
    case cobalt = "AppIconCobalt"
    case warmTea = "AppIconWarmTea"
    case graphite = "AppIconGraphite"

    var id: String { rawValue }

    var alternateIconName: String? {
        self == .celadon ? nil : rawValue
    }

    var chineseTitle: String {
        switch self {
        case .celadon: "清瓷玉绿"
        case .cobalt: "晴空钴蓝"
        case .warmTea: "暖茶棕"
        case .graphite: "石墨黑"
        }
    }

    var previewImageName: String {
        switch self {
        case .celadon: "AppIconPreviewCeladon"
        case .cobalt: "AppIconPreviewCobalt"
        case .warmTea: "AppIconPreviewWarmTea"
        case .graphite: "AppIconPreviewGraphite"
        }
    }

    var requiresPro: Bool { self != .celadon }
}

struct PaywallPresentation: Identifiable, Equatable {
    let id = UUID()
    let feature: LedgerProFeature?
    let freeLimit: Int?
    let contextHint: String?

    init(feature: LedgerProFeature?, freeLimit: Int?, contextHint: String? = nil) {
        self.feature = feature
        self.freeLimit = freeLimit
        self.contextHint = contextHint
    }
}

@MainActor
final class MonetizationCoordinator: ObservableObject {
    private static let entitlementKey = "ApolloCost.monetization.entitlement.v1"
    private static let tasksKey = "ApolloCost.monetization.tasks.v1"
    private static let configKey = "ApolloCost.monetization.config.v1"

    @Published private(set) var config: LedgerMonetizationConfig
    @Published private(set) var entitlementRecord: LedgerEntitlementRecord
    @Published private(set) var entitlementState: LedgerEntitlementState
    @Published private(set) var taskState: LedgerTaskCenterState
    @Published private(set) var storeProducts: [String: Product] = [:]
    @Published private(set) var introEligibleProductIDs: Set<String> = []
    @Published private(set) var isLoadingProducts = false
    @Published private(set) var isProcessingPurchase = false
    @Published var presentedPaywall: PaywallPresentation?
    @Published var statusMessage: String?
    @Published var activeAppIcon: ApolloAlternateAppIcon

    private let defaults: UserDefaults
    private var updatesTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedConfig = Self.load(LedgerMonetizationConfig.self, key: Self.configKey, from: defaults)?.validated()
            ?? .defaultConfig
        let loadedEntitlement = Self.load(LedgerEntitlementRecord.self, key: Self.entitlementKey, from: defaults)
            ?? LedgerEntitlementRecord()
        let loadedTasks = Self.load(LedgerTaskCenterState.self, key: Self.tasksKey, from: defaults)
            ?? LedgerTaskCenterState()

        self.config = loadedConfig
        self.entitlementRecord = loadedEntitlement
        self.taskState = loadedTasks
        self.entitlementState = LedgerEntitlementEvaluator.evaluate(record: loadedEntitlement, now: Date())

        let currentName = UIApplication.shared.alternateIconName
        self.activeAppIcon = ApolloAlternateAppIcon.allCases.first { $0.alternateIconName == currentName } ?? .celadon

        startTransactionUpdatesListener()
        Task {
            await loadProducts()
            await refreshStoreEntitlements()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    var isPro: Bool { entitlementState.isPro }

    func refreshState(now: Date = Date(), isOffline: Bool = false) {
        entitlementState = LedgerEntitlementEvaluator.evaluate(record: entitlementRecord, now: now, isOffline: isOffline)
    }

    func accessResult(for feature: LedgerProFeature, currentCount: Int = 0) -> LedgerFeatureAccessResult {
        LedgerEntitlementEvaluator.evaluateAccess(
            feature: feature,
            currentCount: currentCount,
            entitlement: entitlementState,
            config: config
        )
    }

    func freeLimit(for feature: LedgerProFeature) -> Int? {
        if case .quotaLimited(let limit) = config.policy(for: feature) {
            return limit
        }
        return nil
    }

    @discardableResult
    func requireAccess(for feature: LedgerProFeature, currentCount: Int = 0) -> Bool {
        switch accessResult(for: feature, currentCount: currentCount) {
        case .allowed:
            return true
        case .locked(let lockedFeature, let limit):
            presentedPaywall = PaywallPresentation(feature: lockedFeature, freeLimit: limit)
            return false
        case .comingSoon:
            statusMessage = "\(feature.chineseTitle)正在规划中，暂未开放。"
            return false
        }
    }

    func presentPaywall(for feature: LedgerProFeature? = nil, freeLimit: Int? = nil, contextHint: String? = nil) {
        presentedPaywall = PaywallPresentation(
            feature: feature,
            freeLimit: freeLimit ?? feature.flatMap { self.freeLimit(for: $0) },
            contextHint: contextHint
        )
    }

    func isThemeLocked(_ palette: LedgerPalette) -> Bool {
        palette != .celadon && !isPro && config.policy(for: .premiumThemes) == .proOnly
    }

    func isFontLocked(_ fontID: String) -> Bool {
        let defaultID = LedgerNumberFontSpec.all.first?.id
        return fontID != defaultID && !isPro && config.policy(for: .premiumNumberFonts) == .proOnly
    }

    func isAppIconLocked(_ icon: ApolloAlternateAppIcon) -> Bool {
        icon.requiresPro && !isPro && config.policy(for: .alternateAppIcons) == .proOnly
    }

    func displayPrice(for slot: LedgerMonetizationConfig.ProductSlot) -> String {
        storeProducts[slot.id]?.displayPrice ?? slot.fallbackPriceDisplay
    }

    func hasRealStoreProduct(for slot: LedgerMonetizationConfig.ProductSlot) -> Bool {
        storeProducts[slot.id] != nil
    }

    func isEligibleForIntroTrial(for slot: LedgerMonetizationConfig.ProductSlot) -> Bool {
        guard slot.trialDays != nil else { return false }
        if storeProducts[slot.id] != nil {
            return introEligibleProductIDs.contains(slot.id)
        }
        // 未连接商店配置时仅按本地预览展示试用说明
        return true
    }

    func loadProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        let ids = config.productSlots.map(\.id)
        guard !ids.isEmpty else { return }
        do {
            let products = try await Product.products(for: ids)
            var map: [String: Product] = [:]
            var eligible: Set<String> = []
            for product in products {
                map[product.id] = product
                if let sub = product.subscription, await sub.isEligibleForIntroOffer {
                    eligible.insert(product.id)
                }
            }
            storeProducts = map
            introEligibleProductIDs = eligible
        } catch {
            // 无网络或未绑定商店时保留参考配置，不阻断记账与本地功能
        }
    }

    func purchase(slot: LedgerMonetizationConfig.ProductSlot) async {
        guard let product = storeProducts[slot.id] else {
            statusMessage = "当前环境未加载 App Store 商品，可在下方使用「兑换码激活」或绑定 ApolloCost.storekit 测试购买。"
            return
        }
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try Self.verifiedTransaction(verification)
                applyStoreTransaction(transaction)
                await transaction.finish()
                statusMessage = "已成功开通 \(entitlementState.displayTitle)。"
                presentedPaywall = nil
            case .userCancelled:
                break
            case .pending:
                statusMessage = "购买正在等待批准，完成后将自动生效。"
            @unknown default:
                break
            }
        } catch {
            statusMessage = "购买未完成：\(error.localizedDescription)"
        }
    }

    func restorePurchases() async {
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }
        do {
            try await AppStore.sync()
            await refreshStoreEntitlements()
            if entitlementState.isPro {
                statusMessage = "已恢复 \(entitlementState.displayTitle)。"
            } else {
                statusMessage = "当前 Apple 账号未找到有效 Pro 权益。"
            }
        } catch {
            statusMessage = "暂时无法连接 App Store，请稍后重试。"
        }
    }

    func refreshStoreEntitlements() async {
        let now = Date()
        var foundLifetime = false
        var latestSubExpiry: Date?
        var anyFound = false

        for await result in Transaction.currentEntitlements {
            guard case .verified(let tx) = result else { continue }
            guard tx.revocationDate == nil else { continue }
            guard config.productSlots.contains(where: { $0.id == tx.productID }) else { continue }
            anyFound = true
            if tx.productType == .nonConsumable {
                foundLifetime = true
            } else if let expiry = tx.expirationDate {
                if latestSubExpiry == nil || expiry > latestSubExpiry! {
                    latestSubExpiry = expiry
                }
            }
        }

        if anyFound {
            entitlementRecord.isRevoked = false
            entitlementRecord.lastTrustedVerifiedAt = now
            entitlementRecord.lastObservedClockAt = now
            if foundLifetime {
                entitlementRecord.lifetimeSource = .appStore
            }
            if let expiry = latestSubExpiry {
                entitlementRecord.subscriptionExpiresAt = expiry
                entitlementRecord.subscriptionSource = .appStore
                entitlementRecord.isInPlatformGrace = false
            }
            saveEntitlement()
        }
        refreshState(now: now)
    }

    func redeem(code: String) -> Result<LedgerRedeemGrant, LedgerRedeemError> {
        let now = Date()
        let result = LedgerRedeemCodeEngine.redeem(rawCode: code, into: &entitlementRecord, now: now)
        if case .success(let grant) = result {
            saveEntitlement()
            refreshState(now: now)
            statusMessage = "兑换成功：已激活 \(grant.chineseTitle)。"
        }
        return result
    }

    func claimDailyCheckIn() -> Result<Int, LedgerTaskError> {
        let result = LedgerTaskCenterEngine.claimDailyCheckIn(state: &taskState, now: Date())
        if case .success = result { saveTasks() }
        return result
    }

    func claimDailyBookkeeping(hasEntryToday: Bool) -> Result<Int, LedgerTaskError> {
        let result = LedgerTaskCenterEngine.claimDailyBookkeeping(state: &taskState, hasEntryToday: hasEntryToday, now: Date())
        if case .success = result { saveTasks() }
        return result
    }

    func claimWeeklyReceipt() -> Result<Int, LedgerTaskError> {
        let result = LedgerTaskCenterEngine.claimWeeklyReceipt(state: &taskState, now: Date())
        if case .success = result { saveTasks() }
        return result
    }

    func redeemTaskPoints(item: LedgerTaskRedemptionItem) -> Result<Date, LedgerTaskError> {
        let now = Date()
        let result = LedgerTaskCenterEngine.redeemProTrial(
            item: item,
            taskState: &taskState,
            entitlement: &entitlementRecord,
            now: now
        )
        if case .success = result {
            saveTasks()
            saveEntitlement()
            refreshState(now: now)
        }
        return result
    }

    func selectAppIcon(_ icon: ApolloAlternateAppIcon) {
        if isAppIconLocked(icon) {
            presentPaywall(for: .alternateAppIcons)
            return
        }
        guard UIApplication.shared.supportsAlternateIcons else {
            statusMessage = "当前设备不支持切换桌面图标。"
            return
        }
        UIApplication.shared.setAlternateIconName(icon.alternateIconName) { [weak self] error in
            Task { @MainActor in
                if let error {
                    self?.statusMessage = "图标切换失败：\(error.localizedDescription)"
                } else {
                    self?.activeAppIcon = icon
                }
            }
        }
    }

    #if DEBUG
    func resetLocalMonetizationForDebug() {
        entitlementRecord = LedgerEntitlementRecord()
        taskState = LedgerTaskCenterState()
        saveEntitlement()
        saveTasks()
        refreshState(now: Date())
        statusMessage = "已重置本地测试会员与积分状态。"
    }
    #endif

    private func applyStoreTransaction(_ tx: StoreKit.Transaction) {
        let now = Date()
        if tx.revocationDate != nil {
            if tx.productType == .nonConsumable, entitlementRecord.lifetimeSource == .appStore {
                entitlementRecord.lifetimeSource = nil
            }
            if tx.productType == .autoRenewable, entitlementRecord.subscriptionSource == .appStore {
                entitlementRecord.subscriptionExpiresAt = nil
            }
        } else {
            entitlementRecord.isRevoked = false
            entitlementRecord.lastTrustedVerifiedAt = now
            entitlementRecord.lastObservedClockAt = now
            if tx.productType == .nonConsumable {
                entitlementRecord.lifetimeSource = .appStore
            } else if let expiry = tx.expirationDate {
                entitlementRecord.subscriptionExpiresAt = expiry
                entitlementRecord.subscriptionSource = .appStore
                entitlementRecord.isInPlatformGrace = false
            }
        }
        saveEntitlement()
        refreshState(now: now)
    }

    private func startTransactionUpdatesListener() {
        updatesTask?.cancel()
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { break }
                if case .verified(let tx) = result {
                    self.applyStoreTransaction(tx)
                    await tx.finish()
                }
            }
        }
    }

    private static func verifiedTransaction<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let value): return value
        case .unverified(_, let error): throw error
        }
    }

    private func saveEntitlement() {
        Self.save(entitlementRecord, key: Self.entitlementKey, to: defaults)
    }

    private func saveTasks() {
        Self.save(taskState, key: Self.tasksKey, to: defaults)
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, key: String, to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}
