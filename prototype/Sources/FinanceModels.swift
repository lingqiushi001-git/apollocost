import CryptoKit
import Foundation

public enum LedgerAccountKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case cash
    case bank
    case wallet
    case prepaid
    case credit
    case investment
    case loan
    case savings
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cash: return "现金"
        case .bank: return "银行卡"
        case .wallet: return "支付钱包"
        case .prepaid: return "储值账户"
        case .credit: return "信用账户"
        case .investment: return "投资账户"
        case .loan: return "借贷账户"
        case .savings: return "储蓄账户"
        case .other: return "其他账户"
        }
    }
}

public enum ReimbursementStatus: String, Codable, CaseIterable {
    case none
    case pending
    case partial
    case completed
    case closed
    case refunded
}

public enum ReimbursementRemainderPolicy: String, Codable, Sendable, CaseIterable, Identifiable {
    case keepPending
    case closeRemainder

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .keepPending: return "保留待报销"
        case .closeRemainder: return "直接结案，差额自付"
        }
    }
}

public struct LedgerCategoryBudget: Codable, Identifiable, Equatable {
    public var categoryID: UUID
    public var amountMinor: Int64
    public var id: UUID { categoryID }

    public init(categoryID: UUID, amountMinor: Int64) {
        self.categoryID = categoryID
        self.amountMinor = amountMinor
    }
}

public struct LedgerPeriodRules: Equatable, Sendable {
    public let firstWeekday: Int
    public let monthStartDay: Int

    public init(firstWeekday: Int? = nil, monthStartDay: Int? = nil) {
        self.firstWeekday = firstWeekday == 1 ? 1 : 2
        self.monthStartDay = monthStartDay.flatMap { (1...28).contains($0) ? $0 : nil } ?? 1
    }

    public func weekCalendar(_ calendar: Calendar = .current) -> Calendar {
        var configured = calendar
        configured.firstWeekday = firstWeekday
        configured.minimumDaysInFirstWeek = 4
        return configured
    }

    public func startOfNamedMonth(_ date: Date, calendar: Calendar = .current) -> Date? {
        guard let start = calendar.dateInterval(of: .month, for: date)?.start,
              let startDay = calendar.date(byAdding: .day, value: monthStartDay - 1, to: start) else { return nil }
        return calendar.startOfDay(for: startDay)
    }

    public func monthInterval(containing date: Date, calendar: Calendar = .current) -> DateInterval? {
        guard let civilMonth = calendar.dateInterval(of: .month, for: date),
              let candidate = startOfNamedMonth(civilMonth.start, calendar: calendar) else { return nil }
        let offset = date < candidate ? -1 : 1
        guard let adjacent = calendar.date(byAdding: .month, value: offset, to: civilMonth.start),
              let boundary = startOfNamedMonth(adjacent, calendar: calendar) else { return nil }
        return date < candidate ? DateInterval(start: boundary, end: candidate)
                                : DateInterval(start: candidate, end: boundary)
    }
}

