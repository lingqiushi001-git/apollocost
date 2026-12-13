import Foundation

extension LedgerRecurringTransfer {
    public static func postingMinor(_ nominal: Int64, foreign: LedgerRecurringForeignAmount?) -> Int64? {
        guard let foreign, nominal != 0 else { return nominal }
        guard let amount = LedgerCurrency.convert(nominal, rate: foreign.exchangeRate), amount > 0 else { return nil }
        return amount
    }
}

extension LedgerRecurringPlan {
    public func postingAmounts(at executionRate: String?) -> LedgerRecurringPostingAmounts? {
        let foreign = foreignAmount?.usingRate(executionRate)
        guard let principal = LedgerRecurringTransfer.postingMinor(foreign?.originalMinor ?? amountMinor, foreign: foreign),
              let fee = LedgerRecurringTransfer.postingMinor(transfer?.feeMinor ?? 0, foreign: foreign),
              let discount = LedgerRecurringTransfer.postingMinor(transfer?.discountMinor ?? 0, foreign: foreign) else { return nil }
        return LedgerRecurringPostingAmounts(principal: principal, fee: fee, discount: discount)
    }
}

extension LedgerRecurringContext {
    public init(
        activeBookID: UUID,
        bookIDs: Set<UUID>,
        accounts: [LedgerRecurringAccountSnapshot],
        categories: [LedgerRecurringCategorySnapshot],
        tags: [LedgerRecurringTagSnapshot] = []
    ) {
        self.init(activeBookID: activeBookID, bookIDs: bookIDs, accounts: accounts, categories: categories,
                  tags: tags, validateCurrency: LedgerRecurringLedger.validateCurrency)
    }
}

extension LedgerRecurringEntryKind {
    public var ledgerEntryKind: EntryKind {
        switch self {
        case .expense: return .expense
        case .income: return .income
        case .transfer: return .transfer
        }
    }
}

public enum LedgerRecurringPersistenceAction: Equatable {
    case preserve
    case create(UUID)
    case update(UUID, destinationBookID: UUID? = nil)
    case pause(UUID)
    case post(planID: UUID, occurrenceID: UUID)
    case delete(UUID)
    case deleteBook(UUID)
}

/// Adapts persisted ledger objects to the isolated recurring domain and guards
/// every persistence transition. Ordinary saves may preserve plans, but only a
/// named recurring action may change them or their owned-entry markers.
public enum LedgerRecurringLedger {
    public static func plans(in document: LedgerDocument) -> [LedgerRecurringPlan] {
        document.recurringPlans ?? []
    }

    public static func requiredSchemaVersion(for plan: LedgerRecurringPlan) -> Int {
        if plan.kind == .transfer && plan.foreignAmount != nil { return LedgerRecurringDomain.foreignTransferSchemaVersion }
        if plan.transfer?.hasExternalEndpoint == true { return LedgerRecurringDomain.externalTransferSchemaVersion }
        if plan.kind == .transfer || plan.transfer != nil { return LedgerRecurringDomain.transferSchemaVersion }
        if plan.foreignAmount != nil { return LedgerRecurringDomain.foreignAmountSchemaVersion }
        if plan.kind == .income { return LedgerRecurringDomain.incomeSchemaVersion }
        if plan.isReimbursable != nil || plan.excludeFromIncomeExpense != nil ||
            plan.excludeFromBudget != nil || plan.tagIDs != nil {
            return LedgerRecurringDomain.metadataSchemaVersion
        }
        return plan.rule != nil || plan.isUnlimited != nil ? 15 : 14
    }

