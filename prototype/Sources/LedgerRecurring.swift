import Foundation
import CryptoKit

public enum LedgerRecurringCategoryKind: String, Codable {
    case expense
    case income
    case other
}

public enum LedgerRecurringEntryKind: String, Codable, CaseIterable {
    case expense
    case income
    case transfer

    public var categoryKind: LedgerRecurringCategoryKind {
        switch self {
        case .expense: return .expense
        case .income: return .income
        case .transfer: return .other
        }
    }
}

public enum LedgerRecurringRule: Codable, Equatable {
    case daily(everyDays: Int)
    case weekly(everyWeeks: Int, isoWeekdays: [Int])
    case monthly(everyMonths: Int, monthDays: [Int], includesLastDay: Bool)
}

public enum LedgerRecurringAccountKind: String, Codable {
    case cash
    case bank
    case otherAsset
    case creditCard
    case loan
    case other

    public var isSupportedOrdinaryAccount: Bool {
        self == .cash || self == .bank || self == .otherAsset
    }
}

public enum LedgerRecurringRateSource: String, Codable {
    case custom = "自定义汇率"
    case history = "账本历史流水"
    case valuation = "账户估值"
    case plan = "计划汇率"
}

public enum LedgerRecurringResumeMode: Equatable {
    case catchUp, skipToNextFuture
}

public struct LedgerRecurringSkippedPeriod: Codable, Equatable {
    public let firstDueAt: Date
    public let lastDueAt: Date
    public let skippedCount: Int
    public let resumedAt: Date
}

public struct LedgerRecurringOccurrence: Codable, Identifiable, Equatable {
    public var id: UUID
    public var sequence: Int
    public var scheduledAt: Date
    public var scheduledDayKey: String
    public var rateSource: LedgerRecurringRateSource?
    public var postedAt: Date
    public var entryID: UUID
    public var executionExchangeRate: String? = nil

    public init(id: UUID, sequence: Int, scheduledAt: Date, scheduledDayKey: String, postedAt: Date, entryID: UUID) {
        self.id = id
        self.sequence = sequence
        self.scheduledAt = scheduledAt
        self.scheduledDayKey = scheduledDayKey
        self.postedAt = postedAt
        self.entryID = entryID
    }
}

public struct LedgerRecurringForeignAmount: Codable, Equatable {
    public let currencyCode: String
    public let originalMinor: Int64
    public let exchangeRate: String

    public init(currencyCode: String, originalMinor: Int64, exchangeRate: String) {
        self.currencyCode = currencyCode
        self.originalMinor = originalMinor
        self.exchangeRate = exchangeRate
    }

    public func usingRate(_ rate: String?) -> Self {
        .init(currencyCode: currencyCode, originalMinor: originalMinor, exchangeRate: rate ?? exchangeRate)
    }
}

public struct LedgerRecurringTransfer: Codable, Equatable {
    public var fromAccountID: UUID?
    public var toAccountID: UUID?
    public var feeMinor: Int64 = 0
    public var feeAccountID: UUID? = nil
    public var discountMinor: Int64 = 0
    public var discountAccountID: UUID? = nil

    public init(fromAccountID: UUID?, toAccountID: UUID?, feeMinor: Int64 = 0, feeAccountID: UUID? = nil,
                discountMinor: Int64 = 0, discountAccountID: UUID? = nil) {
        self.fromAccountID = fromAccountID
        self.toAccountID = toAccountID
        self.feeMinor = feeMinor
        self.feeAccountID = feeAccountID
        self.discountMinor = discountMinor
        self.discountAccountID = discountAccountID
    }

    public var hasExternalEndpoint: Bool { fromAccountID == nil || toAccountID == nil }

    public func usesAccount(_ id: UUID) -> Bool {
        fromAccountID == id || toAccountID == id || feeAccountID == id || discountAccountID == id
    }
}

public struct LedgerRecurringPlan: Codable, Identifiable, Equatable {
    public var id: UUID
    public var bookID: UUID
    public var name: String
    public var kind: LedgerRecurringEntryKind
    public var accountID: UUID?
    public var categoryID: UUID?
    public var amountMinor: Int64
    public var note: String
    public var startAt: Date
    public var endDate: Date?
    public var intervalDays: Int
    public var totalOccurrences: Int
    public var isPaused: Bool
    public var timeZoneIdentifier: String
    public var createdAt: Date
    public var updatedAt: Date
    public var nextDueAt: Date?
    public var pendingOccurrenceID: UUID?
    public var occurrences: [LedgerRecurringOccurrence]
    public var rule: LedgerRecurringRule? = nil
    public var isUnlimited: Bool? = nil
    public var isReimbursable: Bool? = nil
    public var excludeFromIncomeExpense: Bool? = nil
    public var excludeFromBudget: Bool? = nil
    public var tagIDs: [UUID]? = nil
    public var foreignAmount: LedgerRecurringForeignAmount? = nil
    public var transfer: LedgerRecurringTransfer? = nil

    public var semanticRevision = 0
    public var skippedPeriods: [LedgerRecurringSkippedPeriod]?
    public var consumedCount: Int {
        (skippedPeriods ?? []).reduce(completedCount) { count, period in
            let sum = count.addingReportingOverflow(period.skippedCount)
            return sum.overflow || period.skippedCount <= 0 ? Int.max : sum.partialValue
        }
    }
    public var completedCount: Int { occurrences.count }
    public var effectiveRule: LedgerRecurringRule { rule ?? .daily(everyDays: intervalDays) }
    public var executionLimit: Int? { isUnlimited == true ? nil : totalOccurrences }
    public var remainingLimit: Int? { executionLimit.map { max(0, $0 - consumedCount) } }
    /// Finite compatibility value for existing consumers. Unlimited plans
    /// must use `remainingLimit` to distinguish “unlimited” from zero.
    public var remainingCount: Int { remainingLimit ?? 0 }
    public var isFinished: Bool { nextDueAt == nil || remainingLimit == 0 }

    public init(
        id: UUID,
        bookID: UUID,
        name: String,
        kind: LedgerRecurringEntryKind = .expense,
        accountID: UUID?,
        categoryID: UUID?,
        amountMinor: Int64,
        note: String,
        startAt: Date,
        endDate: Date?,
        intervalDays: Int,
        totalOccurrences: Int,
        isPaused: Bool = false,
        timeZoneIdentifier: String,
        createdAt: Date,
        updatedAt: Date,
        nextDueAt: Date?,
        pendingOccurrenceID: UUID?,
        occurrences: [LedgerRecurringOccurrence] = [],
        rule: LedgerRecurringRule? = nil,
        isUnlimited: Bool? = nil,
        isReimbursable: Bool? = nil,
        excludeFromIncomeExpense: Bool? = nil,
        excludeFromBudget: Bool? = nil,
        tagIDs: [UUID]? = nil,
        foreignAmount: LedgerRecurringForeignAmount? = nil,
        transfer: LedgerRecurringTransfer? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.kind = kind
        self.accountID = accountID
        self.categoryID = categoryID
        self.amountMinor = amountMinor
        self.note = note
        self.startAt = startAt
        self.endDate = endDate
        self.intervalDays = intervalDays
        self.totalOccurrences = totalOccurrences
        self.isPaused = isPaused
        self.timeZoneIdentifier = timeZoneIdentifier
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.nextDueAt = nextDueAt
        self.pendingOccurrenceID = pendingOccurrenceID
        self.occurrences = occurrences
        self.rule = rule
        self.isUnlimited = isUnlimited
        self.isReimbursable = isReimbursable
        self.excludeFromIncomeExpense = excludeFromIncomeExpense
        self.excludeFromBudget = excludeFromBudget
        self.tagIDs = tagIDs
        self.foreignAmount = foreignAmount
        self.transfer = transfer
    }
}

