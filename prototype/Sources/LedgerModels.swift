import Foundation
import Combine

public enum EntryDateFilter: String, Codable, CaseIterable, Identifiable {
    case all, currentMonth, previousMonth, currentYear, custom
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "全部日期"
        case .currentMonth: return "本月"
        case .previousMonth: return "上月"
        case .currentYear: return "今年"
        case .custom: return "自定义"
        }
    }
}

public struct LedgerFilterPreset: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var bookID: UUID
    public var name: String
    public var query: String = ""
    public var amountQuery: String = ""
    public var kind: EntryKind?
    public var accountID: UUID?
    public var period: EntryDateFilter = .all
    public var categoryID: UUID?
    public var tagID: UUID?
    public var customStart: Date?
    public var customEnd: Date?

    public init(id: UUID = UUID(), bookID: UUID, name: String, query: String = "", amountQuery: String = "",
                kind: EntryKind? = nil, accountID: UUID? = nil, period: EntryDateFilter = .all,
                categoryID: UUID? = nil, tagID: UUID? = nil, customStart: Date? = nil, customEnd: Date? = nil) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.query = query
        self.amountQuery = amountQuery
        self.kind = kind
        self.accountID = accountID
        self.period = period
        self.categoryID = categoryID
        self.tagID = tagID
        self.customStart = customStart
        self.customEnd = customEnd
    }
}

public enum EntryKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case expense
    case income
    case transfer
    case refund
    case balanceAdjustment

    public static var recordableCases: [EntryKind] { [.expense, .income, .transfer, .refund] }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .expense: return "支出"
        case .income: return "收入"
        case .transfer: return "转账"
        case .refund: return "退款"
        case .balanceAdjustment: return "余额调整"
        }
    }

    public var defaultCategory: String {
        switch self {
        case .expense: return "日常"
        case .income: return "其他收入"
        case .transfer: return "账户互转"
        case .refund: return "消费退款"
        case .balanceAdjustment: return "余额调整"
        }
    }
}

public struct LedgerRecordTemplate: Codable, Identifiable, Equatable {
    public let id: UUID
    public let bookID: UUID
    public var name: String
    public let createdAt: Date
    public var entry: LedgerEntry
    public var splitLines: [LedgerSplitLine]
    public init(bookID: UUID, name: String, source: LedgerEntry, splitLines: [LedgerSplitLine] = []) {
        self.splitLines = splitLines
        self.id = UUID(); self.bookID = bookID; self.name = name; self.createdAt = Date()
        var snapshot = source
        snapshot.id = UUID(); snapshot.date = Date(); snapshot.createdAt = Date(); snapshot.updatedAt = Date()
        snapshot.attachmentPaths = []; snapshot.location = nil; snapshot.sourceExpenseID = nil
        snapshot.recurringPlanID = nil; snapshot.recurringOccurrenceID = nil; snapshot.recurringDayKey = nil
        snapshot.externalRequestID = nil
        snapshot.importSourceKey = nil
        snapshot.splitGroupID = nil; snapshot.splitLineIndex = nil
        snapshot.reimbursementSettled = nil; snapshot.reimbursementBatchID = nil
        snapshot.reimbursementAllocations = nil; snapshot.reimbursementAllocationSnapshot = nil
        snapshot.reimbursementAmountMinor = 0
        snapshot.reimbursementStatus = snapshot.isReimbursable ? .pending : .none
        self.entry = snapshot
    }

    public init(id: UUID, bookID: UUID, name: String, createdAt: Date, entry: LedgerEntry, splitLines: [LedgerSplitLine] = []) {
        self.splitLines = splitLines
        self.id = id; self.bookID = bookID; self.name = name; self.createdAt = createdAt; self.entry = entry
    }
}

public struct LedgerTemplateDraftOrigin {
    public static let bookMismatchMessage = "请回到模板所属账本后再保存。"

    public let bookID: UUID
    public let originalTemplate: LedgerRecordTemplate?

    public init(bookID: UUID, originalTemplate: LedgerRecordTemplate?) {
        self.bookID = bookID
        self.originalTemplate = originalTemplate
    }
}

public struct LedgerBankSection: Identifiable {
    public let id: String
    public let names: [String]
    public var title: String { id == "🔥" ? "常用银行" : id }
}
public enum LedgerBankCatalog {
    public static let common = ["中国银行", "工商银行", "建设银行", "农业银行", "招商银行", "中信银行", "交通银行", "浦发银行", "光大银行", "广发银行", "邮政储蓄银行"]
    public static let sections: [LedgerBankSection] = {
        guard let url = Bundle.main.url(forResource: "banks", withExtension: "json", subdirectory: "ReferenceCatalog"), let data = try? Data(contentsOf: url), let values = try? JSONDecoder().decode([[String: [String]]].self, from: data) else { return [LedgerBankSection(id: "🔥", names: common)] }
        return values.compactMap { section in guard let pair = section.first else { return nil };return LedgerBankSection(id: pair.key, names: pair.value) }
    }()
    public static let names = Set(sections.flatMap(\.names))

    /// Bank names are also used as resource lookup keys by the desktop app.
    public static func acceptsName(_ name: String) -> Bool {
        if names.contains(name) { return true }
        return !name.isEmpty && name.count <= 60 &&
            name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
            name.rangeOfCharacter(from: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))) == nil &&
            !name.contains("..")
    }
}

public struct LedgerAccountType: Identifiable, Equatable {
    public let title: String
    public let group: String
    public let kind: LedgerAccountKind
    public var id: String { title }
    public var requiresBank: Bool { title == "储蓄卡" || title == "信用卡" }
    public var usesDebtBalance: Bool { group == "信用账户" || group == "应付账户" }
    public var icon: String { title == "支付宝" ? "account_5pSv5LuY5a6d" : title == "应收账户" ? "account_应收" : title == "应付账户" ? "account_应付" : "account_" + title }
    // Symbol-only assets need a circular fill; brand artwork includes its own fill.
    public var symbolOnly: Bool { ["现金钱包", "储蓄卡", "信用卡", "贷款", "其他资产", "其他信用", "其他充值卡", "其它理财", "应收账户", "应付账户", "借入", "借出", "其他应收", "其他应付"].contains(title) }
    public static let groups = ["资金账户", "信用账户", "充值账户", "理财账户", "应收账户", "应付账户"]
    public static let all: [LedgerAccountType] = {
        let names = [
            "现金钱包|储蓄卡|支付宝|余额宝|余利宝|小荷包|蚂蚁财富|微信钱包|微信零钱通|腾讯理财通|QQ钱包|抖音钱包|多多钱包|美团钱包|饿了么钱包|飞猪钱包|澳门钱包|数字人民币|京东金融|京东小金库|云闪付|LINE Pay|PayPay|PayPal|PayMe|Paga|Chipper Cash|YouTrip|TNG eWallet|UseTimon|公积金|医保卡|养老金|存折|其他资产",
            "信用卡|贷款|蚂蚁花呗|京东白条|京东金条|借呗|微粒贷|美团借钱|美团月付|抖音放心借|抖音月付|微信分付|备用金|亲情账户|其他信用",
            "公交卡|饭卡|话费|会员卡|加油卡|押金|Apple ID|八达通|澳门通|Suica|ICOCA|PASMO|WOWPASS|Tmoney|天猫超市卡|京东超市卡|京东E卡|其他充值卡",
            "股票|基金|黄金|保险|期货|数字货币|定期存款|其它理财",
            "借出|其他应收", "借入|其他应付"
        ]
        return names.enumerated().flatMap { index, list in
            list.split(separator: "|").map { part in
                let title = String(part)
                let kind: LedgerAccountKind = index == 1 ? .credit : index == 2 ? .prepaid : index == 3 ? .investment : index >= 4 ? .loan : title == "现金钱包" ? .cash : ["储蓄卡", "存折"].contains(title) ? .bank : .wallet
                return LedgerAccountType(title: title, group: groups[index], kind: kind)
            }
        }
    }()
    private static let legacyGroupTypes = [LedgerAccountType(title: "应收账户", group: "应收账户", kind: .loan), LedgerAccountType(title: "应付账户", group: "应付账户", kind: .loan)]
    public static func find(_ id: String?) -> LedgerAccountType? { (all + legacyGroupTypes).first { $0.id == id } }
    public static func legacy(_ kind: LedgerAccountKind) -> LedgerAccountType {
        let name: String
        switch kind { case .cash: name = "现金钱包"; case .bank: name = "储蓄卡";case .wallet: name = "支付宝";case .credit: name = "信用卡";case .prepaid: name = "其他充值卡";case .investment: name = "其它理财";case .loan: name = "应收账户";case .savings: name = "定期存款";case .other: name = "其他资产" }
        return find(name)!
    }
}

public struct CreditBillingCalendar {
    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public var calendar: Calendar = .current

    private func day(_ value: Int, in month: Date) -> Date? {
        guard (1...31).contains(value), let start = calendar.dateInterval(of: .month, for: month)?.start,
              let count = calendar.range(of: .day, in: .month, for: start)?.count else { return nil }
        return calendar.date(byAdding: .day, value: min(value, count) - 1, to: start)
    }

    public func interval(statementMonth: Date, account: LedgerAccount) -> DateInterval? {
        guard let billingDay = account.billingDay,
              let previous = calendar.date(byAdding: .month, value: -1, to: statementMonth),
              var start = day(billingDay, in: previous), var end = day(billingDay, in: statementMonth) else { return nil }
        if account.billingIncludesSameDay == true {
            guard let nextStart = calendar.date(byAdding: .day, value: 1, to: start), let nextEnd = calendar.date(byAdding: .day, value: 1, to: end) else { return nil }
            start = nextStart;end = nextEnd
        }
        return DateInterval(start: start, end: end)
    }

    public func statementMonth(containing date: Date, account: LedgerAccount) -> Date? {
        guard let month = calendar.dateInterval(of: .month, for: date)?.start else { return nil }
        for offset in 0...1 {
            guard let candidate = calendar.date(byAdding: .month, value: offset, to: month), let interval = interval(statementMonth: candidate, account: account) else { continue }
            if date >= interval.start && date < interval.end { return candidate }
        }
        return nil
    }

