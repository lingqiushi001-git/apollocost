import Foundation

public enum LedgerInstallmentAccountKind: String, Codable {
    case credit
    case loan
    case other
}

public enum LedgerInstallmentCategoryKind: String, Codable {
    case expense
    case income
    case other
}

public enum LedgerInstallmentEntryKind: String, Codable {
    case expense
    case income
    case transfer
    case refund
    case balanceAdjustment
    case other
}

public enum LedgerInstallmentEntryComponent: String, Codable, Equatable {
    case principal
    case interest
}

/// Minimal read-only display context kept when an archived plan is deleted
/// while its real ledger bills are retained. This is not an owner marker.
public struct LedgerInstallmentRetainedContext: Codable, Equatable {
    public internal(set) var planName: String
    public internal(set) var sequence: Int
    public internal(set) var termCount: Int
    public internal(set) var component: LedgerInstallmentEntryComponent
}

/// When the contract amount starts appearing in the account's displayed debt.
/// Nil on persisted plans preserves the pre-GI period-recognition behavior.
public enum LedgerInstallmentDebtMode: String, Codable, Equatable {
    case period
    case upfront
}

public struct LedgerInstallmentDebtProjection: Equatable {
    /// Positive amount to subtract from the actual signed balance for display.
    public internal(set) var virtualDebtMinor: Int64
    /// Principal that still reserves credit after source-confirmed restoration.
    public internal(set) var reservedPrincipalMinor: Int64
    /// Pending interest that occupies credit under its occupancy setting.
    public internal(set) var reservedInterestMinor: Int64
    /// Applied credit restoration remaining after posted principal.
    public internal(set) var remainingRestorationMinor: Int64 = 0
}

/// Persisted allocation policies. The original default raw value is retained
/// verbatim so existing plans keep their exact meaning when decoded.
public enum LedgerInstallmentRoundingPolicy: String, CaseIterable, Codable {
    case halfUpRemainderFirst = "half-up-2dp-remainder-first"
    case halfUpRemainderLast = "half-up-2dp-remainder-last"
    case ceilRemainderFirst = "ceil-2dp-remainder-first"
    case ceilRemainderLast = "ceil-2dp-remainder-last"
    case floorRemainderFirst = "floor-2dp-remainder-first"
    case floorRemainderLast = "floor-2dp-remainder-last"

    fileprivate var averageRule: AverageRoundingRule {
        switch self {
        case .halfUpRemainderFirst, .halfUpRemainderLast: .halfUp
        case .ceilRemainderFirst, .ceilRemainderLast: .ceil
        case .floorRemainderFirst, .floorRemainderLast: .floor
        }
    }

    fileprivate var remainderDestination: RemainderDestination {
        switch self {
        case .halfUpRemainderFirst, .ceilRemainderFirst, .floorRemainderFirst: .first
        case .halfUpRemainderLast, .ceilRemainderLast, .floorRemainderLast: .last
        }
    }

    fileprivate enum AverageRoundingRule { case halfUp, ceil, floor }
    fileprivate enum RemainderDestination { case first, last }
}

public struct LedgerInstallmentTerm: Codable, Identifiable, Equatable {
    public internal(set) var id: UUID
    public internal(set) var sequence: Int
    public internal(set) var plannedAt: Date
    public internal(set) var principalMinor: Int64
    public internal(set) var interestMinor: Int64
    /// Exact 1/1000-yuan installment amount. Nil preserves pre-schema-20 JSON.
    public internal(set) var principalMilles: Int64?
    public internal(set) var interestMilles: Int64?
    public internal(set) var postedPrincipalEntryID: UUID?
    public internal(set) var postedInterestEntryID: UUID?
    /// True only for a source-confirmed period before the configured start term.
    /// Nil preserves pre-schema-21 term JSON and is not an actual ledger entry.
    public internal(set) var isHistoricalBeforeStart: Bool?
    /// The period was explicitly completed without creating a ledger entry.
    /// Nil preserves pre-schema-23 JSON and is distinct from historical progress.
    public internal(set) var closedWithoutPostingAt: Date?

    public var hasActualOwnerEntries: Bool {
        postedPrincipalEntryID != nil && (interestMinor == 0 ? postedInterestEntryID == nil : postedInterestEntryID != nil)
    }

    public var isPosted: Bool {
        isHistoricalBeforeStart == true || closedWithoutPostingAt != nil || hasActualOwnerEntries
    }

    public init(
        id: UUID = UUID(),
        sequence: Int,
        plannedAt: Date,
        principalMinor: Int64,
        interestMinor: Int64 = 0,
        principalMilles: Int64? = nil,
        interestMilles: Int64? = nil,
        postedPrincipalEntryID: UUID? = nil,
        postedInterestEntryID: UUID? = nil,
        isHistoricalBeforeStart: Bool? = nil,
        closedWithoutPostingAt: Date? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.plannedAt = plannedAt
        self.principalMinor = principalMinor
        self.interestMinor = interestMinor
        self.principalMilles = principalMilles
        self.interestMilles = interestMilles
        self.postedPrincipalEntryID = postedPrincipalEntryID
        self.postedInterestEntryID = postedInterestEntryID
        self.isHistoricalBeforeStart = isHistoricalBeforeStart
        self.closedWithoutPostingAt = closedWithoutPostingAt
    }
}

public struct LedgerInstallmentPlan: Codable, Identifiable, Equatable {
    public internal(set) var id: UUID
    public internal(set) var bookID: UUID
    public internal(set) var name: String
    public internal(set) var creditAccountID: UUID
    public internal(set) var categoryID: UUID
    public internal(set) var principalMinor: Int64
    public internal(set) var interestMinor: Int64
    /// Exact contract totals in 1/1000 yuan. Nil preserves legacy plan JSON.
    public internal(set) var principalMilles: Int64?
    public internal(set) var interestMilles: Int64?
    public internal(set) var roundingMode: String
    public internal(set) var interestBookingMode: String
    public internal(set) var interestCreditOccupancyMode: String
    /// Nil means period recognition to preserve pre-schema-22 plan JSON.
    public internal(set) var principalDebtMode: LedgerInstallmentDebtMode?
    /// Nil means period recognition to preserve pre-schema-22 plan JSON.
    public internal(set) var interestDebtMode: LedgerInstallmentDebtMode?
    /// Nil means zero. GI currently enables restoration only in the period /
    /// period / period configuration validated by the source fixture.
    public internal(set) var creditRestorationMinor: Int64?
    /// Nil preserves the legacy 2-decimal allocation and JSON representation.
    public internal(set) var precisionDigits: Int?
    /// Source-confirmed for 0-decimal interest only. Nil means the default
    /// integer-interest rounding behavior at 0 decimals.
    public internal(set) var integerInterestRounding: Bool?
    /// Nil preserves the historical default of beginning at period 1.
    public internal(set) var startTerm: Int?
    /// A completed plan may be archived without changing its history or entries.
    /// Nil preserves pre-schema-23 JSON.
    public internal(set) var archivedAt: Date?
    /// GL metadata is opt-in; nil preserves older plan JSON and means false.
    public internal(set) var isReimbursable: Bool?
    public internal(set) var excludeFromIncomeExpense: Bool?
    public internal(set) var excludeFromBudget: Bool?
    /// Optional ordinary tag references copied to principal entries.
    public internal(set) var tagIDs: [UUID]?
    /// Distinguishes a note explicitly cleared in the plan editor from a note
    /// that has never been set. Nil preserves pre-schema-25 JSON.
    public internal(set) var noteIsExplicitlyEmpty: Bool?
    public internal(set) var note: String
    public internal(set) var terms: [LedgerInstallmentTerm]
    public internal(set) var timeZoneIdentifier: String
    public internal(set) var createdAt: Date

    public func hasDueTerm(at date: Date, calendar: Calendar = .current) -> Bool {
        guard archivedAt == nil, let next = terms.first(where: { !$0.isPosted }) else { return false }
        guard let zone = TimeZone(identifier: timeZoneIdentifier) else { return false }
        var scheduleCalendar = calendar
        scheduleCalendar.timeZone = zone
        return scheduleCalendar.compare(next.plannedAt, to: date, toGranularity: .day) != .orderedDescending
    }

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        name: String,
        creditAccountID: UUID,
        categoryID: UUID,
        principalMinor: Int64,
        interestMinor: Int64,
        roundingMode: String = "half-up-2dp-remainder-first",
        interestBookingMode: String = "period",
        interestCreditOccupancyMode: String = "period",
        note: String,
        terms: [LedgerInstallmentTerm],
        timeZoneIdentifier: String,
        createdAt: Date,
        precisionDigits: Int? = nil,
        integerInterestRounding: Bool? = nil,
        principalMilles: Int64? = nil,
        interestMilles: Int64? = nil,
        startTerm: Int? = nil,
        principalDebtMode: LedgerInstallmentDebtMode? = nil,
        interestDebtMode: LedgerInstallmentDebtMode? = nil,
        creditRestorationMinor: Int64? = nil,
        archivedAt: Date? = nil,
        isReimbursable: Bool? = nil,
        excludeFromIncomeExpense: Bool? = nil,
        excludeFromBudget: Bool? = nil,
        tagIDs: [UUID]? = nil,
        noteIsExplicitlyEmpty: Bool? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.creditAccountID = creditAccountID
        self.categoryID = categoryID
        self.principalMinor = principalMinor
        self.interestMinor = interestMinor
        self.principalMilles = principalMilles
        self.interestMilles = interestMilles
        self.roundingMode = roundingMode
        self.interestBookingMode = interestBookingMode
        self.interestCreditOccupancyMode = interestCreditOccupancyMode
        self.principalDebtMode = principalDebtMode
        self.interestDebtMode = interestDebtMode
        self.creditRestorationMinor = creditRestorationMinor
        self.precisionDigits = precisionDigits
        self.integerInterestRounding = integerInterestRounding
        self.startTerm = startTerm
        self.archivedAt = archivedAt
        self.isReimbursable = isReimbursable
        self.excludeFromIncomeExpense = excludeFromIncomeExpense
        self.excludeFromBudget = excludeFromBudget
        self.tagIDs = tagIDs
        self.noteIsExplicitlyEmpty = noteIsExplicitlyEmpty
        self.note = note
        self.terms = terms
        self.timeZoneIdentifier = timeZoneIdentifier
        self.createdAt = createdAt
    }
}

public struct LedgerInstallmentPlanDraft: Equatable {
    public var id: UUID
    public var bookID: UUID
    public var name: String
    public var creditAccountID: UUID
    public var categoryID: UUID
    public var principalMinor: Int64
    /// Optional exact contract totals for a 3-decimal allocation request.
    /// The UI may omit these; domain derives them from minor × 10.
    public var principalMilles: Int64?
    public var termCount: Int
    public var interestMinor: Int64
    public var interestMilles: Int64?
    public var roundingMode: String
    public var interestBookingMode: String
    public var interestCreditOccupancyMode: String
    public var precisionDigits: Int
    public var integerInterestRounding: Bool?
    public var principalDebtMode: LedgerInstallmentDebtMode?
    public var interestDebtMode: LedgerInstallmentDebtMode?
    public var creditRestorationMinor: Int64?
    public var isReimbursable: Bool?
    public var excludeFromIncomeExpense: Bool?
    public var excludeFromBudget: Bool?
    public var tagIDs: [UUID]?
    public var noteIsExplicitlyEmpty: Bool?
    public var debtMode: String
    public var startTerm: Int
    public var firstPlannedAt: Date
    public var note: String

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        name: String,
        creditAccountID: UUID,
        categoryID: UUID,
        principalMinor: Int64,
        termCount: Int,
        interestMinor: Int64 = 0,
        roundingMode: String = "half-up-2dp-remainder-first",
        interestBookingMode: String = "period",
        interestCreditOccupancyMode: String = "period",
        debtMode: String = "分期计入",
        startTerm: Int = 1,
        firstPlannedAt: Date,
        note: String,
        precisionDigits: Int = 2,
        integerInterestRounding: Bool? = nil,
        principalMilles: Int64? = nil,
        interestMilles: Int64? = nil,
        principalDebtMode: LedgerInstallmentDebtMode? = nil,
        interestDebtMode: LedgerInstallmentDebtMode? = nil,
        creditRestorationMinor: Int64? = nil,
        isReimbursable: Bool? = nil,
        excludeFromIncomeExpense: Bool? = nil,
        excludeFromBudget: Bool? = nil,
        tagIDs: [UUID]? = nil,
        noteIsExplicitlyEmpty: Bool? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.creditAccountID = creditAccountID
        self.categoryID = categoryID
        self.principalMinor = principalMinor
        self.principalMilles = principalMilles
        self.termCount = termCount
        self.interestMinor = interestMinor
        self.interestMilles = interestMilles
        self.roundingMode = roundingMode
        self.interestBookingMode = interestBookingMode
        self.interestCreditOccupancyMode = interestCreditOccupancyMode
        self.precisionDigits = precisionDigits
        self.integerInterestRounding = integerInterestRounding
        self.principalDebtMode = principalDebtMode
        self.interestDebtMode = interestDebtMode
        self.creditRestorationMinor = creditRestorationMinor
        self.isReimbursable = isReimbursable
        self.excludeFromIncomeExpense = excludeFromIncomeExpense
        self.excludeFromBudget = excludeFromBudget
        self.tagIDs = tagIDs
        self.noteIsExplicitlyEmpty = noteIsExplicitlyEmpty
        self.debtMode = debtMode
        self.startTerm = startTerm
        self.firstPlannedAt = firstPlannedAt
        self.note = note
    }
}

/// User-editable metadata only. A nil note means “leave the current note as-is”;
/// an empty string means the user explicitly cleared it.
public struct LedgerInstallmentPlanMetadataDraft: Equatable {
    public var isReimbursable: Bool
    public var excludeFromIncomeExpense: Bool
    public var excludeFromBudget: Bool
    public var tagIDs: [UUID]
    public var note: String?

    public init(isReimbursable: Bool, excludeFromIncomeExpense: Bool, excludeFromBudget: Bool,
                tagIDs: [UUID], note: String?) {
        self.isReimbursable = isReimbursable
        self.excludeFromIncomeExpense = excludeFromIncomeExpense
        self.excludeFromBudget = excludeFromBudget
        self.tagIDs = tagIDs
        self.note = note
    }
}

/// Explicit, immutable view of only the account fields installment rules use.
/// Store callers must construct this from the selected ledger; this domain layer
/// never reads files, preferences, or application-global state.
public struct LedgerInstallmentAccountSnapshot: Equatable {
    public internal(set) var id: UUID
    public internal(set) var bookID: UUID
    public internal(set) var isSharedAcrossBooks: Bool = false
    public internal(set) var kind: LedgerInstallmentAccountKind
    public internal(set) var typeIdentifier: String
    public internal(set) var currencyCode: String
    public internal(set) var creditLimitMinor: Int64?
    public internal(set) var balanceMinor: Int64
    public internal(set) var isArchived: Bool
    public internal(set) var isHidden: Bool
    public internal(set) var selectableForRecords: Bool

    public func isEligible(in activeBookID: UUID) -> Bool {
        bookID == activeBookID && !isSharedAcrossBooks && kind == .credit
            && typeIdentifier == LedgerInstallmentDomain.supportedCreditTypeIdentifier
            && currencyCode == "CNY" && creditLimitMinor.map { $0 >= 0 } == true
            && !isArchived && !isHidden && selectableForRecords
    }
}

public struct LedgerInstallmentCategorySnapshot: Equatable {
    public internal(set) var isOrdinaryEntryCategory: Bool = true
    public internal(set) var id: UUID
    public internal(set) var bookID: UUID
    public internal(set) var kind: LedgerInstallmentCategoryKind
    public internal(set) var isArchived: Bool
}

