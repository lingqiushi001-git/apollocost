import Foundation

extension LedgerInstallmentDomainError: LocalizedError {
    public var errorDescription: String? { description }
}

/// Adapts persisted ledger models to the isolated installment domain rules.
/// This is the single graph-validation boundary used by load, save, backup,
/// restore, and Store transactions.
public enum LedgerInstallmentLedger {
    public static func requiredSchemaVersion(for plan: LedgerInstallmentPlan) -> Int {
        if plan.noteIsExplicitlyEmpty == true { return 25 }
        if LedgerInstallmentDomain.hasGLMetadata(plan) { return 24 }
        if plan.archivedAt != nil || plan.terms.contains(where: { $0.closedWithoutPostingAt != nil }) { return 23 }
        if plan.principalDebtMode != nil || plan.interestDebtMode != nil
            || plan.creditRestorationMinor != nil { return 22 }
        if plan.startTerm != nil || plan.terms.contains(where: { $0.isHistoricalBeforeStart != nil }) { return 21 }
        if plan.precisionDigits == 3 || plan.principalMilles != nil || plan.interestMilles != nil
            || plan.terms.contains(where: { $0.principalMilles != nil || $0.interestMilles != nil }) { return 20 }
        if plan.precisionDigits != nil || plan.integerInterestRounding != nil { return 19 }
        if plan.interestBookingMode != "period" || plan.interestCreditOccupancyMode != "period" {
            return 17
        }
        return plan.roundingMode == "half-up-2dp-remainder-first" ? 13 : 16
    }

    /// Returns the minimum document version for persisted installment data.
    /// Ordinary metadata on an owner row is already part of LedgerEntry, but
    /// schema 23 readers reject non-default metadata while the row is still
    /// linked to a live plan. A detached retained-context row remains readable
    /// at schema 23 and must not force the newer version.
    public static func requiredSchemaVersion(for document: LedgerDocument) -> Int {
        let planVersion = plans(in: document).map(requiredSchemaVersion(for:)).max() ?? 1
        let hasRetainedContext = document.entries.contains { $0.retainedInstallmentContext != nil }
        let hasNonDefaultLiveOwnerMetadata = document.entries.contains { entry in
            entry.installmentPlanID != nil
                && (entry.isReimbursable || entry.excludeFromIncomeExpense || entry.excludeFromBudget
                    || !entry.tagIDs.isEmpty)
        }
        return max(planVersion, max(hasRetainedContext ? 23 : 1,
                                    hasNonDefaultLiveOwnerMetadata ? 24 : 1))
    }

    public static func plans(in document: LedgerDocument) -> [LedgerInstallmentPlan] {
        document.installmentPlans ?? []
    }

    public static func entrySnapshots(in document: LedgerDocument) -> [LedgerInstallmentEntrySnapshot] {
        document.entries.map { entry in
            let kind: LedgerInstallmentEntryKind
            switch entry.kind {
            case .expense: kind = .expense
            case .income: kind = .income
            case .transfer: kind = .transfer
            case .refund: kind = .refund
            case .balanceAdjustment: kind = .balanceAdjustment
            }
            return LedgerInstallmentEntrySnapshot(
                id: entry.id,
                bookID: entry.bookID ?? UUID(),
                kind: kind,
                amountMinor: entry.amountMinor,
                accountID: entry.accountID,
                categoryID: entry.categoryID,
                installmentPlanID: entry.installmentPlanID,
                installmentTermID: entry.installmentTermID,
                installmentComponent: entry.installmentComponent,
                retainedInstallmentContext: entry.retainedInstallmentContext,
                currencyCode: entry.currencyCode,
                note: entry.note,
                date: entry.date,
                sourceExpenseID: entry.sourceExpenseID,
                claimSourceIDs: Set(entry.claimSourceIDs),
                reimbursementAdjustmentReceiptID: entry.reimbursementAdjustmentReceiptID,
                attachmentPaths: entry.attachmentPaths,
                hasLocation: entry.location != nil,
                isReimbursable: entry.isReimbursable,
                tagIDs: entry.tagIDs,
                feeMinor: entry.feeMinor,
                discountMinor: entry.discountMinor,
                isSplitPayment: !entry.splitLines.isEmpty,
                excludeFromIncomeExpense: entry.excludeFromIncomeExpense,
                excludeFromBudget: entry.excludeFromBudget
            )
        }
    }