    public func nextDueDate(account: LedgerAccount, asOf now: Date) -> Date? {
        let today = calendar.startOfDay(for: now)
        guard account.kind == .credit, let month = calendar.dateInterval(of: .month, for: today)?.start else { return nil }
        if let fixed = account.dueDay {
            for offset in 0...2 {
                guard let candidateMonth = calendar.date(byAdding: .month, value: offset, to: month), let candidate = day(fixed, in: candidateMonth) else { continue }
                if candidate >= today { return candidate }
            }
        } else if let after = account.dueAfterDays, (1...31).contains(after), let billing = account.billingDay {
            for offset in -2...2 {
                guard let candidateMonth = calendar.date(byAdding: .month, value: offset, to: month), let bill = day(billing, in: candidateMonth), let candidate = calendar.date(byAdding: .day, value: after, to: bill) else { continue }
                if candidate >= today { return candidate }
            }
        }
        return nil
    }

    public func latestClosedStatement(account: LedgerAccount, asOf now: Date) -> (month: Date, interval: DateInterval)? {
        guard let month = calendar.dateInterval(of: .month, for: now)?.start else { return nil }
        for offset in [0, -1] {
            guard let candidate = calendar.date(byAdding: .month, value: offset, to: month), let interval = interval(statementMonth: candidate, account: account) else { continue }
            if interval.end <= now { return (candidate, interval) }
        }
        return nil
    }

    public func dueDescription(account: LedgerAccount, asOf now: Date) -> String? {
        guard let due = nextDueDate(account: account, asOf: now), let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: due).day else { return nil }
        return days == 0 ? "今天还款" : "\(days)天后还款"
    }

    public static func creditDisplayDebtMinor(from balance: Int64?) -> Int64? {
        balance.flatMap { $0 == Int64.min ? nil : max(0, -$0) }
    }

    public func statementMonthOrCalendarMonth(for date: Date, account: LedgerAccount) -> Date {
        statementMonth(containing: date, account: account)
            ?? calendar.dateInterval(of: .month, for: date)?.start
            ?? date
    }

    public func filterStatementItems<T>(
        _ items: [T],
        date: (T) -> Date,
        account: LedgerAccount,
        unbilled: Bool,
        cutoff: Date?,
        asOf now: Date = Date()
    ) -> [T] {
        guard account.kind == .credit,
              let closed = latestClosedStatement(account: account, asOf: now),
              let openMonth = statementMonth(containing: now, account: account),
              let period = interval(statementMonth: openMonth, account: account) else {
            return items.filter { item in cutoff.map { date(item) < $0 } ?? true }
        }
        if unbilled {
            return items.filter {
                let d = date($0)
                return d >= period.start && d < period.end && d <= now
            }
        }
        return items.filter { date($0) < closed.interval.end }
    }
}

public struct LedgerAccount: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var openingBalanceMinor: Int64
    public var bookID: UUID?
    public var kind: LedgerAccountKind
    public var currencyCode: String
    public var openingCurrencyCode: String? = nil
    public var assetValuationRate: String? = nil
    public var nativeOpeningBalanceMinor: Int64 { (openingCurrencyCode ?? currencyCode) == currencyCode ? openingBalanceMinor : 0 }
    public var openingBalanceDate: Date
    public var sharedAcrossBooks: Bool? = nil
    public var note: String? = nil
    public var includesInAssets: Bool? = nil
    public var selectableForRecords: Bool? = nil
    public var assetGroupID: UUID? = nil
    public var typeIdentifier: String? = nil
    public var bankName: String? = nil
    public var dueAfterDays: Int? = nil
    public var billingIncludesSameDay: Bool? = nil
    public var repaymentReminderMinuteOfDay: Int? = nil
    public var openingRecordDeleted: Bool? = nil
    public var loanOriginEntryID: UUID? = nil
    public var loanDueDate: Date? = nil
    public var customIconName: String? = nil
    public var visibleInAllBooks: Bool? = nil
    public var displayType: LedgerAccountType { LedgerAccountType.find(typeIdentifier) ?? LedgerAccountType.legacy(kind) }
    public var defaultAssetGroupKey: String {
        if typeIdentifier != nil { return displayType.group }
        switch kind { case .credit: return "信用账户"; case .prepaid: return "充值账户"; case .loan: return "借贷账户"; case .investment: return "理财账户"; default: return "资金账户" }
    }
    public var isArchived: Bool
    public var isHidden: Bool
    public var sortOrder: Int
    public var creditLimitMinor: Int64?
    public var billingDay: Int?
    public var dueDay: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        openingBalanceMinor: Int64,
        bookID: UUID? = nil,
        kind: LedgerAccountKind = .cash,
        currencyCode: String = "CNY",
        openingBalanceDate: Date = .distantPast,
        isArchived: Bool = false,
        isHidden: Bool = false,
        sortOrder: Int = 0,
        creditLimitMinor: Int64? = nil,
        billingDay: Int? = nil,
        dueDay: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.openingBalanceMinor = openingBalanceMinor
        self.bookID = bookID
        self.kind = kind
        self.currencyCode = currencyCode
        self.openingBalanceDate = openingBalanceDate
        self.isArchived = isArchived
        self.isHidden = isHidden
        self.sortOrder = sortOrder
        self.creditLimitMinor = creditLimitMinor
        self.billingDay = billingDay
        self.dueDay = dueDay
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, openingBalanceMinor, bookID, kind, currencyCode, openingBalanceDate, openingCurrencyCode, assetValuationRate
        case isArchived, isHidden, sortOrder, creditLimitMinor, billingDay, dueDay, sharedAcrossBooks
        case note, includesInAssets, selectableForRecords, assetGroupID, typeIdentifier, visibleInAllBooks, bankName, dueAfterDays, billingIncludesSameDay, repaymentReminderMinuteOfDay, openingRecordDeleted, loanOriginEntryID, loanDueDate, customIconName
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        openingBalanceMinor = try values.decode(Int64.self, forKey: .openingBalanceMinor)
        bookID = try values.decodeIfPresent(UUID.self, forKey: .bookID)
        kind = try values.decodeIfPresent(LedgerAccountKind.self, forKey: .kind) ?? .cash
        currencyCode = try values.decodeIfPresent(String.self, forKey: .currencyCode) ?? "CNY"
        openingCurrencyCode = try values.decodeIfPresent(String.self, forKey: .openingCurrencyCode)
        assetValuationRate = try values.decodeIfPresent(String.self, forKey: .assetValuationRate)
        openingBalanceDate = try values.decodeIfPresent(Date.self, forKey: .openingBalanceDate) ?? .distantPast
        sharedAcrossBooks = try values.decodeIfPresent(Bool.self, forKey: .sharedAcrossBooks)
        note = try values.decodeIfPresent(String.self, forKey: .note)
        includesInAssets = try values.decodeIfPresent(Bool.self, forKey: .includesInAssets)
        selectableForRecords = try values.decodeIfPresent(Bool.self, forKey: .selectableForRecords)
        assetGroupID = try values.decodeIfPresent(UUID.self, forKey: .assetGroupID)
        typeIdentifier = try values.decodeIfPresent(String.self, forKey: .typeIdentifier)
        bankName = try values.decodeIfPresent(String.self, forKey: .bankName)
        dueAfterDays = try values.decodeIfPresent(Int.self, forKey: .dueAfterDays)
        billingIncludesSameDay = try values.decodeIfPresent(Bool.self, forKey: .billingIncludesSameDay)
        repaymentReminderMinuteOfDay = try values.decodeIfPresent(Int.self, forKey: .repaymentReminderMinuteOfDay)
        openingRecordDeleted = try values.decodeIfPresent(Bool.self, forKey: .openingRecordDeleted)
        loanOriginEntryID = try values.decodeIfPresent(UUID.self, forKey: .loanOriginEntryID)
        loanDueDate = try values.decodeIfPresent(Date.self, forKey: .loanDueDate)
        customIconName = try values.decodeIfPresent(String.self, forKey: .customIconName)
        visibleInAllBooks = try values.decodeIfPresent(Bool.self, forKey: .visibleInAllBooks)
        isArchived = try values.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        isHidden = try values.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        sortOrder = try values.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        creditLimitMinor = try values.decodeIfPresent(Int64.self, forKey: .creditLimitMinor)
        billingDay = try values.decodeIfPresent(Int.self, forKey: .billingDay)
        dueDay = try values.decodeIfPresent(Int.self, forKey: .dueDay)
    }
}

public struct LedgerForeignTransfer: Codable, Equatable {
    public var destinationCurrencyCode: String
    public var destinationAmountMinor: Int64
    public var destinationRate: String
    // Retained for compatibility with older preview documents. DZ evidence
    // establishes that detail visibility follows the comparison currency;
    // the renderer no longer treats this legacy UI flag as authoritative.
    public var showsBaseReference: Bool? = nil
    // v12: a CNY-priced repayment from HKD cash needs a second saved native
    // quote. Keeping it separate avoids reusing a live account valuation rate.
    public var sourceCurrencyCode: String? = nil
    public var sourceAmountMinor: Int64? = nil
    public var sourceRate: String? = nil
    public var hasSourceSnapshot: Bool { sourceCurrencyCode != nil || sourceAmountMinor != nil || sourceRate != nil }
}

public struct LedgerImportedRefundFX: Codable, Equatable {
    public let sourceCurrencyCode: String
    public let sourceAmountMinor: Int64
    public let rateToCNY: String

    public var conversionToCNY: LedgerRefundConversionSnapshot? {
        LedgerRefundConversionSnapshot.make(sourceCurrency: sourceCurrencyCode, targetCurrency: "CNY",
            sourceMinor: sourceAmountMinor, sourceRateToCNY: rateToCNY, targetRateToCNY: "1",
            supportedCurrencies: LedgerCurrency.codes)
    }
}

/// Persisted search-price context and its exact minor-unit validation. The entry
/// decoder uses these rules even when the query engine is not linked.
public enum LedgerPriceSearchPolicy {
    public enum Kind: String, Codable, Sendable {
        case expense, income, transfer
    }