public struct LedgerRecurringPostingAmounts {
    public let principal: Int64
    public let fee: Int64
    public let discount: Int64
}

public struct LedgerRecurringPlanDraft: Equatable {
    public var id: UUID
    public var bookID: UUID
    public var name: String
    public var kind: LedgerRecurringEntryKind
    public var accountID: UUID?
    public var categoryID: UUID?
    public var amountMinor: Int64
    public var note: String
    public var startAt: Date
    public var endDate: Date?
    public var intervalDays: Int
    public var totalOccurrences: Int
    public var timeZoneIdentifier: String
    public var rule: LedgerRecurringRule? = nil
    public var isUnlimited: Bool? = nil
    public var isReimbursable: Bool? = nil
    public var excludeFromIncomeExpense: Bool? = nil
    public var excludeFromBudget: Bool? = nil
    public var tagIDs: [UUID]? = nil
    public var foreignAmount: LedgerRecurringForeignAmount? = nil
    public var transfer: LedgerRecurringTransfer? = nil

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        name: String,
        kind: LedgerRecurringEntryKind = .expense,
        accountID: UUID?,
        categoryID: UUID?,
        amountMinor: Int64,
        note: String = "",
        startAt: Date,
        endDate: Date? = nil,
        intervalDays: Int = 1,
        totalOccurrences: Int,
        timeZoneIdentifier: String,
        rule: LedgerRecurringRule? = nil,
        isUnlimited: Bool? = nil,
        isReimbursable: Bool? = nil,
        excludeFromIncomeExpense: Bool? = nil,
        excludeFromBudget: Bool? = nil,
        tagIDs: [UUID]? = nil,
        foreignAmount: LedgerRecurringForeignAmount? = nil,
        transfer: LedgerRecurringTransfer? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.kind = kind
        self.accountID = accountID
        self.categoryID = categoryID
        self.amountMinor = amountMinor
        self.note = note
        self.startAt = startAt
        self.endDate = endDate
        self.intervalDays = intervalDays
        self.totalOccurrences = totalOccurrences
        self.timeZoneIdentifier = timeZoneIdentifier
        self.rule = rule
        self.isUnlimited = isUnlimited
        self.isReimbursable = isReimbursable
        self.excludeFromIncomeExpense = excludeFromIncomeExpense
        self.excludeFromBudget = excludeFromBudget
        self.tagIDs = tagIDs
        self.foreignAmount = foreignAmount
        self.transfer = transfer
    }
}

/// The domain receives only the account properties needed to validate a plan.
/// It never reads an application store, ledger file, preference, or UI object.
public struct LedgerRecurringAccountSnapshot: Equatable {
    public var id: UUID
    public var bookID: UUID
    public var kind: LedgerRecurringAccountKind
    public var currencyCode: String
    public var isSharedAcrossBooks: Bool
    public var isAvailableForRecords: Bool

    public init(
        id: UUID,
        bookID: UUID,
        kind: LedgerRecurringAccountKind,
        currencyCode: String,
        isSharedAcrossBooks: Bool,
        isAvailableForRecords: Bool
    ) {
        self.id = id
        self.bookID = bookID
        self.kind = kind
        self.currencyCode = currencyCode
        self.isSharedAcrossBooks = isSharedAcrossBooks
        self.isAvailableForRecords = isAvailableForRecords
    }
}

public struct LedgerRecurringCategorySnapshot: Equatable {
    public var id: UUID
    public var bookID: UUID
    public var kind: LedgerRecurringCategoryKind
    public var isArchived: Bool

    public init(
        id: UUID,
        bookID: UUID,
        kind: LedgerRecurringCategoryKind,
        isArchived: Bool
    ) {
        self.id = id
        self.bookID = bookID
        self.kind = kind
        self.isArchived = isArchived
    }
}

public struct LedgerRecurringTagSnapshot: Equatable {
    public var id: UUID
    public var bookID: UUID
    public var isArchived: Bool
    public var sharedAcrossBooks: Bool

    public func isAvailable(in bookID: UUID) -> Bool {
        self.bookID == bookID || sharedAcrossBooks
    }

    public init(
        id: UUID,
        bookID: UUID,
        isArchived: Bool,
        sharedAcrossBooks: Bool
    ) {
        self.id = id
        self.bookID = bookID
        self.isArchived = isArchived
        self.sharedAcrossBooks = sharedAcrossBooks
    }
}

public struct LedgerRecurringContext {
    public var activeBookID: UUID
    public var bookIDs: Set<UUID>
    public var accounts: [LedgerRecurringAccountSnapshot]
    public var categories: [LedgerRecurringCategorySnapshot]
    public var tags: [LedgerRecurringTagSnapshot] = []

    // The standalone schedule engine accepts only domestic plans. The ledger
    // adapter supplies the shared currency checks when constructing a context.
    var validateCurrency: (LedgerRecurringPlan) throws -> Void = { plan in
        guard plan.foreignAmount == nil,
              plan.occurrences.allSatisfy({ $0.executionExchangeRate == nil }) else {
            throw LedgerRecurringDomainError.invalid("当前周期上下文不支持外币。")
        }
    }
}

public enum LedgerRecurringDomainError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case invalid(String)
    case reference(String)
    case duplicateIdentifier(String)
    case staleOccurrence
    case notDue
    case paused
    case finished
    case editedAfterExecution
    case dateCalculation

    public var description: String {
        switch self {
        case .invalid(let message): return message
        case .reference(let message): return message
        case .duplicateIdentifier(let label): return "重复的\(label)标识。"
        case .staleOccurrence: return "周期已变化，请刷新后重试。"
        case .notDue: return "该周期尚未到执行日期。"
        case .paused: return "该周期已暂停，不能执行。"
        case .finished: return "该周期已结束，没有待执行次数。"
        case .editedAfterExecution: return "周期已有执行记录；首版不支持修改金额或计划规则。"
        case .dateCalculation: return "无法按保存的时区计算下一个有效执行日期。"
        }
    }

    public var errorDescription: String? { description }
}

public struct LedgerRecurringPostResult: Equatable {
    public var plans: [LedgerRecurringPlan]
    public var occurrence: LedgerRecurringOccurrence?
    public var wasIdempotentNoOp: Bool
}