/// A deliberately small projection of a ledger entry. It is sufficient to
/// create the observed ordinary expense and to validate plan ownership without
/// coupling the pure domain file to LedgerStore or UI types.
public struct LedgerInstallmentEntrySnapshot: Equatable {
    public internal(set) var id: UUID
    public internal(set) var bookID: UUID
    public internal(set) var kind: LedgerInstallmentEntryKind
    public internal(set) var amountMinor: Int64
    public internal(set) var accountID: UUID?
    public internal(set) var categoryID: UUID?
    public internal(set) var installmentPlanID: UUID?
    public internal(set) var installmentTermID: UUID?
    public internal(set) var installmentComponent: LedgerInstallmentEntryComponent?
    public internal(set) var retainedInstallmentContext: LedgerInstallmentRetainedContext?
    public internal(set) var currencyCode: String
    public internal(set) var note: String
    public internal(set) var date: Date
    public internal(set) var sourceExpenseID: UUID?
    public internal(set) var claimSourceIDs: Set<UUID>
    public internal(set) var reimbursementAdjustmentReceiptID: UUID?
    public internal(set) var attachmentPaths: [String]
    public internal(set) var hasLocation: Bool
    public internal(set) var isReimbursable: Bool
    public internal(set) var tagIDs: [UUID]
    public internal(set) var feeMinor: Int64
    public internal(set) var discountMinor: Int64
    public internal(set) var isSplitPayment: Bool
    public internal(set) var excludeFromIncomeExpense: Bool
    public internal(set) var excludeFromBudget: Bool

    public var isInstallmentInterest: Bool {
        kind == .expense && (installmentComponent == .interest || retainedInstallmentContext?.component == .interest)
    }
    public var installmentDisplayTitle: String? { isInstallmentInterest ? "分期利息" : nil }

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        kind: LedgerInstallmentEntryKind,
        amountMinor: Int64,
        accountID: UUID?,
        categoryID: UUID?,
        installmentPlanID: UUID? = nil,
        installmentTermID: UUID? = nil,
        installmentComponent: LedgerInstallmentEntryComponent? = nil,
        retainedInstallmentContext: LedgerInstallmentRetainedContext? = nil,
        currencyCode: String = "CNY",
        note: String,
        date: Date,
        sourceExpenseID: UUID? = nil,
        claimSourceIDs: Set<UUID> = [],
        reimbursementAdjustmentReceiptID: UUID? = nil,
        attachmentPaths: [String] = [],
        hasLocation: Bool = false,
        isReimbursable: Bool = false,
        tagIDs: [UUID] = [],
        feeMinor: Int64 = 0,
        discountMinor: Int64 = 0,
        isSplitPayment: Bool = false,
        excludeFromIncomeExpense: Bool = false,
        excludeFromBudget: Bool = false
    ) {
        self.id = id
        self.bookID = bookID
        self.kind = kind
        self.amountMinor = amountMinor
        self.accountID = accountID
        self.categoryID = categoryID
        self.installmentPlanID = installmentPlanID
        self.installmentTermID = installmentTermID
        self.installmentComponent = installmentComponent
        self.retainedInstallmentContext = retainedInstallmentContext
        self.currencyCode = currencyCode
        self.note = note
        self.date = date
        self.sourceExpenseID = sourceExpenseID
        self.claimSourceIDs = claimSourceIDs
        self.reimbursementAdjustmentReceiptID = reimbursementAdjustmentReceiptID
        self.attachmentPaths = attachmentPaths
        self.hasLocation = hasLocation
        self.isReimbursable = isReimbursable
        self.tagIDs = tagIDs
        self.feeMinor = feeMinor
        self.discountMinor = discountMinor
        self.isSplitPayment = isSplitPayment
        self.excludeFromIncomeExpense = excludeFromIncomeExpense
        self.excludeFromBudget = excludeFromBudget
    }
}

public enum LedgerInstallmentDomainError: Error, Equatable, CustomStringConvertible {
    case invalid(String)
    case reference(String)
    case duplicateIdentifier(String)
    case arithmeticOverflow
    case staleTerms
    case unsupportedLinkedEntry(UUID)

    public var description: String {
        switch self {
        case .invalid(let message): return message
        case .reference(let message): return message
        case .duplicateIdentifier(let label): return "重复的\(label)标识。"
        case .arithmeticOverflow: return "分期金额超出支持范围。"
        case .staleTerms: return "所选期数已变化，请刷新后重试。"
        case .unsupportedLinkedEntry(let id): return "分期账单 \(id.uuidString) 含未支持的关联记录或附件。"
        }
    }
}

struct LedgerInstallmentPostingResult: Equatable {
    var plans: [LedgerInstallmentPlan]
    var entries: [LedgerInstallmentEntrySnapshot]
    var newEntries: [LedgerInstallmentEntrySnapshot]
    var wasIdempotentNoOp: Bool
}

struct LedgerInstallmentDeleteResult: Equatable {
    var plans: [LedgerInstallmentPlan]
    var entries: [LedgerInstallmentEntrySnapshot]
    var deletedEntryIDs: Set<UUID>
}

enum LedgerInstallmentPlanLifecycleAction: Equatable {
    case close(planID: UUID)
    case archive(planID: UUID)
    case unarchive(planID: UUID)
    case deleteKeepingBills(planID: UUID)
    case replaceUnpostedCore(planID: UUID, expectedPlan: LedgerInstallmentPlan)
    case updateUnpostedNote(planID: UUID, expectedPlan: LedgerInstallmentPlan)
    case updateUnpostedMetadata(planID: UUID, expectedPlan: LedgerInstallmentPlan)

    var planID: UUID {
        switch self {
        case .close(let id), .archive(let id), .unarchive(let id), .deleteKeepingBills(let id): id
        case .replaceUnpostedCore(let id, _), .updateUnpostedNote(let id, _), .updateUnpostedMetadata(let id, _): id
        }
    }
}

struct LedgerInstallmentPlanLifecycleResult: Equatable {
    var plans: [LedgerInstallmentPlan]
    var entries: [LedgerInstallmentEntrySnapshot]
    var closedTermIDs: [UUID]
    var detachedEntryIDs: Set<UUID>

    init(plans: [LedgerInstallmentPlan], entries: [LedgerInstallmentEntrySnapshot],
         closedTermIDs: [UUID] = [], detachedEntryIDs: Set<UUID> = []) {
        self.plans = plans
        self.entries = entries
        self.closedTermIDs = closedTermIDs
        self.detachedEntryIDs = detachedEntryIDs
    }
}

/// Exact account-independent plan totals for source-confirmed 3-decimal plans.
/// Values are integer milles (1/1000 yuan); posted/pending status comes from
/// the plan's owner markers, while owner ledger entries remain integer minor.
public struct LedgerInstallmentExactSummary: Equatable {
    public internal(set) var totalPrincipalMilles: Int64
    public internal(set) var totalInterestMilles: Int64
    public internal(set) var postedPrincipalMilles: Int64
    public internal(set) var postedInterestMilles: Int64
    public internal(set) var pendingPrincipalMilles: Int64
    public internal(set) var pendingInterestMilles: Int64
}

/// A displayed contract amount retains its unit through aggregation and formatting.
public enum LedgerInstallmentDisplayAmount: Equatable {
    case minor(Int64)
    case milles(Int64)
}

public struct LedgerInstallmentPreviewAmount: Equatable {
    public let principal: LedgerInstallmentDisplayAmount
    public let interest: LedgerInstallmentDisplayAmount
    public let combinedMinor: Int64
}

public enum LedgerInstallmentDomain {
    private struct ComponentAllocations {
        var minor: [Int64]
        var milles: [Int64]?
    }

    /// Product safety bound, not a behavior observed in the source app.
    public static let maximumTermCount = 60
    public static let supportedDebtMode = "分期计入"
    public static let supportedRoundingMode = LedgerInstallmentRoundingPolicy.halfUpRemainderFirst.rawValue
    public static let supportedRoundingModes = LedgerInstallmentRoundingPolicy.allCases.map(\.rawValue)
    public static let supportedInterestBookingMode = "period"
    public static let supportedInterestCreditOccupancyMode = "period"
    public static let supportedInterestBookingModes: Set<String> = ["period", "first"]
    public static let supportedInterestCreditOccupancyModes: Set<String> = ["period", "upfront"]
    public static let supportedCreditTypeIdentifier = "信用卡"

    /// Old plans omit precisionDigits and retain their original 2-decimal meaning.
    public static func effectivePrecisionDigits(for plan: LedgerInstallmentPlan) -> Int {
        plan.precisionDigits ?? 2
    }

    public static func effectiveStartTerm(for plan: LedgerInstallmentPlan) -> Int {
        plan.startTerm ?? 1
    }

    static func hasGLMetadata(_ plan: LedgerInstallmentPlan) -> Bool {
        plan.isReimbursable == true || plan.excludeFromIncomeExpense == true
            || plan.excludeFromBudget == true || !(plan.tagIDs ?? []).isEmpty
    }

    /// Actual owner rows retain the raw note. Store/UI may derive a display
    /// fallback for blank notes without changing searchable ledger text.
    static func storedOwnerNote(for plan: LedgerInstallmentPlan) -> String {
        plan.note
    }

    private static func hasGLMetadata(_ draft: LedgerInstallmentPlanDraft) -> Bool {
        draft.isReimbursable == true || draft.excludeFromIncomeExpense == true
            || draft.excludeFromBudget == true || !(draft.tagIDs ?? []).isEmpty
    }

    private static func supportsGLMetadataConfiguration(_ plan: LedgerInstallmentPlan) -> Bool {
        effectivePrecisionDigits(for: plan) == 2
            && plan.roundingMode == "half-up-2dp-remainder-first"
            && plan.interestBookingMode == "period"
            && plan.interestCreditOccupancyMode == "period"
            && effectiveStartTerm(for: plan) == 1
            && plan.integerInterestRounding == nil
            && plan.principalMilles == nil && plan.interestMilles == nil
            && plan.principalDebtMode == nil && plan.interestDebtMode == nil
            && (plan.creditRestorationMinor ?? 0) == 0
            && plan.terms.allSatisfy({ $0.isHistoricalBeforeStart != true })
    }

    private static func supportsGLMetadataConfiguration(_ draft: LedgerInstallmentPlanDraft) -> Bool {
        draft.precisionDigits == 2
            && draft.roundingMode == "half-up-2dp-remainder-first"
            && draft.interestBookingMode == "period"
            && draft.interestCreditOccupancyMode == "period"
            && draft.startTerm == 1
            && draft.integerInterestRounding == nil
            && draft.principalMilles == nil && draft.interestMilles == nil
            && draft.principalDebtMode == nil && draft.interestDebtMode == nil
            && (draft.creditRestorationMinor ?? 0) == 0
    }

    static func effectivePrincipalDebtMode(for plan: LedgerInstallmentPlan) -> LedgerInstallmentDebtMode {
        plan.principalDebtMode ?? .period
    }

    static func effectiveInterestDebtMode(for plan: LedgerInstallmentPlan) -> LedgerInstallmentDebtMode {
        plan.interestDebtMode ?? .period
    }

    /// Only nondefault GI fields opt a plan into the new restricted contract.
    /// Legacy plans with nil fields retain their original precision, start-term,
    /// booking, occupancy, and balance behavior.
    public static func hasNonDefaultDebtSettings(_ plan: LedgerInstallmentPlan) -> Bool {
        plan.principalDebtMode == .upfront || plan.interestDebtMode == .upfront
            || (plan.creditRestorationMinor ?? 0) > 0
    }

    public static func hasNonDefaultDebtSettings(_ draft: LedgerInstallmentPlanDraft) -> Bool {
        draft.principalDebtMode == .upfront || draft.interestDebtMode == .upfront
            || (draft.creditRestorationMinor ?? 0) > 0
    }

    private static func validateDebtSettings(
        principalDebtMode: LedgerInstallmentDebtMode?,
        interestDebtMode: LedgerInstallmentDebtMode?,
        creditRestorationMinor: Int64?,
        principalMinor: Int64,
        precisionDigits: Int,
        startTerm: Int,
        bookingMode: String,
        occupancyMode: String
    ) throws {
        let restoration = creditRestorationMinor ?? 0
        guard restoration >= 0, restoration <= principalMinor else {
            throw LedgerInstallmentDomainError.invalid("额度恢复金额不能为负数或超过分期本金。")
        }
        let optsIntoGI = principalDebtMode == .upfront
            || interestDebtMode == .upfront
            || restoration > 0
        guard optsIntoGI else { return }
        guard precisionDigits == 2, startTerm == 1, bookingMode == "period" else {
            throw LedgerInstallmentDomainError.invalid("提前计欠目前仅支持 2 位精度、第 1 期开始及分期入账。")
        }

        let principal = principalDebtMode ?? .period
        let interest = interestDebtMode ?? .period
        let isSupportedModePair: Bool
        if restoration > 0 {
            isSupportedModePair = principal == .period && interest == .period && occupancyMode == "period"
        } else if principal == .period {
            isSupportedModePair = interest == .period && occupancyMode == "period"
        } else if interest == .period {
            isSupportedModePair = occupancyMode == "period"
        } else {
            isSupportedModePair = occupancyMode == "period" || occupancyMode == "upfront"
        }
        guard isSupportedModePair else {
            throw LedgerInstallmentDomainError.invalid("这组欠款计入与利息占额方式尚未验证，暂不支持。")
        }
    }

    /// Formats a signed integer milles amount without binary floating point.
    /// Output has at least two and at most three fractional digits.
    public static func formatMilles(_ milles: Int64) -> String {
        let magnitude = milles.magnitude
        let whole = magnitude / 1_000
        let fraction = magnitude % 1_000
        let sign = milles < 0 ? "-" : ""
        guard fraction != 0 else { return "\(sign)\(whole).00" }
        var fractionText = String(fraction)
        while fractionText.count < 3 { fractionText = "0" + fractionText }
        while fractionText.count > 2 && fractionText.last == "0" { fractionText.removeLast() }
        return "\(sign)\(whole).\(fractionText)"
    }

    /// Projects nonnegative milles to cents using integer half-up rounding.
    public static func roundedMinor(fromMilles milles: Int64) throws -> Int64 {
        guard milles >= 0 else {
            throw LedgerInstallmentDomainError.invalid("分期厘值不能为负数。")
        }
        let whole = milles / 10
        let remainder = milles % 10
        guard remainder >= 5 else { return whole }
        let (rounded, overflow) = whole.addingReportingOverflow(1)
        guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return rounded
    }