public enum LedgerBudgetCycle: String, Codable, CaseIterable, Identifiable {
    case week, month, year
    public var id: String { rawValue }
    public var title: String { switch self { case .week: return "周"; case .month: return "月"; case .year: return "年" } }
    public var component: Calendar.Component { switch self { case .week: return .weekOfYear; case .month: return .month; case .year: return .year } }
    public func interval(containing date: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> DateInterval? {
        switch self {
        case .week: return rules.weekCalendar(calendar).dateInterval(of: .weekOfYear, for: date)
        case .month: return rules.monthInterval(containing: date, calendar: calendar)
        case .year: return calendar.dateInterval(of: .year, for: date)
        }
    }
    /// Budget identity stays on the original Monday / civil month-first date.
    /// A Sunday week keeps the identity of the Monday immediately after its start.
    public func storageAnchor(for date: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> Date? {
        guard let start = interval(containing: date, calendar: calendar, rules: rules)?.start else { return nil }
        switch self {
        case .week where rules.firstWeekday == 1: return calendar.date(byAdding: .day, value: 1, to: start)
        case .month: return calendar.dateInterval(of: .month, for: start)?.start
        default: return start
        }
    }
    /// Projects stored period anchors back onto the displayed calendar.
    public func displayStart(forStorageAnchor anchor: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> Date? {
        if self == .month { return rules.startOfNamedMonth(anchor, calendar: calendar) }
        return interval(containing: anchor, calendar: calendar, rules: rules)?.start
    }
    public func key(for date: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> String {
        guard let anchor = storageAnchor(for: date, calendar: calendar, rules: rules) else { return "" }
        let values = calendar.dateComponents([.year, .month, .day], from: anchor)
        return String(format: "%04d-%02d-%02d", values.year ?? 0, values.month ?? 0, values.day ?? 0)
    }
}

public struct LedgerBudgetBalance {
    public let budget: Int64?
    public let spent: Int64
    public let carried: Int64?
    public let excluded: Bool

    public var gross: Int64? {
        if excluded { return 0 }
        guard let carried else { return nil }
        let (value, overflow) = (budget ?? 0).addingReportingOverflow(carried)
        return overflow ? nil : value
    }

    public var remaining: Int64? {
        if excluded { return 0 }
        guard let gross else { return nil }
        let (value, overflow) = gross.subtractingReportingOverflow(spent)
        return overflow ? nil : value
    }

    /// The total overview includes carry. Category rows compare spending to the assigned amount.
    public func usageFraction(includingCarry: Bool) -> Decimal? {
        guard !excluded, let denominator = includingCarry ? gross : budget, denominator > 0 else { return nil }
        return Decimal(spent) / Decimal(denominator)
    }
}

public struct LedgerPeriodBudget: Codable, Equatable {
    public var cycle: LedgerBudgetCycle
    /// A canonical local civil date for the period; "default" is the fallback.
    public var periodKey: String
    public var totalMinor: Int64?
    public var categories: [LedgerCategoryBudget] = []
    public var excludedCategoryIDs: [UUID]?

    public init(cycle: LedgerBudgetCycle, periodKey: String, totalMinor: Int64? = nil,
                categories: [LedgerCategoryBudget] = [], excludedCategoryIDs: [UUID]? = nil) {
        self.cycle = cycle
        self.periodKey = periodKey
        self.totalMinor = totalMinor
        self.categories = categories
        self.excludedCategoryIDs = excludedCategoryIDs
    }
}

public struct LedgerBudgetCarrySettings: Codable, Equatable {
    public var cycle: LedgerBudgetCycle
    public var enabled: Bool
    public var startDate: Date?
    // Missing sign choices represent the original combined switch in older ledgers.
    public var positiveEnabled: Bool? = nil
    public var negativeEnabled: Bool? = nil
    public init(cycle: LedgerBudgetCycle, enabled: Bool, startDate: Date? = nil,
                positiveEnabled: Bool? = nil, negativeEnabled: Bool? = nil) {
        self.cycle = cycle
        self.enabled = enabled
        self.startDate = startDate
        self.positiveEnabled = positiveEnabled
        self.negativeEnabled = negativeEnabled
    }

    public var carriesSurplus: Bool { enabled && positiveEnabled != false }
    public var carriesDeficit: Bool { enabled && negativeEnabled != false }
}

public struct LedgerBook: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var currencyCode: String
    public var symbolName: String
    public var colorHex: String
    public var createdAt: Date
    public var isArchived: Bool
    public var sortOrder: Int
    public var monthlyBudgetMinor: Int64?
    public var categoryBudgets: [LedgerCategoryBudget]?
    public var periodBudgets: [LedgerPeriodBudget]?
    public var budgetCarrySettings: [LedgerBudgetCarrySettings]?
    public var tagGroups: [String]?
    public var tagsEnabled: Bool?
    public var savingsPlans: [LedgerSavingsPlan]?
    var recordAccountOrder: [UUID]?
    var managedAssetGroupOrder: [String]?

    public init(
        id: UUID = UUID(),
        name: String,
        currencyCode: String = "CNY",
        symbolName: String = "book.closed.fill",
        colorHex: String = "#465FFF",
        createdAt: Date = Date(),
        isArchived: Bool = false,
        sortOrder: Int = 0,
        monthlyBudgetMinor: Int64? = nil,
        categoryBudgets: [LedgerCategoryBudget]? = nil,
        periodBudgets: [LedgerPeriodBudget]? = nil
    ) {
        self.id = id
        self.name = name
        self.currencyCode = currencyCode
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.createdAt = createdAt
        self.isArchived = isArchived
        self.sortOrder = sortOrder
        self.monthlyBudgetMinor = monthlyBudgetMinor
        self.categoryBudgets = categoryBudgets
        self.periodBudgets = periodBudgets
    }
}

public struct LedgerCategory: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var bookID: UUID
    public var name: String
    public var kind: EntryKind
    public var parentID: UUID?
    public var symbolName: String
    public var colorHex: String
    public var isArchived: Bool
    public var sortOrder: Int
    // Explicit origin for claim-only taxonomy. Missing legacy values remain ordinary;
    // a user-created category must never disappear just because of its name.
    public var isReimbursementSystemCategory: Bool?
    public var isOrdinaryEntryCategory: Bool { isReimbursementSystemCategory != true }

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        name: String,
        kind: EntryKind,
        parentID: UUID? = nil,
        symbolName: String = "tag.fill",
        colorHex: String = "#808080",
        isArchived: Bool = false,
        sortOrder: Int = 0,
        isReimbursementSystemCategory: Bool? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.kind = kind
        self.parentID = parentID
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.isArchived = isArchived
        self.sortOrder = sortOrder
        self.isReimbursementSystemCategory = isReimbursementSystemCategory
    }
}

public struct LedgerTag: Codable, Identifiable, Equatable {
    public var id: UUID
    public var bookID: UUID
    public var name: String
    public var colorHex: String
    public var sortOrder: Int
    public var groupName: String?
    public var isArchived: Bool?
    public var sharedAcrossBooks: Bool?