    public struct Context: Codable, Equatable, Sendable {
        public var kind: Kind
        public var currencyCode: String = "CNY"
        public var amountMinor: Int64
        public var discountMinor: Int64 = 0

        public init(kind: Kind, currencyCode: String = "CNY", amountMinor: Int64, discountMinor: Int64 = 0) {
            self.kind = kind
            self.currencyCode = currencyCode
            self.amountMinor = amountMinor
            self.discountMinor = discountMinor
        }
    }

    public static let maximumTextLength = 64

    /// Exact nonnegative two-minor-unit parser. Additional fractional zeros are
    /// accepted only as lexical padding; real third-place precision is refused.
    /// It never round-trips Int64 through Double/Float/NumberFormatter.
    public static func parseMinor(_ text: String) -> Int64? {
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty, bytes.count <= maximumTextLength,
              bytes.allSatisfy({ (48...57).contains($0) || $0 == 46 }) else { return nil }
        let parts = bytes.split(separator: 46, omittingEmptySubsequences: false)
        guard parts.count <= 2, let integral = parts.first, !integral.isEmpty else { return nil }
        let fraction = parts.count == 2 ? Array(parts[1]) : []
        guard parts.count == 1 || !fraction.isEmpty,
              fraction.dropFirst(2).allSatisfy({ $0 == 48 }) else { return nil }
        var whole: UInt64 = 0
        for digit in integral {
            let mul = whole.multipliedReportingOverflow(by: 10)
            guard !mul.overflow else { return nil }
            let add = mul.partialValue.addingReportingOverflow(UInt64(digit - 48))
            guard !add.overflow else { return nil }
            whole = add.partialValue
        }
        let cents = (fraction.first.map { UInt64($0 - 48) } ?? 0) * 10 + (fraction.count > 1 ? UInt64(fraction[1] - 48) : 0)
        let mul = whole.multipliedReportingOverflow(by: 100)
        guard !mul.overflow else { return nil }
        let total = mul.partialValue.addingReportingOverflow(cents)
        guard !total.overflow, total.partialValue <= UInt64(Int64.max) else { return nil }
        return Int64(total.partialValue)
    }

    public static func priceMinor(_ context: Context) -> Int64? {
        guard context.currencyCode == "CNY", context.amountMinor >= 0, context.discountMinor >= 0,
              context.discountMinor <= context.amountMinor else { return nil }
        switch context.kind {
        case .expense:
            let net = context.amountMinor.subtractingReportingOverflow(context.discountMinor)
            return net.overflow ? nil : net.partialValue
        case .income: return context.discountMinor == 0 ? context.amountMinor : nil
        case .transfer: return context.amountMinor
        }
    }
}

/// Optional search metadata, bound to the persisted amount and its price basis.
public struct LedgerPriceSearchRepresentation: Codable, Equatable, Sendable {
    public static let schemaVersion = 27
    public let formatVersion: Int
    public let text: String
    public let context: LedgerPriceSearchPolicy.Context

    public init(formatVersion: Int, text: String, context: LedgerPriceSearchPolicy.Context) {
        self.formatVersion = formatVersion
        self.text = text
        self.context = context
    }

    public func matches(_ current: LedgerPriceSearchPolicy.Context?) -> Bool {
        guard formatVersion == 1, context == current, let expected = LedgerPriceSearchPolicy.priceMinor(context) else {
            return false
        }
        return LedgerPriceSearchPolicy.parseMinor(text) == expected
    }
}