    /// Read-only form preview. It deliberately validates only the allocation
    /// inputs and reuses the exact arithmetic used by makePlan/validateGraph;
    /// it does not inspect or mutate ledger, account, date, or persistence state.
    public static func previewAllocations(
        from draft: LedgerInstallmentPlanDraft
    ) throws -> [(principalMinor: Int64, interestMinor: Int64)] {
        guard let roundingPolicy = LedgerInstallmentRoundingPolicy(rawValue: draft.roundingMode) else {
            throw LedgerInstallmentDomainError.invalid("不支持的分期舍入或差额归属规则。")
        }
        try validateInterestModes(booking: draft.interestBookingMode,
                                  occupancy: draft.interestCreditOccupancyMode)
        try validatePrecisionOptions(precisionDigits: draft.precisionDigits,
                                     integerInterestRounding: draft.integerInterestRounding,
                                     roundingMode: draft.roundingMode,
                                     bookingMode: draft.interestBookingMode,
                                     occupancyMode: draft.interestCreditOccupancyMode)
        try validateDraftMilles(draft)
        try validateStartTermOptions(startTerm: draft.startTerm, termCount: draft.termCount,
                                     precisionDigits: draft.precisionDigits,
                                     roundingMode: draft.roundingMode,
                                     bookingMode: draft.interestBookingMode,
                                     occupancyMode: draft.interestCreditOccupancyMode,
                                     interestMinor: draft.interestMinor,
                                     integerInterestRounding: draft.integerInterestRounding)
        try validateDebtSettings(
            principalDebtMode: draft.principalDebtMode,
            interestDebtMode: draft.interestDebtMode,
            creditRestorationMinor: draft.creditRestorationMinor,
            principalMinor: draft.principalMinor,
            precisionDigits: draft.precisionDigits,
            startTerm: draft.startTerm,
            bookingMode: draft.interestBookingMode,
            occupancyMode: draft.interestCreditOccupancyMode
        )
        let principal = try componentAllocations(totalMinor: draft.principalMinor,
                                                 termCount: draft.termCount,
                                                 requirePositive: true,
                                                 policy: roundingPolicy,
                                                 precisionDigits: draft.precisionDigits)
        let interest = try interestComponentAllocations(totalMinor: draft.interestMinor,
                                                        termCount: draft.termCount,
                                                        policy: roundingPolicy,
                                                        bookingMode: draft.interestBookingMode,
                                                        precisionDigits: draft.precisionDigits,
                                                        integerInterestRounding: draft.integerInterestRounding)
        guard principal.minor.count == interest.minor.count else {
            throw LedgerInstallmentDomainError.invalid("分期本金与利息期数不一致。")
        }
        return zip(principal.minor, interest.minor).map { (principalMinor: $0, interestMinor: $1) }
    }

    /// Exact read-only preview for the only supported 3-decimal combination.
    /// The minor projection is intentionally separate; summing it is not the
    /// source preview total (e.g. 3.454 + 0.334 projects to ¥3.78, while the
    /// source preview shows the exact combined ¥3.788 as ¥3.79).
    public static func previewExactAllocations(
        from draft: LedgerInstallmentPlanDraft
    ) throws -> [(principalMilles: Int64, interestMilles: Int64)] {
        guard draft.precisionDigits == 3 else {
            throw LedgerInstallmentDomainError.invalid("精确厘值预览仅适用于 3 位分期。")
        }
        guard let roundingPolicy = LedgerInstallmentRoundingPolicy(rawValue: draft.roundingMode) else {
            throw LedgerInstallmentDomainError.invalid("不支持的分期舍入或差额归属规则。")
        }
        try validateInterestModes(booking: draft.interestBookingMode,
                                  occupancy: draft.interestCreditOccupancyMode)
        try validatePrecisionOptions(precisionDigits: draft.precisionDigits,
                                     integerInterestRounding: draft.integerInterestRounding,
                                     roundingMode: draft.roundingMode,
                                     bookingMode: draft.interestBookingMode,
                                     occupancyMode: draft.interestCreditOccupancyMode)
        try validateDraftMilles(draft)
        try validateStartTermOptions(startTerm: draft.startTerm, termCount: draft.termCount,
                                     precisionDigits: draft.precisionDigits,
                                     roundingMode: draft.roundingMode,
                                     bookingMode: draft.interestBookingMode,
                                     occupancyMode: draft.interestCreditOccupancyMode,
                                     interestMinor: draft.interestMinor,
                                     integerInterestRounding: draft.integerInterestRounding)
        try validateDebtSettings(principalDebtMode: draft.principalDebtMode, interestDebtMode: draft.interestDebtMode,
                                 creditRestorationMinor: draft.creditRestorationMinor, principalMinor: draft.principalMinor,
                                 precisionDigits: draft.precisionDigits, startTerm: draft.startTerm,
                                 bookingMode: draft.interestBookingMode, occupancyMode: draft.interestCreditOccupancyMode)
        let principal = try componentAllocations(totalMinor: draft.principalMinor,
                                                 termCount: draft.termCount,
                                                 requirePositive: true,
                                                 policy: roundingPolicy,
                                                 precisionDigits: 3)
        let interest = try interestComponentAllocations(totalMinor: draft.interestMinor,
                                                        termCount: draft.termCount,
                                                        policy: roundingPolicy,
                                                        bookingMode: draft.interestBookingMode,
                                                        precisionDigits: 3,
                                                        integerInterestRounding: draft.integerInterestRounding)
        guard let principalMilles = principal.milles, let interestMilles = interest.milles,
              principalMilles.count == interestMilles.count else {
            throw LedgerInstallmentDomainError.invalid("无法生成完整的分期厘值预览。")
        }
        return zip(principalMilles, interestMilles).map {
            (principalMilles: $0, interestMilles: $1)
        }
    }

    /// The preview rounds the combined exact term once. Posting and repayment use
    /// the independently projected owner amounts, which can differ by one cent.
    public static func previewAmounts(from draft: LedgerInstallmentPlanDraft) throws -> [LedgerInstallmentPreviewAmount] {
        if draft.precisionDigits == 3 {
            return try previewExactAllocations(from: draft).map { allocation in
                let sum = try checkedAdd(allocation.principalMilles, allocation.interestMilles)
                return LedgerInstallmentPreviewAmount(principal: .milles(allocation.principalMilles),
                    interest: .milles(allocation.interestMilles), combinedMinor: try roundedMinor(fromMilles: sum))
            }
        }
        return try previewAllocations(from: draft).map { allocation in
            LedgerInstallmentPreviewAmount(principal: .minor(allocation.principalMinor), interest: .minor(allocation.interestMinor),
                combinedMinor: try checkedAdd(allocation.principalMinor, allocation.interestMinor))
        }
    }

    public static func postingAmountMinor(for terms: [LedgerInstallmentTerm]) throws -> Int64 {
        try terms.reduce(Int64(0)) { total, term in
            try checkedAdd(total, checkedAdd(term.principalMinor, term.interestMinor))
        }
    }

    public static func exactContractTotalMilles(for terms: [LedgerInstallmentTerm]) throws -> Int64 {
        try terms.reduce(Int64(0)) { total, term in
            guard let principal = term.principalMilles, let interest = term.interestMilles else {
                throw LedgerInstallmentDomainError.invalid("期数缺少精确厘值。")
            }
            return try checkedAdd(total, checkedAdd(principal, interest))
        }
    }

    public static func contractAmount(for terms: [LedgerInstallmentTerm], component: LedgerInstallmentEntryComponent,
                                      precisionDigits: Int) throws -> LedgerInstallmentDisplayAmount {
        if precisionDigits == 3 {
            let sum = try terms.reduce(Int64(0)) { total, term in
                guard let exact = component == .interest ? term.interestMilles : term.principalMilles else {
                    throw LedgerInstallmentDomainError.invalid("期数缺少精确厘值。")
                }
                return try checkedAdd(total, exact)
            }
            return .milles(sum)
        }
        return .minor(try terms.reduce(Int64(0)) { total, term in
            try checkedAdd(total, component == .interest ? term.interestMinor : term.principalMinor)
        })
    }

    public static func exactSummary(for plan: LedgerInstallmentPlan) throws -> LedgerInstallmentExactSummary {
        guard effectivePrecisionDigits(for: plan) == 3 else {
            throw LedgerInstallmentDomainError.invalid("精确厘值汇总仅适用于 3 位分期。")
        }
        guard let totalPrincipal = plan.principalMilles,
              let totalInterest = plan.interestMilles,
              plan.terms.allSatisfy({ $0.principalMilles != nil && $0.interestMilles != nil }) else {
            throw LedgerInstallmentDomainError.invalid("3 位分期缺少精确厘值。")
        }
        guard totalPrincipal == (try checkedMultiply(plan.principalMinor, by: 10)),
              totalInterest == (try checkedMultiply(plan.interestMinor, by: 10)) else {
            throw LedgerInstallmentDomainError.invalid("计划厘值与合同分值不一致。")
        }
        var postedPrincipal: Int64 = 0
        var postedInterest: Int64 = 0
        var pendingPrincipal: Int64 = 0
        var pendingInterest: Int64 = 0
        for term in plan.terms {
            let principal = term.principalMilles!
            let interest = term.interestMilles!
            let principalPosted = term.postedPrincipalEntryID != nil
            let interestPosted = term.postedInterestEntryID != nil
            guard principalPosted ? term.isPosted : !interestPosted else {
                throw LedgerInstallmentDomainError.invalid("期数本金与利息入账标记不一致。")
            }
            guard try roundedMinor(fromMilles: principal) == term.principalMinor,
                  try roundedMinor(fromMilles: interest) == term.interestMinor else {
                throw LedgerInstallmentDomainError.invalid("期数厘值与分值投影不一致。")
            }
            if term.isPosted {
                postedPrincipal = try checkedAdd(postedPrincipal, principal)
                postedInterest = try checkedAdd(postedInterest, interest)
            } else {
                pendingPrincipal = try checkedAdd(pendingPrincipal, principal)
                pendingInterest = try checkedAdd(pendingInterest, interest)
            }
        }
        guard try checkedAdd(postedPrincipal, pendingPrincipal) == totalPrincipal,
              try checkedAdd(postedInterest, pendingInterest) == totalInterest else {
            throw LedgerInstallmentDomainError.invalid("分期厘值汇总与计划总额不一致。")
        }
        return LedgerInstallmentExactSummary(totalPrincipalMilles: totalPrincipal,
                                             totalInterestMilles: totalInterest,
                                             postedPrincipalMilles: postedPrincipal,
                                             postedInterestMilles: postedInterest,
                                             pendingPrincipalMilles: pendingPrincipal,
                                             pendingInterestMilles: pendingInterest)
    }

