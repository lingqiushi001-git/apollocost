import Foundation

public enum LedgerCategoryDisplayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case parentAndChild
    case parentOnly
    case childOnly

    public var id: Self { self }

    public var chineseTitle: String {
        switch self {
        case .parentAndChild: return "一级 + 二级"
        case .parentOnly: return "仅一级分类"
        case .childOnly: return "仅二级分类"
        }
    }

    public var englishTitle: String {
        switch self {
        case .parentAndChild: return "Parent & subcategory"
        case .parentOnly: return "Parent only"
        case .childOnly: return "Subcategory only"
        }
    }

    public var example: String {
        switch self {
        case .parentAndChild: return "餐饮 · 三餐"
        case .parentOnly: return "餐饮"
        case .childOnly: return "三餐"
        }
    }

    public static func resolve(from raw: String?) -> Self {
        raw.flatMap(Self.init(rawValue:)) ?? .childOnly
    }

    public static func format(
        category: LedgerCategory?,
        fallbackName: String,
        categories: [LedgerCategory],
        style: Self
    ) -> String {
        guard let category else { return fallbackName }
        guard let parentID = category.parentID,
              let parent = categories.first(where: { $0.id == parentID }) else {
            return category.name
        }
        switch style {
        case .parentAndChild: return "\(parent.name) · \(category.name)"
        case .parentOnly: return parent.name
        case .childOnly: return category.name
        }
    }
}

public enum LedgerIOSDockItem: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case book, trend, asset, settings, saving, add, assistant

    public var id: Self { self }

    public var isRequired: Bool {
        self == .book || self == .settings
    }

    public static let defaultOrder: [Self] = [.book, .trend, .asset, .settings, .saving, .add, .assistant]
    public static let defaultVisible: [Self] = [.book, .trend, .asset, .settings]

    public var chineseTitle: String {
        switch self {
        case .book: return "账本"
        case .trend: return "统计"
        case .asset: return "资产"
        case .settings: return "我的"
        case .saving: return "存钱"
        case .add: return "记一笔"
        case .assistant: return "AI 助手"
        }
    }

    public var englishTitle: String {
        switch self {
        case .book: return "Ledger"
        case .trend: return "Statistics"
        case .asset: return "Assets"
        case .settings: return "Settings"
        case .saving: return "Savings"
        case .add: return "Record"
        case .assistant: return "AI"
        }
    }

    public var systemImage: String {
        switch self {
        case .book: return "book.closed"
        case .trend: return "chart.bar.xaxis"
        case .asset: return "wallet.bifold"
        case .settings: return "person.crop.circle"
        case .saving: return "yensign.circle"
        case .add: return "plus.circle"
        case .assistant: return "sparkles"
        }
    }
}

public enum LedgerIOSDockAssistantPlacement: String, Codable, CaseIterable, Identifiable, Sendable {
    case trailingFloating, leadingFloating, inline

    public var id: Self { self }

    public var chineseTitle: String {
        switch self {
        case .trailingFloating: return "右侧悬浮"
        case .leadingFloating: return "左侧悬浮"
        case .inline: return "内嵌底栏"
        }
    }

    public var englishTitle: String {
        switch self {
        case .trailingFloating: return "Trailing floating"
        case .leadingFloating: return "Leading floating"
        case .inline: return "Inside dock"
        }
    }
}

public struct LedgerIOSDockConfiguration: Equatable, Sendable {
    public let orderedItems: [LedgerIOSDockItem]
    public let visibleItems: Set<LedgerIOSDockItem>
    public let assistantPlacement: LedgerIOSDockAssistantPlacement
    public let primaryBarItems: [LedgerIOSDockItem]
    public let overflowBarItems: [LedgerIOSDockItem]
    public let showsLeadingAssistant: Bool
    public let showsTrailingAssistant: Bool
    public let showsRecordButtonInDock: Bool

    public static func normalizedOrder(_ raw: [String]?) -> [LedgerIOSDockItem] {
        var seen: Set<LedgerIOSDockItem> = []
        let parsed = (raw ?? []).compactMap(LedgerIOSDockItem.init(rawValue:)).filter { seen.insert($0).inserted }
        return parsed + LedgerIOSDockItem.defaultOrder.filter { seen.insert($0).inserted }
    }

