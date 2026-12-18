import Foundation

public enum LedgerSearchSort: String, CaseIterable {
    case standard = "默认排序", newest = "按时间降序", oldest = "按时间升序", largest = "按金额降序", smallest = "按金额升序"
}

public enum LedgerSearchTime: String, CaseIterable {
    case all = "全部", week = "本周", month = "本月", previousMonth = "上月", quarter = "近三月", year = "今年", previousYear = "去年", custom = "自定义时间"
    public func interval(asOf date: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> DateInterval? {
        switch self {
        case .all, .custom: return nil
        case .week: return LedgerBudgetCycle.week.interval(containing: date, calendar: calendar, rules: rules)
        case .month: return rules.monthInterval(containing: date, calendar: calendar)
        case .previousMonth:
            guard let current = rules.monthInterval(containing: date, calendar: calendar),
                  let previous = calendar.date(byAdding: .day, value: -1, to: current.start) else { return nil }
            return rules.monthInterval(containing: previous, calendar: calendar)
        case .year: return calendar.dateInterval(of: .year, for: date)
        case .previousYear: return calendar.date(byAdding: .year, value: -1, to: date).flatMap { calendar.dateInterval(of: .year, for: $0) }
        case .quarter:
            guard let current = rules.monthInterval(containing: date, calendar: calendar), let start = calendar.date(byAdding: .month, value: -2, to: current.start) else { return nil }
            return DateInterval(start: start, end: current.end)
        }
    }
}

public struct LedgerSearchFilter: Equatable {
    public var entryIDs: Set<UUID>? = nil
    public var entryIdentities: Set<LedgerSearchEntryIdentity>? = nil
    public var query = ""
    public var time: LedgerSearchTime = .all
    public var start: Date?
    public var end: Date?
    public var minimumMinor: Int64?
    public var maximumMinor: Int64?
    public var bookIDs: Set<UUID> = []
    public var excludesArchivedBooks = false

    public func scopedBookIDs(in document: LedgerDocument) -> Set<UUID> {
        Set(document.books.filter {
            (!excludesArchivedBooks || !$0.isArchived) && (bookIDs.isEmpty || bookIDs.contains($0.id))
        }.map(\.id))
    }
    public var accountIDs: Set<UUID> = []
    public var categoryIDs: Set<UUID> = []
    public var tagIDs: Set<UUID> = []
    public var matchesAllTags = false
    public var kinds: Set<EntryKind> = []
    public var sort: LedgerSearchSort = .standard

    public init(entryIDs: Set<UUID>? = nil, entryIdentities: Set<LedgerSearchEntryIdentity>? = nil,
                query: String = "", time: LedgerSearchTime = .all, start: Date? = nil, end: Date? = nil,
                minimumMinor: Int64? = nil, maximumMinor: Int64? = nil, bookIDs: Set<UUID> = [],
                accountIDs: Set<UUID> = [], categoryIDs: Set<UUID> = [], tagIDs: Set<UUID> = [],
                matchesAllTags: Bool = false, kinds: Set<EntryKind> = [], sort: LedgerSearchSort = .standard) {
        self.entryIDs = entryIDs
        self.entryIdentities = entryIdentities
        self.query = query
        self.time = time
        self.start = start
        self.end = end
        self.minimumMinor = minimumMinor
        self.maximumMinor = maximumMinor
        self.bookIDs = bookIDs
        self.accountIDs = accountIDs
        self.categoryIDs = categoryIDs
        self.tagIDs = tagIDs
        self.matchesAllTags = matchesAllTags
        self.kinds = kinds
        self.sort = sort
    }

    public static func reimbursementSources(of receipt: LedgerEntry) -> LedgerSearchFilter {
        let identities = Set(receipt.claimSourceIDs.map {
            LedgerSearchEntryIdentity(bookID: receipt.bookID, entryID: $0)
        })
        return LedgerSearchFilter(entryIdentities: identities, kinds: [.expense])
    }

