import Foundation

public enum StatisticsCycle: String, CaseIterable {
    case week = "按周统计", month = "按月统计", year = "按年统计", all = "全部统计", custom = "范围统计"
    public var component: Calendar.Component { self == .year ? .year : self == .week ? .weekOfYear : .month }
    public var isRange: Bool { self == .all || self == .custom }
    public var bucketComponent: Calendar.Component { isRange ? .year : self == .year ? .month : .day }
    public var averageUnit: String { isRange ? "年均" : self == .year ? "月均" : "日均" }
    public var tablePrefix: String { self == .week ? "周" : self == .month ? "月" : self == .year ? "年" : "" }
}

public enum LedgerStatisticsPeriod {
    public static func range(start: Date, end: Date, calendar: Calendar = .current) -> DateInterval {
        let first = calendar.startOfDay(for: min(start, end))
        let last = calendar.startOfDay(for: max(start, end))
        return DateInterval(start: first, end: calendar.date(byAdding: .day, value: 1, to: last)!)
    }
    public static func buckets(in period: DateInterval, cycle: StatisticsCycle, calendar: Calendar = .current) -> [DateInterval] {
        let component = cycle.bucketComponent
        var cursor = calendar.dateInterval(of: component, for: period.start)!.start
        var output: [DateInterval] = []
        while cursor < period.end && output.count < 2400 {
            let next = calendar.date(byAdding: component, value: 1, to: cursor)!
            output.append(DateInterval(start: max(cursor, period.start), end: min(next, period.end)))
            cursor = next
        }
        return output
    }
    public static func weekTitle(_ period: DateInterval, calendar: Calendar = .current) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: period.end)!
        let f = DateFormatter();f.calendar = calendar;f.locale = Locale(identifier: "zh_CN");f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy年M月d日";let first = f.string(from: period.start)
        f.dateFormat = calendar.component(.year, from: period.start) != calendar.component(.year, from: last) ? "yyyy年M月d日" : calendar.component(.month, from: period.start) != calendar.component(.month, from: last) ? "M月d日" : "d日"
        return first + " ~ " + f.string(from: last)
    }
}

// Home has three independent period modes. In annual mode the charts cover
// the year while the record list follows the selected calendar month.
public enum LedgerOverviewPeriod {
    public static func interval(_ cycle: StatisticsCycle, at date: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> DateInterval {
        let budgetCycle: LedgerBudgetCycle = cycle == .year ? .year : cycle == .week ? .week : .month
        return budgetCycle.interval(containing: date, calendar: calendar, rules: rules)!
    }
    public static func buckets(_ cycle: StatisticsCycle, at date: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> [DateInterval] {
        LedgerStatisticsPeriod.buckets(in: interval(cycle, at: date, calendar: calendar, rules: rules), cycle: cycle, calendar: calendar)
    }
    public static func averageCount(_ cycle: StatisticsCycle, at date: Date, asOf: Date, calendar: Calendar = .current, rules: LedgerPeriodRules = .init()) -> Int {
        buckets(cycle, at: date, calendar: calendar, rules: rules).filter { $0.start <= asOf }.count
    }
}

/// Book-currency contributions captured with the same refund scope as the category total.
public struct LedgerCategoryContribution {
    public let amount: Int64
    public let original: Int64
    public let refunded: Int64
    public let discount: Int64

    /// Cash after discounts and refunds, independent of claim principal.
    public static func expense(_ entry: LedgerEntry, in entries: [LedgerEntry]) -> Self? {
        guard entry.kind == .expense else { return nil }
        let linked = LedgerRefundIncome.linkedRefunds(for: entry, in: entries)
        let refunded = Money.boundedMinor(linked.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) })
        let net = LedgerReimbursementDisplayOptions.eligible(entry, entries: linked)
        return Self(amount: net, original: entry.amountMinor, refunded: refunded, discount: entry.discountMinor)
    }

    public struct Display {
        public let amount: String
        public let subtitle: String?
        public let accessibilityLabel: String
        public var accessibilityValue: String { [amount, subtitle].compactMap { $0 }.joined(separator: "，") }
    }