    public static func resolve(values: LedgerLocalPreferenceSnapshot.RecordValues, assetsEnabled: Bool) -> Self {
        let orderedItems = normalizedOrder(values.iosDockOrder)

        var visibleItems: Set<LedgerIOSDockItem>
        if let rawVisible = values.iosDockVisibleItems {
            visibleItems = Set(rawVisible.compactMap(LedgerIOSDockItem.init(rawValue:)))
            visibleItems.formUnion([.book, .settings])
        } else {
            visibleItems = [.book, .trend, .settings]
            if assetsEnabled { visibleItems.insert(.asset) }
            if values.savingsEnabled == true { visibleItems.insert(.saving) }
            if values.recordEntryInNavigation == true { visibleItems.insert(.add) }
        }
        if !assetsEnabled {
            visibleItems.remove(.asset)
        }

        let assistantPlacement = values.iosDockAssistantPlacement.flatMap(LedgerIOSDockAssistantPlacement.init(rawValue:)) ?? .trailingFloating
        let assistantVisible = visibleItems.contains(.assistant)
        let showsLeadingAssistant = assistantVisible && assistantPlacement == .leadingFloating
        let showsTrailingAssistant = assistantVisible && assistantPlacement == .trailingFloating

        let barItems = orderedItems.filter { item in
            guard visibleItems.contains(item) else { return false }
            if item == .assistant { return assistantPlacement == .inline }
            return true
        }

        let primaryBarItems: [LedgerIOSDockItem]
        let overflowBarItems: [LedgerIOSDockItem]
        if barItems.count <= 5 {
            primaryBarItems = barItems
            overflowBarItems = []
        } else {
            primaryBarItems = Array(barItems.prefix(4))
            overflowBarItems = Array(barItems.dropFirst(4))
        }

        return Self(
            orderedItems: orderedItems,
            visibleItems: visibleItems,
            assistantPlacement: assistantPlacement,
            primaryBarItems: primaryBarItems,
            overflowBarItems: overflowBarItems,
            showsLeadingAssistant: showsLeadingAssistant,
            showsTrailingAssistant: showsTrailingAssistant,
            showsRecordButtonInDock: visibleItems.contains(.add)
        )
    }
}

public enum LedgerHomeSummaryMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case expense, income, balance

    public var id: Self { self }

    public var chineseTitle: String {
        switch self {
        case .expense: return "本月支出"
        case .income: return "本月收入"
        case .balance: return "本月结余"
        }
    }

    public var englishTitle: String {
        switch self {
        case .expense: return "Monthly Expense"
        case .income: return "Monthly Income"
        case .balance: return "Monthly Balance"
        }
    }
}

public struct LedgerIOSTransferPreview: Equatable, Sendable {
    public let rateText: String
    public let summary: String
    public let isMissingRate: Bool

    public init(rateText: String, summary: String, isMissingRate: Bool) {
        self.rateText = rateText
        self.summary = summary
        self.isMissingRate = isMissingRate
    }
}

public struct LedgerIOSSplitBalanceSummary: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case awaitingInput
        case autoBackfill(Int64)
        case balanced
        case remaining(Int64)
        case exceeded(Int64)
    }

    public let totalMinor: Int64?
    public let allocatedMinor: Int64
    public let status: Status

    public init(totalMinor: Int64?, allocatedMinor: Int64, status: Status) {
        self.totalMinor = totalMinor
        self.allocatedMinor = allocatedMinor
        self.status = status
    }

    public static func evaluate(totalText: String, lineAmountTexts: [String]) -> Self {
        let trimmedTotal = totalText.trimmingCharacters(in: .whitespacesAndNewlines)
        let totalMinor: Int64? = trimmedTotal.isEmpty
            ? nil
            : Money.parseMinorUnits(trimmedTotal).flatMap { $0 > 0 ? $0 : nil }

        var allocatedMinor: Int64 = 0
        for text in lineAmountTexts {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let value = Money.parseMinorUnits(trimmed), value > 0 else { continue }
            let next = allocatedMinor.addingReportingOverflow(value)
            allocatedMinor = next.overflow ? Int64.max : next.partialValue
        }

        let status: Status
        if let totalMinor {
            let (diff, overflow) = totalMinor.subtractingReportingOverflow(allocatedMinor)
            if overflow {
                status = .exceeded(Int64.max)
            } else if diff == 0 {
                status = .balanced
            } else if diff > 0 {
                status = .remaining(diff)
            } else {
                status = .exceeded(-diff)
            }
        } else {
            status = allocatedMinor > 0 ? .autoBackfill(allocatedMinor) : .awaitingInput
        }

        return Self(totalMinor: totalMinor, allocatedMinor: allocatedMinor, status: status)
    }

    public static func remainderForLine(at index: Int, totalText: String, lineAmountTexts: [String]) -> Int64? {
        guard index >= 0, index < lineAmountTexts.count else { return nil }
        let trimmedTotal = totalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTotal.isEmpty, let totalMinor = Money.parseMinorUnits(trimmedTotal), totalMinor > 0 else {
            return nil
        }

        var otherSum: Int64 = 0
        for (idx, text) in lineAmountTexts.enumerated() where idx != index {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let value = Money.parseMinorUnits(trimmed), value > 0 else { continue }
            let next = otherSum.addingReportingOverflow(value)
            guard !next.overflow else { return nil }
            otherSum = next.partialValue
        }

        let remainder = totalMinor - otherSum
        return remainder > 0 ? remainder : nil
    }
}