    public static func accountSnapshots(
        in document: LedgerDocument,
        balances: [UUID: Int64] = [:]
    ) -> [LedgerInstallmentAccountSnapshot] {
        document.accounts.compactMap { account in
            guard let bookID = account.bookID else { return nil }
            let kind: LedgerInstallmentAccountKind
            switch account.kind {
            case .credit: kind = .credit
            case .loan: kind = .loan
            default: kind = .other
            }
            return LedgerInstallmentAccountSnapshot(
                id: account.id,
                bookID: bookID,
                isSharedAcrossBooks: account.sharedAcrossBooks == true,
                kind: kind,
                typeIdentifier: account.displayType.title,
                currencyCode: account.currencyCode,
                creditLimitMinor: account.creditLimitMinor,
                balanceMinor: balances[account.id] ?? 0,
                isArchived: account.isArchived,
                isHidden: account.isHidden,
                selectableForRecords: account.selectableForRecords != false
            )
        }
    }

    public static func categorySnapshots(in document: LedgerDocument) -> [LedgerInstallmentCategorySnapshot] {
        document.categories.map { category in
            LedgerInstallmentCategorySnapshot(
                isOrdinaryEntryCategory: category.isOrdinaryEntryCategory,
                id: category.id,
                bookID: category.bookID,
                kind: category.kind == .expense ? .expense : (category.kind == .income ? .income : .other),
                isArchived: category.isArchived
            )
        }
    }