    public func isAvailable(in bookID: UUID?) -> Bool { self.bookID == bookID || sharedAcrossBooks == true }

    public init(id: UUID = UUID(), bookID: UUID, name: String, colorHex: String = "#808080", sortOrder: Int = 0, groupName: String? = nil) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.groupName = groupName
    }
}

public struct LedgerSplitLine: Codable, Identifiable, Equatable {
    public var id: UUID
    public var accountID: UUID?
    public var categoryID: UUID?
    public var category: String
    public var amountMinor: Int64

    public init(id: UUID = UUID(), accountID: UUID? = nil, categoryID: UUID? = nil, category: String, amountMinor: Int64) {
        self.id = id
        self.accountID = accountID
        self.categoryID = categoryID
        self.category = category
        self.amountMinor = amountMinor
    }
}

public struct LedgerLocation: Codable, Equatable {
    public var latitude: String
    public var longitude: String
    public var label: String

    public init(latitude: String, longitude: String, label: String = "") {
        self.latitude = latitude
        self.longitude = longitude
        self.label = label
    }
}

public struct LedgerAssetGroup: Codable, Identifiable, Equatable {
    public init(id: UUID = UUID(), name: String, sortOrder: Int) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
    }

    public var id: UUID
    public var name: String
    public var sortOrder: Int
}

public struct LedgerDocument: Codable, Equatable {
    // v5 remains the baseline write format until an extended ledger feature is explicitly used.
    public static let baseSchemaVersion = 5
    static let retainedAccountPostingSchemaVersion = 36
    static let importedRefundFXSchemaVersion = 37
    static let crossCurrencyRefundSchemaVersion = 38
    static let thirdCurrencyRefundSchemaVersion = 39
    static let microRefundSchemaVersion = 40
    static let nativeImportedRefundSchemaVersion = 41
    static let cnyThirdCurrencyRefundSchemaVersion = 42
    static let importHistorySchemaVersion = 43
    static let reimbursablePriceSchemaVersion = 44
    public static let wave2RulesSchemaVersion = 45
    public static let currentSchemaVersion = wave2RulesSchemaVersion

    mutating func requireAllocationSchema() {
        guard entries.contains(where: { $0.isSplitGroupMember || $0.reimbursementAllocationSnapshot != nil }) else { return }
        if schemaVersion < Self.importHistorySchemaVersion, importHistory == nil { importHistory = [] }
        if schemaVersion < LedgerScreenshotImportReceipt.schemaVersion, screenshotImportReceipts == nil {
            screenshotImportReceipts = []
        }
        schemaVersion = max(schemaVersion, Self.wave2RulesSchemaVersion)
    }

    public var schemaVersion: Int
    public var books: [LedgerBook]
    public var accounts: [LedgerAccount]
    public var categories: [LedgerCategory]
    public var tags: [LedgerTag]
    public var entries: [LedgerEntry]
    public var assetGroups: [LedgerAssetGroup]? = nil
    public var installmentPlans: [LedgerInstallmentPlan]? = nil
    public var recurringPlans: [LedgerRecurringPlan]? = nil
    var screenshotImportReceipts: [LedgerScreenshotImportReceipt]? = nil
    public var importHistory: [LedgerImportHistory]? = nil

    public init(
        schemaVersion: Int = Self.baseSchemaVersion,
        books: [LedgerBook],
        accounts: [LedgerAccount],
        categories: [LedgerCategory],
        tags: [LedgerTag],
        entries: [LedgerEntry],
        installmentPlans: [LedgerInstallmentPlan]? = nil,
        recurringPlans: [LedgerRecurringPlan]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.importHistory = schemaVersion >= Self.importHistorySchemaVersion ? [] : nil
        if schemaVersion >= Self.wave2RulesSchemaVersion { self.screenshotImportReceipts = [] }
        self.books = books
        self.accounts = accounts
        self.categories = categories
        self.tags = tags
        self.entries = entries
        self.installmentPlans = installmentPlans
        self.recurringPlans = recurringPlans
        if entries.contains(where: \.isSplitGroupMember) { requireAllocationSchema() }
    }

    public init(schemaVersion: Int = Self.baseSchemaVersion, books: [LedgerBook], accounts: [LedgerAccount],
                categories: [LedgerCategory], tags: [LedgerTag], entries: [LedgerEntry]) {
        self.init(schemaVersion: schemaVersion, books: books, accounts: accounts, categories: categories,
                  tags: tags, entries: entries, installmentPlans: nil, recurringPlans: nil)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, books, accounts, categories, tags, entries, assetGroups, installmentPlans, recurringPlans, screenshotImportReceipts, importHistory
    }

    public init(from decoder: Decoder) throws {
        try self.init(from: decoder, requiresCompleteSections: true)
    }

    init(from decoder: Decoder, requiresCompleteSections: Bool) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        schemaVersion = version
        let requireSections = requiresCompleteSections && version >= Self.baseSchemaVersion