public struct LedgerEntry: Codable, Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    public var kind: EntryKind
    public var amountMinor: Int64
    public var accountID: UUID?
    public var fromAccountID: UUID?
    public var toAccountID: UUID?
    public var feeMinor: Int64
    public var feeAccountID: UUID?
    public var sourceExpenseID: UUID?
    public var category: String
    public var note: String
    public var bookID: UUID?
    public var categoryID: UUID?
    public var tagIDs: [UUID]
    public var currencyCode: String
    public var exchangeRate: String?
    public var originalAmountMinor: Int64?
    public var originalDiscountMinor: Int64? = nil
    public var originalFeeMinor: Int64? = nil
    public var discountMinor: Int64
    public var discountAccountID: UUID?
    public var excludeFromIncomeExpense: Bool
    public var excludeFromBudget: Bool
    public var isReimbursable: Bool
    public var reimbursementStatus: ReimbursementStatus
    public var reimbursementAmountMinor: Int64
    public var relatedLoanAccountID: UUID? = nil
    public internal(set) var reimbursementBatchID: UUID? = nil
    public internal(set) var reimbursementAllocationSnapshot: LedgerReimbursementAllocationSnapshot? = nil
    public internal(set) var reimbursementAllocations: [String: Int64]? = nil
    public internal(set) var reimbursementSettled: Bool? = nil
    public internal(set) var reimbursementAdjustmentReceiptID: UUID? = nil
    public var refundIncomeExcluded: Bool? = nil
    public var importedRefundFX: LedgerImportedRefundFX? = nil
    public var crossCurrencyRefund: LedgerRefundConversionSnapshot? = nil
    public var thirdCurrencyRefundPosting: LedgerRefundAccountPostingSnapshot? = nil
    public var foreignTransfer: LedgerForeignTransfer? = nil
    public internal(set) var installmentPlanID: UUID? = nil
    public internal(set) var installmentTermID: UUID? = nil
    public internal(set) var installmentComponent: LedgerInstallmentEntryComponent? = nil
    public internal(set) var retainedInstallmentContext: LedgerInstallmentRetainedContext? = nil
    public internal(set) var recurringPlanID: UUID? = nil
    public internal(set) var recurringOccurrenceID: UUID? = nil
    public internal(set) var recurringDayKey: String? = nil

    /// Project a plan's civil day into the reporting calendar without changing its stored instant.
    public var accountingDate: Date { accountingDate(in: .current) }

    public func accountingDate(in calendar: Calendar) -> Date {
        guard let key = recurringDayKey, key.utf8.count == 8, let digits = Int(key) else { return date }
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let parts = DateComponents(year: digits / 10000, month: digits / 100 % 100, day: digits % 100)
        return civil.date(from: parts) ?? date
    }
    public internal(set) var priceSearchRepresentation: LedgerPriceSearchRepresentation? = nil
    var externalRequestID: UUID? = nil
    /// Historical postings retained when the entry moves to another book.
    /// These references do not make the accounts available to new records.
    var retainedAccountPostingIDs: [UUID]? = nil
    public internal(set) var importSourceKey: String? = nil
    public internal(set) var splitGroupID: UUID? = nil
    public internal(set) var splitLineIndex: Int? = nil
    public var isSplitGroupMember: Bool { splitGroupID != nil }
    public var attachmentPaths: [String]
    public var location: LedgerLocation?
    public var createdAt: Date
    public var updatedAt: Date

    public var referencedAccountIDs: Set<UUID> {
        switch kind {
        case .expense:
            return Set([accountID, relatedLoanAccountID, discountMinor > 0 ? discountAccountID : nil]
                .compactMap { $0 })
        case .income, .refund, .balanceAdjustment:
            return Set([accountID, relatedLoanAccountID].compactMap { $0 })
        case .transfer:
            return Set([fromAccountID, toAccountID, feeMinor > 0 ? feeAccountID : nil,
                        discountMinor > 0 ? discountAccountID : nil].compactMap { $0 })
        }
    }

    func retainsPosting(to accountID: UUID) -> Bool {
        retainedAccountPostingIDs?.contains(accountID) == true && referencedAccountIDs.contains(accountID)
    }

    mutating func retainAccountPostings(_ ids: Set<UUID>) {
        let retained = referencedAccountIDs.intersection(ids)
        retainedAccountPostingIDs = retained.isEmpty ? nil : retained.sorted { $0.uuidString < $1.uuidString }
    }

    public init(
        id: UUID = UUID(),
        date: Date,
        kind: EntryKind,
        amountMinor: Int64,
        accountID: UUID? = nil,
        fromAccountID: UUID? = nil,
        toAccountID: UUID? = nil,
        feeMinor: Int64 = 0,
        feeAccountID: UUID? = nil,
        sourceExpenseID: UUID? = nil,
        category: String,
        note: String,
        bookID: UUID? = nil,
        categoryID: UUID? = nil,
        tagIDs: [UUID] = [],
        currencyCode: String = "CNY",
        exchangeRate: String? = nil,
        originalAmountMinor: Int64? = nil,
        discountMinor: Int64 = 0,
        discountAccountID: UUID? = nil,
        excludeFromIncomeExpense: Bool = false,
        excludeFromBudget: Bool = false,
        isReimbursable: Bool = false,
        reimbursementStatus: ReimbursementStatus = .none,
        reimbursementAmountMinor: Int64 = 0,
        attachmentPaths: [String] = [],
        location: LedgerLocation? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        externalRequestID: UUID? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.amountMinor = amountMinor
        self.accountID = accountID
        self.fromAccountID = fromAccountID
        self.toAccountID = toAccountID
        self.feeMinor = feeMinor
        self.feeAccountID = feeAccountID
        self.sourceExpenseID = sourceExpenseID
        self.category = category
        self.note = note
        self.bookID = bookID
        self.categoryID = categoryID
        self.tagIDs = tagIDs
        self.currencyCode = currencyCode
        self.exchangeRate = exchangeRate
        self.originalAmountMinor = originalAmountMinor
        self.discountMinor = discountMinor
        self.discountAccountID = discountAccountID
        self.excludeFromIncomeExpense = excludeFromIncomeExpense
        self.excludeFromBudget = excludeFromBudget
        self.isReimbursable = isReimbursable
        self.reimbursementStatus = reimbursementStatus
        self.reimbursementAmountMinor = reimbursementAmountMinor
        self.attachmentPaths = attachmentPaths
        self.location = location
        self.createdAt = createdAt ?? date
        self.updatedAt = updatedAt ?? date
        self.externalRequestID = externalRequestID
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, kind, amountMinor, accountID, fromAccountID, toAccountID, feeMinor
        case feeAccountID, sourceExpenseID, category, note, bookID, categoryID, tagIDs
        case currencyCode, exchangeRate, originalAmountMinor, originalDiscountMinor, originalFeeMinor, discountMinor, discountAccountID
        case excludeFromIncomeExpense, excludeFromBudget, isReimbursable
        case reimbursementStatus, reimbursementAmountMinor, relatedLoanAccountID, reimbursementBatchID, reimbursementAllocations, reimbursementAllocationSnapshot, importSourceKey, splitGroupID, splitLineIndex, attachmentPaths
        case location, createdAt, updatedAt, reimbursementSettled, reimbursementAdjustmentReceiptID, refundIncomeExcluded, foreignTransfer, importedRefundFX, crossCurrencyRefund, thirdCurrencyRefundPosting
        case installmentPlanID, installmentTermID, installmentComponent
        case retainedInstallmentContext
        case recurringPlanID, recurringOccurrenceID, recurringDayKey
        case externalRequestID, priceSearchRepresentation, retainedAccountPostingIDs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        date = try values.decode(Date.self, forKey: .date)
        kind = try values.decode(EntryKind.self, forKey: .kind)
        amountMinor = try values.decode(Int64.self, forKey: .amountMinor)
        accountID = try values.decodeIfPresent(UUID.self, forKey: .accountID)
        fromAccountID = try values.decodeIfPresent(UUID.self, forKey: .fromAccountID)
        toAccountID = try values.decodeIfPresent(UUID.self, forKey: .toAccountID)
        feeMinor = try values.decodeIfPresent(Int64.self, forKey: .feeMinor) ?? 0
        feeAccountID = try values.decodeIfPresent(UUID.self, forKey: .feeAccountID)
        sourceExpenseID = try values.decodeIfPresent(UUID.self, forKey: .sourceExpenseID)
        category = try values.decodeIfPresent(String.self, forKey: .category) ?? ""
        note = try values.decodeIfPresent(String.self, forKey: .note) ?? ""
        bookID = try values.decodeIfPresent(UUID.self, forKey: .bookID)
        categoryID = try values.decodeIfPresent(UUID.self, forKey: .categoryID)
        tagIDs = try values.decodeIfPresent([UUID].self, forKey: .tagIDs) ?? []
        currencyCode = try values.decodeIfPresent(String.self, forKey: .currencyCode) ?? "CNY"
        exchangeRate = try values.decodeIfPresent(String.self, forKey: .exchangeRate)
        originalAmountMinor = try values.decodeIfPresent(Int64.self, forKey: .originalAmountMinor)
        originalDiscountMinor = try values.decodeIfPresent(Int64.self, forKey: .originalDiscountMinor)
        originalFeeMinor = try values.decodeIfPresent(Int64.self, forKey: .originalFeeMinor)
        discountMinor = try values.decodeIfPresent(Int64.self, forKey: .discountMinor) ?? 0
        discountAccountID = try values.decodeIfPresent(UUID.self, forKey: .discountAccountID)
        excludeFromIncomeExpense = try values.decodeIfPresent(Bool.self, forKey: .excludeFromIncomeExpense) ?? false
        excludeFromBudget = try values.decodeIfPresent(Bool.self, forKey: .excludeFromBudget) ?? false
        isReimbursable = try values.decodeIfPresent(Bool.self, forKey: .isReimbursable) ?? false
        reimbursementStatus = try values.decodeIfPresent(ReimbursementStatus.self, forKey: .reimbursementStatus) ?? .none
        reimbursementAmountMinor = try values.decodeIfPresent(Int64.self, forKey: .reimbursementAmountMinor) ?? 0
        relatedLoanAccountID = try values.decodeIfPresent(UUID.self, forKey: .relatedLoanAccountID)
        reimbursementBatchID = try values.decodeIfPresent(UUID.self, forKey: .reimbursementBatchID)
        reimbursementAllocationSnapshot = try values.decodeIfPresent(LedgerReimbursementAllocationSnapshot.self, forKey: .reimbursementAllocationSnapshot)
        reimbursementAllocations = try values.decodeIfPresent([String: Int64].self, forKey: .reimbursementAllocations)
        reimbursementSettled = try values.decodeIfPresent(Bool.self, forKey: .reimbursementSettled)
        reimbursementAdjustmentReceiptID = try values.decodeIfPresent(UUID.self, forKey: .reimbursementAdjustmentReceiptID)
        foreignTransfer = try values.decodeIfPresent(LedgerForeignTransfer.self, forKey: .foreignTransfer)
        installmentPlanID = try values.decodeIfPresent(UUID.self, forKey: .installmentPlanID)
        installmentTermID = try values.decodeIfPresent(UUID.self, forKey: .installmentTermID)
        installmentComponent = try values.decodeIfPresent(LedgerInstallmentEntryComponent.self, forKey: .installmentComponent)
        retainedInstallmentContext = try values.decodeIfPresent(LedgerInstallmentRetainedContext.self, forKey: .retainedInstallmentContext)
        recurringPlanID = try values.decodeIfPresent(UUID.self, forKey: .recurringPlanID)
        recurringOccurrenceID = try values.decodeIfPresent(UUID.self, forKey: .recurringOccurrenceID)
        recurringDayKey = try values.decodeIfPresent(String.self, forKey: .recurringDayKey)
        externalRequestID = try values.decodeIfPresent(UUID.self, forKey: .externalRequestID)
        retainedAccountPostingIDs = try values.decodeIfPresent([UUID].self, forKey: .retainedAccountPostingIDs)
        refundIncomeExcluded = try values.decodeIfPresent(Bool.self, forKey: .refundIncomeExcluded)
        importedRefundFX = try values.decodeIfPresent(LedgerImportedRefundFX.self, forKey: .importedRefundFX)
        crossCurrencyRefund = try values.decodeIfPresent(LedgerRefundConversionSnapshot.self, forKey: .crossCurrencyRefund)
        thirdCurrencyRefundPosting = try values.decodeIfPresent(LedgerRefundAccountPostingSnapshot.self, forKey: .thirdCurrencyRefundPosting)
        enum RemovedKeys: CodingKey { case splitLines }
        let removed = try decoder.container(keyedBy: RemovedKeys.self)
        if removed.contains(.splitLines), try !removed.decodeNil(forKey: .splitLines),
           (try? removed.nestedUnkeyedContainer(forKey: .splitLines).isAtEnd) != true {
            throw DecodingError.dataCorruptedError(forKey: .splitLines, in: removed,
                debugDescription: "账单含已停用的组合付款分行，无法读取。")
        }
        importSourceKey = try values.decodeIfPresent(String.self, forKey: .importSourceKey)
        splitGroupID = try values.decodeIfPresent(UUID.self, forKey: .splitGroupID)
        splitLineIndex = try values.decodeIfPresent(Int.self, forKey: .splitLineIndex)
        attachmentPaths = try values.decodeIfPresent([String].self, forKey: .attachmentPaths) ?? []
        location = try values.decodeIfPresent(LedgerLocation.self, forKey: .location)
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? date
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? date
        priceSearchRepresentation = try values.decodeIfPresent(LedgerPriceSearchRepresentation.self, forKey: .priceSearchRepresentation)
        if let metadata = priceSearchRepresentation, !metadata.matches(retainedSearchPriceContext) {
            throw DecodingError.dataCorruptedError(forKey: .priceSearchRepresentation, in: values,
                debugDescription: "Invalid amount search representation")
        }
    }
}

extension LedgerEntry {
    /// Shared by manual entry and import. The entry initially carries the refund currency and its base value.
    mutating func captureRefundCurrency(for expense: LedgerEntry, account: LedgerAccount?,
                                        accountRate: (String) -> String?) -> String? {
        let refundCurrency = currencyCode
        guard refundCurrency != expense.currencyCode else { return nil }
        guard let account, let original = refundCurrency == "CNY" ? amountMinor : originalAmountMinor,
              let rate = refundCurrency == "CNY" ? "1" : exchangeRate,
              let targetRate = expense.currencyCode == "CNY" ? "1" : expense.exchangeRate,
              let conversion = LedgerRefundConversionSnapshot.make(sourceCurrency: refundCurrency,
                  targetCurrency: expense.currencyCode, sourceMinor: original, sourceRateToCNY: rate,
                  targetRateToCNY: targetRate, supportedCurrencies: LedgerCurrency.codes),
              conversion.baseMinor == amountMinor else { return "不同币种退款需要可用到账账户及有效汇率。" }
        if account.currencyCode != "CNY" {
            guard account.kind != .credit, account.kind != .loan else { return "外币退款需要可用普通账户。" }
            if account.currencyCode == expense.currencyCode && conversion.roundedTargetMinor == 0 {
                return "退款折算后不足到账账户最小金额，无法安全入账。"
            }
            if account.currencyCode != expense.currencyCode &&
                !(expense.currencyCode == "CNY" && account.currencyCode == refundCurrency) {
                guard let quote = accountRate(account.currencyCode),
                      let posting = LedgerRefundAccountPostingSnapshot.make(refund: conversion,
                          accountCurrency: account.currencyCode, accountRateToCNY: quote,
                          supportedCurrencies: LedgerCurrency.codes) else { return "到账币种汇率无效或金额不足最小单位。" }
                thirdCurrencyRefundPosting = posting
            }
        }
        currencyCode = expense.currencyCode
        if expense.currencyCode == "CNY" {
            importedRefundFX = LedgerImportedRefundFX(sourceCurrencyCode: refundCurrency,
                                                      sourceAmountMinor: original, rateToCNY: rate)
            originalAmountMinor = nil
            exchangeRate = nil
        } else {
            crossCurrencyRefund = conversion
            originalAmountMinor = conversion.roundedTargetMinor
            exchangeRate = targetRate
        }
        return nil
    }