public enum LedgerIOSQuickRecordPolicy {
    public static func usesInlineCategories(values: LedgerLocalPreferenceSnapshot.RecordValues) -> Bool {
        values.iosInlineCategories ?? true
    }

    public static func enabledForeignCurrencies(in values: LedgerLocalPreferenceSnapshot.RecordValues) -> [String] {
        guard let enabled = values.enabledCurrencyCodes else { return [] }
        let foreignSet = Set(LedgerRecordCurrencyOptions.foreignCodes).intersection(enabled)
        guard !foreignSet.isEmpty else { return [] }
        var result: [String] = []
        for code in (values.currencyListOrder ?? []) + LedgerRecordCurrencyOptions.foreignCodes {
            if foreignSet.contains(code), !result.contains(code) {
                result.append(code)
            }
        }
        return result
    }

    public static func showsCurrencyCapsule(values: LedgerLocalPreferenceSnapshot.RecordValues, currentCode: String) -> Bool {
        !enabledForeignCurrencies(in: values).isEmpty || currentCode != "CNY"
    }

    public static func selectableCurrencyCodes(values: LedgerLocalPreferenceSnapshot.RecordValues, currentCode: String) -> [String] {
        var codes = ["CNY"] + enabledForeignCurrencies(in: values)
        if currentCode != "CNY",
           LedgerRecordCurrencyOptions.foreignCodes.contains(currentCode),
           !codes.contains(currentCode) {
            codes.append(currentCode)
        }
        return codes
    }