        func records<T: Decodable>(_ type: [T].Type, _ key: CodingKeys) throws -> [T] {
            if requireSections { return try values.decode(type, forKey: key) }
            return try values.decodeIfPresent(type, forKey: key) ?? []
        }

        books = try records([LedgerBook].self, .books)
        accounts = try records([LedgerAccount].self, .accounts)
        categories = try records([LedgerCategory].self, .categories)
        tags = try records([LedgerTag].self, .tags)
        entries = try records([LedgerEntry].self, .entries)
        try LedgerSplitGroup.validate(entries)
        if version < Self.wave2RulesSchemaVersion && entries.contains(where: { $0.isSplitGroupMember || $0.reimbursementAllocationSnapshot != nil }) {
            throw DecodingError.dataCorruptedError(forKey: .entries, in: values,
                debugDescription: "Split groups and allocation snapshots require schema 45")
        }
        if version < Self.reimbursablePriceSchemaVersion && entries.contains(where: { $0.isReimbursable && $0.priceSearchRepresentation != nil }) {
            throw DecodingError.dataCorruptedError(forKey: .entries, in: values,
                debugDescription: "Reimbursable amount search metadata requires schema 44")
        }
        assetGroups = try values.decodeIfPresent([LedgerAssetGroup].self, forKey: .assetGroups)
        installmentPlans = try values.decodeIfPresent([LedgerInstallmentPlan].self, forKey: .installmentPlans)
        recurringPlans = try values.decodeIfPresent([LedgerRecurringPlan].self, forKey: .recurringPlans)
        screenshotImportReceipts = try values.decodeIfPresent([LedgerScreenshotImportReceipt].self, forKey: .screenshotImportReceipts)
        importHistory = try values.decodeIfPresent([LedgerImportHistory].self, forKey: .importHistory)
        try LedgerImportHistory.validate(self)
    }

    public static func starter() -> LedgerDocument {
        let book = LedgerBook(name: "默认账本")
        let accounts = [
            LedgerAccount(name: "现金", openingBalanceMinor: 100_000, bookID: book.id, kind: .cash, sortOrder: 0),
            LedgerAccount(name: "银行卡", openingBalanceMinor: 50_000, bookID: book.id, kind: .bank, sortOrder: 1)
        ]
        let categories = defaultCategories(bookID: book.id)
        return LedgerDocument(books: [book], accounts: accounts, categories: categories, tags: [], entries: [])
    }

    public static func defaultCategories(bookID: UUID) -> [LedgerCategory] {
        let expenseNames = ["餐饮", "购物", "服饰", "日用", "数码", "美妆", "护肤", "应用软件", "住房", "交通", "娱乐", "医疗", "通讯", "汽车", "学习", "办公", "运动", "社交", "人情", "育儿", "宠物", "旅行", "度假", "烟酒", "彩票"]
        let incomeNames = ["工资", "奖金", "加班", "福利", "公积金", "红包", "兼职", "副业", "退税", "投资", "意外收入", "其他"]
        let expenseParents = expenseNames.enumerated().map { LedgerCategory(bookID: bookID, name: $0.element, kind: .expense, sortOrder: $0.offset) }
        // Source: shipped presetCategory.plist, first standard book preset.
        let childNames: [String: [String]] = [
            "餐饮": ["三餐", "零食", "水果", "蔬菜"],
            "住房": ["房租", "维修", "水电费"],
            "交通": ["公交", "地铁", "火车", "飞机", "打车"],
            "医疗": ["门诊", "住院", "疫苗", "体检", "保险"],
            "学习": ["书籍", "教育"],
            "人情": ["家人", "礼金", "礼物", "捐赠"],
        ]
        var children: [LedgerCategory] = []
        for parent in expenseParents {
            for name in childNames[parent.name] ?? [] {
                children.append(LedgerCategory(bookID: bookID, name: name, kind: .expense, parentID: parent.id, sortOrder: expenseParents.count + children.count))
            }
        }
        return expenseParents + children
            + incomeNames.enumerated().map { LedgerCategory(bookID: bookID, name: $0.element, kind: .income, sortOrder: $0.offset) }
            + [LedgerCategory(bookID: bookID, name: EntryKind.transfer.defaultCategory, kind: .transfer, sortOrder: 0), LedgerCategory(bookID: bookID, name: EntryKind.refund.defaultCategory, kind: .refund, sortOrder: 0)]
    }

    mutating func migrateToCurrentSchema() {
        if schemaVersion >= 3 {
            schemaVersion = Self.baseSchemaVersion
            return
        }
        if books.isEmpty {
            books = [LedgerBook(name: "默认账本")]
        }
        if !books.contains(where: { !$0.isArchived }) {
            books.append(LedgerBook(name: "默认账本", sortOrder: books.count))
        }
        let defaultBook = books.first(where: { !$0.isArchived })!
        if categories.isEmpty {
            categories = Self.defaultCategories(bookID: defaultBook.id)
        }

        for index in accounts.indices {
            let normalizedName = accounts[index].name
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if accounts[index].kind == .cash {
                if normalizedName.contains("银行") || normalizedName.contains("bank") {
                    accounts[index].kind = .bank
                } else if normalizedName.contains("支付宝") || normalizedName.contains("微信") || normalizedName.contains("wallet") {
                    accounts[index].kind = .wallet
                } else if normalizedName.contains("信用卡") || normalizedName.contains("credit") {
                    accounts[index].kind = .credit
                } else if normalizedName.contains("储值") || normalizedName.contains("prepaid") {
                    accounts[index].kind = .prepaid
                } else if normalizedName.contains("投资") || normalizedName.contains("investment") {
                    accounts[index].kind = .investment
                } else if normalizedName == "现金" || normalizedName == "cash" {
                    accounts[index].kind = .cash
                } else {
                    accounts[index].kind = .other
                }
            }
            if let bookID = accounts[index].bookID, books.contains(where: { $0.id == bookID }) {
                continue
            }
            accounts[index].bookID = defaultBook.id
        }

        for index in entries.indices {
            if let bookID = entries[index].bookID, books.contains(where: { $0.id == bookID }) {
                continue
            }
            entries[index].bookID = defaultBook.id
        }

        for index in entries.indices {
            let entry = entries[index]
            let bookID = entry.bookID ?? defaultBook.id
            let categoryName = entry.category.isEmpty ? entry.kind.defaultCategory : entry.category
            if let existing = categories.first(where: {
                $0.bookID == bookID && $0.kind == entry.kind && $0.name == categoryName
            }) {
                entries[index].categoryID = existing.id
                entries[index].category = categoryName
            } else {
                let category = LedgerCategory(
                    bookID: bookID,
                    name: categoryName,
                    kind: entry.kind,
                    sortOrder: categories.filter { $0.bookID == bookID && $0.kind == entry.kind }.count
                )
                categories.append(category)
                entries[index].categoryID = category.id
                entries[index].category = categoryName
            }
        }
        schemaVersion = Self.baseSchemaVersion
    }
}

