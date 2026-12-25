import CoreFoundation
import Foundation
import ImageIO

public enum BatchReimbursementAllocationMode: String, Codable, CaseIterable, Sendable {
    case fifo, proportional
}
public enum BatchReimbursementFIFODimension: String, Codable, CaseIterable, Sendable {
    case date, eligibleAmount
}
public enum BatchReimbursementFIFOOrder: String, Codable, CaseIterable, Sendable {
    case ascending, descending
}

public struct BatchReimbursementAllocationPolicy: Codable, Equatable, Sendable {
    public var mode: BatchReimbursementAllocationMode
    public var dimension: BatchReimbursementFIFODimension
    public var order: BatchReimbursementFIFOOrder

    public init(mode: BatchReimbursementAllocationMode = .fifo,
                dimension: BatchReimbursementFIFODimension = .date,
                order: BatchReimbursementFIFOOrder = .ascending) {
        self.mode = mode
        self.dimension = dimension
        self.order = order
    }
}

/// Currency rules shared by standalone preference validation and ledger accounting.
public enum LedgerRateValidation {
    public static let codes = ["CNY", "USD", "HKD", "GBP"]

    public static func convert(_ minor: Int64, rate text: String) -> Int64? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard minor >= 0, (1...2).contains(parts.count), !parts[0].isEmpty,
              parts.allSatisfy({ $0.allSatisfy { $0 >= "0" && $0 <= "9" } }),
              parts.count == 1 || (!parts[1].isEmpty && parts[1].count <= 10),
              let rate = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), rate > 0 else { return nil }
        var amount = Decimal(minor), multiplier = rate, result = Decimal(), rounded = Decimal()
        guard NSDecimalMultiply(&result, &amount, &multiplier, .plain) == .noError else { return nil }
        NSDecimalRound(&rounded, &result, 0, .plain)
        guard rounded >= 0 && rounded <= Decimal(Int64.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    public static func isValidCustomRate(_ rate: String, for code: String) -> Bool {
        code != "CNY" && codes.contains(code) && rate.utf8.count <= 32 && convert(1, rate: rate) != nil
    }
}

/// Shared validation rules for the existing system-icon preference surface.
/// Kept in Foundation/ImageIO so the backup codec does not depend on SwiftUI/AppKit.
public enum LedgerSystemIconSpec {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case line, tinted

        public var title: String { self == .line ? "线性" : "浅底彩色" }
    }
    public static let maximumImageBytes = 8 * 1024 * 1024
    static let maximumImagesTotalBytes = 16 * 1024 * 1024
    static let maximumImageSide = 4_096

    static let titles: Set<String> = [
        "报销入账", "报销支出", "报销收入", "退款入账", "退款收入", "转账", "手续费", "优惠",
        "分期本金", "分期利息", "分期创建", "借入", "增加债务", "削减债务", "利息支出",
        "借出", "增加债权", "坏账损失", "利息收入", "账户创建", "余额调整", "其他支出", "其他收入"
    ]

    static func validHex(_ value: String) -> Bool {
        value.utf8.count == 7 && value.first == "#" && value.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}