    public static func validate(_ document: LedgerDocument, calendar: Calendar = .current) throws {
        let plans = plans(in: document)
        let hasEntryMarkers = document.entries.contains {
            $0.installmentPlanID != nil || $0.installmentTermID != nil || $0.installmentComponent != nil
                || $0.retainedInstallmentContext != nil
        }
        guard document.schemaVersion >= 23 || !document.entries.contains(where: { $0.retainedInstallmentContext != nil }) else {
            throw invalid("保留的分期账单说明需要账本版本 23 或更高版本。")
        }
        guard document.schemaVersion >= 13 || (document.installmentPlans == nil && !hasEntryMarkers) else {
            throw invalid("分期数据需要账本版本 13 或更高版本。")
        }
        let requiredDocumentVersion = requiredSchemaVersion(for: document)
        guard document.schemaVersion >= requiredDocumentVersion else {
            throw invalid("当前分期流水元数据需要账本版本 \(requiredDocumentVersion) 或更高版本。")
        }
        if plans.isEmpty && !hasEntryMarkers {
            return
        }
        let accountByID = Dictionary(document.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categoryByID = Dictionary(document.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tagByID = Dictionary(document.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for plan in plans {
            let requiredVersion = requiredSchemaVersion(for: plan)
            guard document.schemaVersion >= requiredVersion else {
                throw invalid("此分期规则需要账本版本 \(requiredVersion) 或更高版本。")
            }
            guard let account = accountByID[plan.creditAccountID],
                  !account.isArchived, !account.isHidden, account.selectableForRecords != false,
                  account.sharedAcrossBooks != true, account.currencyCode == "CNY",
                  account.kind == .credit, account.displayType.title == "信用卡",
                  account.creditLimitMinor.map({ $0 >= 0 }) == true else {
                throw invalid("分期计划的信用卡已归档、隐藏、停用或不再符合人民币普通信用卡条件。")
            }
            guard let category = categoryByID[plan.categoryID], !category.isArchived else {
                throw invalid("分期计划使用的支出分类已归档或不存在。")
            }
            let planTagIDs = plan.tagIDs ?? []
            guard Set(planTagIDs).count == planTagIDs.count,
                  planTagIDs.allSatisfy({ tagByID[$0]?.isAvailable(in: plan.bookID) == true }) else {
                throw invalid("分期计划引用的标签不存在或不属于该账本。")
            }
        }
        for entry in document.entries where entry.installmentPlanID != nil {
            let entryBookID = entry.bookID ?? UUID()
            guard Set(entry.tagIDs).count == entry.tagIDs.count,
                  entry.tagIDs.allSatisfy({ tagByID[$0]?.isAvailable(in: entryBookID) == true }) else {
                throw invalid("分期流水引用的标签不存在或不属于该账本。")
            }
        }
        do {
            try LedgerInstallmentDomain.validateGraph(
                plans: plans,
                entries: entrySnapshots(in: document),
                bookIDs: Set(document.books.map(\.id)),
                accounts: accountSnapshots(in: document),
                categories: categorySnapshots(in: document),
                calendar: calendar
            )
        } catch {
            throw invalid(error.localizedDescription)
        }
    }

    public static func validationMessage(_ document: LedgerDocument, calendar: Calendar = .current) -> String? {
        do { try validate(document, calendar: calendar); return nil }
        catch { return error.localizedDescription }
    }

    static func validateTransition(
        from previous: LedgerDocument,
        to candidate: LedgerDocument,
        allowPlanRemoval: Bool,
        allowingUnpostedSettingsUpdate settingsUpdatePlanID: UUID? = nil,
        allowingLifecycleAction lifecycleAction: LedgerInstallmentPlanLifecycleAction? = nil
    ) throws {
        try validate(previous)
        try validate(candidate)
        try validateNewOwnerMetadata(from: previous, to: candidate)
        let oldPlans = Dictionary(uniqueKeysWithValues: plans(in: previous).map { ($0.id, $0) })
        let newPlans = Dictionary(uniqueKeysWithValues: plans(in: candidate).map { ($0.id, $0) })
        let removedIDs = Set(oldPlans.keys).subtracting(newPlans.keys)
        let keepingBillsDeleteID: UUID? = {
            guard let lifecycleAction, case .deleteKeepingBills(let id) = lifecycleAction else { return nil }
            return id
        }()
        guard removedIDs.isEmpty || allowPlanRemoval
                || keepingBillsDeleteID.map({ removedIDs == [$0] }) == true else {
            throw invalid("分期计划只能通过计划删除或账本删除操作移除。")
        }
        if let lifecycleAction {
            let targetID = lifecycleAction.planID
            let expectedPlanIDs = Set(oldPlans.keys).subtracting(keepingBillsDeleteID.map { [$0] } ?? [])
            let expectedOrder = plans(in: previous).map(\.id).filter { $0 != keepingBillsDeleteID }
            guard settingsUpdatePlanID == nil,
                  Set(newPlans.keys) == expectedPlanIDs,
                  plans(in: candidate).map(\.id) == expectedOrder,
                  previous.books == candidate.books,
                  previous.accounts == candidate.accounts,
                  previous.categories == candidate.categories,
                  previous.tags == candidate.tags,
                  previous.assetGroups == candidate.assetGroups,
                  previous.recurringPlans == candidate.recurringPlans,
                  let oldTarget = oldPlans[targetID] else {
                throw invalid("分期计划状态变更必须只影响指定计划，且不得改动账本流水。")
            }
            if case .deleteKeepingBills = lifecycleAction {
                guard oldTarget.archivedAt != nil,
                      oldTarget.terms.allSatisfy(\.isPosted),
                      candidate.schemaVersion == previous.schemaVersion,
                      let expectedEntries = entriesByDetachingInstallmentMarkers(from: previous.entries,
                                                                                  planID: targetID,
                                                                                  plan: oldTarget),
                      candidate.entries == expectedEntries else {
                    throw invalid("保留账单删除只能移除已归档计划并解除其流水关联，其他流水字段必须保持不变。")
                }
            } else {
                guard removedIDs.isEmpty,
                      previous.entries == candidate.entries,
                      let newTarget = newPlans[targetID],
                      allowsLifecycleChange(from: oldTarget, to: newTarget, action: lifecycleAction),
                      candidate.schemaVersion == max(previous.schemaVersion, requiredSchemaVersion(for: newTarget)) else {
                    throw invalid("分期计划状态变更必须只影响指定计划，且不得改动账本流水。")
                }
            }
            for (id, oldPlan) in oldPlans where id != targetID {
                guard newPlans[id] == oldPlan else {
                    throw invalid("分期计划状态变更不能改动其他计划。")
                }
            }
            return
        }
        if !removedIDs.isEmpty {
            let removedPlanOwnerIDs = Set(previous.entries.compactMap { entry in
                entry.installmentPlanID.map(removedIDs.contains) == true ? entry.id : nil
            })
            guard !candidate.entries.contains(where: { removedPlanOwnerIDs.contains($0.id) }) else {
                throw invalid("保留已删除计划的账单必须通过明确的保留账单操作解除关联。")
            }
        }
        if let settingsUpdatePlanID {
            guard removedIDs.isEmpty,
                  Set(oldPlans.keys) == Set(newPlans.keys),
                  plans(in: previous).map(\.id) == plans(in: candidate).map(\.id),
                  previous.books == candidate.books,
                  previous.accounts == candidate.accounts,
                  previous.categories == candidate.categories,
                  previous.tags == candidate.tags,
                  previous.entries == candidate.entries,
                  previous.assetGroups == candidate.assetGroups,
                  previous.recurringPlans == candidate.recurringPlans,
                  let oldPlan = oldPlans[settingsUpdatePlanID],
                  let newPlan = newPlans[settingsUpdatePlanID],
                  isAllowedUnpostedSettingsChange(from: oldPlan, to: newPlan),
                  candidate.schemaVersion == max(
                    previous.schemaVersion,
                    requiredSchemaVersion(for: newPlan)
                  ) else {
                throw invalid("未入账分期设置变更只能更新指定计划的允许选项，其他账本数据必须保持不变。")
            }
            for (id, oldPlan) in oldPlans where id != settingsUpdatePlanID {
                guard newPlans[id] == oldPlan else {
                    throw invalid("分期设置变更不能改动其他计划。")
                }
            }
        }
        let oldAccounts = Dictionary(previous.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newAccounts = Dictionary(candidate.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldCategories = Dictionary(previous.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newCategories = Dictionary(candidate.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newBooks = Dictionary(candidate.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for (id, oldPlan) in oldPlans where !removedIDs.contains(id) {
            guard let newPlan = newPlans[id],
                  (id == settingsUpdatePlanID || unchangedPlan(oldPlan, newPlan)) else {
                throw invalid("现有分期计划的账本、账户、分类或规则字段不能被其他操作改写。")
            }
            if id != settingsUpdatePlanID {
                for (oldTerm, newTerm) in zip(oldPlan.terms, newPlan.terms) {
                    guard oldTerm.id == newTerm.id, oldTerm.sequence == newTerm.sequence,
                          oldTerm.plannedAt == newTerm.plannedAt,
                          oldTerm.principalMinor == newTerm.principalMinor,
                          oldTerm.interestMinor == newTerm.interestMinor,
                          oldTerm.principalMilles == newTerm.principalMilles,
                          oldTerm.interestMilles == newTerm.interestMilles,
                          oldTerm.isHistoricalBeforeStart == newTerm.isHistoricalBeforeStart,
                          oldTerm.closedWithoutPostingAt == newTerm.closedWithoutPostingAt,
                          (oldTerm.postedPrincipalEntryID == nil || oldTerm.postedPrincipalEntryID == newTerm.postedPrincipalEntryID),
                          (oldTerm.postedInterestEntryID == nil || oldTerm.postedInterestEntryID == newTerm.postedInterestEntryID) else {
                        throw invalid("已入账期数不能重写，待入账期数只能按计划生成流水。")
                    }
                }
            }
            guard let oldAccount = oldAccounts[oldPlan.creditAccountID],
                  let newAccount = newAccounts[oldPlan.creditAccountID],
                  oldAccount.bookID == newAccount.bookID,
                  oldAccount.kind == newAccount.kind,
                  oldAccount.typeIdentifier == newAccount.typeIdentifier,
                  oldAccount.currencyCode == newAccount.currencyCode,
                  oldAccount.creditLimitMinor == newAccount.creditLimitMinor,
                  oldAccount.sharedAcrossBooks == newAccount.sharedAcrossBooks,
                  oldAccount.isArchived == newAccount.isArchived,
                  oldAccount.isHidden == newAccount.isHidden,
                  oldAccount.selectableForRecords == newAccount.selectableForRecords,
                  oldAccount.openingBalanceMinor == newAccount.openingBalanceMinor,
                  oldAccount.openingBalanceDate == newAccount.openingBalanceDate,
                  oldAccount.openingCurrencyCode == newAccount.openingCurrencyCode,
                  oldAccount.assetValuationRate == newAccount.assetValuationRate else {
                throw invalid("分期计划引用的账户不能更改归属、类型、币种、额度、共享或可用状态。")
            }
            guard let oldCategory = oldCategories[oldPlan.categoryID],
                  let newCategory = newCategories[oldPlan.categoryID],
                  oldCategory.bookID == newCategory.bookID,
                  oldCategory.kind == newCategory.kind,
                  oldCategory.isArchived == newCategory.isArchived,
                  newCategory.isArchived == false else {
                throw invalid("分期计划引用的分类不能删除或归档。")
            }
            guard let book = newBooks[oldPlan.bookID], !book.isArchived, book.currencyCode == "CNY" else {
                throw invalid("仍有分期计划的账本不能归档或更改本位币。")
            }
        }
    }

    /// First creation of an owner row must exactly reflect the plan's saved
    /// metadata. Later ordinary-detail edits may change principal metadata and
    /// exclusion flags, so the graph validator intentionally does not compare
    /// those mutable fields to the plan on every load.
    private static func validateNewOwnerMetadata(from previous: LedgerDocument, to candidate: LedgerDocument) throws {
        let oldPlans = Dictionary(uniqueKeysWithValues: plans(in: previous).map { ($0.id, $0) })
        let newPlans = Dictionary(uniqueKeysWithValues: plans(in: candidate).map { ($0.id, $0) })
        let oldEntryIDs = Set(previous.entries.map(\.id))

        for entry in candidate.entries {
            guard let planID = entry.installmentPlanID,
                  let termID = entry.installmentTermID,
                  let component = entry.installmentComponent,
                  let plan = newPlans[planID],
                  let term = plan.terms.first(where: { $0.id == termID }) else { continue }
            let ownerID = component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID
            guard ownerID == entry.id else { continue }

            guard let oldPlan = oldPlans[planID],
                  let oldTerm = oldPlan.terms.first(where: { $0.id == termID }) else {
                throw invalid("新分期计划不能在同一次保存中直接生成实际流水。")
            }
            let oldOwnerID = component == .principal ? oldTerm.postedPrincipalEntryID : oldTerm.postedInterestEntryID
            if oldOwnerID == entry.id { continue }
            guard oldOwnerID == nil, !oldEntryIDs.contains(entry.id) else {
                throw invalid("实际分期流水必须使用新标识，不能接管已有普通账单。")
            }

            let expectedReimbursable = component == .principal && plan.isReimbursable == true
            let expectedTags = component == .principal ? (plan.tagIDs ?? []) : []
            let expectedExcludeIncome = plan.excludeFromIncomeExpense == true
            let expectedExcludeBudget = plan.excludeFromBudget == true
            let expectedStatus: ReimbursementStatus = expectedReimbursable ? .pending : .none
            guard entry.note == LedgerInstallmentDomain.storedOwnerNote(for: plan),
                  entry.isReimbursable == expectedReimbursable,
                  entry.reimbursementStatus == expectedStatus,
                  entry.reimbursementAmountMinor == 0,
                  entry.tagIDs == expectedTags,
                  entry.excludeFromIncomeExpense == expectedExcludeIncome,
                  entry.excludeFromBudget == expectedExcludeBudget else {
                throw invalid("首次生成的分期账单元数据必须与已保存计划一致。")
            }
        }
    }

    private static func unchangedPlan(_ lhs: LedgerInstallmentPlan, _ rhs: LedgerInstallmentPlan) -> Bool {
        lhs.id == rhs.id &&
        lhs.bookID == rhs.bookID &&
        lhs.creditAccountID == rhs.creditAccountID &&
        lhs.categoryID == rhs.categoryID &&
        lhs.name == rhs.name &&
        lhs.principalMinor == rhs.principalMinor &&
        lhs.interestMinor == rhs.interestMinor &&
        lhs.principalMilles == rhs.principalMilles &&
        lhs.interestMilles == rhs.interestMilles &&
        lhs.startTerm == rhs.startTerm &&
        lhs.roundingMode == rhs.roundingMode &&
        lhs.precisionDigits == rhs.precisionDigits &&
        lhs.integerInterestRounding == rhs.integerInterestRounding &&
        lhs.interestBookingMode == rhs.interestBookingMode &&
        lhs.interestCreditOccupancyMode == rhs.interestCreditOccupancyMode &&
        lhs.principalDebtMode == rhs.principalDebtMode &&
        lhs.interestDebtMode == rhs.interestDebtMode &&
        lhs.creditRestorationMinor == rhs.creditRestorationMinor &&
        lhs.archivedAt == rhs.archivedAt &&
        lhs.isReimbursable == rhs.isReimbursable &&
        lhs.excludeFromIncomeExpense == rhs.excludeFromIncomeExpense &&
        lhs.excludeFromBudget == rhs.excludeFromBudget &&
        lhs.tagIDs == rhs.tagIDs &&
        lhs.noteIsExplicitlyEmpty == rhs.noteIsExplicitlyEmpty &&
        lhs.note == rhs.note &&
        lhs.timeZoneIdentifier == rhs.timeZoneIdentifier &&
        lhs.createdAt == rhs.createdAt &&
        lhs.terms.count == rhs.terms.count
    }

    private static func isAllowedUnpostedSettingsChange(
        from oldPlan: LedgerInstallmentPlan,
        to newPlan: LedgerInstallmentPlan
    ) -> Bool {
        guard !LedgerInstallmentDomain.hasNonDefaultDebtSettings(oldPlan),
              !LedgerInstallmentDomain.hasNonDefaultDebtSettings(newPlan),
              oldPlan.principalDebtMode == newPlan.principalDebtMode,
              oldPlan.interestDebtMode == newPlan.interestDebtMode,
              oldPlan.creditRestorationMinor == newPlan.creditRestorationMinor,
              oldPlan.isReimbursable == newPlan.isReimbursable,
              oldPlan.excludeFromIncomeExpense == newPlan.excludeFromIncomeExpense,
              oldPlan.excludeFromBudget == newPlan.excludeFromBudget,
              oldPlan.tagIDs == newPlan.tagIDs,
              oldPlan.noteIsExplicitlyEmpty == newPlan.noteIsExplicitlyEmpty,
              oldPlan.archivedAt == nil,
              oldPlan.id == newPlan.id,
              oldPlan.bookID == newPlan.bookID,
              oldPlan.creditAccountID == newPlan.creditAccountID,
              oldPlan.categoryID == newPlan.categoryID,
              oldPlan.name == newPlan.name,
              oldPlan.principalMinor == newPlan.principalMinor,
              oldPlan.interestMinor == newPlan.interestMinor,
              oldPlan.principalMilles == newPlan.principalMilles,
              oldPlan.interestMilles == newPlan.interestMilles,
              oldPlan.startTerm == newPlan.startTerm,
              (oldPlan.startTerm ?? 1) == 1,
              (newPlan.startTerm ?? 1) == 1,
              oldPlan.precisionDigits == newPlan.precisionDigits,
              LedgerInstallmentDomain.effectivePrecisionDigits(for: oldPlan) == 2,
              LedgerInstallmentDomain.effectivePrecisionDigits(for: newPlan) == 2,
              oldPlan.integerInterestRounding == newPlan.integerInterestRounding,
              oldPlan.note == newPlan.note,
              oldPlan.timeZoneIdentifier == newPlan.timeZoneIdentifier,
              oldPlan.createdAt == newPlan.createdAt,
              oldPlan.terms.count == newPlan.terms.count,
              oldPlan.terms.allSatisfy({ $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil && $0.isHistoricalBeforeStart != true && $0.closedWithoutPostingAt == nil }),
              newPlan.terms.allSatisfy({ $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil && $0.isHistoricalBeforeStart != true && $0.closedWithoutPostingAt == nil }) else {
            return false
        }
        for (oldTerm, newTerm) in zip(oldPlan.terms, newPlan.terms) {
            guard oldTerm.id == newTerm.id,
                  oldTerm.sequence == newTerm.sequence,
                  oldTerm.plannedAt == newTerm.plannedAt,
                  oldTerm.principalMilles == newTerm.principalMilles,
                  oldTerm.interestMilles == newTerm.interestMilles,
                  oldTerm.isHistoricalBeforeStart == newTerm.isHistoricalBeforeStart,
                  oldTerm.closedWithoutPostingAt == newTerm.closedWithoutPostingAt,
                  newTerm.principalMinor > 0,
                  newTerm.interestMinor >= 0,
                  newTerm.postedPrincipalEntryID == nil,
                  newTerm.postedInterestEntryID == nil else {
                return false
            }
        }
        return true
    }

    private static func allowsLifecycleChange(
        from oldPlan: LedgerInstallmentPlan,
        to newPlan: LedgerInstallmentPlan,
        action: LedgerInstallmentPlanLifecycleAction
    ) -> Bool {
        guard action.planID == oldPlan.id, oldPlan.id == newPlan.id else { return false }
        if case .replaceUnpostedCore(_, let expectedPlan) = action {
            return allowsCoreReplacement(from: oldPlan, to: newPlan, expectedPlan: expectedPlan)
        }
        if case .updateUnpostedNote(_, let expectedPlan) = action {
            return allowsUnpostedNoteUpdate(from: oldPlan, to: newPlan, expectedPlan: expectedPlan)
        }
        if case .updateUnpostedMetadata(_, let expectedPlan) = action {
            return allowsUnpostedMetadataUpdate(from: oldPlan, to: newPlan, expectedPlan: expectedPlan)
        }
        guard oldPlan.terms.count == newPlan.terms.count else { return false }
        switch action {
        case .close:
            guard oldPlan.archivedAt == nil, newPlan.archivedAt == nil,
                  oldPlan.terms.contains(where: { !$0.isPosted }),
                  oldPlan.terms.allSatisfy({ $0.closedWithoutPostingAt == nil && $0.isHistoricalBeforeStart != true
                      && ($0.hasActualOwnerEntries || ($0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil)) }),
                  zip(oldPlan.terms, newPlan.terms).allSatisfy({ oldTerm, newTerm in
                      if oldTerm.isPosted { return newTerm == oldTerm }
                      return newTerm.closedWithoutPostingAt != nil && newTerm.postedPrincipalEntryID == nil
                          && newTerm.postedInterestEntryID == nil && newTerm.isHistoricalBeforeStart != true
                  }),
                  newPlan.terms.allSatisfy(\.isPosted) else { return false }
            var normalized = newPlan
            for index in normalized.terms.indices {
                normalized.terms[index].closedWithoutPostingAt = oldPlan.terms[index].closedWithoutPostingAt
            }
            return normalized == oldPlan
        case .archive:
            guard oldPlan.archivedAt == nil, newPlan.archivedAt != nil,
                  oldPlan.terms.allSatisfy(\.isPosted), newPlan.terms.allSatisfy(\.isPosted) else { return false }
            var normalized = newPlan
            normalized.archivedAt = oldPlan.archivedAt
            return normalized == oldPlan
        case .unarchive:
            guard oldPlan.archivedAt != nil, newPlan.archivedAt == nil,
                  oldPlan.terms.allSatisfy(\.isPosted), newPlan.terms.allSatisfy(\.isPosted) else { return false }
            var normalized = newPlan
            normalized.archivedAt = oldPlan.archivedAt
            return normalized == oldPlan
        case .deleteKeepingBills:
            return false
        case .replaceUnpostedCore:
            return false
        case .updateUnpostedNote:
            return false
        case .updateUnpostedMetadata:
            return false
        }
    }

    private static func allowsUnpostedNoteUpdate(
        from oldPlan: LedgerInstallmentPlan,
        to newPlan: LedgerInstallmentPlan,
        expectedPlan: LedgerInstallmentPlan
    ) -> Bool {
        guard expectedPlan == oldPlan,
              LedgerInstallmentDomain.canUpdateUnpostedNote(oldPlan),
              oldPlan.id == newPlan.id,
              oldPlan.bookID == newPlan.bookID,
              oldPlan.createdAt == newPlan.createdAt else { return false }
        var normalized = newPlan
        normalized.note = oldPlan.note
        normalized.noteIsExplicitlyEmpty = oldPlan.noteIsExplicitlyEmpty
        return normalized == oldPlan
    }

    private static func allowsUnpostedMetadataUpdate(
        from oldPlan: LedgerInstallmentPlan,
        to newPlan: LedgerInstallmentPlan,
        expectedPlan: LedgerInstallmentPlan
    ) -> Bool {
        guard expectedPlan == oldPlan,
              LedgerInstallmentDomain.canUpdateUnpostedMetadata(oldPlan),
              oldPlan.id == newPlan.id,
              oldPlan.bookID == newPlan.bookID,
              oldPlan.createdAt == newPlan.createdAt else { return false }
        var normalized = newPlan
        normalized.isReimbursable = oldPlan.isReimbursable
        normalized.excludeFromIncomeExpense = oldPlan.excludeFromIncomeExpense
        normalized.excludeFromBudget = oldPlan.excludeFromBudget
        normalized.tagIDs = oldPlan.tagIDs
        normalized.note = oldPlan.note
        normalized.noteIsExplicitlyEmpty = oldPlan.noteIsExplicitlyEmpty
        return normalized == oldPlan
    }

    private static func allowsCoreReplacement(
        from oldPlan: LedgerInstallmentPlan,
        to newPlan: LedgerInstallmentPlan,
        expectedPlan: LedgerInstallmentPlan
    ) -> Bool {
        guard expectedPlan == oldPlan,
              LedgerInstallmentDomain.canReplaceUnpostedCore(oldPlan),
              LedgerInstallmentDomain.canReplaceUnpostedCore(newPlan),
              oldPlan.id == newPlan.id,
              oldPlan.bookID == newPlan.bookID,
              oldPlan.createdAt == newPlan.createdAt,
              oldPlan.timeZoneIdentifier == newPlan.timeZoneIdentifier,
              oldPlan.note == newPlan.note,
              oldPlan.noteIsExplicitlyEmpty == newPlan.noteIsExplicitlyEmpty,
              oldPlan.precisionDigits == newPlan.precisionDigits,
              oldPlan.integerInterestRounding == newPlan.integerInterestRounding,
              oldPlan.roundingMode == newPlan.roundingMode,
              oldPlan.interestBookingMode == newPlan.interestBookingMode,
              oldPlan.interestCreditOccupancyMode == newPlan.interestCreditOccupancyMode,
              oldPlan.principalDebtMode == newPlan.principalDebtMode,
              oldPlan.interestDebtMode == newPlan.interestDebtMode,
              oldPlan.creditRestorationMinor == newPlan.creditRestorationMinor,
              oldPlan.isReimbursable == newPlan.isReimbursable,
              oldPlan.excludeFromIncomeExpense == newPlan.excludeFromIncomeExpense,
              oldPlan.excludeFromBudget == newPlan.excludeFromBudget,
              oldPlan.tagIDs == newPlan.tagIDs,
              oldPlan.principalMilles == newPlan.principalMilles,
              oldPlan.interestMilles == newPlan.interestMilles,
              oldPlan.archivedAt == nil, newPlan.archivedAt == nil,
              oldPlan.terms.allSatisfy({ $0.closedWithoutPostingAt == nil }),
              newPlan.terms.allSatisfy({
                  $0.closedWithoutPostingAt == nil && $0.postedPrincipalEntryID == nil
                      && $0.postedInterestEntryID == nil
              }) else { return false }

        let oldIDsBySequence = Dictionary(uniqueKeysWithValues: oldPlan.terms.map { ($0.sequence, $0.id) })
        let oldTermIDs = Set(oldPlan.terms.map(\.id))
        let newTermIDs = Set(newPlan.terms.map(\.id))
        guard newTermIDs.count == newPlan.terms.count,
              newPlan.terms.allSatisfy({ term in
                  if let oldID = oldIDsBySequence[term.sequence] { return term.id == oldID }
                  return !oldTermIDs.contains(term.id)
              }) else { return false }
        return true
    }

    private static func entriesByDetachingInstallmentMarkers(
        from entries: [LedgerEntry],
        planID: UUID,
        plan: LedgerInstallmentPlan
    ) -> [LedgerEntry]? {
        let termByID = Dictionary(uniqueKeysWithValues: plan.terms.map { ($0.id, $0) })
        let ownerIDs = Set(plan.terms.flatMap { [$0.postedPrincipalEntryID, $0.postedInterestEntryID].compactMap { $0 } })
        var result = entries
        var foundIDs = Set<UUID>()
        for index in result.indices where result[index].installmentPlanID == planID {
            guard ownerIDs.contains(result[index].id),
                  let termID = result[index].installmentTermID,
                  let component = result[index].installmentComponent,
                  let term = termByID[termID],
                  (component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID) == result[index].id else { return nil }
            foundIDs.insert(result[index].id)
            result[index].retainedInstallmentContext = LedgerInstallmentRetainedContext(
                planName: plan.name, sequence: term.sequence, termCount: plan.terms.count, component: component
            )
            result[index].installmentPlanID = nil
            result[index].installmentTermID = nil
            result[index].installmentComponent = nil
        }
        guard foundIDs == ownerIDs else { return nil }
        return result
    }

    static func invalid(_ message: String) -> NSError {
        NSError(domain: "ApolloCost.Installments", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