    /// The stored lexical form can survive a temporary reimbursement flag,
    /// but it is not used for searching while that flag is enabled.
    public var retainedSearchPriceContext: LedgerPriceSearchPolicy.Context? {
        guard let priceKind = LedgerPriceSearchPolicy.Kind(rawValue: kind.rawValue),
              currencyCode == "CNY", originalAmountMinor == nil, foreignTransfer == nil,
              !isSplitGroupMember, sourceExpenseID == nil,
              !isReimbursementReceipt, !isReimbursementAdjustment, relatedLoanAccountID == nil,
              installmentPlanID == nil, installmentTermID == nil, installmentComponent == nil,
              retainedInstallmentContext == nil, !isRecurringOwned, externalRequestID == nil else { return nil }
        return .init(kind: priceKind, currencyCode: currencyCode, amountMinor: amountMinor,
                     discountMinor: kind == .expense ? discountMinor : 0)
    }

    public var isInstallmentInterest: Bool {
        kind == .expense && (installmentComponent == .interest || retainedInstallmentContext?.component == .interest)
    }
    public var isInstallmentOwned: Bool { installmentPlanID != nil || installmentTermID != nil || installmentComponent != nil }
    public var isRecurringOwned: Bool { recurringPlanID != nil || recurringOccurrenceID != nil || recurringDayKey != nil }
    public var isSettledReimbursement: Bool {
        [.completed, .closed].contains(reimbursementStatus) || (reimbursementStatus == .refunded && reimbursementSettled == true)
    }
    public var isReimbursementAdjustment: Bool { reimbursementAdjustmentReceiptID != nil }
    public var isReimbursementReceipt: Bool { kind == .income && !claimSourceIDs.isEmpty }
    public var isGroupedReimbursementReceipt: Bool { isReimbursementReceipt && claimSourceIDs.count > 1 }
    public func groupedReimbursementReceipt(in entries: [LedgerEntry]) -> LedgerEntry? {
        if isGroupedReimbursementReceipt { return self }
        return entries.first {
            $0.id == reimbursementAdjustmentReceiptID && $0.bookID == bookID && $0.isGroupedReimbursementReceipt
        }
    }
    public func groupedReimbursementSubtitle(in entries: [LedgerEntry]) -> String? {
        guard let receipt = groupedReimbursementReceipt(in: entries) else { return nil }
        let prefix = isReimbursementReceipt ? "共\(receipt.claimSourceIDs.count)笔" : "批量报销\(receipt.claimSourceIDs.count)笔"
        return prefix + (note.isEmpty ? "" : " · " + note)
    }
    public var isSingleSourceReimbursementReceipt: Bool {
        isReimbursementReceipt && claimSourceIDs.count == 1 && reimbursementBatchID == nil && reimbursementAllocations == nil
    }
    public func reimbursementBadge(in entries: [LedgerEntry], forSearch: Bool = false) -> String? {
        guard kind == .expense, isReimbursable else { return nil }
        if reimbursementStatus == .pending { return "待报销" }
        let receipts = entries.filter { $0.isClaimIncome(for: id) }
        if reimbursementStatus == .completed, receipts.count == 1, receipts[0].isGroupedReimbursementReceipt { return "已报销" }
        if reimbursementStatus == .completed, reimbursementAmountMinor == amountMinor,
           receipts.count == 1, receipts[0].amountMinor == amountMinor { return "全额报销" }
        if reimbursementStatus == .completed, reimbursementSettled == true,
           currencyCode == "CNY", receipts.count == 1, receipts[0].isSingleSourceReimbursementReceipt {
            return (forSearch ? "已报销 " : "报销入账 ") + Money.display(receipts[0].amountMinor)
        }
        return nil
    }
    public var claimSourceIDs: Set<UUID> {
        guard kind == .income else { return [] }
        if let reimbursementAllocations { return Set(reimbursementAllocations.keys.compactMap(UUID.init(uuidString:))) }
        return Set(sourceExpenseID.map { [$0] } ?? [])
    }
    public func isClaimIncome(for id: UUID) -> Bool { claimSourceIDs.contains(id) }
    public func claimAmount(for id: UUID) -> Int64 { reimbursementAllocations?[id.uuidString] ?? (sourceExpenseID == id ? amountMinor : 0) }
}

public struct LedgerSearchEntryIdentity: Hashable, Identifiable {
    public let bookID: UUID?
    public let entryID: UUID
    public var id: Self { self }

    public init(_ entry: LedgerEntry) {
        self.init(bookID: entry.bookID, entryID: entry.id)
    }

    public init(bookID: UUID?, entryID: UUID) {
        self.bookID = bookID
        self.entryID = entryID
    }

    public func resolveUnique(in entries: [LedgerEntry]) -> LedgerEntry? {
        guard let bookID else { return nil }
        let matches = entries.lazy.filter { $0.id == entryID && $0.bookID == bookID }.prefix(2)
        guard matches.count == 1 else { return nil }
        return matches.first
    }
}

enum LedgerSheet: Identifiable {
    case entry(UUID?, UUID?)
    case entryOnDate(Date)
    case entryTemplate(UUID, Date)
    case reimbursement(UUID)
    case reimbursements
    case balanceAdjustment(UUID)
    case accounts
    case books
    case categories
    case tags
    case budget(Date)

    var id: String {
        switch self {
        case .entry(let entryID, let defaultAccountID):
            return "entry-\(entryID?.uuidString ?? "new")-\(defaultAccountID?.uuidString ?? "default")"
        case .entryOnDate(let date): return "entry-date-\(date.timeIntervalSince1970)"
        case .entryTemplate(let id, let date): return "entry-template-\(id)-\(date.timeIntervalSince1970)"
        case .reimbursements: return "reimbursements"
        case .reimbursement(let expenseID): return "reimbursement-\(expenseID.uuidString)"
        case .balanceAdjustment(let accountID): return "balance-adjustment-\(accountID.uuidString)"
        case .accounts: return "accounts"
        case .books: return "books"
        case .categories: return "categories"
        case .tags: return "tags"
        case .budget(let date): return "budget-\(date.timeIntervalSince1970)"
        }
    }
}

public enum Money {
    public static func safeSubtract(_ lhs: Int64, _ rhs: Int64) -> Int64? {
        let result = lhs.subtractingReportingOverflow(rhs)
        return result.overflow ? nil : result.partialValue
    }

    public static func saturatedSubtract(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        boundedMinor(Decimal(lhs) - Decimal(rhs))
    }

    public static func safeSum<S: Sequence>(_ values: S) -> Int64? where S.Element == Int64 {
        var total: Int64 = 0
        for value in values {
            let next = total.addingReportingOverflow(value)
            guard !next.overflow else { return nil }
            total = next.partialValue
        }
        return total
    }

    public static func saturatedSum<S: Sequence>(_ values: S) -> Int64 where S.Element == Int64 {
        boundedMinor(values.reduce(Decimal(0)) { $0 + Decimal($1) })
    }

    public static func boundedMinor(_ minor: Decimal) -> Int64 {
        let bounded = min(Decimal(Int64.max), max(Decimal(Int64.min), minor))
        return NSDecimalNumber(decimal: bounded).int64Value
    }

    public static func percentChange(current: Int64, previous: Int64) -> String? {
        guard current >= 0, previous > 0 else { return nil }
        var value = (Decimal(current) - Decimal(previous)) * 100 / Decimal(previous)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 1, .plain)
        let display = NSDecimalNumber(decimal: rounded).stringValue
        return (rounded > 0 ? "+" : "") + display + "%"
    }

    public static func parseMinorUnits(_ text: String) -> Int64? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              normalized.range(of: #"^\d+(\.\d{1,2})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              amount >= 0 else { return nil }

        var scaled = amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard rounded <= Decimal(Int64.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    public static func inputString(_ minorUnits: Int64) -> String {
        let amount = Decimal(minorUnits) / 100
        return NSDecimalNumber(decimal: amount).stringValue
    }

    public static func parseSignedMinorUnits(_ text: String) -> Int64? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.hasPrefix("-") else { return parseMinorUnits(normalized) }
        guard let magnitude = parseMinorUnits(String(normalized.dropFirst())) else { return nil }
        return -magnitude
    }

    public static func display(_ minorUnits: Int64) -> String {
        let amount = Decimal(minorUnits) / 100
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.currencyCode = "CNY"
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: amount)) ?? "¥\(inputString(minorUnits))"
    }
}

@MainActor final class BalanceAdjustmentDraft: ObservableObject {
    @Published var targetBalanceText: String
    @Published var note = ""
    @Published var validationMessage: String?

    init(currentBalanceMinor: Int64) {
        targetBalanceText = Money.inputString(currentBalanceMinor)
    }
}

public struct EntrySplitDraft: Identifiable, Equatable {
    public var id: UUID
    public var accountID: UUID?
    public var amountText: String
    public var discountText: String

    public init(id: UUID = UUID(), accountID: UUID? = nil, amountText: String = "0", discountText: String = "0") {
        self.id = id
        self.accountID = accountID
        self.amountText = amountText
        self.discountText = discountText
    }

    public static func discountAllocation(in lines: [EntrySplitDraft]) -> (amount: Int64, accountID: UUID?)? {
        var selected: (Int64, UUID?) = (0, nil)
        for line in lines {
            guard let amount = Money.parseMinorUnits(line.amountText), amount > 0,
                  let discount = Money.parseMinorUnits(line.discountText.isEmpty ? "0" : line.discountText),
                  discount >= 0, discount <= amount else { return nil }
            if discount > 0 {
                guard selected.0 == 0, let account = line.accountID else { return nil }
                selected = (discount, account)
            }
        }
        return selected
    }

    public static func editingLines(_ entry: LedgerEntry, lines: [LedgerSplitLine]) -> [EntrySplitDraft] {
        var assigned = false
        return lines.map { line in
            let discount = !assigned && entry.discountAccountID == line.accountID ? entry.discountMinor : 0
            if discount > 0 { assigned = true }
            return EntrySplitDraft(id: line.id, accountID: line.accountID, amountText: Money.inputString(line.amountMinor), discountText: Money.inputString(discount))
        }
    }
}

public enum AmountOperation: String {
    case add = "+", subtract = "−", multiply = "×", divide = "÷"
}