public enum LedgerRecurringDomain {
    /// Product safety bound for finite plans; unlimited plans do not use it.
    public static let maximumOccurrenceCount = 10_000
    /// Product bound for intervals, not an iCost limit.
    public static let maximumRuleInterval = 365
    public static let supportedCurrencyCode = "CNY"
    public static let supportedIntervalDays = 1
    public static let minimumCalendarYear = 1900
    public static let maximumCalendarYear = 2100
    public static let maximumNameLength = 60
    public static let metadataSchemaVersion = 26
    public static let incomeSchemaVersion = 31
    public static let foreignAmountSchemaVersion = 32
    public static let transferSchemaVersion = 33
    public static let externalTransferSchemaVersion = 34
    public static let foreignTransferSchemaVersion = 35
    private static let maximumCalendarSearchDays = (maximumCalendarYear - minimumCalendarYear + 1) * 366

    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year!, parts.month!, parts.day!)
    }

    // UInt64 big-endian byte lengths, raw RFC UUID bytes, Gregorian ASCII day.
    static func identity(planID: UUID, dayKey: String, entry: Bool = false) -> UUID {
        let domain = entry ? "ApolloCost.recurring.entry.v1" : "ApolloCost.recurring.occurrence.v1"
        var bytes = Data()
        for field in [Data(domain.utf8), withUnsafeBytes(of: planID.uuid) { Data($0) }, Data(dayKey.utf8)] {
            withUnsafeBytes(of: UInt64(field.count).bigEndian) { bytes.append(contentsOf: $0) }
            bytes.append(field)
        }
        var b = Array(SHA256.hash(data: bytes).prefix(16))
        b[6] = (b[6] & 0x0f) | 0x80
        b[8] = (b[8] & 0x3f) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    public static func calendar(timeZoneIdentifier: String) throws -> Calendar {
        guard let timeZone = TimeZone(identifier: timeZoneIdentifier) else {
            throw LedgerRecurringDomainError.invalid("周期时区标识无效。")
        }
        var value = Calendar(identifier: .gregorian)
        value.timeZone = timeZone
        value.locale = Locale(identifier: "en_US_POSIX")
        return value
    }

    public static func makePlan(
        from draft: LedgerRecurringPlanDraft,
        context: LedgerRecurringContext,
        existingPlans: [LedgerRecurringPlan],
        now: Date,
        preservingArchivedTagIDs: Set<UUID> = []
    ) throws -> LedgerRecurringPlan {
        try validateGraph(existingPlans, context: context)
        guard draft.bookID == context.activeBookID, context.bookIDs.contains(context.activeBookID) else {
            throw LedgerRecurringDomainError.reference("周期必须属于当前有效账本。")
        }
        guard !existingPlans.contains(where: { $0.id == draft.id }) else {
            throw LedgerRecurringDomainError.duplicateIdentifier("周期计划")
        }
        let normalizedName = try validatedName(draft.name)
        guard draft.amountMinor > 0 else {
            throw LedgerRecurringDomainError.invalid("周期金额必须大于 0。")
        }
        let rule = try validatedRule(draft.rule, legacyIntervalDays: draft.intervalDays)
        try validateExecutionLimit(totalOccurrences: draft.totalOccurrences, isUnlimited: draft.isUnlimited)
        let storedIntervalDays: Int
        switch rule {
        case .daily(let days): storedIntervalDays = days
        case .weekly, .monthly: storedIntervalDays = supportedIntervalDays
        }
        let scheduleCalendar = try calendar(timeZoneIdentifier: draft.timeZoneIdentifier)
        let startAt = scheduleCalendar.startOfDay(
            for: try normalizedValidDate(draft.startAt, calendar: scheduleCalendar, label: "开始日期")
        )
        let endDate: Date?
        if let draftEndDate = draft.endDate {
            let rawEndDate = try normalizedValidDate(draftEndDate, calendar: scheduleCalendar, label: "结束日期")
            endDate = scheduleCalendar.startOfDay(for: rawEndDate)
            guard isSameOrEarlierDay(startAt, than: endDate!, calendar: scheduleCalendar) else {
                throw LedgerRecurringDomainError.invalid("结束日期不能早于开始日期。")
            }
        } else {
            endDate = nil
        }
        if draft.kind != .transfer {
            try validateOrdinaryDraftReferences(draft, context: context)
        }
        let normalizedTagIDs = try selectedTagIDs(
            draft.tagIDs,
            bookID: context.activeBookID,
            context: context,
            preservingArchivedTagIDs: preservingArchivedTagIDs
        )

        let persistedNow = try normalizedValidDate(now, calendar: scheduleCalendar, label: "创建时间")
        let initialDue = try firstScheduledDate(rule: rule, startAt: startAt,
                                                endDate: endDate, calendar: scheduleCalendar)
        let plan = LedgerRecurringPlan(
            id: draft.id,
            bookID: context.activeBookID,
            name: normalizedName,
            kind: draft.kind,
            accountID: draft.accountID,
            categoryID: draft.categoryID,
            amountMinor: draft.amountMinor,
            note: draft.note,
            startAt: startAt,
            endDate: endDate,
            intervalDays: storedIntervalDays,
            totalOccurrences: draft.totalOccurrences,
            timeZoneIdentifier: draft.timeZoneIdentifier,
            createdAt: persistedNow,
            updatedAt: persistedNow,
            nextDueAt: initialDue,
            pendingOccurrenceID: initialDue.map { identity(planID: draft.id, dayKey: dayKey($0, calendar: scheduleCalendar)) },
            rule: draft.rule,
            isUnlimited: draft.isUnlimited,
            isReimbursable: draft.isReimbursable == true ? true : nil,
            excludeFromIncomeExpense: draft.excludeFromIncomeExpense == true ? true : nil,
            excludeFromBudget: draft.excludeFromBudget == true ? true : nil,
            tagIDs: normalizedTagIDs,
            foreignAmount: draft.foreignAmount,
            transfer: draft.transfer
        )
        try validateSupportedSchedule(plan, rule: rule, calendar: scheduleCalendar)
        try validateGraph(existingPlans + [plan], context: context)
        return plan
    }

    private static func validateOrdinaryDraftReferences(_ draft: LedgerRecurringPlanDraft, context: LedgerRecurringContext) throws {
        guard let account = uniqueAccount(draft.accountID, in: context.accounts),
              account.bookID == context.activeBookID,
              account.kind.isSupportedOrdinaryAccount,
              !account.isSharedAcrossBooks,
              accountAccepts(account.currencyCode, currencyCode: draft.foreignAmount?.currencyCode),
              account.isAvailableForRecords else {
            throw LedgerRecurringDomainError.reference(draft.foreignAmount == nil
                ? "请选择当前账本中可用的人民币账户。" : "请选择人民币账户或与账单同币种的账户。")
        }
        guard let category = uniqueCategory(draft.categoryID, in: context.categories),
              category.bookID == context.activeBookID,
              category.kind == draft.kind.categoryKind,
              !category.isArchived else {
            let message = draft.kind == .income
                ? "请选择当前账本中有效的收入分类。"
                : "请选择当前账本中有效的支出分类。"
            throw LedgerRecurringDomainError.reference(message)
        }
    }

    public static func validateGraph(_ plans: [LedgerRecurringPlan], context: LedgerRecurringContext) throws {
        try requireUnique(plans.map(\.id), label: "周期计划")
        try requireUnique(context.accounts.map(\.id), label: "账户")
        try requireUnique(context.categories.map(\.id), label: "分类")
        try requireUnique(context.tags.map(\.id), label: "标签")
        let allOccurrenceIDs = plans.flatMap { plan in
            plan.occurrences.map(\.id) + (plan.pendingOccurrenceID.map { [$0] } ?? [])
        }
        try requireUnique(allOccurrenceIDs, label: "执行记录")
        let allEntryIDs = plans.flatMap { $0.occurrences.map(\.entryID) }
        try requireUnique(allEntryIDs, label: "周期流水")

        for plan in plans {
            guard context.bookIDs.contains(plan.bookID) else {
                throw LedgerRecurringDomainError.reference("周期计划所属账本不存在。")
            }
            guard let scheduleCalendar = try? calendar(timeZoneIdentifier: plan.timeZoneIdentifier) else {
                throw LedgerRecurringDomainError.invalid("周期计划时区标识无效。")
            }
            let rule = try validatedRule(plan.rule, legacyIntervalDays: plan.intervalDays)
            let canonicalInterval: Int
            switch rule {
            case .daily(let days): canonicalInterval = days
            case .weekly, .monthly: canonicalInterval = supportedIntervalDays
            }
            try validateExecutionLimit(totalOccurrences: plan.totalOccurrences, isUnlimited: plan.isUnlimited)
            let name = plan.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= maximumNameLength,
                  plan.amountMinor > 0,
                  plan.intervalDays == canonicalInterval,
                  plan.executionLimit.map({ plan.occurrences.count <= $0 }) ?? true else {
                throw LedgerRecurringDomainError.invalid("周期名称、金额、类型、规则或执行次数无效。")
            }
            try context.validateCurrency(plan)
            try validatePostingReferences(plan, context: context)
            try validatePersistedTagIDs(plan.tagIDs, bookID: plan.bookID, context: context)
            try validateMetadataValues(plan)
            try validateSupportedSchedule(plan, rule: rule, calendar: scheduleCalendar)

            let startSequence = try normalizedValidDate(plan.startAt, calendar: scheduleCalendar, label: "开始日期")
            guard startSequence == plan.startAt,
                  scheduleCalendar.startOfDay(for: plan.startAt) == plan.startAt else {
                throw LedgerRecurringDomainError.invalid("周期开始日期未按当地日期边界保存。")
            }
            let expectedEndDate: Date?
            if let endDate = plan.endDate {
                let normalized = try normalizedValidDate(endDate, calendar: scheduleCalendar, label: "结束日期")
                expectedEndDate = scheduleCalendar.startOfDay(for: normalized)
                guard expectedEndDate == endDate,
                      isSameOrEarlierDay(plan.startAt, than: endDate, calendar: scheduleCalendar) else {
                    throw LedgerRecurringDomainError.invalid("周期结束日期未规范化或早于开始日期。")
                }
            } else {
                expectedEndDate = nil
            }
            guard plan.createdAt == (try normalizedValidDate(plan.createdAt, calendar: scheduleCalendar, label: "创建时间")),
                  plan.updatedAt == (try normalizedValidDate(plan.updatedAt, calendar: scheduleCalendar, label: "修改时间")) else {
                throw LedgerRecurringDomainError.invalid("周期创建或修改时间未按整秒保存。")
            }
            guard plan.updatedAt >= plan.createdAt,
                  (plan.occurrences.last?.postedAt ?? plan.createdAt) <= plan.updatedAt else {
                throw LedgerRecurringDomainError.reference("周期修改时间必须不早于创建时间和最近一次执行时间。")
            }

            var expectedDue = try firstScheduledDate(rule: rule, startAt: plan.startAt,
                                                     endDate: expectedEndDate, calendar: scheduleCalendar)
            guard plan.semanticRevision >= 0, plan.skippedPeriods?.isEmpty != true else {
                throw LedgerRecurringDomainError.invalid("周期修订或跳期记录无效。")
            }
            var previousTime = plan.createdAt
            var consumed = 0
            var skips = (plan.skippedPeriods ?? [])[...]
            // Merge postings and audited skips against the original schedule. A skip
            // must cover exactly the outstanding dates through the resume day.
            for offset in 0...plan.occurrences.count {
                while let skip = skips.first, let due = expectedDue, skip.firstDueAt == due {
                    guard skip.resumedAt >= previousTime, skip.resumedAt <= plan.updatedAt,
                          skip.resumedAt == (try normalizedValidDate(skip.resumedAt, calendar: scheduleCalendar, label: "恢复时间")),
                          let span = try skipSpan(plan, from: due, consumed: consumed,
                                                  now: skip.resumedAt, calendar: scheduleCalendar),
                          span.record == skip else {
                        throw LedgerRecurringDomainError.reference("周期跳过区间与恢复时间不匹配。")
                    }
                    consumed += skip.skippedCount
                    previousTime = skip.resumedAt
                    expectedDue = span.next
                    skips = skips.dropFirst()
                }
                if offset == plan.occurrences.count { break }
                let occurrence = plan.occurrences[offset]
                guard let due = expectedDue,
                      occurrence.sequence == offset + 1,
                      occurrence.scheduledAt == due,
                      occurrence.scheduledDayKey == dayKey(due, calendar: scheduleCalendar),
                      occurrence.id == identity(planID: plan.id, dayKey: occurrence.scheduledDayKey),
                      occurrence.entryID == identity(planID: plan.id, dayKey: occurrence.scheduledDayKey, entry: true),
                      occurrence.postedAt == (try normalizedValidDate(occurrence.postedAt, calendar: scheduleCalendar, label: "执行时间")),
                      occurrence.postedAt >= due, occurrence.postedAt >= previousTime,
                      occurrence.postedAt <= plan.updatedAt else {
                    throw LedgerRecurringDomainError.reference("周期执行记录顺序、日期、标识或时间不匹配。")
                }
                previousTime = occurrence.postedAt
                consumed += 1
                expectedDue = try following(plan, after: due, consumed: consumed, calendar: scheduleCalendar)
            }
            let expectedToken = expectedDue.map { identity(planID: plan.id, dayKey: dayKey($0, calendar: scheduleCalendar)) }
            guard skips.isEmpty, plan.nextDueAt == expectedDue, plan.pendingOccurrenceID == expectedToken else {
                throw LedgerRecurringDomainError.reference("周期跳期、下次日期与待执行编号不匹配。")
            }
        }
    }

    private static func following(_ plan: LedgerRecurringPlan, after due: Date, consumed: Int,
                                  calendar: Calendar) throws -> Date? {
        if let limit = plan.executionLimit, consumed >= limit { return nil }
        return try nextScheduledDate(after: due, startAt: plan.startAt, rule: plan.effectiveRule,
                                     endDate: plan.endDate, calendar: calendar)
    }

    private static func skipSpan(_ plan: LedgerRecurringPlan, from first: Date, consumed: Int,
                                 now: Date, calendar: Calendar) throws -> (record: LedgerRecurringSkippedPeriod, next: Date?)? {
        let today = calendar.startOfDay(for: now)
        guard first <= today else { return nil }
        var next: Date? = first
        var count = 0
        var last = first
        while let due = next, due <= today {
            last = due
            count += 1
            next = try following(plan, after: due, consumed: consumed + count, calendar: calendar)
        }
        return (.init(firstDueAt: first, lastDueAt: last, skippedCount: count, resumedAt: now), next)
    }

    public static func editUnexecutedPlan(
        planID: UUID,
        name: String,
        amountMinor: Int64,
        plans: [LedgerRecurringPlan],
        context: LedgerRecurringContext,
        now: Date
    ) throws -> [LedgerRecurringPlan] {
        try validateGraph(plans, context: context)
        guard let index = plans.firstIndex(where: { $0.id == planID }), plans[index].bookID == context.activeBookID else {
            throw LedgerRecurringDomainError.reference("周期计划不属于当前账本。")
        }
        let current = plans[index]
        let draft = LedgerRecurringPlanDraft(
            id: current.id, bookID: current.bookID, name: name, kind: current.kind,
            accountID: current.accountID, categoryID: current.categoryID,
            amountMinor: amountMinor, note: current.note, startAt: current.startAt,
            endDate: current.endDate, intervalDays: current.intervalDays,
            totalOccurrences: current.totalOccurrences,
            timeZoneIdentifier: current.timeZoneIdentifier,
            rule: current.rule, isUnlimited: current.isUnlimited,
            isReimbursable: current.isReimbursable,
            excludeFromIncomeExpense: current.excludeFromIncomeExpense,
            excludeFromBudget: current.excludeFromBudget,
            tagIDs: current.tagIDs,
            foreignAmount: current.foreignAmount, transfer: current.transfer
        )
        return try replaceUnexecutedPlan(planID: planID, draft: draft, plans: plans,
                                         context: context, now: now)
    }

    public static func replaceUnexecutedPlan(
        planID: UUID,
        draft: LedgerRecurringPlanDraft,
        plans: [LedgerRecurringPlan],
        context: LedgerRecurringContext,
        now: Date,
        destinationBookID: UUID? = nil
    ) throws -> [LedgerRecurringPlan] {
        try validateGraph(plans, context: context)
        guard let index = plans.firstIndex(where: { $0.id == planID }),
              plans[index].bookID == context.activeBookID else {
            throw LedgerRecurringDomainError.reference("周期计划不属于当前账本。")
        }
        let previous = plans[index]
        guard previous.consumedCount == 0 else { throw LedgerRecurringDomainError.editedAfterExecution }
        guard draft.timeZoneIdentifier == previous.timeZoneIdentifier else {
            throw LedgerRecurringDomainError.invalid("周期时区已在创建时锁定。")
        }
        let destination = destinationBookID ?? previous.bookID
        guard draft.id == previous.id, draft.bookID == destination else {
            throw LedgerRecurringDomainError.reference("周期计划编号或所选关联账本已变化。")
        }
        let scheduleCalendar = try calendar(timeZoneIdentifier: previous.timeZoneIdentifier)
        let persistedNow = try normalizedMutationDate(now, after: previous.updatedAt,
                                                      calendar: scheduleCalendar, label: "修改时间")
        let otherPlans = plans.enumerated().filter { $0.offset != index }.map(\.element)
        let existingTagIDs = Set(previous.tagIDs ?? [])
        let requestedTagIDs = Set(draft.tagIDs ?? [])
        var destinationContext = context
        destinationContext.activeBookID = destination
        let archivedTagIDs = previous.bookID == destination ? existingTagIDs.intersection(requestedTagIDs) : []
        var replacement = try makePlan(from: draft, context: destinationContext,
                                       existingPlans: otherPlans, now: persistedNow,
                                       preservingArchivedTagIDs: archivedTagIDs)
        replacement.createdAt = previous.createdAt
        replacement.updatedAt = persistedNow
        replacement.isPaused = previous.isPaused

        let sameMeaning = replacement.name == previous.name
            && replacement.bookID == previous.bookID
            && replacement.kind == previous.kind
            && replacement.accountID == previous.accountID
            && replacement.categoryID == previous.categoryID
            && replacement.amountMinor == previous.amountMinor
            && replacement.note == previous.note
            && replacement.startAt == previous.startAt
            && replacement.endDate == previous.endDate
            && replacement.effectiveRule == previous.effectiveRule
            && replacement.executionLimit == previous.executionLimit
            && replacement.timeZoneIdentifier == previous.timeZoneIdentifier
            && replacement.isReimbursable == previous.isReimbursable
            && replacement.excludeFromIncomeExpense == previous.excludeFromIncomeExpense
            && replacement.excludeFromBudget == previous.excludeFromBudget
            && replacement.tagIDs == previous.tagIDs
            && replacement.foreignAmount == previous.foreignAmount
            && replacement.transfer == previous.transfer
        replacement.semanticRevision = previous.semanticRevision
        if !sameMeaning {
            guard previous.semanticRevision < Int.max else { throw LedgerRecurringDomainError.invalid("周期修订已达上限。") }
            replacement.semanticRevision += 1
        }

        var updated = otherPlans
        updated.insert(replacement, at: index)
        try validateGraph(updated, context: context)
        return updated
    }

    public static func pause(
        planID: UUID,
        plans: [LedgerRecurringPlan],
        context: LedgerRecurringContext,
        now: Date
    ) throws -> [LedgerRecurringPlan] {
        try changePauseState(planID: planID, paused: true, plans: plans, context: context, now: now)
    }

    public static func resume(
        planID: UUID,
        plans: [LedgerRecurringPlan],
        context: LedgerRecurringContext,
        now: Date, mode: LedgerRecurringResumeMode = .catchUp
    ) throws -> [LedgerRecurringPlan] {
        try changePauseState(planID: planID, paused: false, plans: plans, context: context, now: now, mode: mode)
    }

    public static func hasDueDate(_ plan: LedgerRecurringPlan, now: Date) -> Bool {
        guard let due = plan.nextDueAt, now.timeIntervalSince1970.isFinite, now >= due,
              let calendar = try? calendar(timeZoneIdentifier: plan.timeZoneIdentifier) else { return false }
        return due <= calendar.startOfDay(for: now)
    }

    public static func isOverdueForManualExecution(_ plan: LedgerRecurringPlan, now: Date) -> Bool {
        guard !plan.isPaused, !plan.isFinished, plan.pendingOccurrenceID != nil, let due = plan.nextDueAt,
              now.timeIntervalSinceReferenceDate.isFinite, now >= plan.updatedAt,
              let scheduleCalendar = try? calendar(timeZoneIdentifier: plan.timeZoneIdentifier) else { return false }
        return due < scheduleCalendar.startOfDay(for: now)
    }

    public static func isDueForAutomaticExecution(_ plan: LedgerRecurringPlan, now: Date) -> Bool {
        guard !plan.isPaused, !plan.isFinished, let due = plan.nextDueAt, plan.pendingOccurrenceID != nil,
              now.timeIntervalSinceReferenceDate.isFinite, now >= due, now >= plan.updatedAt,
              let scheduleCalendar = try? calendar(timeZoneIdentifier: plan.timeZoneIdentifier) else { return false }
        return scheduleCalendar.startOfDay(for: now) == due
    }

    public static func postNext(
        planID: UUID,
        capturedOccurrenceID: UUID,
        capturedRevision: Int = 0,
        plans: [LedgerRecurringPlan],
        context: LedgerRecurringContext,
        now: Date,
        executionExchangeRate: String? = nil,
        rateSource: LedgerRecurringRateSource? = nil
    ) throws -> LedgerRecurringPostResult {
        try validateGraph(plans, context: context)
        guard let index = plans.firstIndex(where: { $0.id == planID }), plans[index].bookID == context.activeBookID else {
            throw LedgerRecurringDomainError.reference("周期计划不属于当前账本。")
        }
        let plan = plans[index]
        guard capturedRevision == plan.semanticRevision else { throw LedgerRecurringDomainError.staleOccurrence }
        if let prior = plan.occurrences.first(where: { $0.id == capturedOccurrenceID }) {
            return LedgerRecurringPostResult(plans: plans, occurrence: prior, wasIdempotentNoOp: true)
        }
        guard plan.pendingOccurrenceID == capturedOccurrenceID else { throw LedgerRecurringDomainError.staleOccurrence }
        guard !plan.isPaused else { throw LedgerRecurringDomainError.paused }
        guard let dueAt = plan.nextDueAt,
              plan.executionLimit.map({ plan.consumedCount < $0 }) ?? true else {
            throw LedgerRecurringDomainError.finished
        }
        let scheduleCalendar = try calendar(timeZoneIdentifier: plan.timeZoneIdentifier)
        let persistedNow = try normalizedMutationDate(now, after: plan.updatedAt,
                                                      calendar: scheduleCalendar, label: "执行时间")
        guard scheduleCalendar.startOfDay(for: persistedNow) >= dueAt else {
            throw LedgerRecurringDomainError.notDue
        }

        let (sequence, sequenceOverflow) = plan.completedCount.addingReportingOverflow(1)
        guard !sequenceOverflow else { throw LedgerRecurringDomainError.invalid("周期执行序号超出支持范围。") }
        let key = dayKey(dueAt, calendar: scheduleCalendar)
        var occurrence = LedgerRecurringOccurrence(
            id: capturedOccurrenceID,
            sequence: sequence,
            scheduledAt: dueAt, scheduledDayKey: key,
            postedAt: persistedNow,
            entryID: identity(planID: planID, dayKey: key, entry: true)
        )
        var updatedPlans = plans
        occurrence.executionExchangeRate = executionExchangeRate ?? plan.foreignAmount?.exchangeRate
        occurrence.rateSource = rateSource ?? (plan.foreignAmount == nil ? nil : .plan)
        updatedPlans[index].occurrences.append(occurrence)
        updatedPlans[index].updatedAt = persistedNow
        let next = try following(plan, after: dueAt, consumed: plan.consumedCount + 1, calendar: scheduleCalendar)
        updatedPlans[index].nextDueAt = next
        updatedPlans[index].pendingOccurrenceID = next.map { identity(planID: planID, dayKey: dayKey($0, calendar: scheduleCalendar)) }
        try validateGraph(updatedPlans, context: context)
        return LedgerRecurringPostResult(plans: updatedPlans, occurrence: occurrence, wasIdempotentNoOp: false)
    }

    private static func changePauseState(
        planID: UUID,
        paused: Bool,
        plans: [LedgerRecurringPlan],
        context: LedgerRecurringContext,
        now: Date, mode: LedgerRecurringResumeMode = .catchUp
    ) throws -> [LedgerRecurringPlan] {
        try validateGraph(plans, context: context)
        guard let index = plans.firstIndex(where: { $0.id == planID }), plans[index].bookID == context.activeBookID else {
            throw LedgerRecurringDomainError.reference("周期计划不属于当前账本。")
        }
        guard !plans[index].isFinished else { throw LedgerRecurringDomainError.finished }
        let scheduleCalendar = try calendar(timeZoneIdentifier: plans[index].timeZoneIdentifier)
        let persistedNow = try normalizedMutationDate(now, after: plans[index].updatedAt,
                                                      calendar: scheduleCalendar, label: "修改时间")
        var updated = plans
        let plan = plans[index]
        guard plan.isPaused != paused else { throw LedgerRecurringDomainError.invalid("周期暂停状态已变化。") }
        if !paused, mode == .skipToNextFuture, let first = plan.nextDueAt,
           let span = try skipSpan(plan, from: first, consumed: plan.consumedCount, now: persistedNow, calendar: scheduleCalendar) {
            updated[index].skippedPeriods = (plan.skippedPeriods ?? []) + [span.record]
            updated[index].nextDueAt = span.next
            updated[index].pendingOccurrenceID = span.next.map { identity(planID: planID, dayKey: dayKey($0, calendar: scheduleCalendar)) }
        }
        updated[index].isPaused = paused
        updated[index].updatedAt = persistedNow
        try validateGraph(updated, context: context)
        return updated
    }

    private static func validateSupportedSchedule(_ plan: LedgerRecurringPlan,
                                                  rule: LedgerRecurringRule,
                                                  calendar: Calendar) throws {
        try validateRule(rule)
        let initial = try firstScheduledDate(rule: rule, startAt: plan.startAt,
                                             endDate: plan.endDate, calendar: calendar)
        if let initial { try requireSupportedYear(initial, calendar: calendar, label: "计划日期") }
        guard let limit = plan.executionLimit else { return }

        var due = initial
        if limit == 0 { return }
        for index in 0..<limit {
            guard let current = due else {
                // An inclusive end date can intentionally stop a finite plan
                // before its requested count; the schedule is then finished.
                if plan.endDate != nil { return }
                throw LedgerRecurringDomainError.invalid("有限周期的全部执行日期必须位于支持的日历范围内。")
            }
            try requireSupportedYear(current, calendar: calendar, label: "计划日期")
            if index + 1 < limit {
                due = try nextScheduledDate(after: current, startAt: plan.startAt,
                    rule: rule, endDate: plan.endDate, calendar: calendar)
                if due == nil && plan.endDate != nil { return }
            }
        }
    }

    private static func firstScheduledDate(rule: LedgerRecurringRule, startAt: Date,
                                           endDate: Date?, calendar: Calendar) throws -> Date? {
        try searchScheduledDate(onOrAfter: calendar.startOfDay(for: startAt),
                                startAt: startAt, rule: rule, endDate: endDate,
                                calendar: calendar)
    }

    private static func nextScheduledDate(after date: Date, startAt: Date,
                                          rule: LedgerRecurringRule, endDate: Date?,
                                          calendar: Calendar) throws -> Date? {
        guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) else {
            throw LedgerRecurringDomainError.dateCalculation
        }
        let start = calendar.startOfDay(for: normalizeToPersistedPrecision(next))
        guard start > date else { throw LedgerRecurringDomainError.dateCalculation }
        return try searchScheduledDate(onOrAfter: start, startAt: startAt, rule: rule,
                                       endDate: endDate, calendar: calendar)
    }

    private static func searchScheduledDate(onOrAfter firstDay: Date, startAt: Date,
                                            rule: LedgerRecurringRule, endDate: Date?,
                                            calendar: Calendar) throws -> Date? {
        try validateRule(rule)
        var candidate = calendar.startOfDay(for: firstDay)
        let normalizedStart = calendar.startOfDay(for: startAt)
        for _ in 0..<maximumCalendarSearchDays {
            if let endDate, !isSameOrEarlierDay(candidate, than: endDate, calendar: calendar) {
                return nil
            }
            let year = calendar.component(.year, from: candidate)
            guard (minimumCalendarYear...maximumCalendarYear).contains(year) else { return nil }
            if matches(rule: rule, candidate: candidate, startAt: normalizedStart, calendar: calendar) {
                return candidate
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: candidate) else {
                throw LedgerRecurringDomainError.dateCalculation
            }
            let normalizedNext = calendar.startOfDay(for: normalizeToPersistedPrecision(next))
            guard normalizedNext > candidate else { throw LedgerRecurringDomainError.dateCalculation }
            candidate = normalizedNext
        }
        return nil
    }

    private static func matches(rule: LedgerRecurringRule, candidate: Date,
                                startAt: Date, calendar: Calendar) -> Bool {
        switch rule {
        case .daily(let everyDays):
            guard let dayOffset = calendar.dateComponents([.day], from: startAt, to: candidate).day,
                  dayOffset >= 0 else { return false }
            return dayOffset % everyDays == 0
        case .weekly(let everyWeeks, let isoWeekdays):
            let candidateISO = isoWeekday(candidate, calendar: calendar)
            guard isoWeekdays.contains(candidateISO),
                  let startMonday = mondayOfCivilWeek(containing: startAt, calendar: calendar),
                  let candidateMonday = mondayOfCivilWeek(containing: candidate, calendar: calendar),
                  let days = utcGregorianCalendar.dateComponents([.day], from: startMonday, to: candidateMonday).day,
                  days >= 0, days % 7 == 0 else { return false }
            return (days / 7) % everyWeeks == 0
        case .monthly(let everyMonths, let monthDays, let includesLastDay):
            let start = calendar.dateComponents([.year, .month], from: startAt)
            let current = calendar.dateComponents([.year, .month, .day], from: candidate)
            guard let startYear = start.year, let startMonth = start.month,
                  let year = current.year, let month = current.month, let day = current.day else { return false }
            let monthOffset = (year - startYear) * 12 + month - startMonth
            guard monthOffset >= 0, monthOffset % everyMonths == 0 else { return false }
            if monthDays.contains(day) { return true }
            guard includesLastDay,
                  let monthRange = calendar.range(of: .day, in: .month, for: candidate) else { return false }
            return day == monthRange.upperBound - 1
        }
    }

    private static func isoWeekday(_ date: Date, calendar: Calendar) -> Int {
        let weekday = calendar.component(.weekday, from: date) // Gregorian: Sunday=1.
        return weekday == 1 ? 7 : weekday - 1
    }

    /// Weekly cadence is based on civil Gregorian dates, not elapsed local
    /// calendar days. Some time zones have skipped a whole date (Apia, 2011),
    /// so local day-component differences can report six days between two
    /// consecutive Mondays. Mapping local Y/M/D to UTC midnight gives a stable
    /// civil-week index while candidates are still enumerated in local time.
    private static var utcGregorianCalendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.locale = Locale(identifier: "en_US_POSIX")
        return value
    }

    private static func mondayOfCivilWeek(containing date: Date, calendar: Calendar) -> Date? {
        let localComponents = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = localComponents.year, let month = localComponents.month,
              let day = localComponents.day else { return nil }
        let utc = utcGregorianCalendar
        var civilDateComponents = DateComponents()
        civilDateComponents.timeZone = utc.timeZone
        civilDateComponents.year = year
        civilDateComponents.month = month
        civilDateComponents.day = day
        guard let civilDate = utc.date(from: civilDateComponents) else { return nil }
        let weekday = isoWeekday(civilDate, calendar: utc)
        return utc.date(byAdding: .day, value: -(weekday - 1), to: civilDate)
    }

    private static func validatedRule(_ rule: LedgerRecurringRule?, legacyIntervalDays: Int) throws -> LedgerRecurringRule {
        let value: LedgerRecurringRule
        if let rule {
            value = rule
        } else {
            guard legacyIntervalDays == supportedIntervalDays else {
                throw LedgerRecurringDomainError.invalid("旧版每日周期间隔无效；请选择明确的周期规则。")
            }
            value = .daily(everyDays: legacyIntervalDays)
        }
        try validateRule(value)
        return value
    }

    private static func validateRule(_ rule: LedgerRecurringRule) throws {
        switch rule {
        case .daily(let everyDays):
            guard (1...maximumRuleInterval).contains(everyDays) else {
                throw LedgerRecurringDomainError.invalid("每日间隔必须在 1 至 \(maximumRuleInterval) 天内。")
            }
        case .weekly(let everyWeeks, let isoWeekdays):
            guard (1...maximumRuleInterval).contains(everyWeeks),
                  !isoWeekdays.isEmpty,
                  isoWeekdays.allSatisfy({ (1...7).contains($0) }),
                  isoWeekdays == Array(Set(isoWeekdays)).sorted() else {
                throw LedgerRecurringDomainError.invalid("每周间隔或星期选择无效；星期需按 ISO 1 至 7 升序且不可重复。")
            }
        case .monthly(let everyMonths, let monthDays, let includesLastDay):
            guard (1...maximumRuleInterval).contains(everyMonths),
                  monthDays.allSatisfy({ (1...31).contains($0) }),
                  monthDays == Array(Set(monthDays)).sorted(),
                  !monthDays.isEmpty || includesLastDay else {
                throw LedgerRecurringDomainError.invalid("每月间隔或日期选择无效；日期需按 1 至 31 升序且不可重复。")
            }
        }
    }

    private static func validateExecutionLimit(totalOccurrences: Int, isUnlimited: Bool?) throws {
        if isUnlimited == true {
            guard totalOccurrences == 0 else {
                throw LedgerRecurringDomainError.invalid("不限次数计划的执行次数字段必须为 0。")
            }
        } else {
            guard (1...maximumOccurrenceCount).contains(totalOccurrences) else {
                throw LedgerRecurringDomainError.invalid("有限执行次数必须在 1 至 \(maximumOccurrenceCount) 次内。")
            }
        }
    }

    private static func validatedName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= maximumNameLength else {
            throw LedgerRecurringDomainError.invalid("请输入 1 至 \(maximumNameLength) 个字符的周期名称。")
        }
        return name
    }

    private static func normalizedValidDate(_ date: Date, calendar: Calendar, label: String) throws -> Date {
        guard date.timeIntervalSince1970.isFinite else {
            throw LedgerRecurringDomainError.invalid("\(label)无效。")
        }
        let normalized = normalizeToPersistedPrecision(date)
        try requireSupportedYear(normalized, calendar: calendar, label: label)
        return normalized
    }

    private static func normalizedMutationDate(
        _ date: Date,
        after previous: Date,
        calendar: Calendar,
        label: String
    ) throws -> Date {
        let normalized = try normalizedValidDate(date, calendar: calendar, label: label)
        guard normalized >= previous else {
            throw LedgerRecurringDomainError.invalid("\(label)不能早于上次周期变更时间。")
        }
        return normalized
    }

    private static func normalizeToPersistedPrecision(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    private static func requireSupportedYear(_ date: Date, calendar: Calendar, label: String) throws {
        let year = calendar.component(.year, from: date)
        guard (minimumCalendarYear...maximumCalendarYear).contains(year) else {
            throw LedgerRecurringDomainError.invalid("\(label)仅支持 \(minimumCalendarYear) 至 \(maximumCalendarYear) 年。")
        }
    }

    private static func isSameOrEarlierDay(_ lhs: Date, than rhs: Date, calendar: Calendar) -> Bool {
        let left = calendar.dateComponents([.era, .year, .month, .day], from: lhs)
        let right = calendar.dateComponents([.era, .year, .month, .day], from: rhs)
        let leftTuple = (left.era ?? 0, left.year ?? 0, left.month ?? 0, left.day ?? 0)
        let rightTuple = (right.era ?? 0, right.year ?? 0, right.month ?? 0, right.day ?? 0)
        if leftTuple.0 != rightTuple.0 { return leftTuple.0 < rightTuple.0 }
        if leftTuple.1 != rightTuple.1 { return leftTuple.1 < rightTuple.1 }
        if leftTuple.2 != rightTuple.2 { return leftTuple.2 < rightTuple.2 }
        return leftTuple.3 <= rightTuple.3
    }

    private static func selectedTagIDs(
        _ rawIDs: [UUID]?,
        bookID: UUID,
        context: LedgerRecurringContext,
        preservingArchivedTagIDs: Set<UUID>
    ) throws -> [UUID]? {
        let ids = rawIDs ?? []
        try requireUnique(ids, label: "周期标签")
        for id in ids {
            guard let tag = uniqueTag(id, in: context.tags), tag.isAvailable(in: bookID) else {
                throw LedgerRecurringDomainError.reference("所选标签不存在或不属于当前账本。")
            }
            guard !tag.isArchived || preservingArchivedTagIDs.contains(id) else {
                throw LedgerRecurringDomainError.reference("请选择当前账本中未归档的标签。")
            }
        }
        let sorted = ids.sorted { $0.uuidString < $1.uuidString }
        return sorted.isEmpty ? nil : sorted
    }

    private static func validatePersistedTagIDs(
        _ ids: [UUID]?,
        bookID: UUID,
        context: LedgerRecurringContext
    ) throws {
        guard let ids else { return }
        try requireUnique(ids, label: "周期标签")
        guard ids == ids.sorted(by: { $0.uuidString < $1.uuidString }) else {
            throw LedgerRecurringDomainError.invalid("周期标签标识必须去重并按固定顺序保存。")
        }
        for id in ids {
            guard let tag = uniqueTag(id, in: context.tags), tag.isAvailable(in: bookID) else {
                throw LedgerRecurringDomainError.reference("周期计划引用的标签不存在或账本不匹配。")
            }
        }
    }

    private static func validatePostingReferences(_ plan: LedgerRecurringPlan, context: LedgerRecurringContext) throws {
        if plan.kind == .transfer {
            guard let transfer = plan.transfer, plan.accountID == nil, plan.categoryID == nil else {
                throw LedgerRecurringDomainError.invalid("周期转账账户信息不完整。")
            }
            guard transfer.fromAccountID != nil || transfer.toAccountID != nil else {
                throw LedgerRecurringDomainError.reference("转出和转入不能同时为外部账户。")
            }
            guard transfer.fromAccountID != transfer.toAccountID else {
                throw LedgerRecurringDomainError.reference("转出与转入账户不能相同。")
            }
            let nominalPrincipal = plan.foreignAmount?.originalMinor ?? plan.amountMinor
            guard transfer.feeMinor >= 0, transfer.discountMinor >= 0, transfer.discountMinor <= nominalPrincipal,
                  (transfer.feeMinor > 0) == (transfer.feeAccountID != nil),
                  (transfer.discountMinor > 0) == (transfer.discountAccountID != nil) else {
                throw LedgerRecurringDomainError.invalid("手续费或优惠金额与归属不一致，或优惠大于转账金额。")
            }
            let accountIDs = [transfer.fromAccountID, transfer.toAccountID, transfer.feeAccountID, transfer.discountAccountID].compactMap { $0 }
            guard accountIDs.allSatisfy({ id in
                guard let account = uniqueAccount(id, in: context.accounts) else { return false }
                return account.bookID == plan.bookID && account.currencyCode == supportedCurrencyCode &&
                    account.kind.isSupportedOrdinaryAccount && !account.isSharedAcrossBooks && account.isAvailableForRecords
            }) else {
                throw LedgerRecurringDomainError.reference("周期转账的账户必须是关联账本可用的人民币普通账户。")
            }
            return
        }
        guard plan.transfer == nil else {
            throw LedgerRecurringDomainError.invalid("非转账周期计划不能包含转账账户或附加金额。")
        }
        guard let account = uniqueAccount(plan.accountID, in: context.accounts),
              account.bookID == plan.bookID, account.kind.isSupportedOrdinaryAccount,
              !account.isSharedAcrossBooks, accountAccepts(account.currencyCode, currencyCode: plan.foreignAmount?.currencyCode),
              account.isAvailableForRecords else {
            throw LedgerRecurringDomainError.reference(plan.foreignAmount == nil
                ? "周期计划的人民币账户不存在、不可用或账本不匹配。" : "周期计划的账户不存在、不可用、币种或账本不匹配。")
        }
        guard let category = uniqueCategory(plan.categoryID, in: context.categories),
              category.bookID == plan.bookID, category.kind == plan.kind.categoryKind, !category.isArchived else {
            throw LedgerRecurringDomainError.reference(plan.kind == .income
                ? "周期计划的收入分类不存在、已归档或账本不匹配。" : "周期计划的支出分类不存在、已归档或账本不匹配。")
        }
    }

    private static func validateMetadataValues(_ plan: LedgerRecurringPlan) throws {
        guard plan.kind == .expense || (plan.isReimbursable == nil && plan.excludeFromBudget == nil) else {
            throw LedgerRecurringDomainError.invalid(plan.kind == .income ? "周期收入不支持报销或不计预算。" : "周期转账不支持报销或不计预算。")
        }
        guard plan.kind != .transfer || plan.excludeFromIncomeExpense == nil else {
            throw LedgerRecurringDomainError.invalid("周期转账不支持更改收支统计范围。")
        }
        guard plan.tagIDs?.isEmpty != true,
              plan.isReimbursable != false,
              plan.excludeFromIncomeExpense != false,
              plan.excludeFromBudget != false else {
            throw LedgerRecurringDomainError.invalid("默认周期属性必须省略保存；请重新保存该周期。")
        }
    }

    private static func uniqueAccount(_ id: UUID?, in values: [LedgerRecurringAccountSnapshot]) -> LedgerRecurringAccountSnapshot? {
        guard let id else { return nil }
        let matches = values.filter { $0.id == id }
        return matches.count == 1 ? matches[0] : nil
    }

    public static func accountAccepts(_ accountCode: String, currencyCode: String?) -> Bool {
        accountCode == supportedCurrencyCode || accountCode == currencyCode
    }

    private static func uniqueCategory(_ id: UUID?, in values: [LedgerRecurringCategorySnapshot]) -> LedgerRecurringCategorySnapshot? {
        guard let id else { return nil }
        let matches = values.filter { $0.id == id }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func uniqueTag(_ id: UUID, in values: [LedgerRecurringTagSnapshot]) -> LedgerRecurringTagSnapshot? {
        let matches = values.filter { $0.id == id }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func requireUnique(_ ids: [UUID], label: String) throws {
        guard Set(ids).count == ids.count else {
            throw LedgerRecurringDomainError.duplicateIdentifier(label)
        }
    }
}