    public static func context(in document: LedgerDocument, activeBookID: UUID? = nil) -> LedgerRecurringContext {
        let availableBooks = document.books.filter { !$0.isArchived }
        let supportedBooks = availableBooks.filter { $0.currencyCode == LedgerRecurringDomain.supportedCurrencyCode }
        let selectedBookID = activeBookID ?? supportedBooks.first?.id ?? availableBooks.first?.id ?? document.books.first?.id ?? UUID()
        let accounts = document.accounts.compactMap { account -> LedgerRecurringAccountSnapshot? in
            guard let bookID = account.bookID else { return nil }
            let kind: LedgerRecurringAccountKind
            switch account.kind {
            case .cash: kind = .cash
            case .bank: kind = .bank
            case .credit: kind = .creditCard
            case .loan: kind = .loan
            default: kind = account.displayType.title == "其他资产" ? .otherAsset : .other
            }
            return LedgerRecurringAccountSnapshot(
                id: account.id,
                bookID: bookID,
                kind: kind,
                currencyCode: account.currencyCode,
                isSharedAcrossBooks: account.sharedAcrossBooks == true,
                isAvailableForRecords: !account.isArchived && !account.isHidden && account.selectableForRecords != false
            )
        }
        let categories = document.categories.map { category in
            let kind: LedgerRecurringCategoryKind
            if category.parentID == nil && category.isOrdinaryEntryCategory {
                switch category.kind {
                case .expense: kind = .expense
                case .income: kind = .income
                default: kind = .other
                }
            } else {
                kind = .other
            }
            return LedgerRecurringCategorySnapshot(
                id: category.id,
                bookID: category.bookID,
                kind: kind,
                isArchived: category.isArchived
            )
        }
        let tags = document.tags.map { tag in
            LedgerRecurringTagSnapshot(
                id: tag.id,
                bookID: tag.bookID,
                isArchived: tag.isArchived == true,
                sharedAcrossBooks: tag.sharedAcrossBooks == true
            )
        }
        return LedgerRecurringContext(
            activeBookID: selectedBookID,
            bookIDs: Set(supportedBooks.map(\.id)),
            accounts: accounts,
            categories: categories,
            tags: tags
        )
    }

    fileprivate static func validateCurrency(_ plan: LedgerRecurringPlan) throws {
        for occurrence in plan.occurrences {
            if let rate = occurrence.executionExchangeRate {
                guard let foreign = plan.foreignAmount,
                      LedgerCurrency.isValidCustomRate(rate, for: foreign.currencyCode),
                      let amount = LedgerCurrency.convert(foreign.originalMinor, rate: rate), amount > 0 else {
                    throw LedgerRecurringDomainError.invalid("周期执行汇率或入账金额无效。")
                }
            }
        }
        guard let transfer = plan.transfer else { return }
        guard LedgerRecurringTransfer.postingMinor(transfer.feeMinor, foreign: plan.foreignAmount) != nil,
              LedgerRecurringTransfer.postingMinor(transfer.discountMinor, foreign: plan.foreignAmount) != nil else {
            throw LedgerRecurringDomainError.invalid("手续费或优惠折算后超出可保存范围。")
        }
    }