@MainActor public final class EntryDraft: ObservableObject {
    var splitSnapshot: [LedgerEntry] = []
    public var editingAttachmentPaths: [String] {
        splitSnapshot.first?.attachmentPaths ?? editedEntrySnapshot?.attachmentPaths ?? []
    }
    var allowsSignedAmount = false
    var externalRequestID: UUID? = nil
    var externalURLBookID: UUID? = nil
    public internal(set) var templateDraftOrigin: LedgerTemplateDraftOrigin?
    @Published public var kind: EntryKind { didSet { if oldValue != kind { selectedCategoryID = nil } } }
    @Published public var amountText: String { didSet { userEditedAmountText = nil } }
    private(set) var userEditedAmountText: String?
    // Draft-only destination: selecting a book must not mutate the saved record.
    @Published public var targetBookID: UUID? = nil
    @Published public var feeText: String
    @Published public var date: Date
    @Published public var accountID: UUID?
    @Published public var fromAccountID: UUID?
    @Published public var toAccountID: UUID?
    @Published public var feeAccountID: UUID?
    @Published public var discountAccountID: UUID?
    @Published public var isSplitPayment: Bool
    @Published public var splitLines: [EntrySplitDraft]
    @Published public var sourceExpenseID: UUID?
    @Published public var discountText: String
    @Published public var excludeFromIncomeExpense: Bool
    @Published public var excludeFromBudget: Bool
    @Published public var isReimbursable: Bool
    @Published public var category: String { didSet { selectedCategoryID = nil } }
    public private(set) var selectedCategoryID: UUID?
    @Published public var tagIDs: Set<UUID>
    @Published public var note: String
    @Published public var validationMessage: String?
    @Published public var imageSelection: [LedgerImageSelection]? = nil
    // nil preserves legacy metadata; newly selected foreign values use explicit base conversion.
    @Published public var currencyCode: String? = nil
    @Published public var exchangeRate: String? = nil
    @Published public var transferDestinationRate: String? = nil
    @Published public var transferSourceRate: String? = nil
    @Published public private(set) var pendingAmountOperation: AmountOperation?
    @Published public private(set) var firstAmountMinor: Int64?

    @Published public private(set) var editingEntryID: UUID?
    public private(set) var editedEntrySnapshot: LedgerEntry?

    public init(kind: EntryKind, accounts: [LedgerAccount], editing: LedgerEntry? = nil,
         defaultAccountID: UUID? = nil, requestedEditingID: UUID? = nil) {
        self.externalRequestID = editing?.externalRequestID
        self.kind = editing?.kind ?? kind
        self.amountText = editing.map { Money.inputString($0.originalAmountMinor ?? $0.amountMinor) } ?? ""
        if let editing, editing.originalAmountMinor != nil || editing.foreignTransfer?.hasSourceSnapshot == true {
            self.currencyCode = editing.currencyCode
            self.exchangeRate = editing.exchangeRate
        }
        if let leg = editing?.foreignTransfer {
            self.transferSourceRate = leg.hasSourceSnapshot ? leg.sourceRate : nil
            self.transferDestinationRate = leg.hasSourceSnapshot ? nil : leg.destinationRate
        }
        self.feeText = editing.map { Money.inputString($0.originalFeeMinor ?? $0.feeMinor) } ?? "0"
        self.discountText = editing.map { Money.inputString($0.originalDiscountMinor ?? $0.discountMinor) } ?? "0"
        self.isSplitPayment = false
        self.splitLines = []
        self.date = editing?.date ?? Date()
        let requestedAccount = defaultAccountID.flatMap { id in accounts.contains(where: { $0.id == id }) ? id : nil }
        let initialAccountID = requestedAccount ?? accounts.first?.id
        let defaultDiscountAccountID = editing?.discountAccountID
            ?? editing?.accountID
            ?? editing?.fromAccountID
            ?? initialAccountID
        if let editing {
            self.accountID = editing.accountID
            self.fromAccountID = editing.fromAccountID
            self.toAccountID = editing.toAccountID
            self.feeAccountID = editing.feeAccountID
            self.discountAccountID = defaultDiscountAccountID
            self.sourceExpenseID = editing.sourceExpenseID
        } else {
            self.accountID = initialAccountID
            self.fromAccountID = initialAccountID
            self.toAccountID = accounts.first(where: { $0.id != initialAccountID })?.id ?? initialAccountID
            self.feeAccountID = initialAccountID
            self.discountAccountID = initialAccountID
            self.sourceExpenseID = nil
        }
        self.excludeFromIncomeExpense = editing?.excludeFromIncomeExpense ?? false
        self.excludeFromBudget = editing?.excludeFromBudget ?? false
        self.isReimbursable = editing?.isReimbursable ?? false
        self.category = editing?.category ?? (editing?.kind ?? kind).defaultCategory
        self.tagIDs = Set(editing?.tagIDs ?? [])
        self.note = editing?.note ?? ""
        self.editingEntryID = requestedEditingID ?? editing?.id
        self.editedEntrySnapshot = editing
    }

    func acceptSavedEdit(_ entry: LedgerEntry) {
        if editingEntryID == entry.id { editedEntrySnapshot = entry }
    }

    // Editing a saved template must produce an unsaved draft. The template ID
    // is kept by the caller and is deliberately not written into editingEntryID,
    // which always identifies a real ledger entry.
    public convenience init(templateEntry: LedgerEntry, accounts: [LedgerAccount], lines: [LedgerSplitLine] = []) {
        self.init(kind: templateEntry.kind, accounts: accounts)
        amountText = Money.inputString(templateEntry.amountMinor)
        feeText = Money.inputString(templateEntry.feeMinor)
        discountText = Money.inputString(templateEntry.discountMinor)
        date = templateEntry.date
        accountID = templateEntry.accountID
        fromAccountID = templateEntry.fromAccountID
        toAccountID = templateEntry.toAccountID
        feeAccountID = templateEntry.feeAccountID
        discountAccountID = templateEntry.discountAccountID
        isSplitPayment = templateEntry.kind == .expense && !lines.isEmpty
        splitLines = EntrySplitDraft.editingLines(templateEntry, lines: lines)
        sourceExpenseID = templateEntry.sourceExpenseID
        excludeFromIncomeExpense = templateEntry.excludeFromIncomeExpense
        excludeFromBudget = templateEntry.excludeFromBudget
        isReimbursable = templateEntry.isReimbursable
        category = templateEntry.category
        tagIDs = Set(templateEntry.tagIDs)
        note = templateEntry.note
        currencyCode = templateEntry.currencyCode == "CNY" ? nil : templateEntry.currencyCode
        exchangeRate = templateEntry.exchangeRate
        transferDestinationRate = nil
        transferSourceRate = nil
        targetBookID = nil
        imageSelection = nil
        editingEntryID = nil
        editedEntrySnapshot = nil
        splitSnapshot = []
        externalRequestID = nil
        externalURLBookID = nil
    }

    public func selectCategory(_ selection: LedgerCategory) {
        category = selection.name
        selectedCategoryID = selection.id
    }

    public func selectsCategory(_ candidate: LedgerCategory) -> Bool {
        selectedCategoryID.map { $0 == candidate.id } ?? (category == candidate.name)
    }

    public func applySplitPayment(_ lines: [EntrySplitDraft], total: Int64) -> String? {
        guard kind == .expense, currencyCode == nil || currencyCode == "CNY" else { return "组合优惠目前仅支持人民币支出。" }
        guard lines.count >= (splitSnapshot.isEmpty ? 2 : 1), Set(lines.map(\.id)).count == lines.count,
              lines.allSatisfy({ $0.accountID != nil }), Set(lines.compactMap(\.accountID)).count == lines.count,
              let discount = EntrySplitDraft.discountAllocation(in: lines) else {
            return "请选择不同账户及有效金额；优惠不能超过该账户金额，目前只支持一个账户设置优惠。"
        }
        var amount: Int64 = 0
        for line in lines {
            guard let value = Money.parseMinorUnits(line.amountText) else { return "分配金额无效。" }
            let next = amount.addingReportingOverflow(value)
            guard !next.overflow else { return "分配金额合计超出可用范围。" }
            amount = next.partialValue
        }
        guard total > 0, amount == total else { return "分配合计必须等于总金额。" }
        isSplitPayment = true; splitLines = lines; amountText = Money.inputString(total)
        accountID = lines.first?.accountID; discountText = Money.inputString(discount.amount)
        discountAccountID = discount.accountID ?? accountID
        return nil
    }

    public func setSplitPayment(_ enabled: Bool, accounts: [LedgerAccount]) {
        if !enabled, let firstAccountID = splitLines.first?.accountID {
            accountID = firstAccountID
        }
        isSplitPayment = enabled
        guard enabled, splitLines.isEmpty else { return }
        let firstAccountID = accountID ?? accounts.first?.id
        let secondAccountID = accounts.first(where: { $0.id != firstAccountID })?.id
        splitLines = [
            EntrySplitDraft(accountID: firstAccountID, amountText: amountText),
            EntrySplitDraft(accountID: secondAccountID, amountText: "0")
        ]
    }

    func resetForNextRecord(accounts: [LedgerAccount], defaultAccountID: UUID?) {
        let wasEditing = editingEntryID != nil
        let retainedDate = date
        let retainedCategory = category
        let keepsAccount = wasEditing && [.expense, .income].contains(kind) && accounts.contains { $0.id == accountID }
        let next = EntryDraft(kind: kind, accounts: accounts, defaultAccountID: keepsAccount ? accountID : defaultAccountID)
        editingEntryID = nil
        editedEntrySnapshot = nil
        splitSnapshot = []
        targetBookID = nil
        externalRequestID = nil
        externalURLBookID = nil
        imageSelection = nil
        currencyCode = nil
        exchangeRate = nil
        amountText = next.amountText
        feeText = next.feeText
        // Observed iCost edit-and-continue keeps ordinary-entry context.
        date = wasEditing ? retainedDate : next.date
        accountID = next.accountID
        fromAccountID = next.fromAccountID
        toAccountID = next.toAccountID
        feeAccountID = next.feeAccountID
        discountAccountID = next.discountAccountID
        isSplitPayment = next.isSplitPayment
        splitLines = next.splitLines
        sourceExpenseID = next.sourceExpenseID
        discountText = next.discountText
        excludeFromIncomeExpense = next.excludeFromIncomeExpense
        excludeFromBudget = next.excludeFromBudget
        isReimbursable = next.isReimbursable
        category = wasEditing ? retainedCategory : next.category
        tagIDs = next.tagIDs
        note = next.note
        validationMessage = nil
        pendingAmountOperation = nil
        firstAmountMinor = nil
    }