public struct LedgerSavingsMovement: Codable, Identifiable, Equatable {
    public enum Direction: String, Codable {
        case deposit, withdrawal

        public var title: String { self == .deposit ? "存入" : "取出" }

        public func applying(_ amount: Int64, to balance: Int64) -> Int64? {
            guard amount > 0, balance >= 0 else { return nil }
            switch self {
            case .deposit:
                let (sum, overflow) = balance.addingReportingOverflow(amount)
                return overflow ? nil : sum
            case .withdrawal:
                return amount <= balance ? balance - amount : nil
            }
        }
    }

    public let id: UUID
    public let direction: Direction
    public let amountMinor: Int64
    public let date: Date

    public init(id: UUID = UUID(), direction: Direction, amountMinor: Int64, date: Date) {
        self.id = id
        self.direction = direction
        self.amountMinor = amountMinor
        self.date = date
    }
}

enum LedgerImportHistoryAction {
    case preserve
    case append(UUID), appendGroup(UUID)
    case delete(UUID), deleteGroup(UUID)
    case deleteBook(UUID)
}

/// File import history is written together with the entries it identifies.
public struct LedgerImportHistory: Codable, Equatable, Identifiable {
    public let id: UUID
    public let bookID: UUID
    public let fileName: String
    public let sourceType: String
    public let createdAt: Date
    public let entryIDs: [UUID]

    public internal(set) var sourceSubtype: LedgerImportSubtype?
    public internal(set) var sourceHash: String?
    public internal(set) var decision: LedgerImportDecision?
    public internal(set) var validCount: Int?
    public internal(set) var duplicateCount: Int?
    public internal(set) var duplicateIndices: [Int]?
    public internal(set) var rowMappings: [LedgerImportRowMapping]?
    public internal(set) var operationID: UUID?
    var binding: String?
    public internal(set) var decisionDigest: String?

    var batchID: UUID { operationID ?? id }

    static func allocate(originals: [(UUID, Int)], wechat: Bool, book: UUID, batch: UUID,
                         document: LedgerDocument) throws -> [(id: UUID, counter: Int?)] {
        var occupied = Set(document.entries.map(\.id))
        let live = occupied
        for entry in document.entries {
            if let key = entry.importSourceKey, let id = UUID(uuidString: key) { occupied.insert(id) }
        }
        for record in document.importHistory ?? [] {
            occupied.formUnion(record.entryIDs)
            for row in record.rowMappings ?? [] where live.contains(row.actualEntryID) && row.sourceKey != nil {
                occupied.insert(row.originalCandidateID)
            }
        }
        let reserved = Set(originals.map { $0.0 })
        return try originals.map { original, index in
            if occupied.insert(original).inserted { return (original, nil) }
            guard wechat else { throw LedgerImportFailure("流水编号冲突，请重新预览。") }
            for counter in 0..<16 {
                let id = LedgerImportDigest.replicaID(bookID: book, batchID: batch, original: original, index: index, counter: counter)
                if !reserved.contains(id), occupied.insert(id).inserted { return (id, counter) }
            }
            throw LedgerImportFailure("连续 16 个副本编号冲突，整批未导入。")
        }
    }