    public func display(title: String, income: Bool, money: LedgerMoneyDisplayOptions = .init(),
                        context: [String] = []) -> Display {
        let label = ([title] + context).filter { !$0.isEmpty }.joined(separator: "，")
        return Display(amount: money.amount(amount, directionRequested: income ? "+" : "-"),
                       subtitle: subtitle(money), accessibilityLabel: label)
    }

    public func subtitle(_ display: LedgerMoneyDisplayOptions = .init()) -> String? {
        guard refunded > 0 || discount > 0 else { return nil }
        var parts = ["原 " + display.amount(original)]
        if discount > 0 { parts.append("优惠 " + display.amount(discount)) }
        if refunded > 0 { parts.append("已退 " + display.amount(refunded)) }
        return parts.joined(separator: " · ")
    }
}

public struct LedgerCategoryNetBreakdown: Equatable, Sendable {
    public let netMinor: Int64
    public let originalMinor: Int64
    public let refundedMinor: Int64
    public let discountMinor: Int64

    public init(netMinor: Int64, originalMinor: Int64, refundedMinor: Int64, discountMinor: Int64) {
        self.netMinor = netMinor
        self.originalMinor = originalMinor
        self.refundedMinor = refundedMinor
        self.discountMinor = discountMinor
    }

    public var hasRefundOffset: Bool { refundedMinor > 0 }
    public var hasAdjustment: Bool { refundedMinor > 0 || discountMinor > 0 }
}

public struct LedgerStatisticsCategory: Identifiable {
    public var id: String
    public var categoryID: UUID?
    public var name: String
    public var amount: Int64
    public var entryIdentities: Set<LedgerSearchEntryIdentity>
    public fileprivate(set) var contributions: [LedgerSearchEntryIdentity: LedgerCategoryContribution] = [:]
    public init(id: String, categoryID: UUID?, name: String, amount: Int64, entryIdentities: Set<LedgerSearchEntryIdentity>) {
        self.id = id
        self.categoryID = categoryID
        self.name = name
        self.amount = amount
        self.entryIdentities = entryIdentities
    }

    public var entryIDs: Set<UUID> { Set(entryIdentities.map(\.entryID)) }

    public var netBreakdown: LedgerCategoryNetBreakdown {
        let original = Money.boundedMinor(contributions.values.reduce(Decimal(0)) { $0 + Decimal($1.original) })
        let refunded = Money.boundedMinor(contributions.values.reduce(Decimal(0)) { $0 + Decimal($1.refunded) })
        let discount = Money.boundedMinor(contributions.values.reduce(Decimal(0)) { $0 + Decimal($1.discount) })
        return LedgerCategoryNetBreakdown(netMinor: amount, originalMinor: original, refundedMinor: refunded, discountMinor: discount)
    }