    public var validationMessage: String? {
        if time == .custom, let start, let end, Calendar.current.startOfDay(for: start) > Calendar.current.startOfDay(for: end) { return "开始日期不能晚于结束日期。" }
        if let minimumMinor, minimumMinor < 0 { return "金额不能为负数。" }
        if let maximumMinor, maximumMinor < 0 { return "金额不能为负数。" }
        if let minimumMinor, let maximumMinor, minimumMinor > maximumMinor { return "最小金额不能大于最大金额。" }
        return nil
    }
}

/// Persists selectors only. Keywords remain in the existing search history.
public struct LedgerRetainedSearchFilter: Codable {
    static let maximumBytes = 128 * 1024
    let version: Int
    let originBookID: UUID
    let time: String
    let start: Date?
    let end: Date?
    let minimumMinor: Int64?
    let maximumMinor: Int64?
    let bookIDs: [UUID]
    let accountIDs: [UUID]
    let categoryIDs: [UUID]
    let tagIDs: [UUID]
    let matchesAllTags: Bool
    let kinds: [String]
    let sort: String

    init(filter: LedgerSearchFilter, originBookID: UUID) {
        version = 1; self.originBookID = originBookID
        time = filter.time.rawValue; start = filter.start; end = filter.end
        minimumMinor = filter.minimumMinor; maximumMinor = filter.maximumMinor
        let ordered: (Set<UUID>) -> [UUID] = { $0.sorted { $0.uuidString < $1.uuidString } }
        bookIDs = ordered(filter.bookIDs); accountIDs = ordered(filter.accountIDs)
        categoryIDs = ordered(filter.categoryIDs); tagIDs = ordered(filter.tagIDs)
        matchesAllTags = filter.matchesAllTags
        kinds = filter.kinds.map(\.rawValue).sorted(); sort = filter.sort.rawValue
    }

    func validated(in document: LedgerDocument, originBookID: UUID, showsHidden: Bool) -> LedgerSearchFilter? {
        guard version == 1, self.originBookID == originBookID,
              document.books.contains(where: { $0.id == originBookID && !$0.isArchived }),
              let time = LedgerSearchTime(rawValue: time), let sort = LedgerSearchSort(rawValue: sort),
              kinds.allSatisfy({ EntryKind(rawValue: $0).map(EntryKind.recordableCases.contains) == true }),
              Set(bookIDs).isSubset(of: Set(document.books.filter { !$0.isArchived }.map(\.id))),
              Set(accountIDs).isSubset(of: Set(document.accounts.filter { !$0.isArchived && (showsHidden || !$0.isHidden) }.map(\.id))),
              Set(categoryIDs).isSubset(of: Set(document.categories.filter { !$0.isArchived }.map(\.id))),
              Set(tagIDs).isSubset(of: Set(document.tags.filter { $0.isArchived != true }.map(\.id))) else { return nil }
        // Reject malformed dates before Calendar gets them, and require both custom endpoints.
        guard [start, end].compactMap({ $0 }).allSatisfy({
            $0.timeIntervalSince1970.isFinite && (-62_135_596_800...253_402_300_799).contains($0.timeIntervalSince1970)
        }), time != .custom || (start != nil && end != nil) else { return nil }
        let filter = LedgerSearchFilter(time: time, start: start, end: end,
            minimumMinor: minimumMinor, maximumMinor: maximumMinor,
            bookIDs: Set(bookIDs), accountIDs: Set(accountIDs), categoryIDs: Set(categoryIDs),
            tagIDs: Set(tagIDs), matchesAllTags: matchesAllTags,
            kinds: Set(kinds.compactMap(EntryKind.init(rawValue:))), sort: sort)
        return filter.validationMessage == nil ? filter : nil
    }