    static func validate(_ document: LedgerDocument) throws {
        let version = document.schemaVersion
        let marked = document.entries.filter { $0.importSourceKey != nil }
        guard marked.allSatisfy({ entry in
            guard version >= LedgerDocument.wave2RulesSchemaVersion, let key = entry.importSourceKey,
                  let id = UUID(uuidString: key) else { return false }
            return id.uuidString == key && id.uuid.6 >> 4 == 8 && id.uuid.8 >> 6 == 2
        }) else { throw InvalidHistory() }
        if version < LedgerDocument.importHistorySchemaVersion {
            guard document.importHistory == nil else { throw InvalidHistory() }
            return
        }
        guard let records = document.importHistory, records.count <= 10_000,
              Set(records.map(\.id)).count == records.count else { throw InvalidHistory() }
        let live = Dictionary(grouping: document.entries, by: \.id)
        var reserved = Set<UUID>()
        var previous: UUID?
        var seen = Set<UUID>()
        for record in records {
            guard !record.fileName.isEmpty, record.fileName.utf8.count <= 1024,
                  ["csv", "xlsx"].contains(record.sourceType), record.createdAt.timeIntervalSince1970.isFinite,
                  !record.entryIDs.isEmpty, record.entryIDs.count <= 5000,
                  record.entryIDs.allSatisfy({ reserved.insert($0).inserted }) else { throw InvalidHistory() }
            if previous != record.batchID {
                guard seen.insert(record.batchID).inserted else { throw InvalidHistory() }
                previous = record.batchID
            }
        }
        for (batch, group) in Dictionary(grouping: records, by: \.batchID) {
            let first = group[0]
            if first.sourceSubtype == nil {
                guard group.count == 1, first.operationID == nil, first.sourceHash == nil, first.decision == nil,
                      first.validCount == nil, first.duplicateCount == nil, first.duplicateIndices == nil,
                      first.rowMappings == nil, first.binding == nil, first.decisionDigest == nil else { throw InvalidHistory() }
                continue
            }
            guard version >= LedgerDocument.wave2RulesSchemaVersion, first.id == batch,
                  let subtype = first.sourceSubtype, let hash = first.sourceHash, let choice = first.decision,
                  let n = first.validCount, let k = first.duplicateCount, let duplicates = first.duplicateIndices,
                  let binding = first.binding, isDigest(binding), isDigest(hash),
                  first.sourceType == (subtype == .xlsx ? "xlsx" : "csv"),
                  (1...(subtype == .wechat ? 8000 : 5000)).contains(n), (0...n).contains(k), duplicates.count == k,
                  duplicates == Set(duplicates).sorted(), duplicates.allSatisfy({ (1...n).contains($0) }),
                  group.count == (first.operationID == nil ? 1 : 2), group.count == 1 || first.entryIDs.count == 5000
            else { throw InvalidHistory() }
            var mappings: [LedgerImportRowMapping] = []
            for part in group {
                guard part.bookID == first.bookID, part.createdAt == first.createdAt, part.fileName == first.fileName,
                      part.sourceType == first.sourceType, let rows = part.rowMappings, rows.map(\.actualEntryID) == part.entryIDs
                else { throw InvalidHistory() }
                guard first.sourceSubtype == part.sourceSubtype, first.sourceHash == part.sourceHash, first.decision == part.decision,
                      first.validCount == part.validCount, first.duplicateCount == part.duplicateCount,
                      first.duplicateIndices == part.duplicateIndices, first.binding == part.binding,
                      first.decisionDigest == part.decisionDigest, first.operationID == part.operationID else { throw InvalidHistory() }
                mappings += rows
            }
            let excluded = Set(choice == .skipDuplicates ? duplicates : [])
            guard mappings.map(\.logicalIndex) == (1...n).filter({ !excluded.contains($0) }),
                  first.decisionDigest == LedgerImportDigest.decision(binding, batch: batch, book: first.bookID,
                    source: hash, subtype: subtype, choice: choice, count: n, duplicates: duplicates, mappings: mappings)
            else { throw InvalidHistory() }
            for row in mappings {
                let entries = live[row.actualEntryID] ?? []
                guard isDigest(row.fingerprint), entries.count <= 1,
                      entries.allSatisfy({ $0.importSourceKey == row.sourceKey }),
                      row.sourceKey == (subtype == .wechat ? row.originalCandidateID.uuidString : nil),
                      row.isForcedReplica == (row.collisionCounter != nil) else { throw InvalidHistory() }
                if let counter = row.collisionCounter {
                    guard subtype == .wechat, (0..<16).contains(counter), row.actualEntryID != row.originalCandidateID,
                          LedgerImportDigest.replicaID(bookID: first.bookID, batchID: batch, original: row.originalCandidateID,
                            index: row.logicalIndex, counter: counter) == row.actualEntryID else { throw InvalidHistory() }
                } else if row.actualEntryID != row.originalCandidateID { throw InvalidHistory() }
            }
        }
    }