    var replicaAmountPrefix: String {
        guard let operation = pendingAmountOperation, let first = firstAmountMinor else { return "" }
        return Money.inputString(first) + operation.rawValue
    }

    public var replicaAmountDisplay: String { replicaAmountPrefix + amountText }

    public var replicaShowsEquals: Bool { pendingAmountOperation != nil && !amountText.isEmpty }

    public func replicaOperationKey(_ primary: AmountOperation, alternate: AmountOperation) -> String? {
        if allowsSignedAmount && primary == .subtract && pendingAmountOperation == nil && amountText.isEmpty { setAmountText("-");return nil }
        if pendingAmountOperation != nil && amountText.isEmpty {
            pendingAmountOperation = pendingAmountOperation == primary ? alternate : primary
            validationMessage = nil
            return nil
        }
        if pendingAmountOperation != nil, let message = finishAmountCalculation() { return message }
        return beginAmountCalculation(primary)
    }

    public func replicaDeleteAmountKey() {
        if pendingAmountOperation != nil && amountText.isEmpty { cancelAmountCalculation() }
        else { deleteLastAmountKey() }
    }

    private func parseCalculationAmount(_ value: String) -> Int64? { allowsSignedAmount ? Money.parseSignedMinorUnits(value) : Money.parseMinorUnits(value) }

    public func beginAmountCalculation(_ operation: AmountOperation) -> String? {
        guard pendingAmountOperation == nil else { return "请先完成或取消当前计算。" }
        let text = amountText.hasSuffix(".") ? amountText + "0" : amountText
        guard let first = parseCalculationAmount(text) else { return "请先输入有效金额。" }
        firstAmountMinor = first
        pendingAmountOperation = operation
        setAmountText("")
        validationMessage = nil
        return nil
    }

    public var hasSameTransferAccount: Bool {
        kind == .transfer && fromAccountID != nil && fromAccountID == toAccountID
    }

    public var allowsOrdinaryZero: Bool {
        [.expense, .income, .transfer].contains(kind) && !isSplitPayment && !isReimbursable &&
            (currencyCode ?? "CNY") == "CNY"
    }

    public func previewAmountMinor() -> Int64? {
        guard pendingAmountOperation != nil, firstAmountMinor != nil else {
            return Money.parseMinorUnits(amountText.isEmpty ? "0" : amountText)
        }
        guard !amountText.isEmpty else { return nil }
        return evaluatePendingCalculation().value
    }

    public func finishAmountCalculation() -> String? {
        let evaluation = evaluatePendingCalculation()
        guard let result = evaluation.value else { return evaluation.error }
        pendingAmountOperation = nil
        firstAmountMinor = nil
        setAmountText(Money.inputString(result))
        validationMessage = nil
        return nil
    }

    private func evaluatePendingCalculation() -> (value: Int64?, error: String?) {
        guard let operation = pendingAmountOperation, let first = firstAmountMinor else {
            return (nil, "没有待计算的金额。")
        }
        let text = amountText.hasSuffix(".") ? amountText + "0" : amountText
        guard let second = parseCalculationAmount(text) else {
            return (nil, "请输入有效的第二个数值。")
        }
        let result: Int64
        switch operation {
        case .add:
            let (value, overflow) = first.addingReportingOverflow(second)
            guard !overflow else { return (nil, "计算结果过大。") }
            result = value
        case .subtract:
            let (value, overflow) = first.subtractingReportingOverflow(second)
            guard !overflow else { return (nil, "计算结果过大。") }
            guard allowsSignedAmount || value >= 0 else { return (nil, "计算结果不能为负数。") }
            result = value
        case .multiply, .divide:
            guard operation != .divide || second != 0 else { return (nil, "除数不能为零。") }
            var a = Decimal(first), b = Decimal(second), hundred = Decimal(100), numerator = Decimal(), quotient = Decimal()
            let multiplyStatus = operation == .multiply
                ? NSDecimalMultiply(&numerator, &a, &b, .plain)
                : NSDecimalMultiply(&numerator, &a, &hundred, .plain)
            guard multiplyStatus == .noError else { return (nil, "计算结果过大。") }
            let divideStatus = operation == .multiply
                ? NSDecimalDivide(&quotient, &numerator, &hundred, .plain)
                : NSDecimalDivide(&quotient, &numerator, &b, .plain)
            guard divideStatus == .noError else { return (nil, "计算结果不能精确到分，请调整数值。") }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &quotient, 0, .plain)
            guard rounded == quotient else { return (nil, "计算结果不能精确到分，请调整数值。") }
            guard rounded >= (allowsSignedAmount ? -Decimal(Int64.max) : 0), rounded <= Decimal(Int64.max) else {
                return (nil, "计算结果过大。")
            }
            result = NSDecimalNumber(decimal: rounded).int64Value
        }
        return (result, nil)
    }

    public func cancelAmountCalculation() {
        guard let first = firstAmountMinor else { return }
        pendingAmountOperation = nil
        firstAmountMinor = nil
        setAmountText(Money.inputString(first))
        validationMessage = nil
    }

    public func extraAmountAccountIDs(isFee: Bool) -> [UUID] {
        let explicit = isFee ? feeAccountID : discountAccountID
        let candidates = kind == .transfer ? [fromAccountID, toAccountID, explicit] : [accountID, explicit]
        var seen = Set<UUID>()
        return candidates.compactMap { $0 }.filter { seen.insert($0).inserted }
    }

    public func defaultExtraAmountAccountID(isFee: Bool) -> UUID? {
        let explicit = isFee ? feeAccountID : discountAccountID
        return explicit ?? (kind == .transfer ? toAccountID ?? fromAccountID : accountID)
    }

    // Detail editing preserves an existing child account; a new child belongs to
    // the transfer source. This differs from the full new-entry account picker.
    public func applyFullCreditRepayment(amountMinor: Int64, currencyCode: String) -> String? {
        guard kind == .transfer, editingEntryID == nil, amountMinor > 0, currencyCode == "CNY" else { return "请在新建人民币信用卡还款草稿中使用全部还款。" }
        cancelAmountCalculation()
        self.currencyCode = currencyCode
        exchangeRate = nil
        setAmountText(Money.inputString(amountMinor))
        validationMessage = nil
        return nil
    }

    public func applyInlineTransferExtraAmount(_ text: String, isFee: Bool) -> String? {
        guard kind == .transfer else { return "请从转账详情编辑附加金额。" }
        guard let amount = Money.parseMinorUnits(text) else { return "请输入有效金额，最多两位小数。" }
        let existingAmount = Money.parseMinorUnits(isFee ? feeText : discountText) ?? 0
        let existingAccount = isFee ? feeAccountID : discountAccountID
        let account = amount == 0 ? nil : (existingAmount > 0 ? existingAccount : nil) ?? fromAccountID
        return applyExtraAmount(text, accountID: account, isFee: isFee)
    }

    public func applyExtraAmount(_ text: String, accountID: UUID?, isFee: Bool) -> String? {
        guard let amount = Money.parseMinorUnits(text) else { return "请输入有效金额，最多两位小数。" }
        guard amount == 0 || accountID != nil else { return isFee ? "请选择手续费账户。" : "请选择优惠入账账户。" }
        if isFee {
            feeText = Money.inputString(amount)
            feeAccountID = accountID
        } else {
            discountText = Money.inputString(amount)
            discountAccountID = accountID
        }
        return nil
    }

    public func setAmountText(_ value: String) {
        let previousValue = amountText
        amountText = value
        guard isSplitPayment, let firstLine = splitLines.first,
              firstLine.amountText == previousValue else { return }
        setSplitAmountText(value, for: firstLine.id)
    }

    public func setUserAmountText(_ value: String) {
        setAmountText(value)
        userEditedAmountText = amountText
    }

    public func appendAmountKey(_ key: String) {
        guard key == "." || (key.count == 1 && ("0"..."9").contains(key)) else { return }
        let magnitude = allowsSignedAmount && amountText.hasPrefix("-") ? String(amountText.dropFirst()) : amountText
        guard magnitude.allSatisfy({ $0 == "." || ($0 >= "0" && $0 <= "9") }),
              amountText.filter({ $0 == "." }).count <= 1 else { return }
        if key == ".", amountText.contains(".") { return }
        if let point = amountText.firstIndex(of: "."), key != ".",
           amountText.distance(from: amountText.index(after: point), to: amountText.endIndex) >= 2 { return }
        let next: String
        if key == "." && magnitude.isEmpty { next = amountText.hasPrefix("-") ? "-0." : "0." }
        else if amountText == "0" && key != "." { next = key }
        else { next = amountText + key }
        let parseable = next.hasSuffix(".") ? next + "0" : next
        guard parseCalculationAmount(parseable) != nil else { return }
        setUserAmountText(next)
    }

    public func deleteLastAmountKey() {
        guard !amountText.isEmpty else { return }
        setUserAmountText(String(amountText.dropLast()))
    }

    public func addSplitLine(accounts: [LedgerAccount]) {
        let usedIDs = Set(splitLines.compactMap(\.accountID))
        let nextAccountID = accounts.first(where: { !usedIDs.contains($0.id) })?.id ?? accounts.first?.id
        splitLines.append(EntrySplitDraft(accountID: nextAccountID))
    }

    public func setSplitAccount(_ accountID: UUID?, for id: UUID) {
        guard let index = splitLines.firstIndex(where: { $0.id == id }) else { return }
        var line = splitLines[index]
        line.accountID = accountID
        splitLines[index] = line
    }

    public func setSplitAmountText(_ amountText: String, for id: UUID) {
        guard let index = splitLines.firstIndex(where: { $0.id == id }) else { return }
        var line = splitLines[index]
        line.amountText = amountText
        splitLines[index] = line
    }

    public func removeSplitLine(_ id: UUID) {
        guard splitLines.count > (splitSnapshot.isEmpty ? 2 : 1) else { return }
        splitLines.removeAll { $0.id == id }
    }
}