    /// Resolve the exact book-qualified rows contributing to this category, including derived components.
    public func entries(in document: LedgerDocument, sort: LedgerSearchSort = .newest,
                        asOf date: Date = Date(), showsHidden: Bool = false) -> [LedgerEntry] {
        let filter = LedgerSearchFilter(entryIdentities: entryIdentities, sort: sort)
        let rows = LedgerSearchEngine.filter(document, using: filter, asOf: date, showsHidden: showsHidden)
        guard [.largest, .smallest].contains(sort),
              !contributions.isEmpty || ["transfer-fee", "transfer-discount", "refund-excess"].contains(id) else { return rows }
        func component(_ entry: LedgerEntry) -> Int64 {
            if let value = contributions[LedgerSearchEntryIdentity(entry)] { return value.amount }
            switch id {
            case "transfer-fee": return entry.feeMinor
            case "transfer-discount": return entry.discountMinor
            default: return LedgerSearchEngine.refundIncomeAmount(entry, document: document) ?? 0
            }
        }
        return rows.sorted {
            let lhs = component($0), rhs = component($1)
            if lhs != rhs { return sort == .largest ? lhs > rhs : lhs < rhs }
            if $0.accountingDate != $1.accountingDate { return $0.accountingDate > $1.accountingDate }
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

public struct LedgerStatisticsSnapshot {
    public init() {}

    public var sourceIdentities: [String: Set<LedgerSearchEntryIdentity>] = [:]
    public var sourceIDs: [String: Set<UUID>] { sourceIdentities.mapValues { Set($0.map(\.entryID)) } }
    public var income: Int64 = 0
    public var expense: Int64 = 0
    public var refund: Int64 = 0
    public var refundIncome: Int64 = 0
    public var discount: Int64 = 0
    public var fee: Int64 = 0
    public var transfer: Int64 = 0
    public var repayments: Int64 = 0
    public var collections: Int64 = 0
    public var borrowed: Int64 = 0
    public var lent: Int64 = 0
    public var recharge: Int64 = 0
    public var pending: Int64 = 0
    public var reimbursed: Int64 = 0
    public var reimbursementIncome: Int64 = 0
    public var expenseCategories: [LedgerStatisticsCategory] = []
    public var incomeCategories: [LedgerStatisticsCategory] = []
}

public enum LedgerStatisticsEngine {
    // Applied refunds reduce their original expense; derived excess income follows
    // the actual refund date, as verified by the isolated cross-month source case.
    public static func snapshot(document: LedgerDocument, scope: LedgerSearchFilter, period: DateInterval, groupsParents: Bool, showsHidden: Bool = false, calendar: Calendar = .current) -> LedgerStatisticsSnapshot? {
        guard period.start < period.end else { return nil }
        var filter = scope; filter.time = .all; filter.start = nil; filter.end = nil
        let base = LedgerSearchEngine.filter(document, using: filter, asOf: period.start, calendar: calendar, showsHidden: showsHidden)
        let items = base.filter {
            let date = $0.accountingDate(in: calendar)
            return date >= period.start && date < period.end
        }
        // A source filter selects expenses, not the destination accounts of their refunds.
        let hidden = Set(document.accounts.filter(\.isHidden).map(\.id))
        let visible = showsHidden || hidden.isEmpty ? document.entries : document.entries.filter {
            LedgerSearchEngine.accountIDs($0).isDisjoint(with: hidden)
        }
        let accountTypes = Dictionary(document.accounts.map { ($0.id, $0.displayType) }, uniquingKeysWith: { first, _ in first })
        var result = LedgerStatisticsSnapshot()
        var expenseGroups: [String: LedgerStatisticsCategory] = [:], incomeGroups: [String: LedgerStatisticsCategory] = [:]
        var valid = true
        func track(_ key: String, _ entry: LedgerEntry) {
            result.sourceIdentities[key, default: []].insert(LedgerSearchEntryIdentity(entry))
        }
        func add(_ amount: Int64, _ key: WritableKeyPath<LedgerStatisticsSnapshot, Int64>) {
            let (sum, overflow) = result[keyPath: key].addingReportingOverflow(amount)
            if overflow { valid = false } else { result[keyPath: key] = sum }
        }
        func group(_ amount: Int64, entry: LedgerEntry, derived: String? = nil, title: String? = nil, income: Bool, refunded: Int64 = 0) {
            guard amount > 0 || entry.isSplitGroupMember else { return }
            var category = document.categories.first { $0.id == entry.categoryID }
            if groupsParents, let parent = category?.parentID { category = document.categories.first { $0.id == parent } ?? category }
            let key = derived ?? category?.id.uuidString ?? ((entry.bookID?.uuidString ?? "") + ":" + entry.category)
            var value = (income ? incomeGroups[key] : expenseGroups[key]) ?? LedgerStatisticsCategory(id: key, categoryID: derived == nil ? category?.id : nil, name: title ?? category?.name ?? entry.category, amount: 0, entryIdentities: [])
            let (sum, overflow) = value.amount.addingReportingOverflow(amount)
            if overflow { valid = false; return }
            let identity = LedgerSearchEntryIdentity(entry)
            value.amount = sum
            value.entryIdentities.insert(identity)
            value.contributions[identity] = LedgerCategoryContribution(amount: amount, original: entry.amountMinor,
                refunded: refunded, discount: entry.kind == .expense ? entry.discountMinor : 0)
            if income { incomeGroups[key] = value } else { expenseGroups[key] = value }
        }
        for entry in items {
            if entry.kind == .transfer {
                let from = entry.fromAccountID.flatMap { accountTypes[$0] }, to = entry.toAccountID.flatMap { accountTypes[$0] }
                let repayment = to?.usesDebtBalance == true
                let collection = from?.kind == .loan && from?.usesDebtBalance == false
                let recharge = to?.kind == .prepaid
                let borrowing = from?.id == "借入", lending = to?.id == "借出"
                // Static original endpoint predicates are independent. A loan-to-loan
                // transfer may contribute to more than one specialized metric.
                if repayment { track("repayments", entry);add(entry.amountMinor, \.repayments) }
                if collection { track("collections", entry);add(entry.amountMinor, \.collections) }
                if recharge { track("recharge", entry);add(entry.amountMinor, \.recharge) }
                if borrowing { track("borrowed", entry);add(entry.amountMinor, \.borrowed) }
                if lending { track("lent", entry);add(entry.amountMinor, \.lent) }
                if !repayment && !collection && !recharge && !borrowing && !lending && from?.group != "应付账户" && to?.group != "应收账户" {
                    track("transfer", entry);add(entry.amountMinor, \.transfer)
                }
            }
            guard !entry.excludeFromIncomeExpense else { continue }
            switch entry.kind {
            case .expense:
                let (rawPaid, overflow) = entry.amountMinor.subtractingReportingOverflow(entry.discountMinor)
                guard !overflow else { return nil }
                let paid = entry.foreignExpensePaidMinor ?? max(0, rawPaid)
                var refunded: Int64 = 0
                for refund in LedgerRefundIncome.linkedRefunds(for: entry, in: visible) {
                    let (sum, overflow) = refunded.addingReportingOverflow(refund.amountMinor)
                    guard !overflow else { return nil }; refunded = sum
                }
                let applied = LedgerRefundIncome.preciseAppliedBaseMinor(for: entry, in: visible) ?? min(paid, refunded)
                let net = paid - min(paid, applied)
                if entry.isReimbursable {
                    if entry.reimbursementAmountMinor > 0 { track("reimbursed", entry) }
                    let pending = LedgerReimbursementDisplayOptions.remaining(entry, entries: document.entries)
                    if pending > 0 { track("pending", entry) }
                    add(entry.reimbursementAmountMinor, \.reimbursed)
                    add(pending, \.pending)
                    continue
                }
                track("expense", entry)
                if refunded > 0 { track("refund", entry) }
                if entry.discountMinor > 0 { track("discount", entry) }
                add(net, \.expense); add(refunded, \.refund); add(entry.discountMinor, \.discount)
                group(net, entry: entry, income: false, refunded: refunded)
            case .income:
                if entry.sourceExpenseID != nil { track("reimbursementIncome", entry);add(entry.amountMinor, \.reimbursementIncome);continue }
                track("income", entry);add(entry.amountMinor, \.income); group(entry.amountMinor, entry: entry, income: true)
            case .transfer:
                if entry.feeMinor > 0 { track("expense", entry);track("fee", entry) }
                if entry.discountMinor > 0 { track("income", entry);track("discount", entry) }
                add(entry.feeMinor, \.fee); add(entry.feeMinor, \.expense); add(entry.discountMinor, \.discount); add(entry.discountMinor, \.income)
                group(entry.feeMinor, entry: entry, derived: "transfer-fee", title: "转账手续费", income: false)
                group(entry.discountMinor, entry: entry, derived: "transfer-discount", title: "转账优惠", income: true)
            case .refund:
                if let portion = LedgerRefundIncome.portion(forRefund: entry, in: visible) {
                    track("refundIncome", entry);track("income", entry)
                    add(portion.amount, \.refundIncome);add(portion.amount, \.income)
                    group(portion.amount, entry: entry, derived: "refund-excess", title: "退款收入", income: true)
                }
            case .balanceAdjustment: break
            }
        }
        guard valid else { return nil }
        let order: (LedgerStatisticsCategory, LedgerStatisticsCategory) -> Bool = { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }
        result.expenseCategories = expenseGroups.values.filter { $0.amount > 0 }.sorted(by: order); result.incomeCategories = incomeGroups.values.sorted(by: order)
        return result
    }
}