    public static func makePlan(
        from draft: LedgerInstallmentPlanDraft,
        activeBookID: UUID,
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        existingPlans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        now: Date,
        calendar: Calendar
    ) throws -> LedgerInstallmentPlan {
        try validateGraph(plans: existingPlans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard draft.bookID == activeBookID, bookIDs.contains(activeBookID) else {
            throw LedgerInstallmentDomainError.reference("计划必须属于当前有效账本。")
        }
        guard !existingPlans.contains(where: { $0.id == draft.id }) else {
            throw LedgerInstallmentDomainError.duplicateIdentifier("计划")
        }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else {
            throw LedgerInstallmentDomainError.invalid("请输入 1 至 60 个字符的分期名称。")
        }
        guard draft.principalMinor > 0 else {
            throw LedgerInstallmentDomainError.invalid("分期本金必须大于 0。")
        }
        guard (1...maximumTermCount).contains(draft.termCount) else {
            throw LedgerInstallmentDomainError.invalid("期数必须在 1 至 \(maximumTermCount) 期内。")
        }
        guard draft.interestMinor >= 0 else {
            throw LedgerInstallmentDomainError.invalid("总利息不能为负数。")
        }
        guard draft.debtMode == supportedDebtMode else {
            throw LedgerInstallmentDomainError.invalid("首版仅支持“分期计入”欠款方式。")
        }
        guard let roundingPolicy = LedgerInstallmentRoundingPolicy(rawValue: draft.roundingMode) else {
            throw LedgerInstallmentDomainError.invalid("不支持的分期舍入或差额归属规则。")
        }
        try validatePrecisionOptions(precisionDigits: draft.precisionDigits,
                                     integerInterestRounding: draft.integerInterestRounding,
                                     roundingMode: draft.roundingMode,
                                     bookingMode: draft.interestBookingMode,
                                     occupancyMode: draft.interestCreditOccupancyMode)
        try validateDraftMilles(draft)
        guard supportedInterestBookingModes.contains(draft.interestBookingMode),
              supportedInterestCreditOccupancyModes.contains(draft.interestCreditOccupancyMode) else {
            throw LedgerInstallmentDomainError.invalid("分期计划包含不支持的利息入账或额度占用方式。")
        }
        try validateStartTermOptions(startTerm: draft.startTerm, termCount: draft.termCount,
                                     precisionDigits: draft.precisionDigits,
                                     roundingMode: draft.roundingMode,
                                     bookingMode: draft.interestBookingMode,
                                     occupancyMode: draft.interestCreditOccupancyMode,
                                     interestMinor: draft.interestMinor,
                                     integerInterestRounding: draft.integerInterestRounding)
        let draftTagIDs = draft.tagIDs ?? []
        guard Set(draftTagIDs).count == draftTagIDs.count else {
            throw LedgerInstallmentDomainError.reference("标签不能重复选择。")
        }
        guard draft.noteIsExplicitlyEmpty == nil || draft.noteIsExplicitlyEmpty == true && draft.note.isEmpty else {
            throw LedgerInstallmentDomainError.invalid("空白备注标记与备注内容不一致。")
        }
        if (hasGLMetadata(draft) || draft.noteIsExplicitlyEmpty == true) && !supportsGLMetadataConfiguration(draft) {
            throw LedgerInstallmentDomainError.invalid("报销、统计设置和标签目前仅支持默认的两位精度分期计划。")
        }
        let principalAllocations = try componentAllocations(
            totalMinor: draft.principalMinor, termCount: draft.termCount, requirePositive: true,
            policy: roundingPolicy, precisionDigits: draft.precisionDigits
        )
        let interestAllocations = try interestComponentAllocations(
            totalMinor: draft.interestMinor, termCount: draft.termCount,
            policy: roundingPolicy, bookingMode: draft.interestBookingMode,
            precisionDigits: draft.precisionDigits,
            integerInterestRounding: draft.integerInterestRounding
        )
        guard let account = uniqueByID(accounts, id: draft.creditAccountID),
              account.isEligible(in: activeBookID) else {
            throw LedgerInstallmentDomainError.reference("请选择当前账本中可用的人民币信用卡。")
        }
        guard let category = uniqueByID(categories, id: draft.categoryID),
              category.bookID == activeBookID, category.kind == .expense, category.isOrdinaryEntryCategory, !category.isArchived else {
            throw LedgerInstallmentDomainError.reference("请选择当前账本中有效的支出分类。")
        }

        let day = calendar.component(.day, from: draft.firstPlannedAt)
        guard (1...31).contains(day) else {
            throw LedgerInstallmentDomainError.invalid("请选择有效的首期计划日期。")
        }
        let plannedDates = try monthlySchedule(anchor: draft.firstPlannedAt, termCount: draft.termCount, calendar: calendar)
        var terms: [LedgerInstallmentTerm] = []
        terms.reserveCapacity(draft.termCount)
        for offset in 0..<draft.termCount {
            terms.append(LedgerInstallmentTerm(sequence: offset + 1, plannedAt: plannedDates[offset],
                                               principalMinor: principalAllocations.minor[offset],
                                               interestMinor: interestAllocations.minor[offset],
                                               principalMilles: principalAllocations.milles?[offset],
                                               interestMilles: interestAllocations.milles?[offset],
                                               isHistoricalBeforeStart: offset + 1 < draft.startTerm ? true : nil))
        }
        let totalPrincipalMilles = draft.precisionDigits == 3 ? try checkedMultiply(draft.principalMinor, by: 10) : nil
        let totalInterestMilles = draft.precisionDigits == 3 ? try checkedMultiply(draft.interestMinor, by: 10) : nil
        let plan = LedgerInstallmentPlan(
            id: draft.id, bookID: activeBookID, name: name, creditAccountID: account.id,
            categoryID: category.id, principalMinor: draft.principalMinor, interestMinor: draft.interestMinor,
            roundingMode: draft.roundingMode, interestBookingMode: draft.interestBookingMode,
            interestCreditOccupancyMode: draft.interestCreditOccupancyMode,
            note: draft.note, terms: terms, timeZoneIdentifier: calendar.timeZone.identifier, createdAt: now,
            precisionDigits: draft.precisionDigits == 2 ? nil : draft.precisionDigits,
            integerInterestRounding: draft.integerInterestRounding,
            principalMilles: totalPrincipalMilles,
            interestMilles: totalInterestMilles,
            startTerm: draft.startTerm == 1 ? nil : draft.startTerm,
            principalDebtMode: draft.principalDebtMode == .upfront ? .upfront : nil,
            interestDebtMode: draft.interestDebtMode == .upfront ? .upfront : nil,
            creditRestorationMinor: (draft.creditRestorationMinor ?? 0) > 0 ? draft.creditRestorationMinor : nil,
            isReimbursable: draft.isReimbursable,
            excludeFromIncomeExpense: draft.excludeFromIncomeExpense,
            excludeFromBudget: draft.excludeFromBudget,
            tagIDs: draftTagIDs.isEmpty ? nil : draftTagIDs.sorted { $0.uuidString < $1.uuidString },
            noteIsExplicitlyEmpty: draft.noteIsExplicitlyEmpty == true ? true : nil
        )
        try validateGraph(plans: existingPlans + [plan], entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return plan
    }

    /// Reallocate only the supported settings of a wholly unposted 2-decimal
    /// plan. Plan and term identities, dates, references, and all economic
    /// totals remain unchanged. Store must separately validate available
    /// credit before committing the returned plan list.
    static func replacingUnpostedPlanSettings(
        planID: UUID,
        roundingMode: String,
        interestBookingMode: String,
        interestCreditOccupancyMode: String,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        calendar: Calendar
    ) throws -> [LedgerInstallmentPlan] {
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard let index = plans.firstIndex(where: { $0.id == planID }) else {
            throw LedgerInstallmentDomainError.reference("找不到分期计划。")
        }
        let oldPlan = plans[index]
        guard !hasNonDefaultDebtSettings(oldPlan) else {
            throw LedgerInstallmentDomainError.invalid("当前设置编辑不支持已启用提前计欠或额度恢复的计划。")
        }
        guard effectivePrecisionDigits(for: oldPlan) == 2 else {
            throw LedgerInstallmentDomainError.invalid("只能编辑 2 位精度的未入账分期设置。")
        }
        guard effectiveStartTerm(for: oldPlan) == 1,
              oldPlan.terms.allSatisfy({ $0.isHistoricalBeforeStart != true }) else {
            throw LedgerInstallmentDomainError.invalid("起始期数包含历史期的计划暂不支持编辑舍入设置。")
        }
        guard oldPlan.terms.allSatisfy({
            !$0.hasActualOwnerEntries && $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil
        }) else {
            throw LedgerInstallmentDomainError.invalid("计划已有期数入账，不能更改其分配设置。")
        }
        guard let policy = LedgerInstallmentRoundingPolicy(rawValue: roundingMode) else {
            throw LedgerInstallmentDomainError.invalid("不支持的分期舍入或差额归属规则。")
        }
        try validateInterestModes(booking: interestBookingMode, occupancy: interestCreditOccupancyMode)
        let principal = try allocations(
            totalMinor: oldPlan.principalMinor,
            termCount: oldPlan.terms.count,
            requirePositive: true,
            policy: policy,
            precisionDigits: 2
        )
        let interest = try interestAllocations(
            totalMinor: oldPlan.interestMinor,
            termCount: oldPlan.terms.count,
            policy: policy,
            bookingMode: interestBookingMode,
            precisionDigits: 2,
            integerInterestRounding: oldPlan.integerInterestRounding
        )
        guard principal.count == oldPlan.terms.count, interest.count == oldPlan.terms.count else {
            throw LedgerInstallmentDomainError.invalid("重新分配结果与计划期数不一致。")
        }

        var updatedPlans = plans
        var updatedPlan = oldPlan
        updatedPlan.roundingMode = roundingMode
        updatedPlan.interestBookingMode = interestBookingMode
        updatedPlan.interestCreditOccupancyMode = interestCreditOccupancyMode
        updatedPlan.terms = zip(oldPlan.terms.indices, zip(principal, interest)).map { index, values in
            var term = oldPlan.terms[index]
            term.principalMinor = values.0
            term.interestMinor = values.1
            return term
        }
        updatedPlans[index] = updatedPlan
        try validateGraph(plans: updatedPlans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return updatedPlans
    }

    /// Rebuilds the editable core fields of one wholly unposted plan.
    /// This deliberately has a narrower configuration scope than plan creation:
    /// only the source-tested 2-decimal, half-up-first, period/period rules are
    /// accepted. A historical prefix is allowed and is recalculated from the
    /// new startTerm; it never creates owner entries.
    static func replacingUnpostedPlanCore(
        expectedPlan: LedgerInstallmentPlan,
        draft: LedgerInstallmentPlanDraft,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        now: Date,
        calendar: Calendar
    ) throws -> [LedgerInstallmentPlan] {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(calendar.component(.year, from: now)) else {
            throw LedgerInstallmentDomainError.invalid("编辑时间无效，不能保存分期计划。")
        }
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard let targetIndex = plans.firstIndex(where: { $0.id == expectedPlan.id }),
              plans[targetIndex] == expectedPlan else {
            throw LedgerInstallmentDomainError.invalid("分期计划已变化，请重新打开后编辑。")
        }
        guard canReplaceUnpostedCore(expectedPlan),
              draft.id == expectedPlan.id,
              draft.bookID == expectedPlan.bookID,
              draft.precisionDigits == effectivePrecisionDigits(for: expectedPlan),
              draft.integerInterestRounding == expectedPlan.integerInterestRounding,
              draft.roundingMode == expectedPlan.roundingMode,
              draft.interestBookingMode == expectedPlan.interestBookingMode,
              draft.interestCreditOccupancyMode == expectedPlan.interestCreditOccupancyMode,
              draft.principalDebtMode == expectedPlan.principalDebtMode,
              draft.interestDebtMode == expectedPlan.interestDebtMode,
              draft.creditRestorationMinor == expectedPlan.creditRestorationMinor,
              draft.principalMilles == expectedPlan.principalMilles,
              draft.interestMilles == expectedPlan.interestMilles,
              draft.isReimbursable == expectedPlan.isReimbursable,
              draft.excludeFromIncomeExpense == expectedPlan.excludeFromIncomeExpense,
              draft.excludeFromBudget == expectedPlan.excludeFromBudget,
              (draft.tagIDs ?? []) == (expectedPlan.tagIDs ?? []),
              draft.noteIsExplicitlyEmpty == expectedPlan.noteIsExplicitlyEmpty,
              draft.note == expectedPlan.note else {
            throw LedgerInstallmentDomainError.invalid("此计划的精度、舍入、利息、欠款、备注和元数据不能通过核心编辑修改。")
        }

        var otherPlans = plans
        otherPlans.remove(at: targetIndex)
        var planCalendar = calendar
        guard let savedTimeZone = TimeZone(identifier: expectedPlan.timeZoneIdentifier) else {
            throw LedgerInstallmentDomainError.invalid("原计划的时区信息无效，不能安全重算日期。")
        }
        planCalendar.timeZone = savedTimeZone
        var replacement = try makePlan(
            from: draft,
            activeBookID: expectedPlan.bookID,
            bookIDs: bookIDs,
            accounts: accounts,
            categories: categories,
            existingPlans: otherPlans,
            entries: entries,
            // makePlan uses `now` only to initialize createdAt. Use the
            // existing creation time here; the edit timestamp is validation-only.
            now: expectedPlan.createdAt,
            calendar: planCalendar
        )
        // The plan identity is stable across edits. Term IDs follow sequence,
        // a local graph-safety policy; the source's raw ID behavior is unknown.
        let priorTermIDs = Dictionary(uniqueKeysWithValues: expectedPlan.terms.map { ($0.sequence, $0.id) })
        replacement.id = expectedPlan.id
        replacement.createdAt = expectedPlan.createdAt
        replacement.precisionDigits = expectedPlan.precisionDigits
        replacement.timeZoneIdentifier = expectedPlan.timeZoneIdentifier
        replacement.terms = replacement.terms.map { newTerm in
            var term = newTerm
            if let priorID = priorTermIDs[newTerm.sequence] { term.id = priorID }
            return term
        }

        var updatedPlans = plans
        updatedPlans[targetIndex] = replacement
        try validateGraph(plans: updatedPlans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: planCalendar)
        return updatedPlans
    }

    public static func canReplaceUnpostedCore(_ plan: LedgerInstallmentPlan) -> Bool {
        guard plan.archivedAt == nil,
              plan.terms.allSatisfy({
                  $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil
                      && $0.closedWithoutPostingAt == nil
              }),
              !hasNonDefaultDebtSettings(plan),
              plan.principalDebtMode == nil,
              plan.interestDebtMode == nil,
              plan.creditRestorationMinor == nil,
              effectivePrecisionDigits(for: plan) == 2,
              plan.roundingMode == "half-up-2dp-remainder-first",
              plan.interestBookingMode == "period",
              plan.interestCreditOccupancyMode == "period",
              plan.integerInterestRounding == nil,
              plan.principalMilles == nil,
              plan.interestMilles == nil else { return false }
        return true
    }

    /// The complete metadata sheet is restricted to default plans that have
    /// no generated, historical, closed, or archived periods.
    public static func canUpdateUnpostedMetadata(_ plan: LedgerInstallmentPlan) -> Bool {
        supportsGLMetadataConfiguration(plan)
            && plan.archivedAt == nil
            && plan.terms.allSatisfy {
                $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil
                    && $0.closedWithoutPostingAt == nil && $0.isHistoricalBeforeStart != true
            }
    }

    /// The GL note-only wrapper remains limited to plans with existing GL
    /// metadata, or a previously explicit blank-note state.
    public static func canUpdateUnpostedNote(_ plan: LedgerInstallmentPlan) -> Bool {
        (hasGLMetadata(plan) || plan.noteIsExplicitlyEmpty == true)
            && canUpdateUnpostedMetadata(plan)
    }

    static func updatingUnpostedMetadata(
        expectedPlan: LedgerInstallmentPlan,
        metadata: LedgerInstallmentPlanMetadataDraft,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        now: Date,
        calendar: Calendar
    ) throws -> [LedgerInstallmentPlan] {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(calendar.component(.year, from: now)) else {
            throw LedgerInstallmentDomainError.invalid("编辑时间无效，分期备注和选项未保存。")
        }
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard let index = plans.firstIndex(where: { $0.id == expectedPlan.id }),
              plans[index] == expectedPlan else {
            throw LedgerInstallmentDomainError.invalid("分期计划已变化，请重新打开后编辑。")
        }
        guard canUpdateUnpostedMetadata(expectedPlan) else {
            throw LedgerInstallmentDomainError.invalid("仅支持修改未入账的默认分期计划元数据。")
        }
        guard Set(metadata.tagIDs).count == metadata.tagIDs.count else {
            throw LedgerInstallmentDomainError.reference("标签不能重复选择。")
        }
        var updated = plans
        updated[index].isReimbursable = metadata.isReimbursable
        updated[index].excludeFromIncomeExpense = metadata.excludeFromIncomeExpense
        updated[index].excludeFromBudget = metadata.excludeFromBudget
        updated[index].tagIDs = metadata.tagIDs.isEmpty ? nil : metadata.tagIDs.sorted { $0.uuidString < $1.uuidString }
        if let note = metadata.note {
            updated[index].note = note
            updated[index].noteIsExplicitlyEmpty = note.isEmpty ? true : nil
        }
        try validateGraph(plans: updated, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return updated
    }

    static func updatingUnpostedNote(
        expectedPlan: LedgerInstallmentPlan,
        newNote: String,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        now: Date,
        calendar: Calendar
    ) throws -> [LedgerInstallmentPlan] {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(calendar.component(.year, from: now)) else {
            throw LedgerInstallmentDomainError.invalid("编辑时间无效，备注未保存。")
        }
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard let index = plans.firstIndex(where: { $0.id == expectedPlan.id }),
              plans[index] == expectedPlan else {
            throw LedgerInstallmentDomainError.invalid("分期计划已变化，请重新打开后编辑备注。")
        }
        guard canUpdateUnpostedNote(expectedPlan) else {
            throw LedgerInstallmentDomainError.invalid("仅支持修改未入账默认分期计划的备注。")
        }
        var updated = plans
        updated[index].note = newNote
        updated[index].noteIsExplicitlyEmpty = newNote.isEmpty ? true : nil
        try validateGraph(plans: updated, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return updated
    }

    static func validateGraph(
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        calendar: Calendar
    ) throws {
        try requireUnique(plans.map(\.id), label: "计划")
        try requireUnique(entries.map(\.id), label: "流水")
        try requireUnique(accounts.map(\.id), label: "账户")
        try requireUnique(categories.map(\.id), label: "分类")

        let allTermIDs = plans.flatMap { $0.terms.map(\.id) }
        try requireUnique(allTermIDs, label: "分期")
        let accountByID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let entryByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let planByID = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
        var ownedEntryIDs = Set<UUID>()

        for entry in entries {
            if let context = entry.retainedInstallmentContext {
                let normalizedName = context.planName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard entry.installmentPlanID == nil, entry.installmentTermID == nil,
                      entry.installmentComponent == nil,
                      !normalizedName.isEmpty, normalizedName.count <= 60,
                      (1...maximumTermCount).contains(context.termCount),
                      (1...context.termCount).contains(context.sequence),
                      entry.kind == .expense else {
                    throw LedgerInstallmentDomainError.invalid("保留的分期账单上下文与普通支出记录不匹配。")
                }
            }
            switch (entry.installmentPlanID, entry.installmentTermID, entry.installmentComponent) {
            case (nil, nil, nil):
                break
            case let (planID?, termID?, component?):
                guard let plan = planByID[planID],
                      let term = plan.terms.first(where: { $0.id == termID }),
                      (component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID) == entry.id else {
                    throw LedgerInstallmentDomainError.reference("流水的分期计划/期数反向引用不存在或不匹配。")
                }
            default:
                throw LedgerInstallmentDomainError.reference("流水的分期计划与期数引用必须同时存在。")
            }
        }

        for plan in plans {
            guard plan.createdAt.timeIntervalSinceReferenceDate.isFinite else {
                throw LedgerInstallmentDomainError.invalid("分期计划创建时间无效。")
            }
            guard let savedTimeZone = TimeZone(identifier: plan.timeZoneIdentifier) else {
                throw LedgerInstallmentDomainError.invalid("分期计划时区标识无效。")
            }
            var scheduleCalendar = calendar
            scheduleCalendar.timeZone = savedTimeZone
            guard bookIDs.contains(plan.bookID) else {
                throw LedgerInstallmentDomainError.reference("计划所属账本不存在。")
            }
            let name = plan.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 60,
                  plan.principalMinor > 0, !plan.terms.isEmpty,
                  plan.terms.count <= maximumTermCount else {
                throw LedgerInstallmentDomainError.invalid("分期计划名称、本金或期数无效。")
            }
            let planTagIDs = plan.tagIDs ?? []
            guard Set(planTagIDs).count == planTagIDs.count else {
                throw LedgerInstallmentDomainError.reference("计划标签不能重复。")
            }
            guard plan.noteIsExplicitlyEmpty == nil
                    || (plan.noteIsExplicitlyEmpty == true && plan.note.isEmpty) else {
                throw LedgerInstallmentDomainError.invalid("空白备注标记与备注内容不一致。")
            }
            if (hasGLMetadata(plan) || plan.noteIsExplicitlyEmpty == true)
                && !supportsGLMetadataConfiguration(plan) {
                throw LedgerInstallmentDomainError.invalid("报销、统计设置和标签目前仅支持默认的两位精度分期计划。")
            }
            guard let roundingPolicy = LedgerInstallmentRoundingPolicy(rawValue: plan.roundingMode) else {
                throw LedgerInstallmentDomainError.invalid("分期计划包含不支持的舍入或差额归属规则。")
            }
            let precisionDigits = effectivePrecisionDigits(for: plan)
            try validatePrecisionOptions(precisionDigits: precisionDigits,
                                         integerInterestRounding: plan.integerInterestRounding,
                                         roundingMode: plan.roundingMode,
                                         bookingMode: plan.interestBookingMode,
                                         occupancyMode: plan.interestCreditOccupancyMode)
            guard supportedInterestBookingModes.contains(plan.interestBookingMode),
                  supportedInterestCreditOccupancyModes.contains(plan.interestCreditOccupancyMode) else {
                throw LedgerInstallmentDomainError.invalid("分期计划包含不支持的利息入账或额度占用方式。")
            }
            guard let account = accountByID[plan.creditAccountID], account.bookID == plan.bookID,
                  !account.isSharedAcrossBooks,
                  account.kind == .credit, account.typeIdentifier == supportedCreditTypeIdentifier,
                  account.currencyCode == "CNY", account.creditLimitMinor.map({ $0 >= 0 }) == true else {
                throw LedgerInstallmentDomainError.reference("分期计划的人民币信用卡账户不存在或账本不匹配。")
            }
            guard let category = categoryByID[plan.categoryID], category.bookID == plan.bookID,
                  category.kind == .expense else {
                throw LedgerInstallmentDomainError.reference("分期计划的支出分类不存在或账本不匹配。")
            }
            guard plan.interestMinor >= 0 else {
                throw LedgerInstallmentDomainError.invalid("计划总利息不能为负数。")
            }
            if let archivedAt = plan.archivedAt {
                guard archivedAt.timeIntervalSinceReferenceDate.isFinite,
                      archivedAt >= plan.createdAt,
                      plan.terms.allSatisfy(\.isPosted) else {
                    throw LedgerInstallmentDomainError.invalid("只有已完成的分期计划可以归档，归档时间必须有效。")
                }
            }
            let hasClosedWithoutPosting = plan.terms.contains { $0.closedWithoutPostingAt != nil }
            if hasClosedWithoutPosting {
                guard effectivePrecisionDigits(for: plan) == 2,
                      effectiveStartTerm(for: plan) == 1,
                      plan.interestBookingMode == "period", plan.interestCreditOccupancyMode == "period",
                      !hasNonDefaultDebtSettings(plan),
                      plan.terms.allSatisfy({ $0.isHistoricalBeforeStart != true
                          && (($0.closedWithoutPostingAt != nil && $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil)
                              || ($0.closedWithoutPostingAt == nil && $0.hasActualOwnerEntries)) }) else {
                    throw LedgerInstallmentDomainError.invalid("直接完结仅支持 2 位、首期开始、按期入账/占额且无 GI 设置的计划。")
                }
                var closureSuffixStarted = false
                for term in plan.terms {
                    if let closedAt = term.closedWithoutPostingAt {
                        closureSuffixStarted = true
                        guard closedAt.timeIntervalSinceReferenceDate.isFinite,
                              closedAt >= plan.createdAt else {
                            throw LedgerInstallmentDomainError.invalid("直接完结时间无效或早于计划创建时间。")
                        }
                    } else if closureSuffixStarted {
                        throw LedgerInstallmentDomainError.invalid("直接完结标记必须位于实际入账期之后的连续尾部。")
                    }
                }
            }
            let configuredStartTerm = effectiveStartTerm(for: plan)
            try validateStartTermOptions(startTerm: configuredStartTerm, termCount: plan.terms.count,
                                         precisionDigits: precisionDigits,
                                         roundingMode: plan.roundingMode,
                                         bookingMode: plan.interestBookingMode,
                                         occupancyMode: plan.interestCreditOccupancyMode,
                                         interestMinor: plan.interestMinor,
                                         integerInterestRounding: plan.integerInterestRounding)
            try validateDebtSettings(
                principalDebtMode: plan.principalDebtMode,
                interestDebtMode: plan.interestDebtMode,
                creditRestorationMinor: plan.creditRestorationMinor,
                principalMinor: plan.principalMinor,
                precisionDigits: precisionDigits,
                startTerm: configuredStartTerm,
                bookingMode: plan.interestBookingMode,
                occupancyMode: plan.interestCreditOccupancyMode
            )
            for term in plan.terms {
                let shouldBeHistorical = term.sequence < configuredStartTerm
                guard term.isHistoricalBeforeStart == (shouldBeHistorical ? true : nil) else {
                    throw LedgerInstallmentDomainError.invalid("历史期标记与计划开始期数不一致。")
                }
                if term.closedWithoutPostingAt != nil && shouldBeHistorical {
                    throw LedgerInstallmentDomainError.invalid("历史期不能标记为直接完结。")
                }
                if shouldBeHistorical,
                   term.postedPrincipalEntryID != nil || term.postedInterestEntryID != nil {
                    throw LedgerInstallmentDomainError.reference("历史期不能关联实际本金或利息流水。")
                }
            }
            let expectedPrincipal = try componentAllocations(
                totalMinor: plan.principalMinor, termCount: plan.terms.count, requirePositive: true,
                policy: roundingPolicy, precisionDigits: precisionDigits
            )
            let expectedInterest = try interestComponentAllocations(
                totalMinor: plan.interestMinor, termCount: plan.terms.count,
                policy: roundingPolicy, bookingMode: plan.interestBookingMode,
                precisionDigits: precisionDigits,
                integerInterestRounding: plan.integerInterestRounding
            )
            if precisionDigits == 3 {
                let expectedTotalPrincipalMilles = try checkedMultiply(plan.principalMinor, by: 10)
                let expectedTotalInterestMilles = try checkedMultiply(plan.interestMinor, by: 10)
                guard plan.principalMilles == expectedTotalPrincipalMilles,
                      plan.interestMilles == expectedTotalInterestMilles,
                      expectedPrincipal.milles != nil, expectedInterest.milles != nil else {
                    throw LedgerInstallmentDomainError.invalid("3 位分期缺少有效的合同厘值。")
                }
            } else if plan.principalMilles != nil || plan.interestMilles != nil
                        || plan.terms.contains(where: { $0.principalMilles != nil || $0.interestMilles != nil }) {
                throw LedgerInstallmentDomainError.invalid("只有 3 位分期可以包含厘值字段。")
            }
            var principalTotal = Int64(0)
            var interestTotal = Int64(0)
            var principalMillesTotal = Int64(0)
            var interestMillesTotal = Int64(0)
            var previousWasPending = false
            for (index, term) in plan.terms.enumerated() {
                guard term.sequence == index + 1, term.principalMinor > 0,
                      term.principalMinor == expectedPrincipal.minor[index], term.interestMinor >= 0,
                      term.interestMinor == expectedInterest.minor[index] else {
                    throw LedgerInstallmentDomainError.invalid("分期序号、本金或利息分摊不符合已验证规则。")
                }
                if precisionDigits == 3 {
                    guard let expectedPrincipalMilles = expectedPrincipal.milles?[index],
                          let expectedInterestMilles = expectedInterest.milles?[index],
                          term.principalMilles == expectedPrincipalMilles,
                          term.interestMilles == expectedInterestMilles,
                          try roundedMinor(fromMilles: expectedPrincipalMilles) == term.principalMinor,
                          try roundedMinor(fromMilles: expectedInterestMilles) == term.interestMinor else {
                        throw LedgerInstallmentDomainError.invalid("期数厘值或其分值投影被改写。")
                    }
                    principalMillesTotal = try checkedAdd(principalMillesTotal, expectedPrincipalMilles)
                    interestMillesTotal = try checkedAdd(interestMillesTotal, expectedInterestMilles)
                } else if term.principalMilles != nil || term.interestMilles != nil {
                    throw LedgerInstallmentDomainError.invalid("旧精度期数不能带入厘值字段。")
                }
                let (nextPrincipal, principalOverflow) = principalTotal.addingReportingOverflow(term.principalMinor)
                let (nextInterest, interestOverflow) = interestTotal.addingReportingOverflow(term.interestMinor)
                guard !principalOverflow, !interestOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
                principalTotal = nextPrincipal
                interestTotal = nextInterest

                let principalPosted = term.postedPrincipalEntryID != nil
                let interestPosted = term.postedInterestEntryID != nil
                if term.isHistoricalBeforeStart == true {
                    // A historical period satisfies plan progress only. It
                    // owns no actual entry and is never a predecessor that
                    // blocks posting of the first real term.
                    continue
                }
                if term.closedWithoutPostingAt != nil {
                    guard !previousWasPending else {
                        throw LedgerInstallmentDomainError.invalid("直接完结期数必须位于计划的待处理尾部。")
                    }
                    continue
                }
                guard principalPosted ? (term.interestMinor == 0 ? !interestPosted : interestPosted) : !interestPosted else {
                    throw LedgerInstallmentDomainError.reference("本金与非零利息流水必须同一期一起入账。")
                }
                if principalPosted {
                    guard !previousWasPending,
                          let principalID = term.postedPrincipalEntryID,
                          ownedEntryIDs.insert(principalID).inserted,
                          let principalEntry = entryByID[principalID] else {
                        throw LedgerInstallmentDomainError.reference("本金流水缺失或被多个期数重复引用。")
                    }
                    try validateOwnedEntry(principalEntry, term: term, plan: plan, component: .principal)
                    if term.interestMinor > 0 {
                        guard let interestID = term.postedInterestEntryID,
                              ownedEntryIDs.insert(interestID).inserted,
                              let interestEntry = entryByID[interestID] else {
                            throw LedgerInstallmentDomainError.reference("利息流水缺失或被多个期数重复引用。")
                        }
                        try validateOwnedEntry(interestEntry, term: term, plan: plan, component: .interest)
                    }
                } else {
                    previousWasPending = true
                }
            }
            let principalTotalChecked = precisionDigits == 3
                ? principalMillesTotal == plan.principalMilles
                : principalTotal == plan.principalMinor
            let interestTotalChecked = precisionDigits == 3
                ? interestMillesTotal == plan.interestMilles
                : interestTotal == plan.interestMinor
            guard principalTotalChecked, interestTotalChecked else {
                throw LedgerInstallmentDomainError.invalid("分期各期本金或利息合计与计划总额不一致。")
            }
            let expectedDates = try monthlySchedule(anchor: plan.terms[0].plannedAt,
                                                    termCount: plan.terms.count, calendar: scheduleCalendar)
            guard zip(plan.terms, expectedDates).allSatisfy({ sameCalendarDateTime($0.plannedAt, $1, calendar: scheduleCalendar) }) else {
                throw LedgerInstallmentDomainError.invalid("分期计划日期与首期锚点的逐月顺延规则不一致。")
            }
        }

        // Any external refund/claim that points at an owned installment bill
        // is outside the verified cascade semantics. Reject it until source
        // behavior is grounded, so deleting a plan cannot leave an orphan.
        for entry in entries where !ownedEntryIDs.contains(entry.id) {
            let referencesOwnedEntry = entry.sourceExpenseID.map(ownedEntryIDs.contains) == true
                || !entry.claimSourceIDs.isDisjoint(with: ownedEntryIDs)
                || entry.reimbursementAdjustmentReceiptID.map(ownedEntryIDs.contains) == true
            if referencesOwnedEntry, let linkedID = entry.sourceExpenseID ?? entry.claimSourceIDs.first(where: ownedEntryIDs.contains) ?? entry.reimbursementAdjustmentReceiptID {
                throw LedgerInstallmentDomainError.unsupportedLinkedEntry(linkedID)
            }
        }
    }

    static func pendingPrincipalMinor(for accountID: UUID, in plans: [LedgerInstallmentPlan]) throws -> Int64 {
        let accountPlans = plans.filter { $0.creditAccountID == accountID }
        // Keep legacy-only totals byte-for-byte equivalent to the prior cent
        // arithmetic. When 3dp plans exist, sum all their exact pending milles
        // first, round that aggregate once, then add legacy cent totals. Legacy
        // cents are already exact multiples of ten milles; this avoids an
        // overflow-prone minor × 10 conversion and does not infer source rules
        // for combinations of separate plans beyond this aggregate boundary.
        if accountPlans.contains(where: { effectivePrecisionDigits(for: $0) == 3 }) {
            var legacyMinor: Int64 = 0
            var exactMilles: Int64 = 0
            for plan in accountPlans {
                let isThreeDecimal = effectivePrecisionDigits(for: plan) == 3
                if isThreeDecimal {
                    _ = try exactSummary(for: plan)
                    guard let totalMilles = plan.principalMilles,
                          totalMilles == (try checkedMultiply(plan.principalMinor, by: 10)) else {
                        throw LedgerInstallmentDomainError.invalid("3 位计划本金缺少有效厘值。")
                    }
                }
                for term in plan.terms where !term.isPosted {
                    guard term.principalMinor > 0, term.interestMinor >= 0 else {
                        throw LedgerInstallmentDomainError.invalid("待入账分期本金或利息无效。")
                    }
                    if isThreeDecimal {
                        guard let principalMilles = term.principalMilles,
                              try roundedMinor(fromMilles: principalMilles) == term.principalMinor else {
                            throw LedgerInstallmentDomainError.invalid("待入账分期本金厘值或分值投影无效。")
                        }
                        exactMilles = try checkedAdd(exactMilles, principalMilles)
                    } else {
                        legacyMinor = try checkedAdd(legacyMinor, term.principalMinor)
                    }
                }
            }
            let projectedMilles = try roundedMinor(fromMilles: exactMilles)
            return try checkedAdd(legacyMinor, projectedMilles)
        }
        var result: Int64 = 0
        for term in accountPlans.flatMap(\.terms) where !term.isPosted {
            guard term.principalMinor > 0, term.interestMinor >= 0 else {
                throw LedgerInstallmentDomainError.invalid("待入账分期本金或利息无效。")
            }
            let (next, overflow) = result.addingReportingOverflow(term.principalMinor)
            guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
            result = next
        }
        return result
    }

    static func pendingInterestMinor(for accountID: UUID, in plans: [LedgerInstallmentPlan]) throws -> Int64 {
        let accountPlans = plans.filter { $0.creditAccountID == accountID }
        if accountPlans.contains(where: { effectivePrecisionDigits(for: $0) == 3 }) {
            var legacyMinor: Int64 = 0
            var exactMilles: Int64 = 0
            for plan in accountPlans {
                let isThreeDecimal = effectivePrecisionDigits(for: plan) == 3
                if isThreeDecimal { _ = try exactSummary(for: plan) }
                for term in plan.terms where !term.isPosted {
                    guard term.interestMinor >= 0 else {
                        throw LedgerInstallmentDomainError.invalid("待入账分期利息无效。")
                    }
                    if isThreeDecimal {
                        guard let interestMilles = term.interestMilles,
                              try roundedMinor(fromMilles: interestMilles) == term.interestMinor else {
                            throw LedgerInstallmentDomainError.invalid("待入账分期利息厘值或分值投影无效。")
                        }
                        exactMilles = try checkedAdd(exactMilles, interestMilles)
                    } else {
                        legacyMinor = try checkedAdd(legacyMinor, term.interestMinor)
                    }
                }
            }
            return try checkedAdd(legacyMinor, roundedMinor(fromMilles: exactMilles))
        }
        var result: Int64 = 0
        for plan in accountPlans {
            try validateInterestModes(booking: plan.interestBookingMode, occupancy: plan.interestCreditOccupancyMode)
            for term in plan.terms where !term.isPosted {
                guard term.interestMinor >= 0 else { throw LedgerInstallmentDomainError.invalid("待入账分期利息无效。") }
                let (next, overflow) = result.addingReportingOverflow(term.interestMinor)
                guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
                result = next
            }
        }
        return result
    }

    /// Sum only the unposted interest that occupies credit at plan creation.
    /// Period-occupancy interest remains pending for display but does not reserve
    /// available credit until its ordinary expense entry is posted.
    static func pendingOccupiedInterestMinor(for accountID: UUID, in plans: [LedgerInstallmentPlan]) throws -> Int64 {
        var result: Int64 = 0
        for plan in plans where plan.creditAccountID == accountID {
            try validateInterestModes(booking: plan.interestBookingMode, occupancy: plan.interestCreditOccupancyMode)
            guard plan.interestCreditOccupancyMode == "upfront" else { continue }
            for term in plan.terms where !term.isPosted {
                guard term.interestMinor >= 0 else { throw LedgerInstallmentDomainError.invalid("待入账分期利息无效。") }
                let (next, overflow) = result.addingReportingOverflow(term.interestMinor)
                guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
                result = next
            }
        }
        return result
    }

    /// Computes GI display debt and credit reservations without creating or
    /// changing ledger entries. `asOf` is an exclusive cutoff, matching the
    /// Store's balance projection (`entry.date < cutoff`).
    public static func virtualDebtMinor(
        for plans: [LedgerInstallmentPlan],
        accountID: UUID,
        entries: [LedgerInstallmentEntrySnapshot],
        asOf cutoff: Date? = nil
    ) throws -> Int64 {
        if let cutoff, !cutoff.timeIntervalSinceReferenceDate.isFinite {
            throw LedgerInstallmentDomainError.invalid("分期欠款查询时间无效。")
        }
        let accountPlans = plans.filter { $0.creditAccountID == accountID }
        for plan in accountPlans where hasNonDefaultDebtSettings(plan) {
            guard plan.createdAt.timeIntervalSinceReferenceDate.isFinite else {
                throw LedgerInstallmentDomainError.invalid("分期计划创建时间无效。")
            }
        }
        let giPlans = accountPlans.filter { hasNonDefaultDebtSettings($0) }
            .filter { plan in cutoff.map { plan.createdAt < $0 } ?? true }
        guard !giPlans.isEmpty else { return 0 }
        guard Set(entries.map(\.id)).count == entries.count else {
            throw LedgerInstallmentDomainError.duplicateIdentifier("流水")
        }
        let entryByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        var result: Int64 = 0
        for plan in giPlans {
            guard plan.createdAt.timeIntervalSinceReferenceDate.isFinite else {
                throw LedgerInstallmentDomainError.invalid("分期计划创建时间无效。")
            }
            try validateDebtSettings(
                principalDebtMode: plan.principalDebtMode,
                interestDebtMode: plan.interestDebtMode,
                creditRestorationMinor: plan.creditRestorationMinor,
                principalMinor: plan.principalMinor,
                precisionDigits: effectivePrecisionDigits(for: plan),
                startTerm: effectiveStartTerm(for: plan),
                bookingMode: plan.interestBookingMode,
                occupancyMode: plan.interestCreditOccupancyMode
            )
            for term in plan.terms where term.isHistoricalBeforeStart != true {
                guard term.principalMinor > 0, term.interestMinor >= 0 else {
                    throw LedgerInstallmentDomainError.invalid("分期计划中的本金或利息金额无效。")
                }
                if effectivePrincipalDebtMode(for: plan) == .upfront {
                    let posted = try ownerComponentIsPosted(
                        entryID: term.postedPrincipalEntryID, plan: plan, term: term,
                        component: .principal, entriesByID: entryByID, asOf: cutoff
                    )
                    if !posted { result = try checkedAdd(result, term.principalMinor) }
                }
                if effectiveInterestDebtMode(for: plan) == .upfront {
                    let posted = try ownerComponentIsPosted(
                        entryID: term.postedInterestEntryID, plan: plan, term: term,
                        component: .interest, entriesByID: entryByID, asOf: cutoff
                    )
                    if !posted { result = try checkedAdd(result, term.interestMinor) }
                }
            }
        }
        return result
    }

    public static func debtProjection(
        for plans: [LedgerInstallmentPlan],
        accountID: UUID,
        entries: [LedgerInstallmentEntrySnapshot],
        asOf cutoff: Date? = nil
    ) throws -> LedgerInstallmentDebtProjection {
        if let cutoff, !cutoff.timeIntervalSinceReferenceDate.isFinite {
            throw LedgerInstallmentDomainError.invalid("分期欠款查询时间无效。")
        }
        guard Set(entries.map(\.id)).count == entries.count else {
            throw LedgerInstallmentDomainError.duplicateIdentifier("流水")
        }
        let entryByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let allAccountPlans = plans.filter { $0.creditAccountID == accountID }
        for plan in allAccountPlans where hasNonDefaultDebtSettings(plan) {
            guard plan.createdAt.timeIntervalSinceReferenceDate.isFinite else {
                throw LedgerInstallmentDomainError.invalid("分期计划创建时间无效。")
            }
        }
        let accountPlans = allAccountPlans.filter { plan in cutoff.map { plan.createdAt < $0 } ?? true }

        var virtualDebt: Int64 = 0
        var restorationDeduction: Int64 = 0
        for plan in accountPlans {
            if hasNonDefaultDebtSettings(plan) {
                try validateDebtSettings(
                    principalDebtMode: plan.principalDebtMode,
                    interestDebtMode: plan.interestDebtMode,
                    creditRestorationMinor: plan.creditRestorationMinor,
                    principalMinor: plan.principalMinor,
                    precisionDigits: effectivePrecisionDigits(for: plan),
                    startTerm: effectiveStartTerm(for: plan),
                    bookingMode: plan.interestBookingMode,
                    occupancyMode: plan.interestCreditOccupancyMode
                )
            }

            var planPendingPrincipal: Int64 = 0
            var planPostedPrincipal: Int64 = 0
            var planPendingInterest: Int64 = 0
            var planPostedInterest: Int64 = 0
            for term in plan.terms where term.isHistoricalBeforeStart != true {
                guard term.principalMinor > 0, term.interestMinor >= 0 else {
                    throw LedgerInstallmentDomainError.invalid("分期计划中的本金或利息金额无效。")
                }
                let principalPosted = try ownerComponentIsPosted(
                    entryID: term.postedPrincipalEntryID, plan: plan, term: term,
                    component: .principal, entriesByID: entryByID, asOf: cutoff
                )
                if principalPosted {
                    planPostedPrincipal = try checkedAdd(planPostedPrincipal, term.principalMinor)
                } else {
                    planPendingPrincipal = try checkedAdd(planPendingPrincipal, term.principalMinor)
                }

                let interestPosted = try ownerComponentIsPosted(
                    entryID: term.postedInterestEntryID, plan: plan, term: term,
                    component: .interest, entriesByID: entryByID, asOf: cutoff
                )
                if interestPosted {
                    planPostedInterest = try checkedAdd(planPostedInterest, term.interestMinor)
                } else {
                    planPendingInterest = try checkedAdd(planPendingInterest, term.interestMinor)
                }
                if hasNonDefaultDebtSettings(plan) {
                    if effectivePrincipalDebtMode(for: plan) == .upfront && !principalPosted {
                        virtualDebt = try checkedAdd(virtualDebt, term.principalMinor)
                    }
                    if effectiveInterestDebtMode(for: plan) == .upfront && !interestPosted {
                        virtualDebt = try checkedAdd(virtualDebt, term.interestMinor)
                    }
                }
            }

            if hasNonDefaultDebtSettings(plan) {
                guard try checkedAdd(planPendingPrincipal, planPostedPrincipal) == plan.principalMinor,
                      try checkedAdd(planPendingInterest, planPostedInterest) == plan.interestMinor else {
                    throw LedgerInstallmentDomainError.invalid("提前计欠计划分项金额与合同总额不一致。")
                }
            }
            let restoration = plan.creditRestorationMinor ?? 0
            if restoration > 0 {
                let remainingRestoration = planPostedPrincipal >= restoration
                    ? 0 : restoration - planPostedPrincipal
                restorationDeduction = try checkedAdd(
                    restorationDeduction,
                    min(planPendingPrincipal, remainingRestoration)
                )
            }
        }

        let pendingPrincipal = try pendingPrincipalMinor(
            for: accountID, in: accountPlans, entriesByID: entryByID, asOf: cutoff
        )
        let reservedPrincipal = try checkedSubtract(pendingPrincipal, restorationDeduction)
        let reservedInterest = try pendingOccupiedInterestMinor(
            for: accountID, in: accountPlans, entriesByID: entryByID, asOf: cutoff
        )
        return LedgerInstallmentDebtProjection(
            virtualDebtMinor: virtualDebt,
            reservedPrincipalMinor: reservedPrincipal,
            reservedInterestMinor: reservedInterest,
            remainingRestorationMinor: restorationDeduction
        )
    }

    private static func ownerComponentIsPosted(
        entryID: UUID?,
        plan: LedgerInstallmentPlan,
        term: LedgerInstallmentTerm,
        component: LedgerInstallmentEntryComponent,
        entriesByID: [UUID: LedgerInstallmentEntrySnapshot],
        asOf cutoff: Date?
    ) throws -> Bool {
        if let closedAt = term.closedWithoutPostingAt {
            guard entryID == nil,
                  closedAt.timeIntervalSinceReferenceDate.isFinite else {
                throw LedgerInstallmentDomainError.reference("直接完结期数不能同时关联流水，且完结时间必须有效。")
            }
            return cutoff.map { closedAt < $0 } ?? true
        }
        guard let entryID else { return false }
        guard let entry = entriesByID[entryID] else {
            throw LedgerInstallmentDomainError.reference("分期流水缺失，无法安全计算欠款或额度。")
        }
        guard entry.date.timeIntervalSinceReferenceDate.isFinite else {
            throw LedgerInstallmentDomainError.invalid("分期流水日期无效，无法安全计算欠款或额度。")
        }
        let expectedAmount = component == .principal ? term.principalMinor : term.interestMinor
        guard entry.installmentPlanID == plan.id,
              entry.installmentTermID == term.id,
              entry.installmentComponent == component,
              entry.amountMinor == expectedAmount,
              entry.accountID == plan.creditAccountID else {
            throw LedgerInstallmentDomainError.reference("分期流水归属与计划不一致，无法安全计算欠款或额度。")
        }
        return cutoff.map { entry.date < $0 } ?? true
    }

    private static func pendingPrincipalMinor(
        for accountID: UUID,
        in plans: [LedgerInstallmentPlan],
        entriesByID: [UUID: LedgerInstallmentEntrySnapshot],
        asOf cutoff: Date?
    ) throws -> Int64 {
        let accountPlans = plans.filter { $0.creditAccountID == accountID }
        if cutoff == nil {
            return try pendingPrincipalMinor(for: accountID, in: accountPlans)
        }
        let threeDecimalExists = accountPlans.contains { effectivePrecisionDigits(for: $0) == 3 }
        var legacyMinor: Int64 = 0
        var exactMilles: Int64 = 0
        for plan in accountPlans {
            let isThreeDecimal = effectivePrecisionDigits(for: plan) == 3
            if isThreeDecimal {
                _ = try exactSummary(for: plan)
                guard let total = plan.principalMilles,
                      total == (try checkedMultiply(plan.principalMinor, by: 10)) else {
                    throw LedgerInstallmentDomainError.invalid("3 位计划本金缺少有效厘值。")
                }
            }
            for term in plan.terms where term.isHistoricalBeforeStart != true {
                let posted = try ownerComponentIsPosted(
                    entryID: term.postedPrincipalEntryID, plan: plan, term: term,
                    component: .principal, entriesByID: entriesByID, asOf: cutoff
                )
                guard !posted else { continue }
                guard term.principalMinor > 0, term.interestMinor >= 0 else {
                    throw LedgerInstallmentDomainError.invalid("待入账分期本金或利息无效。")
                }
                if isThreeDecimal {
                    guard let milles = term.principalMilles,
                          try roundedMinor(fromMilles: milles) == term.principalMinor else {
                        throw LedgerInstallmentDomainError.invalid("待入账分期本金厘值或分值投影无效。")
                    }
                    exactMilles = try checkedAdd(exactMilles, milles)
                } else {
                    legacyMinor = try checkedAdd(legacyMinor, term.principalMinor)
                }
            }
        }
        if threeDecimalExists {
            return try checkedAdd(legacyMinor, roundedMinor(fromMilles: exactMilles))
        }
        return legacyMinor
    }

    private static func pendingOccupiedInterestMinor(
        for accountID: UUID,
        in plans: [LedgerInstallmentPlan],
        entriesByID: [UUID: LedgerInstallmentEntrySnapshot],
        asOf cutoff: Date?
    ) throws -> Int64 {
        guard cutoff != nil else { return try pendingOccupiedInterestMinor(for: accountID, in: plans) }
        var result: Int64 = 0
        for plan in plans where plan.creditAccountID == accountID && plan.interestCreditOccupancyMode == "upfront" {
            try validateInterestModes(booking: plan.interestBookingMode, occupancy: plan.interestCreditOccupancyMode)
            for term in plan.terms where term.isHistoricalBeforeStart != true {
                let posted = try ownerComponentIsPosted(
                    entryID: term.postedInterestEntryID, plan: plan, term: term,
                    component: .interest, entriesByID: entriesByID, asOf: cutoff
                )
                guard !posted else { continue }
                guard term.interestMinor >= 0 else { throw LedgerInstallmentDomainError.invalid("待入账分期利息无效。") }
                result = try checkedAdd(result, term.interestMinor)
            }
        }
        return result
    }

    /// Required reservation when creating a new, entirely pending plan.
    /// Callers should compare this with the account's currently available credit.
    public static func requiredCreditReservationMinor(for plan: LedgerInstallmentPlan) throws -> Int64 {
        try validateInterestModes(booking: plan.interestBookingMode, occupancy: plan.interestCreditOccupancyMode)
        guard plan.principalMinor > 0, plan.interestMinor >= 0 else {
            throw LedgerInstallmentDomainError.invalid("新分期计划的本金或利息金额无效。")
        }
        if hasNonDefaultDebtSettings(plan) {
            try validateDebtSettings(
                principalDebtMode: plan.principalDebtMode,
                interestDebtMode: plan.interestDebtMode,
                creditRestorationMinor: plan.creditRestorationMinor,
                principalMinor: plan.principalMinor,
                precisionDigits: effectivePrecisionDigits(for: plan),
                startTerm: effectiveStartTerm(for: plan),
                bookingMode: plan.interestBookingMode,
                occupancyMode: plan.interestCreditOccupancyMode
            )
            let restoration = plan.creditRestorationMinor ?? 0
            let principalReservation = try checkedSubtract(
                plan.principalMinor,
                min(plan.principalMinor, restoration)
            )
            let interestReservation = plan.interestCreditOccupancyMode == "upfront"
                ? plan.interestMinor : 0
            return try checkedAdd(principalReservation, interestReservation)
        }
        if effectiveStartTerm(for: plan) > 1 {
            try validateStartTermOptions(startTerm: effectiveStartTerm(for: plan),
                                         termCount: plan.terms.count,
                                         precisionDigits: effectivePrecisionDigits(for: plan),
                                         roundingMode: plan.roundingMode,
                                         bookingMode: plan.interestBookingMode,
                                         occupancyMode: plan.interestCreditOccupancyMode,
                                         interestMinor: plan.interestMinor,
                                         integerInterestRounding: plan.integerInterestRounding)
            var principal: Int64 = 0
            var interest: Int64 = 0
            for term in plan.terms where !term.isPosted {
                principal = try checkedAdd(principal, term.principalMinor)
                if plan.interestCreditOccupancyMode == "upfront" {
                    interest = try checkedAdd(interest, term.interestMinor)
                }
            }
            return try checkedAdd(principal, interest)
        }
        guard plan.interestCreditOccupancyMode == "upfront" else { return plan.principalMinor }
        let (reservation, overflow) = plan.principalMinor.addingReportingOverflow(plan.interestMinor)
        guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return reservation
    }

    static func pendingTotalMinor(for accountID: UUID, in plans: [LedgerInstallmentPlan]) throws -> Int64 {
        let principal = try pendingPrincipalMinor(for: accountID, in: plans)
        let interest = try pendingInterestMinor(for: accountID, in: plans)
        let (total, overflow) = principal.addingReportingOverflow(interest)
        guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return total
    }

    public static func availableCreditMinor(
        for account: LedgerInstallmentAccountSnapshot,
        plans: [LedgerInstallmentPlan]
    ) throws -> Int64 {
        guard !plans.contains(where: hasNonDefaultDebtSettings) else {
            throw LedgerInstallmentDomainError.invalid("此额度计算需要流水日期，请使用带流水快照的计算入口。")
        }
        guard account.kind == .credit, account.typeIdentifier == supportedCreditTypeIdentifier,
              account.currencyCode == "CNY" else {
            throw LedgerInstallmentDomainError.reference("额度只能按人民币普通信用卡计算。")
        }
        guard let limit = account.creditLimitMinor, limit >= 0 else {
            throw LedgerInstallmentDomainError.invalid("信用卡尚未设置有效额度。")
        }
        let (withBalance, balanceOverflow) = limit.addingReportingOverflow(account.balanceMinor)
        guard !balanceOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        let pending = try pendingPrincipalMinor(for: account.id, in: plans)
        let (available, pendingOverflow) = withBalance.subtractingReportingOverflow(pending)
        guard !pendingOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        let pendingInterest = try pendingOccupiedInterestMinor(for: account.id, in: plans)
        let (availableAfterInterest, interestOverflow) = available.subtractingReportingOverflow(pendingInterest)
        guard !interestOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return availableAfterInterest
    }

    /// Entry-aware overload for GI and as-of projections. The supplied account
    /// snapshot must contain only real ledger balance at the same cutoff.
    public static func availableCreditMinor(
        for account: LedgerInstallmentAccountSnapshot,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        asOf cutoff: Date? = nil
    ) throws -> Int64 {
        guard account.kind == .credit, account.typeIdentifier == supportedCreditTypeIdentifier,
              account.currencyCode == "CNY" else {
            throw LedgerInstallmentDomainError.reference("额度只能按人民币普通信用卡计算。")
        }
        guard let limit = account.creditLimitMinor, limit >= 0 else {
            throw LedgerInstallmentDomainError.invalid("信用卡尚未设置有效额度。")
        }
        let projection = try debtProjection(for: plans, accountID: account.id, entries: entries, asOf: cutoff)
        let (withBalance, balanceOverflow) = limit.addingReportingOverflow(account.balanceMinor)
        guard !balanceOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        let (afterPrincipal, principalOverflow) = withBalance.subtractingReportingOverflow(projection.reservedPrincipalMinor)
        guard !principalOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        let (available, interestOverflow) = afterPrincipal.subtractingReportingOverflow(projection.reservedInterestMinor)
        guard !interestOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return available
    }

    static func postTerms(
        planID: UUID,
        capturedTermIDs: [UUID],
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        now: Date,
        calendar: Calendar
    ) throws -> LedgerInstallmentPostingResult {
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard !capturedTermIDs.isEmpty, capturedTermIDs.count <= maximumTermCount,
              Set(capturedTermIDs).count == capturedTermIDs.count,
              let planIndex = plans.firstIndex(where: { $0.id == planID }) else {
            throw LedgerInstallmentDomainError.staleTerms
        }
        var updatedPlans = plans
        var updatedEntries = entries
        let plan = updatedPlans[planIndex]
        let requestedIndices = capturedTermIDs.compactMap { id in plan.terms.firstIndex(where: { $0.id == id }) }
        guard requestedIndices.count == capturedTermIDs.count else { throw LedgerInstallmentDomainError.staleTerms }
        let expectedIndexOrder = requestedIndices.sorted()
        guard expectedIndexOrder == requestedIndices,
              zip(requestedIndices, requestedIndices.dropFirst()).allSatisfy({ $1 == $0 + 1 }) else {
            throw LedgerInstallmentDomainError.staleTerms
        }
        let requestedTerms = requestedIndices.map { plan.terms[$0] }
        // A historical prefix contributes to progress but has no owned entry.
        // Never treat it as an idempotent posting request.
        guard !requestedTerms.contains(where: { $0.isHistoricalBeforeStart == true }) else {
            throw LedgerInstallmentDomainError.staleTerms
        }
        guard !requestedTerms.contains(where: { $0.closedWithoutPostingAt != nil }) else {
            throw LedgerInstallmentDomainError.staleTerms
        }
        let allAlreadyPosted = requestedTerms.allSatisfy(\.isPosted)
        if allAlreadyPosted {
            return LedgerInstallmentPostingResult(plans: plans, entries: entries,
                                                 newEntries: [], wasIdempotentNoOp: true)
        }
        guard requestedTerms.allSatisfy({ $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil }) else {
            throw LedgerInstallmentDomainError.staleTerms
        }
        guard let firstPending = plan.terms.firstIndex(where: { !$0.isPosted }),
              requestedIndices.first == firstPending else {
            throw LedgerInstallmentDomainError.staleTerms
        }
        guard let account = uniqueByID(accounts, id: plan.creditAccountID),
              !account.isArchived, !account.isHidden, account.selectableForRecords,
              let category = uniqueByID(categories, id: plan.categoryID), !category.isArchived else {
            throw LedgerInstallmentDomainError.reference("分期账户或分类当前不可用于入账。")
        }

        var created: [LedgerInstallmentEntrySnapshot] = []
        created.reserveCapacity(requestedIndices.count * 2)
        let ownerNote = storedOwnerNote(for: plan)
        for index in requestedIndices {
            let term = updatedPlans[planIndex].terms[index]
            let principalEntry = LedgerInstallmentEntrySnapshot(
                bookID: plan.bookID, kind: .expense, amountMinor: term.principalMinor,
                accountID: plan.creditAccountID, categoryID: plan.categoryID,
                installmentPlanID: plan.id, installmentTermID: term.id, installmentComponent: .principal,
                currencyCode: "CNY", note: ownerNote, date: now,
                isReimbursable: plan.isReimbursable == true,
                tagIDs: plan.tagIDs ?? [],
                excludeFromIncomeExpense: plan.excludeFromIncomeExpense == true,
                excludeFromBudget: plan.excludeFromBudget == true
            )
            guard !updatedEntries.contains(where: { $0.id == principalEntry.id }) else {
                throw LedgerInstallmentDomainError.duplicateIdentifier("流水")
            }
            updatedEntries.append(principalEntry)
            updatedPlans[planIndex].terms[index].postedPrincipalEntryID = principalEntry.id
            created.append(principalEntry)

            if term.interestMinor > 0 {
                let interestEntry = LedgerInstallmentEntrySnapshot(
                    bookID: plan.bookID, kind: .expense, amountMinor: term.interestMinor,
                    accountID: plan.creditAccountID, categoryID: nil,
                    installmentPlanID: plan.id, installmentTermID: term.id, installmentComponent: .interest,
                    currencyCode: "CNY", note: ownerNote, date: now,
                    isReimbursable: false, tagIDs: [],
                    excludeFromIncomeExpense: plan.excludeFromIncomeExpense == true,
                    excludeFromBudget: plan.excludeFromBudget == true
                )
                guard !updatedEntries.contains(where: { $0.id == interestEntry.id }) else {
                    throw LedgerInstallmentDomainError.duplicateIdentifier("流水")
                }
                updatedEntries.append(interestEntry)
                updatedPlans[planIndex].terms[index].postedInterestEntryID = interestEntry.id
                created.append(interestEntry)
            }
        }
        try validateGraph(plans: updatedPlans, entries: updatedEntries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return LedgerInstallmentPostingResult(plans: updatedPlans, entries: updatedEntries,
                                             newEntries: created, wasIdempotentNoOp: false)
    }

    /// Marks every currently pending period as complete without creating owner
    /// entries. This narrow source-backed path is intentionally unavailable to
    /// plans with interest, actual entries, historical periods, non-default GI
    /// debt settings, or non-default precision/start/booking/occupancy rules.
    static func closePendingTerms(
        planID: UUID,
        capturedTermIDs: [UUID],
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        now: Date,
        calendar: Calendar
    ) throws -> LedgerInstallmentPlanLifecycleResult {
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard now.timeIntervalSinceReferenceDate.isFinite,
              let planIndex = plans.firstIndex(where: { $0.id == planID }) else {
            throw LedgerInstallmentDomainError.staleTerms
        }
        let plan = plans[planIndex]
        let pendingIDs = plan.terms.filter { !$0.isPosted }.map(\.id)
        guard plan.archivedAt == nil,
              !pendingIDs.isEmpty,
              capturedTermIDs == pendingIDs,
              Set(capturedTermIDs).count == capturedTermIDs.count,
              plan.createdAt.timeIntervalSinceReferenceDate.isFinite,
              now >= plan.createdAt,
              plan.terms.allSatisfy({ $0.isHistoricalBeforeStart != true && $0.closedWithoutPostingAt == nil }),
              effectivePrecisionDigits(for: plan) == 2,
              effectiveStartTerm(for: plan) == 1,
              plan.interestBookingMode == "period",
              plan.interestCreditOccupancyMode == "period",
              !hasNonDefaultDebtSettings(plan) else {
            throw LedgerInstallmentDomainError.invalid("直接完结仅支持 2 位、首期开始、按期入账/占额且无 GI 设置的计划。")
        }

        var pendingPrefixReached = false
        for term in plan.terms {
            if term.hasActualOwnerEntries {
                guard !pendingPrefixReached else { throw LedgerInstallmentDomainError.staleTerms }
            } else {
                guard term.postedPrincipalEntryID == nil && term.postedInterestEntryID == nil else {
                    throw LedgerInstallmentDomainError.staleTerms
                }
                pendingPrefixReached = true
            }
        }

        var updatedPlans = plans
        let pendingSet = Set(pendingIDs)
        for index in updatedPlans[planIndex].terms.indices
            where pendingSet.contains(updatedPlans[planIndex].terms[index].id) {
            updatedPlans[planIndex].terms[index].closedWithoutPostingAt = now
        }
        try validateGraph(plans: updatedPlans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return LedgerInstallmentPlanLifecycleResult(plans: updatedPlans, entries: entries,
                                                    closedTermIDs: pendingIDs)
    }

    /// Archives any fully completed valid plan. This metadata-only operation
    /// leaves actual entries, historical markers, and close markers untouched.
    static func archivePlan(
        planID: UUID,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        now: Date,
        calendar: Calendar
    ) throws -> LedgerInstallmentPlanLifecycleResult {
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard now.timeIntervalSinceReferenceDate.isFinite,
              let planIndex = plans.firstIndex(where: { $0.id == planID }) else {
            throw LedgerInstallmentDomainError.reference("找不到分期计划。")
        }
        guard plans[planIndex].archivedAt == nil,
              !plans[planIndex].terms.isEmpty,
              plans[planIndex].terms.allSatisfy(\.isPosted),
              now >= plans[planIndex].createdAt else {
            throw LedgerInstallmentDomainError.invalid("只有已完成且尚未归档的计划可以归档。")
        }
        var updatedPlans = plans
        updatedPlans[planIndex].archivedAt = now
        try validateGraph(plans: updatedPlans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return LedgerInstallmentPlanLifecycleResult(plans: updatedPlans, entries: entries, closedTermIDs: [])
    }

    /// Removes only the archive marker. Completed status remains derived from
    /// the original term markers and is never reset to pending.
    static func unarchivePlan(
        planID: UUID,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        calendar: Calendar
    ) throws -> LedgerInstallmentPlanLifecycleResult {
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard let planIndex = plans.firstIndex(where: { $0.id == planID }) else {
            throw LedgerInstallmentDomainError.reference("找不到分期计划。")
        }
        guard plans[planIndex].archivedAt != nil,
              !plans[planIndex].terms.isEmpty,
              plans[planIndex].terms.allSatisfy(\.isPosted) else {
            throw LedgerInstallmentDomainError.invalid("只有已完成且已归档的计划可以取消归档。")
        }
        var updatedPlans = plans
        updatedPlans[planIndex].archivedAt = nil
        try validateGraph(plans: updatedPlans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return LedgerInstallmentPlanLifecycleResult(plans: updatedPlans, entries: entries, closedTermIDs: [])
    }

    /// Deletes an archived completed plan while retaining its existing real
    /// expense rows. The only entry changes are removal of owner IDs and a
    /// minimal nonfinancial display context; no replacement rows are created.
    static func deleteArchivedPlanKeepingBills(
        planID: UUID,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        calendar: Calendar
    ) throws -> LedgerInstallmentPlanLifecycleResult {
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard let plan = plans.first(where: { $0.id == planID }) else {
            throw LedgerInstallmentDomainError.reference("找不到分期计划。")
        }
        guard plan.archivedAt != nil, !plan.terms.isEmpty, plan.terms.allSatisfy(\.isPosted) else {
            throw LedgerInstallmentDomainError.invalid("仅已归档且完成的分期计划可以保留账单后删除。")
        }

        let termByID = Dictionary(uniqueKeysWithValues: plan.terms.map { ($0.id, $0) })
        let ownerIDs = Set(plan.terms.flatMap {
            [$0.postedPrincipalEntryID, $0.postedInterestEntryID].compactMap { $0 }
        })
        var updatedEntries = entries
        var detachedIDs = Set<UUID>()
        for index in updatedEntries.indices where updatedEntries[index].installmentPlanID == planID {
            let entry = updatedEntries[index]
            guard let termID = entry.installmentTermID,
                  let component = entry.installmentComponent,
                  let term = termByID[termID], ownerIDs.contains(entry.id),
                  (component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID) == entry.id else {
                throw LedgerInstallmentDomainError.reference("归档计划账单的所属期数或账单类型不匹配。")
            }
            updatedEntries[index].retainedInstallmentContext = LedgerInstallmentRetainedContext(
                planName: plan.name, sequence: term.sequence, termCount: plan.terms.count, component: component
            )
            updatedEntries[index].installmentPlanID = nil
            updatedEntries[index].installmentTermID = nil
            updatedEntries[index].installmentComponent = nil
            detachedIDs.insert(entry.id)
        }
        guard detachedIDs == ownerIDs else {
            throw LedgerInstallmentDomainError.reference("归档计划存在缺失的账单流水。")
        }
        let updatedPlans = plans.filter { $0.id != planID }
        try validateGraph(plans: updatedPlans, entries: updatedEntries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return LedgerInstallmentPlanLifecycleResult(plans: updatedPlans, entries: updatedEntries,
                                                    closedTermIDs: [], detachedEntryIDs: detachedIDs)
    }

    static func deletePlan(
        planID: UUID,
        plans: [LedgerInstallmentPlan],
        entries: [LedgerInstallmentEntrySnapshot],
        bookIDs: Set<UUID>,
        accounts: [LedgerInstallmentAccountSnapshot],
        categories: [LedgerInstallmentCategorySnapshot],
        calendar: Calendar
    ) throws -> LedgerInstallmentDeleteResult {
        try validateGraph(plans: plans, entries: entries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        guard let plan = plans.first(where: { $0.id == planID }) else {
            throw LedgerInstallmentDomainError.reference("找不到分期计划。")
        }
        let ownedIDs = Set(plan.terms.flatMap { [$0.postedPrincipalEntryID, $0.postedInterestEntryID].compactMap { $0 } })
        let updatedPlans = plans.filter { $0.id != planID }
        let updatedEntries = entries.filter { !ownedIDs.contains($0.id) }
        try validateGraph(plans: updatedPlans, entries: updatedEntries, bookIDs: bookIDs,
                          accounts: accounts, categories: categories, calendar: calendar)
        return LedgerInstallmentDeleteResult(plans: updatedPlans, entries: updatedEntries,
                                             deletedEntryIDs: ownedIDs)
    }

    private static func validateOwnedEntry(
        _ entry: LedgerInstallmentEntrySnapshot,
        term: LedgerInstallmentTerm,
        plan: LedgerInstallmentPlan,
        component: LedgerInstallmentEntryComponent
    ) throws {
        let expectedAmount = component == .principal ? term.principalMinor : term.interestMinor
        let expectedCategoryID = component == .principal ? plan.categoryID : nil
        let metadataIsValid: Bool
        if component == .principal {
            // Principal rows are ordinary editable expenses. The Source
            // permits changing reimbursement and exclusion metadata after
            // posting, so those fields must not weaken financial ownership.
            metadataIsValid = Set(entry.tagIDs).count == entry.tagIDs.count
        } else {
            // The Source interest detail exposes the two exclusion switches,
            // but no reimbursement or tag rows. Its raw hidden values remain
            // unknown; the local equivalent keeps those fields off/empty.
            metadataIsValid = !entry.isReimbursable && entry.tagIDs.isEmpty
        }
        guard entry.bookID == plan.bookID,
              entry.kind == .expense,
              expectedAmount > 0,
              entry.amountMinor == expectedAmount,
              entry.accountID == plan.creditAccountID,
              entry.categoryID == expectedCategoryID,
              entry.installmentPlanID == plan.id,
              entry.installmentTermID == term.id,
              entry.installmentComponent == component,
              entry.currencyCode == "CNY",
              entry.note == storedOwnerNote(for: plan),
              metadataIsValid,
              entry.sourceExpenseID == nil,
              entry.claimSourceIDs.isEmpty,
              entry.reimbursementAdjustmentReceiptID == nil,
              entry.attachmentPaths.isEmpty,
              !entry.hasLocation,
              entry.feeMinor == 0,
              entry.discountMinor == 0,
              !entry.isSplitPayment else {
            throw LedgerInstallmentDomainError.reference("计划期数关联的本金或分期利息流水不匹配。")
        }
    }

    private static func validateInterestModes(booking: String, occupancy: String) throws {
        guard supportedInterestBookingModes.contains(booking),
              supportedInterestCreditOccupancyModes.contains(occupancy) else {
            throw LedgerInstallmentDomainError.invalid("分期计划包含不支持的利息入账或额度占用方式。")
        }
    }

    private static func validatePrecisionOptions(
        precisionDigits: Int,
        integerInterestRounding: Bool?,
        roundingMode: String,
        bookingMode: String,
        occupancyMode: String
    ) throws {
        guard (0...3).contains(precisionDigits) else {
            throw LedgerInstallmentDomainError.invalid("分期精度只能为 0、1、2 或 3 位。")
        }
        guard precisionDigits == 2 || (
            roundingMode == supportedRoundingMode
                && bookingMode == supportedInterestBookingMode
                && occupancyMode == supportedInterestCreditOccupancyMode
        ) else {
            throw LedgerInstallmentDomainError.invalid("当前低精度或 3 位精度仅支持已验证的默认舍入、按期计息和按期占额。")
        }
        if precisionDigits == 3, integerInterestRounding != nil {
            throw LedgerInstallmentDomainError.invalid("3 位精度不支持整数利息舍入选项。")
        }
        if precisionDigits == 0, integerInterestRounding == false {
            // Source-confirmed: principal remains integer-yuan while interest
            // uses cents. For precision 1 or 2 this flag is preserved but inert.
        }
    }

    private static func checkedAdd(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return sum
    }

    private static func checkedSubtract(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let (difference, overflow) = lhs.subtractingReportingOverflow(rhs)
        guard !overflow, difference >= 0 else {
            throw LedgerInstallmentDomainError.arithmeticOverflow
        }
        return difference
    }

    private static func checkedMultiply(_ value: Int64, by multiplier: Int64) throws -> Int64 {
        guard value >= 0, multiplier >= 0 else {
            throw LedgerInstallmentDomainError.invalid("分期厘值必须为非负整数。")
        }
        let (product, overflow) = value.multipliedReportingOverflow(by: multiplier)
        guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return product
    }

    private static func validateDraftMilles(_ draft: LedgerInstallmentPlanDraft) throws {
        if draft.precisionDigits == 3 {
            let principal = try checkedMultiply(draft.principalMinor, by: 10)
            let interest = try checkedMultiply(draft.interestMinor, by: 10)
            guard draft.principalMilles.map({ $0 == principal }) ?? true,
                  draft.interestMilles.map({ $0 == interest }) ?? true else {
                throw LedgerInstallmentDomainError.invalid("3 位分期厘值与合同金额不一致。")
            }
        } else if draft.principalMilles != nil || draft.interestMilles != nil {
            throw LedgerInstallmentDomainError.invalid("只有 3 位分期可以提供厘值字段。")
        }
    }

    private static func validateStartTermOptions(
        startTerm: Int,
        termCount: Int,
        precisionDigits: Int,
        roundingMode: String,
        bookingMode: String,
        occupancyMode: String,
        interestMinor: Int64,
        integerInterestRounding: Bool?
    ) throws {
        guard (1...maximumTermCount).contains(termCount), (1...termCount).contains(startTerm) else {
            throw LedgerInstallmentDomainError.invalid("开始生成期数必须在第 1 期至最后一期之间。")
        }
        guard startTerm == 1 || (
            precisionDigits == 2
                && roundingMode == supportedRoundingMode
                && bookingMode == supportedInterestBookingMode
                && occupancyMode == supportedInterestCreditOccupancyMode
                && integerInterestRounding == nil
                && interestMinor >= 0
        ) else {
            throw LedgerInstallmentDomainError.invalid("从第 2 期开始目前仅支持默认 2 位精度、默认舍入、按期入账和按期占额。")
        }
    }

    private static func componentAllocations(
        totalMinor: Int64,
        termCount: Int,
        requirePositive: Bool,
        policy: LedgerInstallmentRoundingPolicy,
        precisionDigits: Int
    ) throws -> ComponentAllocations {
        guard precisionDigits == 3 else {
            return ComponentAllocations(
                minor: try allocations(totalMinor: totalMinor, termCount: termCount,
                                       requirePositive: requirePositive, policy: policy,
                                       precisionDigits: precisionDigits),
                milles: nil
            )
        }
        let totalMilles = try checkedMultiply(totalMinor, by: 10)
        let exact = try allocations(totalMinor: totalMilles, termCount: termCount,
                                    requirePositive: requirePositive, policy: policy,
                                    precisionDigits: 3)
        let projected = try exact.map { try roundedMinor(fromMilles: $0) }
        guard !requirePositive || projected.allSatisfy({ $0 > 0 }) else {
            throw LedgerInstallmentDomainError.invalid("厘级本金投影到分后必须在每一期都大于 0；当前金额或期数不受支持。")
        }
        return ComponentAllocations(minor: projected, milles: exact)
    }

    private static func interestComponentAllocations(
        totalMinor: Int64,
        termCount: Int,
        policy: LedgerInstallmentRoundingPolicy,
        bookingMode: String,
        precisionDigits: Int,
        integerInterestRounding: Bool?
    ) throws -> ComponentAllocations {
        if precisionDigits == 3 {
            guard bookingMode == "period" else {
                throw LedgerInstallmentDomainError.invalid("3 位利息仅支持按期入账。")
            }
            return try componentAllocations(totalMinor: totalMinor, termCount: termCount,
                                            requirePositive: false, policy: policy,
                                            precisionDigits: 3)
        }
        return ComponentAllocations(
            minor: try interestAllocations(totalMinor: totalMinor, termCount: termCount,
                                           policy: policy, bookingMode: bookingMode,
                                           precisionDigits: precisionDigits,
                                           integerInterestRounding: integerInterestRounding),
            milles: nil
        )
    }

    private static func interestAllocations(
        totalMinor: Int64,
        termCount: Int,
        policy: LedgerInstallmentRoundingPolicy,
        bookingMode: String,
        precisionDigits: Int,
        integerInterestRounding: Bool?
    ) throws -> [Int64] {
        guard supportedInterestBookingModes.contains(bookingMode) else {
            throw LedgerInstallmentDomainError.invalid("分期计划包含不支持的利息入账方式。")
        }
        guard bookingMode == "period" else {
            guard totalMinor >= 0, (1...maximumTermCount).contains(termCount) else {
                throw LedgerInstallmentDomainError.invalid("分期总利息或期数无效。")
            }
            var result = Array(repeating: Int64(0), count: termCount)
            result[0] = totalMinor
            var sum: Int64 = 0
            for value in result {
                let (next, overflow) = sum.addingReportingOverflow(value)
                guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
                sum = next
            }
            guard sum == totalMinor else { throw LedgerInstallmentDomainError.arithmeticOverflow }
            return result
        }
        let interestPrecision = precisionDigits == 0
            ? (integerInterestRounding == false ? 2 : 0)
            : precisionDigits
        return try allocations(totalMinor: totalMinor, termCount: termCount, requirePositive: false,
                               policy: policy, precisionDigits: interestPrecision)
    }

    private static func sameCalendarDateTime(_ lhs: Date, _ rhs: Date, calendar: Calendar) -> Bool {
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let left = calendar.dateComponents(fields, from: lhs)
        let right = calendar.dateComponents(fields, from: rhs)
        return left.year == right.year && left.month == right.month && left.day == right.day
            && left.hour == right.hour && left.minute == right.minute && left.second == right.second
    }

    /// Allocates integer minor units according to a persisted policy. Rounding
    /// is applied to the average term amount; the exact residual is assigned to
    /// the configured edge. No floating-point arithmetic is used.
    private static func allocations(
        totalMinor: Int64,
        termCount: Int,
        requirePositive: Bool,
        policy: LedgerInstallmentRoundingPolicy,
        precisionDigits: Int = 2
    ) throws -> [Int64] {
        guard totalMinor >= 0, (1...maximumTermCount).contains(termCount) else {
            throw LedgerInstallmentDomainError.invalid("分期总额或期数无效。")
        }
        if totalMinor == 0 {
            guard !requirePositive else { throw LedgerInstallmentDomainError.invalid("本金必须大于 0。") }
            return Array(repeating: 0, count: termCount)
        }
        let quantum: Int64
        switch precisionDigits {
        case 0: quantum = 100
        case 1: quantum = 10
        case 2, 3: quantum = 1
        default:
            throw LedgerInstallmentDomainError.invalid("分期精度必须为 0、1、2 或 3 位。")
        }
        let (unitDenominator, denominatorOverflow) = Int64(termCount).multipliedReportingOverflow(by: quantum)
        guard !denominatorOverflow, unitDenominator > 0 else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        let quotientUnits = totalMinor / unitDenominator
        let remainder = totalMinor % unitDenominator
        let roundedUnits: Int64
        let mustRoundUp: Bool
        switch policy.averageRule {
        case .halfUp:
            mustRoundUp = remainder >= (unitDenominator + 1) / 2
        case .ceil:
            mustRoundUp = remainder > 0
        case .floor:
            mustRoundUp = false
        }
        if mustRoundUp {
            let (rounded, overflow) = quotientUnits.addingReportingOverflow(1)
            guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
            roundedUnits = rounded
        } else {
            roundedUnits = quotientUnits
        }
        let (roundedAverage, averageOverflow) = roundedUnits.multipliedReportingOverflow(by: quantum)
        guard !averageOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        let (remainingTermsTotal, multiplyOverflow) = roundedAverage.multipliedReportingOverflow(by: Int64(termCount - 1))
        guard !multiplyOverflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        let (edgeTerm, subtractOverflow) = totalMinor.subtractingReportingOverflow(remainingTermsTotal)
        guard !subtractOverflow, edgeTerm >= 0, !requirePositive || edgeTerm > 0,
              roundedAverage >= 0, !requirePositive || roundedAverage > 0 else {
            let edgeName = policy.remainderDestination == .first ? "首期" : "末期"
            throw LedgerInstallmentDomainError.invalid("按\(edgeName)吸收舍入差额会产生负数或零本金期数。")
        }
        var values = Array(repeating: roundedAverage, count: termCount)
        switch policy.remainderDestination {
        case .first: values[0] = edgeTerm
        case .last: values[termCount - 1] = edgeTerm
        }
        var sum: Int64 = 0
        for value in values {
            let (next, overflow) = sum.addingReportingOverflow(value)
            guard !overflow else { throw LedgerInstallmentDomainError.arithmeticOverflow }
            sum = next
        }
        guard sum == totalMinor else { throw LedgerInstallmentDomainError.arithmeticOverflow }
        return values
    }

    /// Generates each month from the original anchor month, clamping only the
    /// day to that target month. This lets Jan 31 become Feb 28 then Mar 31.
    private static func monthlySchedule(anchor: Date, termCount: Int, calendar: Calendar) throws -> [Date] {
        guard (1...maximumTermCount).contains(termCount),
              let anchorMonth = calendar.dateInterval(of: .month, for: anchor) else {
            throw LedgerInstallmentDomainError.invalid("无法生成有效的按月分期日期。")
        }
        let anchorFields = calendar.dateComponents([.day, .hour, .minute, .second, .nanosecond], from: anchor)
        guard let anchorDay = anchorFields.day,
              let anchorHour = anchorFields.hour,
              let anchorMinute = anchorFields.minute,
              let anchorSecond = anchorFields.second else {
            throw LedgerInstallmentDomainError.invalid("无法读取首期计划日期。")
        }
        var result: [Date] = []
        result.reserveCapacity(termCount)
        for offset in 0..<termCount {
            guard let targetMonth = calendar.date(byAdding: .month, value: offset, to: anchorMonth.start),
                  let days = calendar.range(of: .day, in: .month, for: targetMonth),
                  let targetYear = calendar.dateComponents([.year], from: targetMonth).year,
                  let targetMonthNumber = calendar.dateComponents([.month], from: targetMonth).month else {
                throw LedgerInstallmentDomainError.invalid("无法生成第 \(offset + 1) 期计划日期。")
            }
            var target = DateComponents()
            target.calendar = calendar
            target.timeZone = calendar.timeZone
            target.year = targetYear
            target.month = targetMonthNumber
            target.day = min(anchorDay, days.count)
            target.hour = anchorHour
            target.minute = anchorMinute
            target.second = anchorSecond
            target.nanosecond = anchorFields.nanosecond
            guard let date = calendar.date(from: target),
                  let resolvedDay = calendar.dateComponents([.day], from: date).day,
                  resolvedDay == target.day,
                  sameTime(date, anchor, calendar: calendar) else {
                throw LedgerInstallmentDomainError.invalid("按月顺延遇到无效的本地日期或夏令时刻。")
            }
            result.append(date)
        }
        return result
    }

    private static func sameTime(_ lhs: Date, _ rhs: Date, calendar: Calendar) -> Bool {
        let fields: Set<Calendar.Component> = [.hour, .minute, .second]
        let left = calendar.dateComponents(fields, from: lhs)
        let right = calendar.dateComponents(fields, from: rhs)
        return left.hour == right.hour && left.minute == right.minute && left.second == right.second
    }

    private static func requireUnique(_ ids: [UUID], label: String) throws {
        guard Set(ids).count == ids.count else {
            throw LedgerInstallmentDomainError.duplicateIdentifier(label)
        }
    }

    private static func uniqueByID<Value>(_ values: [Value], id: UUID, idPath: KeyPath<Value, UUID>) -> Value? {
        let matches = values.filter { $0[keyPath: idPath] == id }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func uniqueByID(_ accounts: [LedgerInstallmentAccountSnapshot], id: UUID) -> LedgerInstallmentAccountSnapshot? {
        uniqueByID(accounts, id: id, idPath: \.id)
    }

    private static func uniqueByID(_ categories: [LedgerInstallmentCategorySnapshot], id: UUID) -> LedgerInstallmentCategorySnapshot? {
        uniqueByID(categories, id: id, idPath: \.id)
    }
}