    private static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func validateTransition(from previous: LedgerDocument, to next: LedgerDocument,
                                   action: LedgerImportHistoryAction) throws {
        try validate(previous)
        try validate(next)
        let old = previous.importHistory ?? []
        let new = next.importHistory ?? []
        let before = Set(previous.entries.map(\.id))
        let after = Set(next.entries.map(\.id))
        let prior = Dictionary(grouping: previous.entries, by: \.id)
        var allowed = Set<UUID>()
        switch action {
        case .preserve:
            guard old == new else { throw InvalidHistory() }
        case .append(let id), .appendGroup(let id):
            let parts = Array(new.dropFirst(old.count))
            guard new.starts(with: old), let first = parts.first, first.id == id,
                  parts.allSatisfy({ $0.batchID == id }), let subtype = first.sourceSubtype else { throw InvalidHistory() }
            if case .append = action { guard parts.count == 1 else { throw InvalidHistory() } }
            else if parts.count != 2 { throw InvalidHistory() }
            let rows = parts.flatMap { $0.rowMappings ?? [] }
            let expected = try allocate(originals: rows.map { ($0.originalCandidateID, $0.logicalIndex) },
                wechat: subtype == .wechat, book: first.bookID, batch: id, document: previous)
            allowed = Set(rows.map(\.actualEntryID))
            let inserted = Array(next.entries.dropFirst(previous.entries.count))
            guard next.entries.starts(with: previous.entries), inserted.map(\.id) == rows.map(\.actualEntryID),
                  LedgerCSVImport.historyFingerprints(inserted, in: next) == rows.map(\.fingerprint),
                  zip(rows, expected).allSatisfy({ $0.actualEntryID == $1.id && $0.collisionCounter == $1.counter }),
                  before.isDisjoint(with: allowed), after == before.union(allowed),
                  next.entries.filter({ allowed.contains($0.id) && $0.bookID == first.bookID }).count == allowed.count else {
                throw InvalidHistory()
            }
        case .delete(let id), .deleteGroup(let id):
            let removed = old.filter { $0.batchID == id }
            if case .delete = action { guard removed.count == 1 else { throw InvalidHistory() } }
            else if removed.count != 2 { throw InvalidHistory() }
            let ids = Set(removed.flatMap(\.entryIDs))
            guard new == old.filter({ $0.batchID != id }), after == before || after == before.subtracting(ids) else { throw InvalidHistory() }
        case .deleteBook(let bookID):
            let removed = old.filter { $0.bookID == bookID }
            let ids = Set(removed.flatMap(\.entryIDs))
            guard new == old.filter({ $0.bookID != bookID }),
                  after.isSubset(of: before),
                  before.subtracting(after).allSatisfy({ entryID in
                      ids.contains(entryID) || previous.entries.first(where: { $0.id == entryID })?.bookID == bookID
                  }) else { throw InvalidHistory() }
        }
        let retained = Set(old.flatMap(\.entryIDs))
        for entry in next.entries where !allowed.contains(entry.id) {
            guard !retained.contains(entry.id) || before.contains(entry.id),
                  prior[entry.id]?.first?.importSourceKey == entry.importSourceKey else { throw InvalidHistory() }
        }
    }
    private struct InvalidHistory: LocalizedError {
        var errorDescription: String? { "导入历史缺失或损坏，无法安全读取或写入。" }
    }
}

/// A durable receipt is updated in the same write as its entry. Keep it even
/// if the entry is later edited or deleted, so reopening an image is idempotent.
struct LedgerScreenshotImportReceipt: Codable, Equatable {
    static let schemaVersion = 29
    static let maximumRowsPerImage = 150

    let imageHash: String
    let recognitionHash: String
    let bookID: UUID
    let rowCount: Int
    var confirmedRows: [Int]

    static func validHash(_ hash: String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func validate(_ document: LedgerDocument) throws {
        let receipts = document.screenshotImportReceipts ?? []
        if document.schemaVersion < schemaVersion {
            guard document.screenshotImportReceipts == nil else { throw ValidationError.invalidReceipt }
        } else {
            guard document.screenshotImportReceipts != nil,
                  document.schemaVersion != schemaVersion || !receipts.isEmpty else { throw ValidationError.invalidReceipt }
        }
        var images = Set<String>()
        for receipt in receipts {
            guard validHash(receipt.imageHash), validHash(receipt.recognitionHash),
                  images.insert(receipt.imageHash).inserted,
                  (1...maximumRowsPerImage).contains(receipt.rowCount),
                  !receipt.confirmedRows.isEmpty,
                  receipt.confirmedRows == Array(Set(receipt.confirmedRows)).sorted(),
                  receipt.confirmedRows.allSatisfy({ (0..<receipt.rowCount).contains($0) }) else {
                throw ValidationError.invalidReceipt
            }
        }
    }

    static func validateTransition(from previous: LedgerDocument, to next: LedgerDocument,
                                   deletingBookID: UUID? = nil) throws {
        try validate(previous)
        try validate(next)
        let current = Dictionary(uniqueKeysWithValues: (next.screenshotImportReceipts ?? []).map { ($0.imageHash, $0) })
        for old in previous.screenshotImportReceipts ?? [] {
            if let deletingBookID, old.bookID == deletingBookID {
                guard current[old.imageHash] == nil else { throw ValidationError.invalidReceipt }
                continue
            }
            guard let receipt = current[old.imageHash], old.bookID == receipt.bookID,
                  old.recognitionHash == receipt.recognitionHash, old.rowCount == receipt.rowCount,
                  Set(old.confirmedRows).isSubset(of: receipt.confirmedRows) else {
                throw ValidationError.invalidReceipt
            }
        }
    }

    private enum ValidationError: LocalizedError {
        case invalidReceipt

        var errorDescription: String? { "截图导入回执缺失或损坏，无法安全写入。" }
    }
}

public struct LedgerScreenshotRowIdentity {
    public let imageHash: String
    public let recognitionHash: String
    public let index: Int
    public let count: Int