    public static func transferPreview(
        fromCurrency: String,
        toCurrency: String,
        draftCurrencyCode: String?,
        draftExchangeRate: String?,
        draftTransferDestinationRate: String? = nil,
        draftTransferSourceRate: String? = nil,
        inputMinor: Int64?,
        cachedRate: (String) -> String,
        moneyDisplay: LedgerMoneyDisplayOptions
    ) -> LedgerIOSTransferPreview? {
        guard fromCurrency != toCurrency else { return nil }

        let trimmedDraftRate = draftExchangeRate?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        let trimmedTransferDestRate = draftTransferDestinationRate?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        let trimmedTransferSourceRate = draftTransferSourceRate?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty

        if fromCurrency != "CNY" && toCurrency == "CNY" {
            if (draftCurrencyCode ?? "CNY") == "CNY" {
                let sourceRate: String?
                if let explicit = trimmedTransferSourceRate, LedgerCurrency.convert(0, rate: explicit) == 0 {
                    sourceRate = explicit
                } else {
                    let base = cachedRate(fromCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
                    sourceRate = (!base.isEmpty && LedgerCurrency.convert(0, rate: base) == 0)
                        ? LedgerCurrency.reciprocalRate(base) : nil
                }
                guard let sourceRate else {
                    return LedgerIOSTransferPreview(
                        rateText: "",
                        summary: "未设置 \(fromCurrency) 参考汇率 · 点此填写",
                        isMissingRate: true
                    )
                }
                let nativeSource = inputMinor.flatMap { LedgerCurrency.convert($0, rate: sourceRate) }
                let amountText = nativeSource.map { moneyDisplay.currency($0, code: fromCurrency) } ?? "—"
                return LedgerIOSTransferPreview(
                    rateText: sourceRate,
                    summary: "1 CNY = \(sourceRate) \(fromCurrency) · 预计扣款 \(amountText)",
                    isMissingRate: false
                )
            } else {
                let rate = trimmedDraftRate ?? cachedRate(fromCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rate.isEmpty, LedgerCurrency.convert(0, rate: rate) == 0 else {
                    return LedgerIOSTransferPreview(
                        rateText: "",
                        summary: "未设置 \(fromCurrency) 汇率 · 点此填写",
                        isMissingRate: true
                    )
                }
                let converted = inputMinor.flatMap { LedgerCurrency.convert($0, rate: rate) }
                let amountText = converted.map { moneyDisplay.currency($0, code: "CNY") } ?? "—"
                return LedgerIOSTransferPreview(
                    rateText: rate,
                    summary: "1 \(fromCurrency) = \(rate) CNY · 预计到账 \(amountText)",
                    isMissingRate: false
                )
            }
        }

        if fromCurrency == "CNY" && toCurrency != "CNY" {
            let destRate: String?
            let customSummary: Bool
            if let explicit = trimmedTransferDestRate, LedgerCurrency.convert(0, rate: explicit) == 0 {
                destRate = explicit
                customSummary = true
            } else {
                let base = cachedRate(toCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
                destRate = (!base.isEmpty && LedgerCurrency.convert(0, rate: base) == 0)
                    ? LedgerCurrency.reciprocalRate(base) : nil
                customSummary = false
            }
            guard let destRate else {
                return LedgerIOSTransferPreview(
                    rateText: "",
                    summary: "未设置 \(toCurrency) 参考汇率 · 点此填写",
                    isMissingRate: true
                )
            }
            let converted = inputMinor.flatMap { LedgerCurrency.convert($0, rate: destRate) }
            let amountText = converted.map { moneyDisplay.currency($0, code: toCurrency) } ?? "—"
            if customSummary {
                return LedgerIOSTransferPreview(
                    rateText: destRate,
                    summary: "1 CNY = \(destRate) \(toCurrency) · 预计到账 \(amountText)",
                    isMissingRate: false
                )
            }
            let base = cachedRate(toCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
            return LedgerIOSTransferPreview(
                rateText: base,
                summary: "1 \(toCurrency) = \(base) CNY · 预计到账 \(amountText)",
                isMissingRate: false
            )
        }

        let cross: String?
        if let explicit = trimmedTransferDestRate, LedgerCurrency.convert(0, rate: explicit) == 0 {
            cross = explicit
        } else {
            let sourceBase = trimmedDraftRate ?? cachedRate(fromCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
            let destBase = cachedRate(toCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
            cross = LedgerCurrency.crossRate(sourceBaseRate: sourceBase, destinationBaseRate: destBase)
        }
        guard let cross else {
            return LedgerIOSTransferPreview(
                rateText: "",
                summary: "请补充 \(fromCurrency) / \(toCurrency) 汇率",
                isMissingRate: true
            )
        }
        let converted = inputMinor.flatMap { LedgerCurrency.convert($0, rate: cross) }
        let amountText = converted.map { moneyDisplay.currency($0, code: toCurrency) } ?? "—"
        return LedgerIOSTransferPreview(
            rateText: cross,
            summary: "1 \(fromCurrency) = \(cross) \(toCurrency) · 预计到账 \(amountText)",
            isMissingRate: false
        )
    }
}

public struct LedgerMembershipOverview: Equatable, Sendable {
    public struct BenefitItem: Identifiable, Equatable, Sendable {
        public let id: String
        public let chineseTitle: String
        public let englishTitle: String
        public let chineseDetail: String
        public let englishDetail: String
        public let systemImage: String

        public init(id: String, chineseTitle: String, englishTitle: String,
                    chineseDetail: String, englishDetail: String, systemImage: String) {
            self.id = id
            self.chineseTitle = chineseTitle
            self.englishTitle = englishTitle
            self.chineseDetail = chineseDetail
            self.englishDetail = englishDetail
            self.systemImage = systemImage
        }
    }

    public let isPurchaseEnabled: Bool
    public let blocksCoreAccounting: Bool
    public let freeBenefits: [BenefitItem]
    public let proPlannedBenefits: [BenefitItem]
    public let guaranteesChinese: [String]
    public let guaranteesEnglish: [String]

    public static let v1Preview = LedgerMembershipOverview(
        isPurchaseEnabled: true,
        blocksCoreAccounting: false,
        freeBenefits: [
            BenefitItem(id: "free.unlimited", chineseTitle: "无限笔日常记账、语音/OCR 与导入", englishTitle: "Unlimited bookkeeping, voice, OCR & import",
                        chineseDetail: "收支、转账、组合付款、退款报销、语音速记、截图 OCR 与微信/支付宝导入永久免费。",
                        englishDetail: "Unlimited entries, split payments, refunds, voice quick-record, OCR, and CSV imports stay free.",
                        systemImage: "infinity"),
            BenefitItem(id: "free.dashboard", chineseTitle: "周期可视化、统计与资产定制", englishTitle: "Recurring dashboard, stats & asset fields",
                        chineseDetail: "自动归类 5 条、周期计划 5 条（含可视化仪表盘），统计模块与资产卡片字段自由定制。",
                        englishDetail: "5 auto-mapping rules, 5 recurring plans with dashboard, customizable stats and asset cards.",
                        systemImage: "chart.pie"),
            BenefitItem(id: "free.export", chineseTitle: "Excel 导出、完整备份与密码保护", englishTitle: "Excel export, full backup & app lock",
                        chineseDetail: "标准 3 表 Excel 导出、v3 含附件本地备份恢复及本机面容/密码保护永久免费。",
                        englishDetail: "Standard 3-sheet Excel export, v3 complete backups, and Face ID / passcode lock remain free.",
                        systemImage: "externaldrive.badge.checkmark")
        ],
        proPlannedBenefits: [
            BenefitItem(id: "pro.quota", chineseTitle: "无限自动归类与周期计划", englishTitle: "Unlimited auto-mapping & recurring plans",
                        chineseDetail: "解除免费版各 5 条上限，适合多订阅、多固定收支与高频记账用户。",
                        englishDetail: "Remove the 5-item limits for auto-mapping rules and recurring plans.",
                        systemImage: "repeat"),
            BenefitItem(id: "pro.styling", chineseTitle: "全部主题装扮与桌面图标", englishTitle: "All themes, fonts, bill & app icons",
                        chineseDetail: "解锁钴蓝/暖茶/石墨黑主题色板、7 套数字字体、23 类账单图标与 3 套桌面图标。",
                        englishDetail: "Unlock Cobalt/Warm Tea/Graphite palettes, 7 fonts, bill icon styles, and 3 app icons.",
                        systemImage: "paintpalette"),
            BenefitItem(id: "pro.sync", chineseTitle: "多端云同步（暂未开放）", englishTitle: "Cloud sync (coming soon)",
                        chineseDetail: "iCloud / OneDrive 跨端同步规划中，不在首版扣款承诺内。",
                        englishDetail: "iCloud & OneDrive sync are planned and excluded from current billing.",
                        systemImage: "icloud")
        ],
        guaranteesChinese: [
            "核心记账、语音/OCR、账单导入、Excel 导出与 v3 备份恢复永久免费。",
            "会员状态与积分仅保存在受保护设备存储，绝不写入账本或因过期删档。",
            "默认价格由客户端读取 StoreKit 返回值，未来支持服务端动态切换 SKU。"
        ],
        guaranteesEnglish: [
            "Core bookkeeping, voice/OCR, imports, Excel export, and v3 backup/restore stay permanently free.",
            "Membership and points live in device storage only and never alter ledger data.",
            "Prices come from StoreKit at runtime and support server-driven SKU selection."
        ]
    )
}

public struct LedgerSettingsWorkbenchSummary: Equatable, Sendable {
    public let activeBookName: String
    public let activeBookCount: Int
    public let activeAccountCount: Int
    public let activeBookEntryCount: Int
    public let isViewingRestoredCopy: Bool

    public init(
        activeBookName: String,
        activeBookCount: Int,
        activeAccountCount: Int,
        activeBookEntryCount: Int,
        isViewingRestoredCopy: Bool
    ) {
        self.activeBookName = activeBookName
        self.activeBookCount = activeBookCount
        self.activeAccountCount = activeAccountCount
        self.activeBookEntryCount = activeBookEntryCount
        self.isViewingRestoredCopy = isViewingRestoredCopy
    }

    @MainActor
    public static func make(from store: LedgerStore, isViewingRestoredCopy: Bool) -> Self {
        let activeBooks = store.books.filter { !$0.isArchived }
        let activeAccounts = store.accounts.filter { !$0.isArchived && (store.showsHiddenAccountsAndBills || !$0.isHidden) }
        return Self(
            activeBookName: store.activeBook?.name ?? "默认账本",
            activeBookCount: activeBooks.count,
            activeAccountCount: activeAccounts.count,
            activeBookEntryCount: store.entries.count,
            isViewingRestoredCopy: isViewingRestoredCopy
        )
    }
}

public enum LedgerIOSAssetGroupingMode: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case customGroups
    case accountType

    public var id: Self { self }

    public var chineseTitle: String {
        switch self {
        case .customGroups: return "自定义分组"
        case .accountType: return "按账户类型"
        }
    }
}

public struct LedgerIOSAssetGroupSection: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let accounts: [LedgerAccount]
    public let isCustomGroup: Bool
    public let isUngrouped: Bool

    public init(id: String, title: String, accounts: [LedgerAccount], isCustomGroup: Bool, isUngrouped: Bool) {
        self.id = id
        self.title = title
        self.accounts = accounts
        self.isCustomGroup = isCustomGroup
        self.isUngrouped = isUngrouped
    }
}

public enum LedgerIOSAssetGroupingProjection {
    public static let ungroupedSectionID = "ios.assets.ungrouped"
    public static let ungroupedSectionTitle = "未分组账户"

    public static func resolvedMode(preferred: LedgerIOSAssetGroupingMode?, hasCustomGroups: Bool) -> LedgerIOSAssetGroupingMode {
        if let preferred { return preferred }
        return hasCustomGroups ? .customGroups : .accountType
    }

    public static func orderedCustomGroups(customGroups: [LedgerAssetGroup], orderedKeys: [String]) -> [LedgerAssetGroup] {
        var byID: [String: LedgerAssetGroup] = [:]
        for group in customGroups {
            byID[group.id.uuidString] = group
        }
        var seen: Set<UUID> = []
        var result: [LedgerAssetGroup] = []
        for key in orderedKeys {
            if let group = byID[key], seen.insert(group.id).inserted {
                result.append(group)
            }
        }
        for group in customGroups.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            if seen.insert(group.id).inserted {
                result.append(group)
            }
        }
        return result
    }

    public static func sections(
        mode: LedgerIOSAssetGroupingMode,
        accounts: [LedgerAccount],
        customGroups: [LedgerAssetGroup],
        orderedKeys: [String],
        selectedCustomGroupID: UUID? = nil
    ) -> [LedgerIOSAssetGroupSection] {
        switch mode {
        case .accountType:
            let grouped = Dictionary(grouping: accounts, by: \.defaultAssetGroupKey)
            let remaining = grouped.keys.filter { !orderedKeys.contains($0) && !LedgerAccountType.groups.contains($0) }.sorted()
            var seen: Set<String> = []
            let candidateKeys = (orderedKeys + LedgerAccountType.groups + remaining).filter { key in
                grouped[key] != nil && seen.insert(key).inserted
            }
            return candidateKeys.compactMap { key in
                guard let members = grouped[key], !members.isEmpty else { return nil }
                return LedgerIOSAssetGroupSection(
                    id: key,
                    title: key,
                    accounts: members,
                    isCustomGroup: false,
                    isUngrouped: false
                )
            }

        case .customGroups:
            let orderedCustom = orderedCustomGroups(customGroups: customGroups, orderedKeys: orderedKeys)
            let validIDs = Set(orderedCustom.map(\.id))

            if let selectedID = selectedCustomGroupID,
               let target = orderedCustom.first(where: { $0.id == selectedID }) {
                let members = accounts.filter { $0.assetGroupID == target.id }
                return [
                    LedgerIOSAssetGroupSection(
                        id: target.id.uuidString,
                        title: target.name,
                        accounts: members,
                        isCustomGroup: true,
                        isUngrouped: false
                    )
                ]
            }

            var result: [LedgerIOSAssetGroupSection] = []
            for group in orderedCustom {
                let members = accounts.filter { $0.assetGroupID == group.id }
                if !members.isEmpty {
                    result.append(
                        LedgerIOSAssetGroupSection(
                            id: group.id.uuidString,
                            title: group.name,
                            accounts: members,
                            isCustomGroup: true,
                            isUngrouped: false
                        )
                    )
                }
            }

            let ungrouped = accounts.filter { account in
                guard let groupID = account.assetGroupID else { return true }
                return !validIDs.contains(groupID)
            }
            if !ungrouped.isEmpty {
                result.append(
                    LedgerIOSAssetGroupSection(
                        id: ungroupedSectionID,
                        title: ungroupedSectionTitle,
                        accounts: ungrouped,
                        isCustomGroup: false,
                        isUngrouped: true
                    )
                )
            }
            return result
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