    public static func validate(_ document: LedgerDocument) throws {
        let planValues = plans(in: document)
        let hasMarkers = document.entries.contains(where: \.isRecurringOwned)
        let hasPlans = !planValues.isEmpty
        let hasRecurringField = document.recurringPlans != nil
        guard document.schemaVersion >= 14 || (!hasPlans && !hasMarkers && !hasRecurringField) else {
            throw invalid("周期数据需要账本版本 14 或更高版本。")
        }
        guard planValues.allSatisfy({ document.schemaVersion >= requiredSchemaVersion(for: $0) }) else {
            if document.schemaVersion < LedgerRecurringDomain.foreignTransferSchemaVersion &&
                planValues.contains(where: { $0.kind == .transfer && $0.foreignAmount != nil }) {
                throw invalid("外币周期转账需要账本版本 35 或更高版本。")
            }
            if document.schemaVersion < LedgerRecurringDomain.externalTransferSchemaVersion &&
                planValues.contains(where: { $0.transfer?.hasExternalEndpoint == true }) {
                throw invalid("带外部账户的周期转账需要账本版本 34 或更高版本。")
            }
            if document.schemaVersion < LedgerRecurringDomain.transferSchemaVersion &&
                planValues.contains(where: { $0.kind == .transfer || $0.transfer != nil }) {
                throw invalid("周期转账需要账本版本 33 或更高版本。")
            }
            if document.schemaVersion < LedgerRecurringDomain.foreignAmountSchemaVersion && planValues.contains(where: { $0.foreignAmount != nil }) {
                throw invalid("外币周期计划需要账本版本 32 或更高版本。")
            }
            if document.schemaVersion < LedgerRecurringDomain.incomeSchemaVersion && planValues.contains(where: { $0.kind == .income }) {
                throw invalid("周期收入需要账本版本 31 或更高版本。")
            }
            let needsMetadata = planValues.contains { requiredSchemaVersion(for: $0) >= LedgerRecurringDomain.metadataSchemaVersion }
            throw invalid(needsMetadata
                ? "周期标签或账单属性需要账本版本 26 或更高版本。"
                : "周期重复规则或不限次数设置需要账本版本 15 或更高版本。")
        }
        if !hasPlans && !hasMarkers { return }
        for plan in planValues {
            guard let foreign = plan.foreignAmount else { continue }
            guard foreign.currencyCode != LedgerRecurringDomain.supportedCurrencyCode,
                  LedgerCurrency.codes.contains(foreign.currencyCode), foreign.originalMinor > 0,
                  LedgerCurrency.convert(foreign.originalMinor, rate: foreign.exchangeRate) == plan.amountMinor else {
                throw invalid("周期计划的原币金额、汇率与人民币金额不一致。")
            }
            if let account = document.accounts.first(where: { $0.id == plan.accountID }),
               account.currencyCode != LedgerRecurringDomain.supportedCurrencyCode {
                guard plan.isReimbursable != true else {
                    throw invalid("外币账户的周期支出暂不支持报销。")
                }
                guard let rate = account.assetValuationRate, LedgerCurrency.convert(0, rate: rate) == 0 else {
                    throw invalid("外币账户缺少有效的资产估值汇率。")
                }
            }
        }

        let entryByID = Dictionary(document.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let planByID = Dictionary(planValues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in document.entries where entry.isRecurringOwned {
            guard let planID = entry.recurringPlanID,
                  let occurrenceID = entry.recurringOccurrenceID,
                  let plan = planByID[planID],
                  let occurrence = plan.occurrences.first(where: { $0.id == occurrenceID }),
                  occurrence.entryID == entry.id else {
                throw invalid("周期流水的计划或执行记录反向引用不完整。")
            }
            try validateOwnedEntry(entry, plan: plan, occurrence: occurrence)
        }
        for plan in planValues {
            for occurrence in plan.occurrences {
                guard let entry = entryByID[occurrence.entryID],
                      entry.recurringPlanID == plan.id,
                      entry.recurringOccurrenceID == occurrence.id else {
                    throw invalid("周期计划的执行记录缺少对应流水。")
                }
                try validateOwnedEntry(entry, plan: plan, occurrence: occurrence)
            }
        }
        do {
            try LedgerRecurringDomain.validateGraph(planValues, context: context(in: document))
        } catch {
            throw invalid(error.localizedDescription)
        }
    }

    public static func validationMessage(_ document: LedgerDocument) -> String? {
        do { try validate(document); return nil }
        catch { return error.localizedDescription }
    }

    public static func validateTransition(
        from previous: LedgerDocument,
        to candidate: LedgerDocument,
        action: LedgerRecurringPersistenceAction
    ) throws {
        try validate(previous)
        try validate(candidate)

        let oldPlans = plans(in: previous)
        let newPlans = plans(in: candidate)
        let oldByID = Dictionary(oldPlans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newByID = Dictionary(newPlans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldEntries = Dictionary(previous.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newEntries = Dictionary(candidate.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        switch action {
        case .preserve:
            guard previous.recurringPlans == candidate.recurringPlans else {
                throw invalid("普通账本操作不能新增、修改或删除周期计划。")
            }
            try requireOwnedEntriesUnchanged(previous: oldEntries, candidate: newEntries)

        case .create(let id):
            guard let created = newByID[id],
                  candidate.schemaVersion == max(previous.schemaVersion, requiredSchemaVersion(for: created)),
                  sameNonRecurringContent(previous, candidate),
                  oldByID[id] == nil, created.occurrences.isEmpty,
                  newPlans.count == oldPlans.count + 1,
                  oldPlans.allSatisfy({ newByID[$0.id] == $0 }),
                  previous.entries == candidate.entries else {
                throw invalid("新建周期操作只能新增一个尚未执行的计划，不能同时改写流水。")
            }

        case .update(let id, let destinationBookID):
            guard let old = oldByID[id], let new = newByID[id], old.occurrences.isEmpty,
                  new.bookID == (destinationBookID ?? old.bookID),
                  candidate.schemaVersion == max(previous.schemaVersion, requiredSchemaVersion(for: new)),
                  sameNonRecurringContent(previous, candidate),
                  oldPlans.count == newPlans.count,
                  newPlans.allSatisfy({ plan in plan.id == id || oldByID[plan.id] == plan }),
                  previous.entries == candidate.entries else {
                throw invalid("编辑周期操作不能改动其他计划或普通流水。")
            }
            var expected = old
            expected.name = new.name
            expected.kind = new.kind
            expected.bookID = new.bookID
            expected.amountMinor = new.amountMinor
            expected.accountID = new.accountID
            expected.categoryID = new.categoryID
            expected.note = new.note
            expected.startAt = new.startAt
            expected.endDate = new.endDate
            expected.intervalDays = new.intervalDays
            expected.totalOccurrences = new.totalOccurrences
            expected.rule = new.rule
            expected.isUnlimited = new.isUnlimited
            expected.isReimbursable = new.isReimbursable
            expected.excludeFromIncomeExpense = new.excludeFromIncomeExpense
            expected.excludeFromBudget = new.excludeFromBudget
            expected.tagIDs = new.tagIDs
            expected.foreignAmount = new.foreignAmount
            expected.transfer = new.transfer
            expected.nextDueAt = new.nextDueAt
            if hasSemanticChanges(from: old, to: new) {
                if new.nextDueAt != nil {
                    guard new.pendingOccurrenceID != nil,
                          new.pendingOccurrenceID != old.pendingOccurrenceID else {
                        throw invalid("周期内容或重复规则变更后必须使旧确认令牌失效。")
                    }
                }
            } else {
                guard new.pendingOccurrenceID == old.pendingOccurrenceID else {
                    throw invalid("周期内容未变化时不能替换待确认令牌。")
                }
            }
            expected.pendingOccurrenceID = new.pendingOccurrenceID
            expected.updatedAt = new.updatedAt
            guard expected == new else {
                throw invalid("周期编辑不能改动计划身份、创建时间、暂停状态或执行历史。")
            }

        case .pause(let id):
            guard candidate.schemaVersion == previous.schemaVersion,
                  sameNonRecurringContent(previous, candidate),
                  let old = oldByID[id], let new = newByID[id],
                  oldPlans.count == newPlans.count,
                  newPlans.allSatisfy({ plan in plan.id == id || oldByID[plan.id] == plan }),
                  previous.entries == candidate.entries else {
                throw invalid("暂停/继续操作不能改动其他计划或流水。")
            }
            var expected = old
            expected.isPaused = new.isPaused
            expected.updatedAt = new.updatedAt
            guard expected == new else { throw invalid("暂停/继续操作不能重写周期日期、金额或次数。") }

        case .post(let planID, let occurrenceID):
            guard candidate.schemaVersion == previous.schemaVersion,
                  sameNonRecurringContent(previous, candidate),
                  let oldPlan = oldByID[planID] else { throw invalid("待执行的周期计划不存在，或周期操作同时改动了其他账本资料。") }
            let addedEntryIDs = Set(newEntries.keys).subtracting(oldEntries.keys)
            let removedEntryIDs = Set(oldEntries.keys).subtracting(newEntries.keys)
            guard addedEntryIDs.count == 1, removedEntryIDs.isEmpty,
                  let newEntryID = addedEntryIDs.first,
                  let addedEntry = newEntries[newEntryID],
                  addedEntry.recurringPlanID == planID,
                  addedEntry.recurringOccurrenceID == occurrenceID,
                  candidate.entries == previous.entries + [addedEntry] else {
                throw invalid("手动执行周期必须只新增一笔对应的周期流水。")
            }
            let result: LedgerRecurringPostResult
            do {
                guard let candidatePlan = newByID[planID] else { throw invalid("周期执行后找不到计划状态。") }
                result = try LedgerRecurringDomain.postNext(
                    planID: planID,
                    capturedOccurrenceID: occurrenceID,
                    plans: oldPlans,
                    context: context(in: previous, activeBookID: oldPlan.bookID),
                    now: addedEntry.date,
                    executionExchangeRate: candidatePlan.occurrences.last?.executionExchangeRate,
                    generatedEntryID: addedEntry.id,
                    nextPendingOccurrenceID: candidatePlan.pendingOccurrenceID ?? UUID()
                )
            } catch { throw invalid(error.localizedDescription) }
            guard !result.wasIdempotentNoOp,
                  result.plans == newPlans,
                  let occurrence = result.occurrence,
                  occurrence.entryID == newEntryID else {
                throw invalid("手动执行周期与捕获的待执行记录不匹配。")
            }

        case .delete(let id):
            guard candidate.schemaVersion == previous.schemaVersion,
                  sameNonRecurringContent(previous, candidate),
                  let removed = oldByID[id], newByID[id] == nil,
                  newPlans.count == oldPlans.count - 1,
                  oldPlans.allSatisfy({ $0.id == id || newByID[$0.id] == $0 }) else {
                throw invalid("删除周期操作只能移除指定计划。")
            }
            let expectedEntries = previous.entries.map { entry in
                guard entry.recurringPlanID == removed.id else { return entry }
                var detached = entry
                detached.recurringPlanID = nil
                detached.recurringOccurrenceID = nil
                return detached
            }
            guard expectedEntries == candidate.entries else {
                throw invalid("删除周期只能解除该计划的流水标记并保留历史流水。")
            }

        case .deleteBook(let bookID):
            let removed = oldPlans.filter { $0.bookID == bookID }
            let removedIDs = Set(removed.map(\.id))
            guard candidate.schemaVersion == previous.schemaVersion,
                  sameElements(candidate.books, previous.books.filter { $0.id != bookID }),
                  sameElements(candidate.accounts, previous.accounts.filter { $0.bookID != bookID }),
                  sameElements(candidate.categories, previous.categories.filter { $0.bookID != bookID }),
                  sameElements(candidate.tags, previous.tags.filter { $0.bookID != bookID }),
                  sameOptionalElements(candidate.assetGroups, previous.assetGroups),
                  sameOptionalElements(candidate.installmentPlans, previous.installmentPlans.map { $0.filter { $0.bookID != bookID } }),
                  sameElements(candidate.entries, previous.entries.filter { $0.bookID != bookID }),
                  sameOptionalElements(candidate.recurringPlans, previous.recurringPlans.map { $0.filter { $0.bookID != bookID } }),
                  previous.books.contains(where: { $0.id == bookID }),
                  newPlans.count == oldPlans.count - removed.count,
                  oldPlans.allSatisfy({ removedIDs.contains($0.id) || newByID[$0.id] == $0 }) else {
                throw invalid("删除账本只能同时删除该账本拥有的周期计划。")
            }
        }
    }

    private static func hasSemanticChanges(from old: LedgerRecurringPlan, to new: LedgerRecurringPlan) -> Bool {
        old.name != new.name || old.kind != new.kind || old.bookID != new.bookID || old.amountMinor != new.amountMinor ||
            old.accountID != new.accountID || old.categoryID != new.categoryID || old.note != new.note ||
            old.startAt != new.startAt || old.endDate != new.endDate ||
            old.effectiveRule != new.effectiveRule || old.executionLimit != new.executionLimit ||
            old.timeZoneIdentifier != new.timeZoneIdentifier ||
            old.isReimbursable != new.isReimbursable ||
            old.excludeFromIncomeExpense != new.excludeFromIncomeExpense ||
            old.excludeFromBudget != new.excludeFromBudget || old.tagIDs != new.tagIDs ||
            old.foreignAmount != new.foreignAmount || old.transfer != new.transfer
    }

    private static func sameNonRecurringContent(_ lhs: LedgerDocument, _ rhs: LedgerDocument) -> Bool {
        lhs.books == rhs.books && lhs.accounts == rhs.accounts &&
            lhs.categories == rhs.categories && lhs.tags == rhs.tags &&
            lhs.assetGroups == rhs.assetGroups && lhs.installmentPlans == rhs.installmentPlans &&
            (lhs.screenshotImportReceipts ?? []) == (rhs.screenshotImportReceipts ?? []) &&
            (lhs.importHistory ?? []) == (rhs.importHistory ?? [])
    }

    private static func sameOptionalElements<T: Identifiable & Equatable>(
        _ lhs: [T]?, _ rhs: [T]?
    ) -> Bool where T.ID == UUID {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (left?, right?): return sameElements(left, right)
        default: return false
        }
    }

    private static func sameElements<T: Identifiable & Equatable>(
        _ lhs: [T], _ rhs: [T]
    ) -> Bool where T.ID == UUID {
        guard lhs.count == rhs.count else { return false }
        let right = Dictionary(rhs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(lhs.map(\.id)).count == lhs.count && Set(rhs.map(\.id)).count == rhs.count &&
            lhs.allSatisfy { right[$0.id] == $0 }
    }

    private static func validateOwnedEntry(
        _ entry: LedgerEntry,
        plan: LedgerRecurringPlan,
        occurrence: LedgerRecurringOccurrence
    ) throws {
        let reimbursable = plan.isReimbursable == true
        let foreign = plan.foreignAmount?.usingRate(occurrence.executionExchangeRate)
        let principal = LedgerRecurringTransfer.postingMinor(foreign?.originalMinor ?? plan.amountMinor, foreign: foreign)
        let transfer = plan.transfer
        let matches = entry.id == occurrence.entryID &&
            entry.recurringPlanID == plan.id && entry.recurringOccurrenceID == occurrence.id &&
            entry.bookID == plan.bookID && entry.kind == plan.kind.ledgerEntryKind && entry.amountMinor == principal &&
            entry.accountID == plan.accountID && entry.fromAccountID == transfer?.fromAccountID && entry.toAccountID == transfer?.toAccountID &&
            entry.categoryID == plan.categoryID && entry.currencyCode == (foreign?.currencyCode ?? LedgerRecurringDomain.supportedCurrencyCode) &&
            (transfer == nil || entry.category == EntryKind.transfer.defaultCategory) &&
            entry.note == plan.note && entry.date == occurrence.postedAt &&
            entry.createdAt == occurrence.postedAt && entry.updatedAt == occurrence.postedAt &&
            entry.feeMinor == LedgerRecurringTransfer.postingMinor(transfer?.feeMinor ?? 0, foreign: foreign) && entry.feeAccountID == transfer?.feeAccountID &&
            entry.discountMinor == LedgerRecurringTransfer.postingMinor(transfer?.discountMinor ?? 0, foreign: foreign) && entry.discountAccountID == transfer?.discountAccountID &&
            entry.originalAmountMinor == foreign?.originalMinor &&
            entry.originalDiscountMinor == (foreign != nil && entry.discountMinor > 0 ? transfer?.discountMinor : nil) &&
            entry.originalFeeMinor == (foreign != nil && entry.feeMinor > 0 ? transfer?.feeMinor : nil) &&
            entry.exchangeRate == foreign?.exchangeRate && entry.foreignTransfer == nil && entry.installmentPlanID == nil &&
            entry.installmentTermID == nil && entry.installmentComponent == nil &&
            entry.tagIDs == (plan.tagIDs ?? []) && !entry.isSplitGroupMember && entry.attachmentPaths.isEmpty && entry.location == nil &&
            entry.isReimbursable == reimbursable && entry.reimbursementStatus == (reimbursable ? .pending : .none) && entry.reimbursementAmountMinor == 0 &&
            entry.relatedLoanAccountID == nil && entry.reimbursementBatchID == nil && entry.reimbursementAllocations == nil &&
            entry.reimbursementSettled == nil && entry.reimbursementAdjustmentReceiptID == nil &&
            entry.refundIncomeExcluded == nil && entry.sourceExpenseID == nil && entry.claimSourceIDs.isEmpty &&
            entry.excludeFromIncomeExpense == (plan.excludeFromIncomeExpense == true) &&
            entry.excludeFromBudget == (plan.excludeFromBudget == true)
        guard matches else { throw invalid("周期生成流水不符合其计划或包含未支持的关联字段。") }
    }

    private static func requireOwnedEntriesUnchanged(
        previous: [UUID: LedgerEntry],
        candidate: [UUID: LedgerEntry]
    ) throws {
        for (id, entry) in previous where entry.isRecurringOwned {
            guard candidate[id] == entry else { throw invalid("周期生成流水只能由周期计划管理，不能单独编辑或删除。") }
        }
    }

    private static func invalid(_ message: String) -> NSError {
        NSError(domain: "ApolloCost.Recurring", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