    public init(imageHash: String, recognitionHash: String, index: Int, count: Int) {
        self.imageHash = imageHash
        self.recognitionHash = recognitionHash
        self.index = index
        self.count = count
    }

    // A manually confirmed, otherwise unrecognized image has a stable one-row
    // receipt. Re-running OCR never generates a second receipt for that image.
    private static let manualRecognitionHash = SHA256.hash(data: Data("ApolloCost.screenshot.manual-single.v1".utf8))
        .map { String(format: "%02x", $0) }.joined()

    public static func manual(imageHash: String) -> Self {
        .init(imageHash: imageHash, recognitionHash: manualRecognitionHash, index: 0, count: 1)
    }
}

public struct LedgerSavingsPlan: Codable, Identifiable, Equatable {
    public static let schemaVersion = 28
    public static let associatedAccountSchemaVersion = 30

    public let id: UUID
    public let name: String
    public let targetMinor: Int64
    public let createdAt: Date
    public var movements: [LedgerSavingsMovement] = []
    // Reference only. Account changes leave historical savings movements intact.
    public var associatedAccountID: UUID? = nil

    public init(id: UUID = UUID(), name: String, targetMinor: Int64, createdAt: Date,
                movements: [LedgerSavingsMovement] = [], associatedAccountID: UUID? = nil) {
        self.id = id
        self.name = name
        self.targetMinor = targetMinor
        self.createdAt = createdAt
        self.movements = movements
        self.associatedAccountID = associatedAccountID
    }

    public var balanceMinor: Int64? {
        var balance: Int64 = 0
        for movement in movements {
            guard let next = movement.direction.applying(movement.amountMinor, to: balance) else { return nil }
            balance = next
        }
        return balance
    }

    public static func validate(_ document: LedgerDocument) throws {
        var planIDs = Set<UUID>()
        var movementIDs = Set<UUID>()
        for book in document.books {
            var names = Set<String>()
            for plan in book.savingsPlans ?? [] {
                guard document.schemaVersion >= schemaVersion, book.currencyCode == "CNY",
                      plan.associatedAccountID == nil || document.schemaVersion >= associatedAccountSchemaVersion,
                      !plan.name.isEmpty, plan.name == plan.name.trimmingCharacters(in: .whitespacesAndNewlines),
                      names.insert(plan.name.lowercased()).inserted,
                      plan.targetMinor > 0, planIDs.insert(plan.id).inserted, plan.balanceMinor != nil,
                      plan.movements.allSatisfy({ movementIDs.insert($0.id).inserted }) else {
                    throw SavingsError.invalidPlan
                }
            }
        }
    }

    public enum SavingsError: LocalizedError {
        case unavailable, scopeChanged, unsupportedCurrency, missingName, duplicateName
        case invalidAmount, missingPlan, insufficientFunds, overflow, invalidPlan, saveFailed(String)
        case unavailableAccount, associationChanged, planChanged

        public var errorDescription: String? {
            switch self {
            case .unavailable: return "本地账本暂时不可写入。"
            case .scopeChanged: return "当前账本已切换，请重新打开存钱计划。"
            case .unsupportedCurrency: return "手动存钱计划目前支持人民币账本。"
            case .missingName: return "请输入计划名称。"
            case .duplicateName: return "当前账本已有同名计划。"
            case .invalidAmount: return "请输入大于零的有效金额。"
            case .missingPlan: return "找不到当前存钱计划。"
            case .insufficientFunds: return "取出金额超过已存金额。"
            case .overflow: return "已存金额超出支持范围。"
            case .invalidPlan: return "存钱计划或存取记录无效。"
            case .unavailableAccount: return "请选择当前账本中可用的人民币资金账户。"
            case .associationChanged: return "关联账户已在其他窗口改变，请重新打开再修改。"
            case .planChanged: return "存钱计划已更改，请重新打开后再操作。"
            case .saveFailed(let reason): return "存钱计划保存失败。\(reason)"
            }
        }
    }
}
