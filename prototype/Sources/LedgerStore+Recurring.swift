import Foundation

extension LedgerStore {
    func recurringOwnedEntryIDs(in document: LedgerDocument) -> Set<UUID> {
        Set((document.recurringPlans ?? []).flatMap { $0.occurrences.map(\.entryID) })
    }
    func recurringCandidateError(_ document: LedgerDocument) -> String? {
        if let error = LedgerRecurringLedger.validationMessage(document) { return error }
        if let error = LedgerAccountValuation.validationError(in: document) {
            return "周期操作后的账户币种或估值校验失败：\(error)"
        }
        guard accountDocumentFitsAssetTotals(document) else {
            return "周期操作后的账户余额或人民币资产合计超出支持范围。"
        }
        return nil
    }

    func recurringTagSelectionError(
        _ requestedIDs: [UUID]?,
        preservingArchivedIDs: Set<UUID> = [],
        in document: LedgerDocument,
        bookID: UUID
    ) -> String? {
        let ids = requestedIDs ?? []
        guard Set(ids).count == ids.count else { return "标签不能重复选择。" }
        for id in ids {
            guard let tag = document.tags.first(where: { $0.id == id }), tag.isAvailable(in: bookID) else {
                return "请选择当前账本可用的标签。"
            }
            if tag.isArchived == true && !preservingArchivedIDs.contains(id) {
                return "新选择的标签已归档，请改选未归档标签。"
            }
        }
        return nil
    }

    func prepareRecurringSchema(in document: inout LedgerDocument) -> String? {
        let required = (document.recurringPlans ?? []).map(LedgerRecurringLedger.requiredSchemaVersion(for:)).max()
            ?? document.schemaVersion
        document.schemaVersion = max(document.schemaVersion, required)
        let version = document.schemaVersion
        let previous = storedDocument.schemaVersion
        if version >= LedgerRecurringDomain.incomeSchemaVersion && document.screenshotImportReceipts == nil {
            document.screenshotImportReceipts = []
        }
        if previous < LedgerRecurringDomain.foreignTransferSchemaVersion && version >= LedgerRecurringDomain.foreignTransferSchemaVersion {
            return "before-recurring-foreign-transfer"
        }
        if previous < LedgerRecurringDomain.externalTransferSchemaVersion && version >= LedgerRecurringDomain.externalTransferSchemaVersion {
            return "before-recurring-external-transfer"
        }
        if previous < LedgerRecurringDomain.transferSchemaVersion && version >= LedgerRecurringDomain.transferSchemaVersion {
            return "before-recurring-transfer"
        }
        if previous < LedgerRecurringDomain.foreignAmountSchemaVersion && version >= LedgerRecurringDomain.foreignAmountSchemaVersion {
            return "before-recurring-foreign"
        }
        if previous < LedgerRecurringDomain.incomeSchemaVersion && version >= LedgerRecurringDomain.incomeSchemaVersion {
            return "before-recurring-income"
        }
        if previous < LedgerRecurringDomain.metadataSchemaVersion && version >= LedgerRecurringDomain.metadataSchemaVersion {
            return "before-recurring-metadata"
        }
        if previous < 15 && version >= 15 { return "before-recurring-rules" }
        if previous < 14 && version >= 14 { return "before-recurring-plans" }
        return nil
    }