    public static func restore(_ data: Data, in document: LedgerDocument, originBookID: UUID, showsHidden: Bool) -> LedgerSearchFilter? {
        guard data.count <= maximumBytes, let saved = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return saved.validated(in: document, originBookID: originBookID, showsHidden: showsHidden)
    }

    public static func encode(_ filter: LedgerSearchFilter, in document: LedgerDocument, originBookID: UUID, showsHidden: Bool) -> Data? {
        guard filter.entryIDs == nil, filter.entryIdentities == nil else { return nil }
        let saved = Self(filter: filter, originBookID: originBookID)
        guard saved.validated(in: document, originBookID: originBookID, showsHidden: showsHidden) != nil else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(saved), data.count <= maximumBytes else { return nil }
        return data
    }
}

public struct LedgerSearchRetentionSession {
    public enum SaveAction: Equatable { case unchanged, write, conflict }

    private var resolvedData: Data?
    private var pending: (encoded: Data, previousData: Data?)?

    public init(initial data: Data? = nil) {
        resolvedData = data
    }

    public mutating func prepareSave(_ encoded: Data, stored: Data?) -> SaveAction {
        if encoded == resolvedData || encoded == stored {
            resolve(encoded)
            return .unchanged
        }
        if let pending, pending.encoded == encoded, pending.previousData != stored {
            return .conflict
        }
        pending = (encoded, stored)
        return .write
    }

    public mutating func resolve(_ encoded: Data) {
        resolvedData = encoded
        pending = nil
    }
}

public struct LedgerSearchSummary {
    public init() {}

    public var expense: Int64 = 0
    public var income: Int64 = 0
    public var excludedExpense: Int64 = 0
    public var excludedIncome: Int64 = 0
    public var fee: Int64 = 0
    public var discount: Int64 = 0
    public var refund: Int64 = 0
    public var refundIncome: Int64 = 0
    public var refundTransfer: Int64 = 0
    public var transfer: Int64 = 0
    public var pendingReimbursement: Int64 = 0
    public var reimbursed: Int64 = 0
    public var reimbursementIncome: Int64 = 0

    public func expenseTotal(includingExcluded: Bool) -> Int64? {
        guard includingExcluded else { return expense }
        let (total, overflow) = expense.addingReportingOverflow(excludedExpense)
        return overflow ? nil : total
    }

    public func incomeTotal(includingExcluded: Bool) -> Int64? {
        guard includingExcluded else { return income }
        let (total, overflow) = income.addingReportingOverflow(excludedIncome)
        return overflow ? nil : total
    }

    public var balanceMinor: Int64? {
        let (balance, overflow) = income.subtractingReportingOverflow(expense)
        return overflow ? nil : balance
    }
}

public struct LedgerSearchResultRow: Identifiable {
    public let entry: LedgerEntry
    public let refundIncomeAmount: Int64?
    public init(entry: LedgerEntry, refundIncomeAmount: Int64? = nil) {
        self.entry = entry
        self.refundIncomeAmount = refundIncomeAmount
    }

    public var identity: LedgerSearchEntryIdentity { LedgerSearchEntryIdentity(entry) }
    public var id: String {
        [identity.bookID?.uuidString ?? "", identity.entryID.uuidString,
         refundIncomeAmount == nil ? "record" : "refund-income"].joined(separator: ":")
    }
}

public struct LedgerSearchBatchSelection {
    private let identities: Set<LedgerSearchEntryIdentity>
    private let records: [UUID: LedgerEntry]
    private let includesRelated: Bool

    public var count: Int { identities.count }

    public init?(identities: Set<LedgerSearchEntryIdentity>, activeBookID: UUID?, entries: [LedgerEntry], includesRelated: Bool) {
        guard let ids = LedgerSearchEngine.batchWriteIDs(identities, activeBookID: activeBookID), !ids.isEmpty else { return nil }
        let activeRows = entries.filter { $0.bookID == activeBookID }
        let affected = includesRelated ? Self.relatedIDs(to: ids, in: activeRows) : ids
        let rows = activeRows.filter { affected.contains($0.id) }
        guard rows.count == affected.count, Set(rows.map(\.id)) == affected else { return nil }
        self.identities = identities
        self.records = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        self.includesRelated = includesRelated
    }