/// Typed, versioned snapshot of the explicitly supported local app preferences.
/// It never stores an arbitrary UserDefaults domain or applies itself to defaults.
public struct LedgerLocalPreferenceSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    static let maximumRecordPreferenceBytes = 2 * 1024 * 1024
    static let maximumSearchHistoryItems = 20
    static let maximumSearchHistoryItemCharacters = 512
    static let maximumEncodedBytes = 24 * 1024 * 1024

    public static let appLockDelayOptions: [Int] = [0, 60, 300, 900]
    public static let maximumProfileDisplayNameLength = 32
    public static let maximumProfileAvatarBytes = 512 * 1024
    public static let subscriptionRemindDayOptions: [Int] = [1, 3, 7]
    public static let maximumSubscriptionMetaEntries = 256
    public static let profileAvatarSymbols: [String] = [
        "person.crop.circle.fill", "sparkles", "leaf.fill", "cup.and.saucer.fill",
        "building.columns.fill", "wallet.bifold.fill", "star.circle.fill", "seal.fill"
    ]
    public static let visibleOptionTitles: Set<String> = ["账户", "标签", "手续费", "优惠", "报销", "图片"]
    static let deletePositions: Set<String> = ["键盘右下", "键盘左下", "键盘右上"]
    public static let recordPreferencesKey = "ApolloCost.recordPreferences.v1"
    public static let systemIconColorsKey = "ApolloCost.systemIconColors.v1"
    public static let systemIconImagesKey = "ApolloCost.systemIconImages.v1"
    public static let activeBookIDKey = "ApolloCost.activeBookID"
    static let automaticRecurringExecutionKey = "ApolloCost.automaticRecurringExecution.v1"
    static let showsHiddenAccountsAndBillsKey = "ApolloCost.showsHiddenAccountsAndBills"
    static let overviewCycleKey = "ReplicaOverviewCycle.v1"
    public static let searchHistoryKey = "ApolloCost.searchHistory"
    static let knownUserDefaultsKeys = [
        recordPreferencesKey, systemIconColorsKey, systemIconImagesKey, activeBookIDKey,
        showsHiddenAccountsAndBillsKey, overviewCycleKey, searchHistoryKey, automaticRecurringExecutionKey
    ]

    public enum OverviewCycle: String, Codable, Sendable, CaseIterable {
        case week
        case month
        case year

        /// The exact raw values written by the current ReplicaOverviewState.
        public var existingDefaultsValue: String {
            switch self {
            case .week: return "按周统计"
            case .month: return "按月统计"
            case .year: return "按年统计"
            }
        }

        public static func fromExistingDefaultsValue(_ value: String) -> Self? {
            switch value {
            case "按周统计": return .week
            case "按月统计": return .month
            case "按年统计": return .year
            default: return nil
            }
        }
    }

    public enum QuickEntryMode: String, Codable, Sendable, CaseIterable {
        case launchOnly
        case foreground

        var title: String {
            switch self {
            case .launchOnly: return "仅启动时打开"
            case .foreground: return "进入前台时打开"
            }
        }
    }

    public struct RecurringSubscriptionMeta: Codable, Equatable, Sendable {
        public var isSubscription: Bool
        public var autoRenew: Bool
        public var remindDaysBefore: Int?
        public var accentHex: String?

        public init(isSubscription: Bool = true, autoRenew: Bool = true,
                    remindDaysBefore: Int? = 3, accentHex: String? = nil) {
            self.isSubscription = isSubscription
            self.autoRenew = autoRenew
            self.remindDaysBefore = remindDaysBefore
            self.accentHex = accentHex
        }
    }

    /// Mirrors every field and default in the current RecordPreferenceValues DTO.
    public static let maximumMerchantMappingRules = 128

    public struct MerchantMappingRule: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var keyword: String
        public var kind: String
        public var categoryName: String?
        public var accountName: String?

        public init(id: UUID = UUID(), keyword: String, kind: String = "expense",
                    categoryName: String? = nil, accountName: String? = nil) {
            self.id = id
            self.keyword = keyword
            self.kind = kind
            self.categoryName = categoryName
            self.accountName = accountName
        }

        public var isValid: Bool {
            let fields = [keyword, categoryName ?? "", accountName ?? ""]
            let forbidden = CharacterSet.controlCharacters.union(.newlines)
            return ["expense", "income"].contains(kind)
                && !keyword.trimmingCharacters(in: .whitespaces).isEmpty
                && fields.dropFirst().contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                && fields.allSatisfy {
                    $0.rangeOfCharacter(from: forbidden) == nil && $0.trimmingCharacters(in: .whitespaces).count <= 40
                }
        }
    }

    public struct RecordValues: Codable, Equatable, Sendable {
        public var merchantMappingRules: [MerchantMappingRule]? = nil
        public var interfaceLanguage: String? = nil
        public var systemIconStyle: LedgerSystemIconSpec.Style? = nil
        public var automaticRemarks = true
        public var preciseTime = false
        public var largeKeyboard = false
        public var descendingNumbers = false
        public var showsMultiply = true
        public var deletePosition = "键盘右下"
        public var inlineCategories = false
        public var remindsAccount = true
        public var recommendsCategoryAccount = false
        public var recommendsLastAccount = true
        public var allowsHiddenAccounts = false
        public var expenseAccounts: [String: String] = [:]
        public var incomeAccounts: [String: String] = [:]
        public var visibleOptions = ["账户", "标签", "手续费", "优惠"]
        public var appearance: String? = nil
        public var statisticsChartOrder: [String]? = nil
        public var launchIntoEntry: Bool? = nil
        public var quickEntryMode: QuickEntryMode? = nil
        public var dailyReminderMinute: Int? = nil
        public var skipsDailyReminderAfterEntry: Bool? = nil
        public var dailyReminderDismissedDay: Int? = nil
        public var billImagesEnabled: Bool? = nil
        public var billImageQuality: String? = nil
        public var showsBillImages: Bool? = nil
        public var prefersRemarks: Bool? = nil
        public var retainsSearchFilter: Bool? = nil
        public var retainedSearchFilter: Data? = nil
        public var budgetEnabled: Bool? = nil
        public var reimbursementEnabled: Bool? = nil
        public var fuzzyAmountSearch: Bool? = nil
        public var showsReimbursementReceipts: Bool? = nil
        public var pendingReimbursementAllDates: Bool? = nil
        public var batchReimbursementAllocationMode: String?
        public var batchReimbursementFIFODimension: String?
        public var batchReimbursementFIFOOrder: String?

        public var batchReimbursementAllocationPolicy: BatchReimbursementAllocationPolicy {
            get {
                .init(mode: batchReimbursementAllocationMode.flatMap(BatchReimbursementAllocationMode.init) ?? .fifo,
                      dimension: batchReimbursementFIFODimension.flatMap(BatchReimbursementFIFODimension.init) ?? .date,
                      order: batchReimbursementFIFOOrder.flatMap(BatchReimbursementFIFOOrder.init) ?? .ascending)
            }
            set {
                batchReimbursementAllocationMode = newValue.mode.rawValue
                batchReimbursementFIFODimension = newValue.dimension.rawValue
                batchReimbursementFIFOOrder = newValue.order.rawValue
            }
        }
        public var uses24HourTime: Bool? = nil
        public var periodFirstWeekday: Int? = nil
        public var periodMonthStartDay: Int? = nil
        public var recordTimeSelectionStyle: Int? = nil
        public var minimumMoneyFractionDigits: Int? = nil
        public var groupsMoneyDigits: Bool? = nil
        public var showsMoneyDirections: Bool? = nil
        public var showsCurrentCreditBill: Bool? = nil
        public var assetsEnabled: Bool? = nil
        public var assetsOnlyThroughToday: Bool? = nil
        public var assetOwnerBookEnabled: Bool? = nil
        public var recordOptionsStyle: Int? = nil
        public var mainNavigationOrder: [String]? = nil
        public var savingsEnabled: Bool? = nil
        public var recordEntryInNavigation: Bool? = nil
        public var recordCurrencySelectionMode: Int? = nil
        public var defaultRecordCurrencyCode: String? = nil
        public var enabledCurrencyCodes: [String]? = nil
        public var currencyListOrder: [String]? = nil
        public var customCurrencyRates: [String: String]? = nil
        public var showsBorrowShortcuts: Bool? = nil
        public var showBorrowedInAssets: Bool? = nil
        public var showLentInAssets: Bool? = nil
        public var refundsEnabled: Bool? = nil
        public var showsRefundReceipts: Bool? = nil
        public var incomeExpenseColorMode: Int? = nil
        public var colorsBillAmounts: Bool? = nil
        public var categoryStatisticsIconColorMode: Int? = nil
        public var remembersLastRecordKind: Bool? = nil
        public var lastRecordKind: String? = nil
        public var billMarksEnabled: Bool? = nil
        public var expenseDiscountEnabled: Bool? = nil
        public var hidesParentCategoryChoice: Bool? = nil
        public var usesHeatmapCalendar: Bool? = nil
        public var recordNumberFontID: String? = nil
        public var usesCurrentTimeWhenCopying: Bool? = nil
        public var allowsCustomStatisticsRange: Bool? = nil
        public var showsNonConsumptionPeriods: Bool? = nil
        public var templateShortcutsEnabled: Bool? = nil
        public var returnsHomeAfterTemplateEntry: Bool? = nil
        public var iosDockOrder: [String]? = nil
        public var iosDockVisibleItems: [String]? = nil
        public var iosDockAssistantPlacement: String? = nil
        public var showsHomeCalendarHeatmap: Bool? = nil
        public var homeSummaryPrimaryMetric: String? = nil
        public var homeSummaryDisplayCurrencyCode: String? = nil
        public var showsHomePendingReimbursement: Bool? = nil
        public var iosInlineCategories: Bool? = nil
        public var hiddenStatisticsSections: [String]? = nil
        public var assetDisplayCurrencyCode: String? = nil
        public var convertsAssetsToDisplayCurrency: Bool? = nil
        public var showsAssetCardType: Bool? = nil
        public var showsAssetCardCurrency: Bool? = nil
        public var showsAssetCardNote: Bool? = nil
        public var hidesAssetAmounts: Bool? = nil
        public var iosPaletteID: String? = nil
        public var statisticsColorsBalance: Bool? = nil
        public var categoryDisplayStyle: String? = nil
        public var profileDisplayName: String? = nil
        public var profileAvatarSymbol: String? = nil
        public var profileAvatarImageData: Data? = nil
        public var appLockEnabled: Bool? = nil
        public var appLockDelaySeconds: Int? = nil
        public var recurringSubscriptionMeta: [String: RecurringSubscriptionMeta]? = nil

        public init(
            automaticRemarks: Bool = true,
            preciseTime: Bool = false,
            largeKeyboard: Bool = false,
            descendingNumbers: Bool = false,
            showsMultiply: Bool = true,
            deletePosition: String = "键盘右下",
            inlineCategories: Bool = false,
            remindsAccount: Bool = true,
            recommendsCategoryAccount: Bool = false,
            recommendsLastAccount: Bool = true,
            allowsHiddenAccounts: Bool = false,
            expenseAccounts: [String: String] = [:],
            incomeAccounts: [String: String] = [:],
            visibleOptions: [String] = ["账户", "标签", "手续费", "优惠"]
        ) {
            self.automaticRemarks = automaticRemarks
            self.preciseTime = preciseTime
            self.largeKeyboard = largeKeyboard
            self.descendingNumbers = descendingNumbers
            self.showsMultiply = showsMultiply
            self.deletePosition = deletePosition
            self.inlineCategories = inlineCategories
            self.remindsAccount = remindsAccount
            self.recommendsCategoryAccount = recommendsCategoryAccount
            self.recommendsLastAccount = recommendsLastAccount
            self.allowsHiddenAccounts = allowsHiddenAccounts
            self.expenseAccounts = expenseAccounts
            self.incomeAccounts = incomeAccounts
            self.visibleOptions = visibleOptions
        }
    }

    struct SnapshotError: Error, LocalizedError, Equatable {
        enum Code: Equatable {
            case unsupportedVersion
            case invalidSnapshotJSON
            case encodedDataTooLarge
            case recordDataTooLarge
            case invalidStoredType
            case invalidUUID
            case invalidRecordPreferences
            case invalidVisibleOptions
            case invalidDeletePosition
            case tooManyMapEntries
            case invalidIconTitle
            case invalidHexColor
            case iconColorImageConflict
            case iconImageTooLarge
            case iconImagesTooLarge
            case invalidPNG
            case imageDimensionsTooLarge
            case invalidOverviewCycle
            case searchHistoryTooLarge
        }

        let code: Code
        let detail: String

        var errorDescription: String? {
            switch code {
            case .unsupportedVersion: return "本地偏好快照版本不受支持。"
            case .invalidSnapshotJSON: return "本地偏好快照 JSON 无效。"
            case .encodedDataTooLarge: return "偏好快照超过 24 MiB 上限。"
            case .recordDataTooLarge: return "记账偏好数据超过 2 MiB 上限。"
            case .invalidStoredType: return "本地偏好字段类型无效：\(detail)"
            case .invalidUUID: return "偏好中的 UUID 格式无效：\(detail)"
            case .invalidRecordPreferences: return "记账偏好内容无效：\(detail)"
            case .invalidVisibleOptions: return "记账选项列表无效：\(detail)"
            case .invalidDeletePosition: return "键盘删除键位置无效。"
            case .tooManyMapEntries: return "每类账户偏好映射不能超过 512 项。"
            case .invalidIconTitle: return "图标偏好包含不支持的名称：\(detail)"
            case .invalidHexColor: return "图标颜色格式无效：\(detail)"
            case .iconColorImageConflict: return "同一图标不能同时设置颜色和图片：\(detail)"
            case .iconImageTooLarge: return "单张图标图片超过 8 MiB：\(detail)"
            case .iconImagesTooLarge: return "图标图片总大小超过 16 MiB。"
            case .invalidPNG: return "图标必须是可解码的单帧 PNG：\(detail)"
            case .imageDimensionsTooLarge: return "图标图片单边不能超过 4096 像素：\(detail)"
            case .invalidOverviewCycle: return "总览周期值无效：\(detail)"
            case .searchHistoryTooLarge: return "搜索历史超过条数或单条文字上限。"
            }
        }
    }

    public var version: Int
    public var recordPreferences: RecordValues
    public var systemIconColors: [String: String]
    public var systemIconImages: [String: Data]
    public var activeBookID: UUID?
    public struct AutomaticRecurringExecution: Codable, Equatable, Sendable {
        public let ledgerPath: String
        public let bookIDs: [UUID]

        public init(ledgerPath: String, bookIDs: [UUID]) {
            self.ledgerPath = ledgerPath
            self.bookIDs = bookIDs
        }

        var isValid: Bool {
            ledgerPath.hasPrefix("/") && !bookIDs.isEmpty && Set(bookIDs).count == bookIDs.count
        }
    }

    public var automaticRecurringExecution: AutomaticRecurringExecution?
    public var showsHiddenAccountsAndBills: Bool
    public var overviewCycle: OverviewCycle
    public var searchHistory: [String]

    public init(
        version: Int = currentVersion,
        recordPreferences: RecordValues = RecordValues(),
        systemIconColors: [String: String] = [:],
        systemIconImages: [String: Data] = [:],
        activeBookID: UUID? = nil,
        automaticRecurringExecution: AutomaticRecurringExecution? = nil,
        showsHiddenAccountsAndBills: Bool = false,
        overviewCycle: OverviewCycle = .month,
        searchHistory: [String] = []
    ) {
        self.version = version
        self.recordPreferences = recordPreferences
        self.systemIconColors = systemIconColors
        self.systemIconImages = systemIconImages
        self.activeBookID = activeBookID
        self.automaticRecurringExecution = automaticRecurringExecution
        self.showsHiddenAccountsAndBills = showsHiddenAccountsAndBills
        self.overviewCycle = overviewCycle
        self.searchHistory = searchHistory
    }

    /// Captures only the explicitly listed preference keys.
    /// The supplied defaults instance is required; this method never reads `.standard`.
    static func capture(from defaults: UserDefaults) throws -> Self {
        try capture(readValue: { defaults.object(forKey: $0) })
    }

    /// Captures from an explicit key-value source, for a future isolated data-root store.
    /// The closure is queried only for the known keys below.
    public static func capture(readValue: (String) -> Any?) throws -> Self {
        let recordKey = Self.recordPreferencesKey
        let colorKey = Self.systemIconColorsKey
        let imageKey = Self.systemIconImagesKey
        let activeBookKey = Self.activeBookIDKey
        let hiddenAccountsKey = Self.showsHiddenAccountsAndBillsKey
        let overviewCycleKey = Self.overviewCycleKey
        let searchHistoryKey = Self.searchHistoryKey

        let recordPreferences: RecordValues
        if let stored = readValue(recordKey) {
            guard let data = stored as? Data else {
                throw SnapshotError(code: .invalidStoredType, detail: recordKey)
            }
            guard data.count <= maximumRecordPreferenceBytes else {
                throw SnapshotError(code: .recordDataTooLarge, detail: recordKey)
            }
            do { recordPreferences = try JSONDecoder().decode(RecordValues.self, from: data) }
            catch { throw SnapshotError(code: .invalidRecordPreferences, detail: recordKey) }
        } else {
            recordPreferences = RecordValues()
        }

        let colors = try readStringDictionary(value: readValue(colorKey), key: colorKey)
        let images = try readDataDictionary(value: readValue(imageKey), key: imageKey)
        let activeBookID = try readOptionalCanonicalUUID(value: readValue(activeBookKey), key: activeBookKey)
        let automaticRecurringExecution: AutomaticRecurringExecution?
        if let stored = readValue(automaticRecurringExecutionKey) {
            guard let data = stored as? Data, data.count <= maximumRecordPreferenceBytes,
                  let value = try? JSONDecoder().decode(AutomaticRecurringExecution.self, from: data) else {
                throw SnapshotError(code: .invalidStoredType, detail: automaticRecurringExecutionKey)
            }
            automaticRecurringExecution = value
        } else {
            automaticRecurringExecution = nil
        }
        let showsHidden = try readOptionalBoolean(value: readValue(hiddenAccountsKey), key: hiddenAccountsKey) ?? false

        let cycle: OverviewCycle
        if let stored = readValue(overviewCycleKey) {
            guard let value = stored as? String,
                  let decoded = OverviewCycle.fromExistingDefaultsValue(value) else {
                throw SnapshotError(code: .invalidOverviewCycle,
                                    detail: String(describing: stored))
            }
            cycle = decoded
        } else {
            // ReplicaOverviewState falls back to .month when this key is absent.
            cycle = .month
        }

        let history: [String]
        if let stored = readValue(searchHistoryKey) {
            guard let value = stored as? [String] else {
                throw SnapshotError(code: .invalidStoredType, detail: searchHistoryKey)
            }
            history = value
        } else {
            history = []
        }

        let snapshot = Self(
            recordPreferences: recordPreferences,
            systemIconColors: colors,
            systemIconImages: images,
            activeBookID: activeBookID,
            automaticRecurringExecution: automaticRecurringExecution,
            showsHiddenAccountsAndBills: showsHidden,
            overviewCycle: cycle,
            searchHistory: history
        )
        try snapshot.validate()
        _ = try snapshot.encoded()
        return snapshot
    }

    public func validate() throws {
        guard version == Self.currentVersion else { throw SnapshotError(code: .unsupportedVersion, detail: "\(version)") }
        if let automaticRecurringExecution, !automaticRecurringExecution.isValid {
            throw SnapshotError(code: .invalidStoredType, detail: Self.automaticRecurringExecutionKey)
        }
        try Self.validate(recordPreferences)
        try Self.validateIconMaps(colors: systemIconColors, images: systemIconImages)
        try Self.validateSearchHistory(searchHistory)
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumEncodedBytes else {
            throw SnapshotError(code: .encodedDataTooLarge, detail: "\(data.count)")
        }
        return data
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumEncodedBytes else {
            throw SnapshotError(code: .encodedDataTooLarge, detail: "\(data.count)")
        }
        let snapshot: Self
        do { snapshot = try JSONDecoder().decode(Self.self, from: data) }
        catch { throw SnapshotError(code: .invalidSnapshotJSON, detail: "JSON 解码失败") }
        try snapshot.validate()
        return snapshot
    }

    static func validate(_ values: RecordValues) throws {
        if let rules = values.merchantMappingRules {
            guard rules.count <= maximumMerchantMappingRules, rules.allSatisfy(\.isValid) else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "merchantMappingRules")
            }
        }
        if let style = values.categoryDisplayStyle,
           !["parentAndChild", "parentOnly", "childOnly"].contains(style) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "categoryDisplayStyle")
        }
        if let mode = values.batchReimbursementAllocationMode, BatchReimbursementAllocationMode(rawValue: mode) == nil {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "batchReimbursementAllocationMode")
        }
        if let dimension = values.batchReimbursementFIFODimension, BatchReimbursementFIFODimension(rawValue: dimension) == nil {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "batchReimbursementFIFODimension")
        }
        if let order = values.batchReimbursementFIFOOrder, BatchReimbursementFIFOOrder(rawValue: order) == nil {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "batchReimbursementFIFOOrder")
        }
        if let minute = values.dailyReminderMinute, !(0..<1440).contains(minute) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "dailyReminderMinute")
        }
        if let day = values.dailyReminderDismissedDay, !(19000101...21001231).contains(day) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "dailyReminderDismissedDay")
        }
        if let mode = values.recordCurrencySelectionMode, !(0...3).contains(mode) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "recordCurrencySelectionMode")
        }
        let currencyCodes = Set(LedgerRateValidation.codes)
        if let code = values.defaultRecordCurrencyCode, !currencyCodes.contains(code) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "defaultRecordCurrencyCode")
        }
        if let code = values.homeSummaryDisplayCurrencyCode, !currencyCodes.contains(code) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "homeSummaryDisplayCurrencyCode")
        }
        if let codes = values.enabledCurrencyCodes,
           codes.count > 4 || Set(codes).count != codes.count || !codes.allSatisfy(currencyCodes.contains) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "enabledCurrencyCodes")
        }
        if let order = values.currencyListOrder,
           Set(order).count != order.count || !order.allSatisfy(currencyCodes.subtracting(["CNY"]).contains) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "currencyListOrder")
        }
        if let rates = values.customCurrencyRates,
           !rates.allSatisfy({ LedgerRateValidation.isValidCustomRate($0.value, for: $0.key) }) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "customCurrencyRates")
        }
        if let order = values.mainNavigationOrder {
            let roles = Set(["book", "trend", "asset", "saving", "add"])
            guard order.count <= roles.count, Set(order).count == order.count, order.allSatisfy(roles.contains) else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "mainNavigationOrder")
            }
        }
        let dockItems = Set(["book", "trend", "asset", "settings", "saving", "add", "assistant"])
        if let order = values.iosDockOrder {
            guard order.count <= dockItems.count, Set(order).count == order.count, order.allSatisfy(dockItems.contains) else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "iosDockOrder")
            }
        }
        if let visible = values.iosDockVisibleItems {
            guard visible.count <= dockItems.count, Set(visible).count == visible.count, visible.allSatisfy(dockItems.contains) else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "iosDockVisibleItems")
            }
        }
        if let placement = values.iosDockAssistantPlacement,
           !["trailingFloating", "leadingFloating", "inline"].contains(placement) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "iosDockAssistantPlacement")
        }
        if let metric = values.homeSummaryPrimaryMetric,
           !["expense", "income", "balance"].contains(metric) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "homeSummaryPrimaryMetric")
        }
        if let style = values.recordTimeSelectionStyle, !(0...1).contains(style) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "recordTimeSelectionStyle")
        }
        if let style = values.recordOptionsStyle, !(0...1).contains(style) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "recordOptionsStyle")
        }
        if let paletteID = values.iosPaletteID,
           !["celadon", "cobalt", "warmtea", "graphite"].contains(paletteID) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "iosPaletteID")
        }
        if let font = values.recordNumberFontID,
           !["ICDIN-Bold", "Menlo-Bold", "Verdana-Bold", "TrebuchetMS-Bold", "ArialRoundedMTBold", "AppleSDGothicNeo-Bold", "Chalkduster", "ChalkboardSE-Bold"].contains(font) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "recordNumberFontID")
        }
        if let kind = values.lastRecordKind, !["expense", "income", "transfer"].contains(kind) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "lastRecordKind")
        }
        if let mode = values.incomeExpenseColorMode, !(0...2).contains(mode) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "incomeExpenseColorMode")
        }
        if let mode = values.categoryStatisticsIconColorMode, !(0...1).contains(mode) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "categoryStatisticsIconColorMode")
        }
        if let digits = values.minimumMoneyFractionDigits, !(0...5).contains(digits) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "minimumMoneyFractionDigits")
        }
        if let data = values.retainedSearchFilter, data.count > 128 * 1024 {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "retainedSearchFilter")
        }
        if let quality = values.billImageQuality, !["较低", "标准", "清晰"].contains(quality) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "billImageQuality")
        }
        if let hidden = values.hiddenStatisticsSections {
            guard Set(hidden).count == hidden.count, hidden.allSatisfy(LedgerStatisticsSection.defaultOrder.contains) else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "hiddenStatisticsSections")
            }
        }
        if let code = values.assetDisplayCurrencyCode, !LedgerCurrency.codes.contains(code) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "assetDisplayCurrencyCode")
        }
        if let delay = values.appLockDelaySeconds, !appLockDelayOptions.contains(delay) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "appLockDelaySeconds")
        }
        if let metaMap = values.recurringSubscriptionMeta {
            guard metaMap.count <= maximumSubscriptionMetaEntries else {
                throw SnapshotError(code: .tooManyMapEntries, detail: "recurringSubscriptionMeta")
            }
            for (planKey, meta) in metaMap {
                guard isCanonicalUUID(planKey) else {
                    throw SnapshotError(code: .invalidUUID, detail: "recurringSubscriptionMeta.\(planKey)")
                }
                if let remind = meta.remindDaysBefore, !subscriptionRemindDayOptions.contains(remind) {
                    throw SnapshotError(code: .invalidRecordPreferences, detail: "recurringSubscriptionMeta.remindDaysBefore")
                }
                if let hex = meta.accentHex, !LedgerSystemIconSpec.validHex(hex) {
                    throw SnapshotError(code: .invalidHexColor, detail: "recurringSubscriptionMeta.accentHex")
                }
            }
        }
        if let name = values.profileDisplayName {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= maximumProfileDisplayNameLength,
                  !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "profileDisplayName")
            }
        }
        if let symbol = values.profileAvatarSymbol, !profileAvatarSymbols.contains(symbol) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "profileAvatarSymbol")
        }
        if let avatarData = values.profileAvatarImageData {
            guard !avatarData.isEmpty, avatarData.count <= maximumProfileAvatarBytes else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "profileAvatarImageData")
            }
            try validatePNG(avatarData, title: "profileAvatarImageData")
        }
        if let order = values.statisticsChartOrder {
            let valid = Set(["incomeExpense", "categories", "billSummary", "flowTrend", "assetTrend", "transfers", "reimbursements"])
            guard order.count == 7, Set(order) == valid else {
                throw SnapshotError(code: .invalidRecordPreferences, detail: "statisticsChartOrder")
            }
        }
        if let appearance = values.appearance,
           !["跟随系统", "浅色模式", "深色模式"].contains(appearance) {
            throw SnapshotError(code: .invalidRecordPreferences, detail: "appearance")
        }
        guard deletePositions.contains(values.deletePosition) else {
            throw SnapshotError(code: .invalidDeletePosition, detail: values.deletePosition)
        }
        guard values.visibleOptions.count <= visibleOptionTitles.count,
              values.visibleOptions.allSatisfy(visibleOptionTitles.contains),
              Set(values.visibleOptions).count == values.visibleOptions.count else {
            throw SnapshotError(code: .invalidVisibleOptions, detail: values.visibleOptions.joined(separator: ","))
        }
        try validateAccountMap(values.expenseAccounts, field: "expenseAccounts")
        try validateAccountMap(values.incomeAccounts, field: "incomeAccounts")
    }

    private static func validateAccountMap(_ map: [String: String], field: String) throws {
        guard map.count <= 512 else { throw SnapshotError(code: .tooManyMapEntries, detail: field) }
        for (bookString, accountString) in map {
            guard isCanonicalUUID(bookString) else {
                throw SnapshotError(code: .invalidUUID, detail: "\(field).bookID=\(bookString)")
            }
            guard isCanonicalUUID(accountString) else {
                throw SnapshotError(code: .invalidUUID, detail: "\(field).accountID=\(accountString)")
            }
        }
    }

    private static func validateIconMaps(colors: [String: String], images: [String: Data]) throws {
        for title in colors.keys where !LedgerSystemIconSpec.titles.contains(title) {
            throw SnapshotError(code: .invalidIconTitle, detail: title)
        }
        for title in images.keys where !LedgerSystemIconSpec.titles.contains(title) {
            throw SnapshotError(code: .invalidIconTitle, detail: title)
        }
        for (title, value) in colors where !LedgerSystemIconSpec.validHex(value) {
            throw SnapshotError(code: .invalidHexColor, detail: title)
        }
        if let conflict = colors.keys.first(where: { images[$0] != nil }) {
            throw SnapshotError(code: .iconColorImageConflict, detail: conflict)
        }

        var totalBytes = 0
        for (title, data) in images {
            guard !data.isEmpty, data.count <= LedgerSystemIconSpec.maximumImageBytes else {
                throw SnapshotError(code: .iconImageTooLarge, detail: title)
            }
            let sum = totalBytes.addingReportingOverflow(data.count)
            guard !sum.overflow, sum.partialValue <= LedgerSystemIconSpec.maximumImagesTotalBytes else {
                throw SnapshotError(code: .iconImagesTooLarge, detail: "")
            }
            totalBytes = sum.partialValue
        }
        for (title, data) in images {
            try validatePNG(data, title: title)
        }
    }

    private static func validatePNG(_ data: Data, title: String) throws {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard data.count >= 29,
              signature.indices.allSatisfy({ data[$0] == signature[$0] }),
              readUInt32BE(data, at: 8) == 13,
              data[12] == 73, data[13] == 72, data[14] == 68, data[15] == 82 else {
            throw SnapshotError(code: .invalidPNG, detail: title)
        }
        let headerWidth = Int(readUInt32BE(data, at: 16))
        let headerHeight = Int(readUInt32BE(data, at: 20))
        guard headerWidth > 0, headerHeight > 0 else {
            throw SnapshotError(code: .invalidPNG, detail: title)
        }
        guard headerWidth <= LedgerSystemIconSpec.maximumImageSide,
              headerHeight <= LedgerSystemIconSpec.maximumImageSide else {
            throw SnapshotError(code: .imageDimensionsTooLarge, detail: title)
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String?, type == "public.png",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width == headerWidth, height == headerHeight else {
            throw SnapshotError(code: .invalidPNG, detail: title)
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              image.width == width, image.height == height else {
            throw SnapshotError(code: .invalidPNG, detail: title)
        }
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
        (UInt32(data[offset + 1]) << 16) |
        (UInt32(data[offset + 2]) << 8) |
        UInt32(data[offset + 3])
    }

    private static func validateSearchHistory(_ history: [String]) throws {
        guard history.count <= maximumSearchHistoryItems,
              history.allSatisfy({ !$0.isEmpty && $0.count <= maximumSearchHistoryItemCharacters }) else {
            throw SnapshotError(code: .searchHistoryTooLarge, detail: "")
        }
    }

    private static func readStringDictionary(value: Any?, key: String) throws -> [String: String] {
        guard let object = value else { return [:] }
        guard let raw = object as? [String: Any] else {
            throw SnapshotError(code: .invalidStoredType, detail: key)
        }
        var values: [String: String] = [:]
        for (itemKey, value) in raw {
            guard let string = value as? String else {
                throw SnapshotError(code: .invalidStoredType, detail: "\(key).\(itemKey)")
            }
            values[itemKey] = string
        }
        return values
    }

    private static func readDataDictionary(value: Any?, key: String) throws -> [String: Data] {
        guard let object = value else { return [:] }
        guard let raw = object as? [String: Any] else {
            throw SnapshotError(code: .invalidStoredType, detail: key)
        }
        var values: [String: Data] = [:]
        for (itemKey, value) in raw {
            guard let data = value as? Data else {
                throw SnapshotError(code: .invalidStoredType, detail: "\(key).\(itemKey)")
            }
            values[itemKey] = data
        }
        return values
    }

    private static func readOptionalCanonicalUUID(value: Any?, key: String) throws -> UUID? {
        guard let object = value else { return nil }
        guard let string = object as? String, let uuid = UUID(uuidString: string), uuid.uuidString == string else {
            throw SnapshotError(code: .invalidUUID, detail: key)
        }
        return uuid
    }

    private static func readOptionalBoolean(value: Any?, key: String) throws -> Bool? {
        guard let object = value else { return nil }
        guard let number = object as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw SnapshotError(code: .invalidStoredType, detail: key)
        }
        return number.boolValue
    }

    private static func isCanonicalUUID(_ string: String) -> Bool {
        guard let uuid = UUID(uuidString: string) else { return false }
        return uuid.uuidString == string
    }
}

public enum LedgerInterfaceLanguage: String, CaseIterable {
    case system, simplifiedChinese = "zh-Hans", english = "en"

    public init(preference: String?) {
        self = preference.flatMap(Self.init(rawValue:)) ?? .system
    }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        }
    }

    public func resolved(preferredLanguages: [String]) -> Self {
        guard self == .system else { return self }
        let firstCode = preferredLanguages.first?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return firstCode == "en" ? .english : .simplifiedChinese
    }
}

public enum LedgerForegroundReminder {
    public static func dayKey(at date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }

    public static func isDue(minute: Int?, dismissedDay: Int?, skipAfterEntry: Bool,
                      entryDates: [Date], now: Date, calendar: Calendar = .current) -> Bool {
        guard let minute, (0..<1440).contains(minute), dismissedDay != dayKey(at: now, calendar: calendar),
              let due = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now),
              calendar.isDate(due, inSameDayAs: now), now >= due else { return false }
        return !skipAfterEntry || !entryDates.contains { calendar.isDate($0, inSameDayAs: now) && $0 <= now }
    }
}