extension EntryDraft {
    public func changeRecordKind(to newKind: EntryKind) {
        guard kind != newKind else { return }
        kind = newKind
        if newKind != .transfer { feeText = "0"; feeAccountID = nil }
        if newKind != .expense && newKind != .transfer { discountText = "0"; discountAccountID = nil }
        if newKind != .expense { isReimbursable = false; isSplitPayment = false; splitLines = [] }
        if newKind != .refund { sourceExpenseID = nil }
        validationMessage = nil
    }
}

public struct LedgerRefundIncomePortion: Identifiable {
    public var expense: LedgerEntry
    public var refund: LedgerEntry
    public var amount: Int64
    public var id: UUID { refund.id }
}

public enum LedgerRefundIncome {
    public static func sourceExpense(for relatedEntry: LedgerEntry, in entries: [LedgerEntry]) -> LedgerEntry? {
        guard let sourceID = relatedEntry.sourceExpenseID else { return nil }
        var source: LedgerEntry?
        for entry in entries where entry.id == sourceID && entry.bookID == relatedEntry.bookID && entry.kind == .expense {
            guard source == nil else { return nil }
            source = entry
        }
        return source
    }

    public static func linkedRefunds(for expense: LedgerEntry, in entries: [LedgerEntry],
                              matching: (LedgerEntry) -> Bool = { !$0.excludeFromIncomeExpense }) -> [LedgerEntry] {
        var sourceCount = 0
        var refunds: [LedgerEntry] = []
        for entry in entries where entry.bookID == expense.bookID {
            if entry.kind == .expense && entry.id == expense.id {
                sourceCount += 1
                if sourceCount > 1 { return [] }
            }
            if entry.kind == .refund && entry.sourceExpenseID == expense.id && matching(entry) {
                refunds.append(entry)
            }
        }
        return refunds
    }

    /// Amount applied to a foreign expense, valued using the expense's saved
    /// rate after accumulating refunds in its original currency.
    public static func preciseAppliedBaseMinor(for expense: LedgerEntry, in entries: [LedgerEntry],
                                        matching: (LedgerEntry) -> Bool = { !$0.excludeFromIncomeExpense }) -> Int64? {
        guard expense.kind == .expense, expense.currencyCode != "CNY",
              let original = expense.originalAmountMinor, original > 0,
              expense.foreignExpensePaidMinor != nil || (expense.discountMinor == 0 && expense.originalDiscountMinor == nil),
              let rateText = expense.exchangeRate, LedgerCurrency.convert(original, rate: rateText) == expense.amountMinor,
              var rate = Decimal(string: rateText, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var remaining = Decimal(original - (expense.originalDiscountMinor ?? 0))
        for refund in linkedRefunds(for: expense, in: entries, matching: matching) {
            let value: Decimal
            if let cross = refund.crossCurrencyRefund {
                guard cross.targetCurrency == expense.currencyCode, cross.isValid(supportedCurrencies: LedgerCurrency.codes),
                      let parsed = Decimal(string: cross.targetMinorDecimal, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
                value = parsed
            } else {
                guard refund.currencyCode == expense.currencyCode, let originalRefund = refund.originalAmountMinor,
                      originalRefund > 0, let refundRate = refund.exchangeRate,
                      LedgerCurrency.convert(originalRefund, rate: refundRate) == refund.amountMinor else { return nil }
                value = Decimal(originalRefund)
            }
            guard value > 0 else { return nil }
            var lhs = remaining, rhs = min(remaining, value), next = Decimal()
            let status = NSDecimalSubtract(&next, &lhs, &rhs, .plain)
            guard status == .noError || status == .lossOfPrecision else { return nil }
            remaining = next
        }
        var remainingInput = remaining, converted = Decimal(), rounded = Decimal()
        let status = NSDecimalMultiply(&converted, &remainingInput, &rate, .plain)
        guard status == .noError || status == .lossOfPrecision else { return nil }
        NSDecimalRound(&rounded, &converted, 0, .plain)
        guard rounded >= 0, rounded <= Decimal(expense.expensePaidMinor) else { return nil }
        return expense.expensePaidMinor - NSDecimalNumber(decimal: rounded).int64Value
    }

    public static func portion(forRefund refund: LedgerEntry, in entries: [LedgerEntry],
                        includesExcluded: Bool = false) -> LedgerRefundIncomePortion? {
        guard refund.kind == .refund, let expense = sourceExpense(for: refund, in: entries) else { return nil }
        return portions(for: expense, in: entries, includesExcluded: includesExcluded).first { $0.refund == refund }
    }

    public static func portions(in entries: [LedgerEntry], from start: Date, to end: Date, includesExcluded: Bool = false) -> [LedgerRefundIncomePortion] {
        guard start < end else { return [] }
        var sourceCounts: [UUID: Int] = [:]
        var refundsBySource: [UUID: [LedgerEntry]] = [:]
        for entry in entries {
            if entry.kind == .expense {
                sourceCounts[entry.id, default: 0] += 1
            } else if entry.kind == .refund, let sourceID = entry.sourceExpenseID, !entry.excludeFromIncomeExpense {
                refundsBySource[sourceID, default: []].append(entry)
            }
        }
        var result: [LedgerRefundIncomePortion] = []
        for expense in entries where expense.kind == .expense && !expense.excludeFromIncomeExpense {
            guard sourceCounts[expense.id] == 1 else { continue }
            let rawRefunds = (refundsBySource[expense.id] ?? []).filter { $0.bookID == expense.bookID }
            guard !rawRefunds.isEmpty else { continue }
            result.append(contentsOf: portions(for: expense, linkedRefunds: rawRefunds, includesExcluded: includesExcluded))
        }
        return result.filter { $0.refund.date >= start && $0.refund.date < end }
    }

    public static func portions(for expense: LedgerEntry, in entries: [LedgerEntry], includesExcluded: Bool = false) -> [LedgerRefundIncomePortion] {
        guard expense.kind == .expense, !expense.excludeFromIncomeExpense else { return [] }
        return portions(for: expense, linkedRefunds: linkedRefunds(for: expense, in: entries), includesExcluded: includesExcluded)
    }

    private static func portions(for expense: LedgerEntry, linkedRefunds rawRefunds: [LedgerEntry], includesExcluded: Bool) -> [LedgerRefundIncomePortion] {
        guard expense.kind == .expense, !expense.excludeFromIncomeExpense else { return [] }
        let (paid, overflow) = expense.amountMinor.subtractingReportingOverflow(expense.discountMinor)
        guard !overflow else { return [] }
        var remainder = max(0, paid)
        let refunds = rawRefunds.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        if let precise = foreignCurrencyPortions(for: expense, refunds: refunds, includesExcluded: includesExcluded) {
            return precise
        }
        var result: [LedgerRefundIncomePortion] = []
        for refund in refunds {
            let amount = max(0, refund.amountMinor)
            let applied = min(remainder, amount)
            remainder -= applied
            let excess = amount - applied
            if excess > 0 && (includesExcluded || refund.refundIncomeExcluded != true) {
                result.append(LedgerRefundIncomePortion(expense: expense, refund: refund, amount: excess))
            }
        }
        return result
    }

    // Compare foreign refunds in the expense currency before converting only
    // each actual excess to base currency. Rounding every whole refund first
    // can create or erase a cent after multiple refunds.
    private static func foreignCurrencyPortions(for expense: LedgerEntry, refunds: [LedgerEntry],
                                                includesExcluded: Bool) -> [LedgerRefundIncomePortion]? {
        guard expense.currencyCode != "CNY",
              expense.foreignExpensePaidMinor != nil || (expense.discountMinor == 0 && expense.originalDiscountMinor == nil),
              let original = expense.originalAmountMinor, original > 0 else { return nil }
        var remainder = Decimal(original - (expense.originalDiscountMinor ?? 0))
        var result: [LedgerRefundIncomePortion] = []
        for refund in refunds {
            let targetAmount: Decimal
            let rateText: String
            if let cross = refund.crossCurrencyRefund {
                guard cross.targetCurrency == expense.currencyCode,
                      cross.isValid(supportedCurrencies: LedgerCurrency.codes),
                      let value = Decimal(string: cross.targetMinorDecimal, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
                targetAmount = value
                rateText = cross.targetRateToCNY
            } else {
                guard refund.currencyCode == expense.currencyCode,
                      let originalRefund = refund.originalAmountMinor, originalRefund > 0,
                      let rate = refund.exchangeRate else { return nil }
                targetAmount = Decimal(originalRefund)
                rateText = rate
            }
            guard targetAmount > 0, LedgerCurrency.convert(0, rate: rateText) == 0,
                  var rate = Decimal(string: rateText, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            let applied = min(remainder, targetAmount)
            var remainingInput = remainder, appliedInput = applied, nextRemainder = Decimal()
            let remainderStatus = NSDecimalSubtract(&nextRemainder, &remainingInput, &appliedInput, .plain)
            guard remainderStatus == .noError || remainderStatus == .lossOfPrecision else { return nil }
            remainder = nextRemainder
            var amountInput = targetAmount, appliedAgain = applied, excess = Decimal()
            let subtractStatus = NSDecimalSubtract(&excess, &amountInput, &appliedAgain, .plain)
            guard subtractStatus == .noError || subtractStatus == .lossOfPrecision else { return nil }
            guard excess > 0, includesExcluded || refund.refundIncomeExcluded != true else { continue }
            var converted = Decimal(), rounded = Decimal()
            let multiplyStatus = NSDecimalMultiply(&converted, &excess, &rate, .plain)
            guard multiplyStatus == .noError || multiplyStatus == .lossOfPrecision else { return nil }
            NSDecimalRound(&rounded, &converted, 0, .plain)
            guard rounded >= 0, rounded <= Decimal(Int64.max) else { return nil }
            let value = NSDecimalNumber(decimal: rounded).int64Value
            if value > 0 { result.append(LedgerRefundIncomePortion(expense: expense, refund: refund, amount: value)) }
        }
        return result
    }
}