    public func writeIDs(visibleSelection: Set<LedgerSearchEntryIdentity>, activeBookID: UUID?, entries: [LedgerEntry]) -> Set<UUID>? {
        guard visibleSelection == identities,
              let current = Self(identities: identities, activeBookID: activeBookID, entries: entries, includesRelated: includesRelated),
              current.records == records else { return nil }
        return Set(identities.map(\.entryID))
    }

    private static func relatedIDs(to roots: Set<UUID>, in entries: [LedgerEntry]) -> Set<UUID> {
        var neighbors: [UUID: Set<UUID>] = [:]
        var firstMember: [UUID: UUID] = [:]
        for entry in entries {
            var links = entry.claimSourceIDs
            if let group = entry.splitGroupID {
                if let first = firstMember[group] { links.insert(first) }
                else { firstMember[group] = entry.id }
            }
            if let original = entry.sourceExpenseID { links.insert(original) }
            if let receipt = entry.reimbursementAdjustmentReceiptID { links.insert(receipt) }
            for link in links {
                neighbors[entry.id, default: []].insert(link)
                neighbors[link, default: []].insert(entry.id)
            }
        }
        var result = roots
        var pending = Array(roots)
        while let entryID = pending.popLast() {
            for linkedID in neighbors[entryID] ?? [] where result.insert(linkedID).inserted {
                pending.append(linkedID)
            }
        }
        return result
    }
}

public enum LedgerSearchEngine {
    public static func batchWriteIDs(_ selected: Set<LedgerSearchEntryIdentity>, activeBookID: UUID?) -> Set<UUID>? {
        guard let activeBookID, selected.allSatisfy({ $0.bookID == activeBookID }) else { return nil }
        return Set(selected.map(\.entryID))
    }

    // Statistics income drilldowns present a component while retaining the real record ID.
    public static func incomeComponent(_ entry: LedgerEntry, document: LedgerDocument) -> Int64? {
        guard !entry.excludeFromIncomeExpense else { return nil }
        switch entry.kind {
        case .income: return entry.isReimbursementReceipt ? nil : entry.amountMinor
        case .transfer: return entry.discountMinor > 0 ? entry.discountMinor : nil
        case .refund:
            return LedgerRefundIncome.portion(forRefund: entry, in: document.entries)?.amount
        default: return nil
        }
    }
    public static let suggestions = ["全部", "仅支出", "仅收入", "报销", "退款", "优惠", "不计收支", "不计预算", "转账", "还款", "包含图片", "不包含图片", "不包含账户"]
    public static func accountIDs(_ entry: LedgerEntry) -> Set<UUID> {
        Set([entry.accountID, entry.relatedLoanAccountID, entry.fromAccountID, entry.toAccountID, entry.feeAccountID, entry.discountAccountID].compactMap { $0 })
    }
    public static func isBatchSelectable(_ entry: LedgerEntry) -> Bool { entry.kind != .refund }