    func publishRecurringPlans() {
        recurringPlanRevision &+= 1
    }
    public func createRecurringPlan(_ draft: LedgerRecurringPlanDraft, now: Date = Date(), originatingBookID: UUID? = nil) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能创建周期计划。" }
        guard (originatingBookID ?? draft.bookID) == activeBookID else { return "当前账本已变化，请重新打开周期表单。" }
        // Keep unrelated records in their persisted order and retain their original values.
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        if let error = recurringTagSelectionError(draft.tagIDs, in: document, bookID: draft.bookID) {
            return error
        }
        do {
            let plan = try LedgerRecurringDomain.makePlan(
                from: draft,
                context: LedgerRecurringLedger.context(in: document, activeBookID: draft.bookID),
                existingPlans: plans,
                now: now
            )
            document.recurringPlans = plans + [plan]
            let backupLabel = prepareRecurringSchema(in: &document)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .create(plan.id), backupLabel: backupLabel)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishRecurringPlans()
            return nil
        } catch {
            return "周期计划未保存：\(error.localizedDescription)"
        }
    }

    public func updateRecurringPlan(_ draft: LedgerRecurringPlanDraft, now: Date = Date(), originatingBookID: UUID? = nil) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能修改周期计划。" }
        guard (originatingBookID ?? draft.bookID) == activeBookID else { return "当前账本已变化，请重新打开周期表单。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let current = plans.first(where: { $0.id == draft.id && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        if let error = recurringTagSelectionError(
            draft.tagIDs,
            preservingArchivedIDs: current.bookID == draft.bookID ? Set(current.tagIDs ?? []) : [],
            in: document,
            bookID: draft.bookID
        ) {
            return error
        }
        do {
            let updated = try LedgerRecurringDomain.replaceUnexecutedPlan(
                planID: current.id,
                draft: draft,
                plans: plans,
                context: LedgerRecurringLedger.context(in: document, activeBookID: activeBookID),
                now: now,
                destinationBookID: draft.bookID
            )
            document.recurringPlans = updated
            guard updated.contains(where: { $0.id == current.id }) else {
                return "周期修改结果不完整，原计划已保留。"
            }
            let backupLabel = prepareRecurringSchema(in: &document)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .update(current.id, destinationBookID: draft.bookID), backupLabel: backupLabel)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishRecurringPlans()
            return nil
        } catch {
            return "周期计划未修改：\(error.localizedDescription)"
        }
    }

    public func setRecurringPlanPaused(_ id: UUID, paused: Bool, now: Date = Date()) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能更改周期状态。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let current = plans.first(where: { $0.id == id && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        do {
            let context = LedgerRecurringLedger.context(in: document, activeBookID: activeBookID)
            let updated = try paused
                ? LedgerRecurringDomain.pause(planID: id, plans: plans, context: context, now: now)
                : LedgerRecurringDomain.resume(planID: id, plans: plans, context: context, now: now)
            document.recurringPlans = updated
            document.schemaVersion = max(document.schemaVersion, 14)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .pause(current.id))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishRecurringPlans()
            return nil
        } catch {
            return paused
                ? "暂停周期计划失败，计划未改变：\(error.localizedDescription)"
                : "继续周期计划失败，计划未改变：\(error.localizedDescription)"
        }
    }

    public func recurringExecutionRate(_ foreign: LedgerRecurringForeignAmount, bookID: UUID) -> String {
        let current = cachedCurrencyRate(foreign.currencyCode, in: bookID)
        return LedgerCurrency.isValidCustomRate(current, for: foreign.currencyCode) ? current : foreign.exchangeRate
    }

    public func postRecurringOccurrence(planID: UUID, capturedOccurrenceID: UUID, now: Date,
                                 confirmedRate: String? = nil) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能执行周期账单。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        let rate = plan.foreignAmount.map { recurringExecutionRate($0, bookID: activeBookID) }
        if let confirmedRate, confirmedRate != rate {
            return "周期执行汇率已变化，请重新核对后确认入账。"
        }
        do {
            let result = try LedgerRecurringDomain.postNext(
                planID: planID,
                capturedOccurrenceID: capturedOccurrenceID,
                plans: plans,
                context: LedgerRecurringLedger.context(in: document, activeBookID: activeBookID),
                now: now,
                executionExchangeRate: rate
            )
            if result.wasIdempotentNoOp {
                return "该周期已执行这笔账单，没有重复记账。"
            }
            guard let occurrence = result.occurrence,
                  let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "周期账单生成结果不完整，未保存。"
            }
            let foreign = updatedPlan.foreignAmount?.usingRate(occurrence.executionExchangeRate)
            guard let posting = updatedPlan.postingAmounts(at: occurrence.executionExchangeRate) else {
                return "周期本金、手续费或优惠折算后超出可保存范围。"
            }
            let transfer = updatedPlan.transfer
            let fee = transfer?.feeMinor ?? 0
            let discount = transfer?.discountMinor ?? 0
            let categoryName: String
            if transfer != nil {
                categoryName = EntryKind.transfer.defaultCategory
            } else if let category = document.categories.first(where: {
                $0.id == updatedPlan.categoryID && $0.bookID == activeBookID && !$0.isArchived
            }) {
                categoryName = category.name
            } else {
                return "周期账单生成结果不完整，未保存。"
            }
            var entry = LedgerEntry(
                id: occurrence.entryID,
                date: occurrence.postedAt,
                kind: updatedPlan.kind.ledgerEntryKind,
                amountMinor: posting.principal,
                accountID: updatedPlan.accountID,
                fromAccountID: transfer?.fromAccountID,
                toAccountID: transfer?.toAccountID,
                feeMinor: posting.fee,
                feeAccountID: transfer?.feeAccountID,
                category: categoryName,
                note: updatedPlan.note,
                bookID: updatedPlan.bookID,
                categoryID: updatedPlan.categoryID,
                currencyCode: foreign?.currencyCode ?? LedgerRecurringDomain.supportedCurrencyCode,
                exchangeRate: foreign?.exchangeRate,
                originalAmountMinor: foreign?.originalMinor,
                discountMinor: posting.discount,
                discountAccountID: transfer?.discountAccountID,
                createdAt: occurrence.postedAt,
                updatedAt: occurrence.postedAt
            )
            if updatedPlan.foreignAmount != nil {
                entry.originalFeeMinor = fee > 0 ? fee : nil
                entry.originalDiscountMinor = discount > 0 ? discount : nil
            }
            entry.isReimbursable = updatedPlan.isReimbursable == true
            entry.reimbursementStatus = entry.isReimbursable ? .pending : .none
            entry.reimbursementAmountMinor = 0
            entry.excludeFromIncomeExpense = updatedPlan.excludeFromIncomeExpense == true
            entry.excludeFromBudget = updatedPlan.excludeFromBudget == true
            entry.tagIDs = updatedPlan.tagIDs ?? []
            entry.recurringPlanID = updatedPlan.id
            entry.recurringOccurrenceID = occurrence.id
            document.entries.append(entry)
            document.recurringPlans = result.plans
            document.schemaVersion = max(document.schemaVersion, 14)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .post(planID: planID, occurrenceID: occurrence.id))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            publishRecurringPlans()
            return nil
        } catch {
            return "周期账单未生成，计划和流水均未保存：\(error.localizedDescription)"
        }
    }

    var recurringLedgerPath: String { fileURL.resolvingSymlinksInPath().standardizedFileURL.path }

    public func setAutomaticRecurringExecution(_ enabled: Bool, bookID: UUID) -> String? {
        guard storageUsable, activeBookID == bookID, activeBook?.isArchived == false else {
            return "当前账本不可用，周期执行设置未保存。"
        }
        var books = automaticallyExecutingRecurringBooks.intersection(Set(self.books.map(\.id)))
        if enabled { books.insert(bookID) } else { books.remove(bookID) }
        let key = LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey
        let saved: Bool
        if books.isEmpty {
            saved = preferences.removeObject(forKey: key)
        } else {
            let execution = LedgerLocalPreferenceSnapshot.AutomaticRecurringExecution(
                ledgerPath: recurringLedgerPath, bookIDs: books.sorted { $0.uuidString < $1.uuidString })
            guard let data = try? JSONEncoder().encode(execution) else { return "周期执行设置格式无效。" }
            saved = preferences.set(data, forKey: key)
        }
        guard saved else {
            if !enabled {
                automaticallyExecutingRecurringBooks.remove(bookID)
                return "本次启动已停用，但设置未能保存。请重试，避免重开后恢复自动执行。"
            }
            return "周期执行设置未保存，请重试。"
        }
        automaticallyExecutingRecurringBooks = books
        recurringExecutionMessage = nil
        return nil
    }

    @discardableResult
    public func runDueRecurringPlans(now: Date) -> Int {
        guard storageUsable, preferences.lastErrorMessage == nil, let bookID = activeBookID,
              automaticallyExecutingRecurringBooks.contains(bookID), activeBook?.isArchived == false else { return 0 }
        var count = 0
        for plan in currentRecurringPlans where LedgerRecurringDomain.isDueForAutomaticExecution(plan, now: now) {
            guard let occurrenceID = plan.pendingOccurrenceID else { continue }
            if let error = postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: occurrenceID, now: now) {
                recurringExecutionMessage = error
                return count
            }
            count += 1
        }
        if recurringExecutionMessage != nil { recurringExecutionMessage = nil }
        return count
    }

    public func deleteRecurringPlan(_ id: UUID) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能删除周期计划。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let plan = plans.first(where: { $0.id == id && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        let ownedEntryIDs = Set(plan.occurrences.map(\.entryID))
        let ownedIndices = document.entries.indices.filter { index in
            let entry = document.entries[index]
            return entry.bookID == plan.bookID && entry.recurringPlanID == id && ownedEntryIDs.contains(entry.id)
        }
        guard ownedIndices.count == ownedEntryIDs.count,
              Set(ownedIndices.map { document.entries[$0].id }) == ownedEntryIDs else {
            return "周期生成流水关联不完整，已停止删除。"
        }
        document.recurringPlans = plans.filter { $0.id != id }
        for index in ownedIndices {
            document.entries[index].recurringPlanID = nil
            document.entries[index].recurringOccurrenceID = nil
        }
        document.schemaVersion = max(document.schemaVersion, 14)
        if let error = recurringCandidateError(document) { return error }
        do {
            try persistence.save(document, recurringAction: .delete(id))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            publishRecurringPlans()
            return nil
        } catch {
            return "周期计划删除失败，计划和历史流水均已保留：\(error.localizedDescription)"
        }
    }
}