    public static func matchesTransferComponent(
        query: String,
        sideTitle: String,
        accountName: String,
        toAccountKind: LedgerAccountKind?,
        entry: LedgerEntry,
        amountMinor: Int64,
        originalComponentMinor: Int64?,
        isFee: Bool,
        fuzzyAmountSearch: Bool
    ) -> Bool {
        switch query {
        case "", "全部", "转账": return true
        case "仅支出": return isFee
        case "仅收入": return !isFee
        case "退款", "报销": return false
        case "优惠": return !isFee
        case "不计收支": return entry.excludeFromIncomeExpense
        case "不计预算": return entry.excludeFromBudget
        case "包含图片": return !entry.attachmentPaths.isEmpty
        case "不包含图片": return entry.attachmentPaths.isEmpty
        case "不包含账户": return (isFee ? entry.feeAccountID : entry.discountAccountID) == nil
        case "还款": return toAccountKind == .credit
        default:
            if let priceQuery = LedgerPriceSearchPolicy.query(query),
               let price = LedgerPriceSearchPolicy.resolveTransferPrincipal(originalComponentMinor ?? amountMinor),
               LedgerPriceSearchPolicy.matches(price, query: priceQuery, fuzzy: fuzzyAmountSearch) {
                return true
            }
            return [sideTitle, entry.note, accountName]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    public static func filter(_ document: LedgerDocument, using filter: LedgerSearchFilter, asOf date: Date, calendar: Calendar = .current, showsHidden: Bool = false, incomeComponents: Bool = false, refundIncomeProjection: Bool = false, fuzzyAmountSearch: Bool = false, periodRules: LedgerPeriodRules = .init()) -> [LedgerEntry] {
        guard filter.validationMessage == nil else { return [] }
        let accountNames = Dictionary(document.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let tagNames = Dictionary(document.tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let hidden = Set(document.accounts.filter(\.isHidden).map(\.id))
        let selectedCategories = filter.categoryIDs.union(document.categories.filter { $0.parentID.map(filter.categoryIDs.contains) == true }.map(\.id))
        let range: DateInterval?
        if filter.time == .custom {
            guard let start = filter.start, let end = filter.end, let exclusiveEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) else { return [] }
            range = DateInterval(start: calendar.startOfDay(for: start), end: exclusiveEnd)
        } else { range = filter.time.interval(asOf: date, calendar: calendar, rules: periodRules) }
        let query = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let priceQuery = !refundIncomeProjection && !incomeComponents ? LedgerPriceSearchPolicy.query(query) : nil
        // Never match a hidden or filtered-out sibling by a whole-group amount.
        var priceGroups = Set<UUID>()
        if let priceQuery, filter.accountIDs.isEmpty, filter.entryIDs == nil, filter.entryIdentities == nil {
            let payments = document.entries.filter(\.isSplitGroupMember)
            for (id, members) in Dictionary(grouping: payments, by: { $0.splitGroupID! }) {
                guard members.count >= 2, showsHidden || members.allSatisfy({ accountIDs($0).isDisjoint(with: hidden) }) else { continue }
                let gross = members.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
                let paid = gross - members.reduce(Decimal(0)) { $0 + Decimal($1.discountMinor) }
                if [gross, paid].contains(where: { priceQuery.exactCandidates.contains(Money.inputString(Money.boundedMinor($0))) }) {
                    priceGroups.insert(id)
                }
            }
        }
        let allowedBooks = filter.excludesArchivedBooks ? filter.scopedBookIDs(in: document) : nil
        let result = document.entries.filter { entry in
            if let allowedBooks, entry.bookID.map(allowedBooks.contains) != true { return false }
            if entry.kind == .balanceAdjustment || (refundIncomeProjection && entry.kind != .refund) { return false }
            if let selected = filter.entryIDs, !selected.contains(entry.id) { return false }
            if let selected = filter.entryIdentities, !selected.contains(LedgerSearchEntryIdentity(entry)) { return false }
            let ids = accountIDs(entry)
            if !showsHidden && !ids.isDisjoint(with: hidden) { return false }
            if !filter.bookIDs.isEmpty && entry.bookID.map(filter.bookIDs.contains) != true { return false }
            if !filter.accountIDs.isEmpty && ids.isDisjoint(with: filter.accountIDs) { return false }
            if !filter.categoryIDs.isEmpty && Set([entry.categoryID].compactMap { $0 }).isDisjoint(with: selectedCategories) { return false }
            if !filter.tagIDs.isEmpty {
                let assigned = Set(entry.tagIDs)
                if filter.matchesAllTags ? !filter.tagIDs.isSubset(of: assigned) : assigned.isDisjoint(with: filter.tagIDs) { return false }
            }
            if !filter.kinds.isEmpty && !filter.kinds.contains(refundIncomeProjection ? .income : entry.kind) { return false }
            if let range {
                let date = entry.accountingDate(in: calendar)
                guard date >= range.start, date < range.end else { return false }
            }
            let displayedAmount = refundIncomeProjection ? refundIncomeAmount(entry, document: document) : incomeComponents ? incomeComponent(entry, document: document) : entry.amountMinor
            guard let displayedAmount else { return false }
            // Ordinary search uses the original amount; income drilldowns use their visible component.
            if let minimum = filter.minimumMinor, displayedAmount < minimum { return false }
            if let maximum = filter.maximumMinor, displayedAmount > maximum { return false }
            switch query {
            case "", "全部": return true
            case "仅支出": return !refundIncomeProjection && entry.kind == .expense
            case "仅收入": return refundIncomeProjection || entry.kind == .income
            case "转账": return entry.kind == .transfer
            case "退款": return entry.kind == .refund
            case "报销": return entry.isReimbursable || (entry.kind == .income && entry.sourceExpenseID != nil)
            case "优惠": return entry.discountMinor > 0
            case "不计收支": return refundIncomeProjection ? entry.refundIncomeExcluded == true : entry.excludeFromIncomeExpense
            case "不计预算": return entry.excludeFromBudget
            case "包含图片": return !entry.attachmentPaths.isEmpty
            case "不包含图片": return entry.attachmentPaths.isEmpty
            case "不包含账户": return ids.isEmpty
            case "还款":
                return entry.kind == .transfer && document.accounts.contains { $0.id == entry.toAccountID && $0.kind == .credit }
            default:
                if entry.splitGroupID.map(priceGroups.contains) == true { return true }
                if let priceQuery, let price = entry.resolvedSearchPrice,
                   LedgerPriceSearchPolicy.matches(price, query: priceQuery, fuzzy: fuzzyAmountSearch) { return true }
                var fields = [entry.category, entry.note, entry.kind.title] + ids.compactMap { accountNames[$0] } + entry.tagIDs.compactMap { tagNames[$0] }
                if entry.isSplitGroupMember { fields.append("组合付款") }
                if entry.kind == .refund,
                   let original = LedgerRefundIncome.sourceExpense(for: entry, in: document.entries),
                   showsHidden || accountIDs(original).isDisjoint(with: hidden) {
                    fields += [original.category, original.note]
                }
                // BL runtime: a keyword shared by the two source expenses also
                // finds their grouped receipt and derived difference. Explicit
                // ID, book, date and account filters above still constrain each row.
                if let receipt = entry.groupedReimbursementReceipt(in: document.entries) {
                    for source in document.entries where receipt.claimSourceIDs.contains(source.id)
                        && source.kind == .expense && source.bookID == receipt.bookID {
                        if showsHidden || accountIDs(source).isDisjoint(with: hidden) {
                            fields += [source.category, source.note]
                        }
                    }
                }
                return fields.contains { $0.localizedCaseInsensitiveContains(query) }
            }
        }
        return result.sorted { a, b in
            let dateA = a.accountingDate(in: calendar)
            let dateB = b.accountingDate(in: calendar)
            let left = incomeComponents ? incomeComponent(a, document: document) ?? 0 : a.amountMinor
            let right = incomeComponents ? incomeComponent(b, document: document) ?? 0 : b.amountMinor
            switch filter.sort {
            case .largest: if left != right { return left > right }
            case .smallest: if left != right { return left < right }
            case .oldest: if dateA != dateB { return dateA < dateB }
            case .standard, .newest: if dateA != dateB { return dateA > dateB }
            }
            if dateA != dateB { return dateA > dateB }
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.id.uuidString < b.id.uuidString
        }
    }

    public static func refundIncomeAmount(_ entry: LedgerEntry, document: LedgerDocument) -> Int64? {
        LedgerRefundIncome.portion(forRefund: entry, in: document.entries, includesExcluded: true)?.amount
    }

    // AQ runtime: one refund can have two visible rows, but only one stored cash movement.
    public static func resultRows(_ document: LedgerDocument, using filter: LedgerSearchFilter, asOf date: Date, showsHidden: Bool = false, fuzzyAmountSearch: Bool = false, periodRules: LedgerPeriodRules = .init()) -> [LedgerSearchResultRow] {
        let records = self.filter(document, using: filter, asOf: date, showsHidden: showsHidden, fuzzyAmountSearch: fuzzyAmountSearch, periodRules: periodRules)
            .map { LedgerSearchResultRow(entry: $0, refundIncomeAmount: nil) }
        let income = self.filter(document, using: filter, asOf: date, showsHidden: showsHidden, refundIncomeProjection: true, periodRules: periodRules)
            .compactMap { entry in refundIncomeAmount(entry, document: document).map { LedgerSearchResultRow(entry: entry, refundIncomeAmount: $0) } }
        return (records + income).sorted { a, b in
            let left = a.refundIncomeAmount ?? a.entry.amountMinor, right = b.refundIncomeAmount ?? b.entry.amountMinor
            switch filter.sort {
            case .largest: if left != right { return left > right }
            case .smallest: if left != right { return left < right }
            case .oldest: if a.entry.accountingDate != b.entry.accountingDate { return a.entry.accountingDate < b.entry.accountingDate }
            case .standard, .newest: if a.entry.accountingDate != b.entry.accountingDate { return a.entry.accountingDate > b.entry.accountingDate }
            }
            if a.entry.accountingDate != b.entry.accountingDate { return a.entry.accountingDate > b.entry.accountingDate }
            if a.entry.createdAt != b.entry.createdAt { return a.entry.createdAt > b.entry.createdAt }
            if a.identity == b.identity { return a.refundIncomeAmount != nil && b.refundIncomeAmount == nil }
            if a.entry.id == b.entry.id { return a.id < b.id }
            return a.entry.id.uuidString < b.entry.id.uuidString
        }
    }

    public static func summary(rows: [LedgerSearchResultRow], document: LedgerDocument) -> LedgerSearchSummary? {
        let records = rows.filter { $0.refundIncomeAmount == nil }.map(\.entry)
        guard var value = summary(records, document: document) else { return nil }
        let recordIdentities = Set(records.map(LedgerSearchEntryIdentity.init))
        for row in rows {
            guard let amount = row.refundIncomeAmount else { continue }
            let key: WritableKeyPath<LedgerSearchSummary, Int64> = row.entry.refundIncomeExcluded == true ? \.excludedIncome : \.income
            let sum = value[keyPath: key].addingReportingOverflow(amount)
            guard !sum.overflow else { return nil }; value[keyPath: key] = sum.partialValue
            if !recordIdentities.contains(row.identity) && row.entry.refundIncomeExcluded != true {
                let sum = value.refundIncome.addingReportingOverflow(amount)
                guard !sum.overflow else { return nil }; value.refundIncome = sum.partialValue
            }
        }
        return value
    }

    public static func summary(_ entries: [LedgerEntry], document: LedgerDocument) -> LedgerSearchSummary? {
        var result = LedgerSearchSummary()
        func add(_ value: Int64, to key: WritableKeyPath<LedgerSearchSummary, Int64>) -> Bool {
            let (sum, overflow) = result[keyPath: key].addingReportingOverflow(value)
            guard !overflow else { return false }; result[keyPath: key] = sum; return true
        }
        for entry in entries {
            let (undiscounted, discountOverflow) = entry.amountMinor.subtractingReportingOverflow(entry.discountMinor)
            guard !discountOverflow else { return nil }
            let paid = entry.foreignExpensePaidMinor ?? max(0, undiscounted)
            switch entry.kind {
            case .expense:
                let refunds = LedgerRefundIncome.linkedRefunds(for: entry, in: document.entries)
                var refunded: Int64 = 0
                for refund in refunds { let (next, overflow) = refunded.addingReportingOverflow(refund.amountMinor); guard !overflow else { return nil }; refunded = next }
                let applied = LedgerRefundIncome.preciseAppliedBaseMinor(for: entry, in: document.entries) ?? min(paid, refunded)
                let net = paid - min(paid, applied)
                guard add(refunded, to: \.refund) else { return nil }
                if !entry.isReimbursable {
                    guard add(net, to: entry.excludeFromIncomeExpense ? \.excludedExpense : \.expense) else { return nil }
                }
                if entry.isReimbursable {
                    guard add(entry.reimbursementAmountMinor, to: \.reimbursed), add(LedgerReimbursementDisplayOptions.remaining(entry, entries: document.entries), to: \.pendingReimbursement) else { return nil }
                }
                if entry.excludeFromIncomeExpense { continue }
            case .income:
                if entry.isReimbursementReceipt {
                    guard add(entry.amountMinor, to: \.reimbursementIncome) else { return nil }
                } else {
                    guard add(entry.amountMinor, to: entry.excludeFromIncomeExpense ? \.excludedIncome : \.income) else { return nil }
                }
                if entry.excludeFromIncomeExpense { continue }
            case .transfer: guard add(entry.amountMinor, to: \.transfer) else { return nil }
            case .refund:
                guard add(entry.amountMinor, to: \.refundTransfer) else { return nil }
                if let portion = LedgerRefundIncome.portion(forRefund: entry, in: document.entries) {
                    guard add(portion.amount, to: \.refundIncome) else { return nil }
                }
            case .balanceAdjustment: break
            }
            guard add(entry.feeMinor, to: \.fee), add(entry.discountMinor, to: \.discount) else { return nil }
        }
        return result
    }
}


extension LedgerSplitGroup {
    public static func projections(matching rows: [LedgerEntry], in entries: [LedgerEntry],
                                   category: LedgerStatisticsCategory? = nil) -> [UUID: Self] {
        let selected = rows.filter { row in
            row.isSplitGroupMember && (category == nil || category?.contributions[LedgerSearchEntryIdentity(row)] != nil)
        }
        let groups = Dictionary(grouping: selected, by: { $0.splitGroupID! })
        guard !groups.isEmpty else { return [:] }
        var counts: [UUID: Int] = [:]
        var refunds: [UUID: [LedgerEntry]] = [:]
        for entry in entries {
            if let id = entry.splitGroupID { counts[id, default: 0] += 1 }
            if entry.kind == .refund, let id = entry.sourceExpenseID { refunds[id, default: []].append(entry) }
        }
        var result: [UUID: Self] = [:]
        for (id, members) in groups {
            let ordered = members.sorted { ($0.splitLineIndex ?? 0) < ($1.splitLineIndex ?? 0) }
            var returned = Decimal(0), net: Int64 = 0, expense: Int64 = 0
            for row in ordered {
                let contribution = category?.contributions[LedgerSearchEntryIdentity(row)]
                let linked = (refunds[row.id] ?? []).filter { $0.bookID == row.bookID && !$0.excludeFromIncomeExpense }
                returned += contribution.map { Decimal($0.refunded) } ?? linked.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
                let value = contribution?.amount ?? LedgerReimbursementDisplayOptions.eligible(row, entries: linked)
                net += value
                if !row.isReimbursable && !row.excludeFromIncomeExpense { expense += value }
            }
            result[id] = Self(id: id, members: ordered, accountCount: counts[id] ?? members.count,
                              paid: members.reduce(0) { $0 + $1.expensePaidMinor },
                              net: net, expense: expense,
                              refunded: Money.boundedMinor(returned))
        }
        return result
    }

}
