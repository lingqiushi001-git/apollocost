import Foundation

extension LedgerStore {
    public var currentInstallmentPlans: [LedgerInstallmentPlan] {
        guard let activeBookID else { return [] }
        return (storedDocument.installmentPlans ?? []).filter { $0.bookID == activeBookID && $0.archivedAt == nil }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public var archivedInstallmentPlans: [LedgerInstallmentPlan] {
        guard let activeBookID else { return [] }
        return (storedDocument.installmentPlans ?? []).filter { $0.bookID == activeBookID && $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
    }

    /// Resolves a valid live owner entry to its plan context, or returns the
    /// read-only context retained after an archived plan was removed. A
    /// retained context never restores plan ownership or navigation.
    public func installmentDisplayContext(for entry: LedgerEntry) -> LedgerInstallmentRetainedContext? {
        let retained = entry.retainedInstallmentContext
        guard storageUsable,
              let planID = entry.installmentPlanID,
              let termID = entry.installmentTermID,
              let component = entry.installmentComponent,
              let expectedBookID = entry.bookID ?? activeBookID else { return retained }
        let document = documentByReplacingActiveBook()
        guard let plan = (document.installmentPlans ?? []).first(where: {
            $0.id == planID && $0.bookID == expectedBookID
        }),
        let term = plan.terms.first(where: { $0.id == termID }),
        (component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID) == entry.id else {
            return retained
        }
        return LedgerInstallmentRetainedContext(
            planName: plan.name, sequence: term.sequence, termCount: plan.terms.count, component: component
        )
    }

    /// Uses the user's raw note when present; otherwise derives a display-only
    /// installment label without changing the stored note or searchable text.
    public func installmentDisplayNote(for entry: LedgerEntry) -> String {
        guard entry.note.isEmpty,
              let context = installmentDisplayContext(for: entry) else { return entry.note }
        return "消费分期 · \(context.planName)"
    }

    public var currentRecurringPlans: [LedgerRecurringPlan] {
        guard let activeBookID else { return [] }
        return (storedDocument.recurringPlans ?? []).filter { $0.bookID == activeBookID }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func installmentAccountSnapshots(for document: LedgerDocument) -> [LedgerInstallmentAccountSnapshot] {
        var balances: [UUID: Int64] = [:]
        for account in document.accounts where balances[account.id] == nil {
            balances[account.id] = balanceMinor(for: account.id)
        }
        return LedgerInstallmentLedger.accountSnapshots(in: document, balances: balances)
    }

    func validateInstallmentDocument(_ document: LedgerDocument) -> String? {
        LedgerInstallmentLedger.validationMessage(document)
    }

    // JSONEncoder's .iso8601 strategy persists whole seconds. Normalize new
    // installment-owned dates to that same precision before publishing them so
    // later read/modify/write transitions compare the in-memory and disk graph.
    func installmentPersistenceDate(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    func installmentCandidateError(_ document: LedgerDocument) -> String? {
        if let error = validateInstallmentDocument(document) { return error }
        if let error = LedgerAccountValuation.validationError(in: document) {
            return "分期操作后的账户币种或估值校验失败：\(error)"
        }
        guard accountDocumentFitsAssetTotals(document) else {
            return "分期操作后的账户余额或人民币资产合计超出支持范围。"
        }
        return nil
    }

    /// True only for a live posted installment owner whose narrow metadata edit
    /// can be validated without permitting changes to its financial identity.
    public func canEditInstallmentOwnerMetadata(for entry: LedgerEntry) -> Bool {
        guard storageUsable, let activeBookID,
              entry.bookID == activeBookID,
              entry.kind == .expense,
              entry.currencyCode == "CNY",
              let planID = entry.installmentPlanID,
              let termID = entry.installmentTermID,
              let component = entry.installmentComponent,
              !entry.isRecurringOwned,
              let plan = (storedDocument.installmentPlans ?? []).first(where: {
                  $0.id == planID && $0.bookID == activeBookID && $0.archivedAt == nil
              }),
              let term = plan.terms.first(where: { $0.id == termID }),
              (component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID) == entry.id,
              entry.attachmentPaths.isEmpty, entry.location == nil,
              entry.sourceExpenseID == nil, entry.claimSourceIDs.isEmpty,
              entry.reimbursementAdjustmentReceiptID == nil,
              entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil,
              entry.reimbursementSettled == nil, entry.reimbursementAmountMinor == 0,
              !entry.isReimbursementAdjustment,
              !storedDocument.entries.contains(where: {
                  $0.id != entry.id && ($0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id))
              }) else { return false }
        switch component {
        case .principal:
            return entry.reimbursementStatus == .none || entry.reimbursementStatus == .pending
        case .interest:
            return !entry.isReimbursable && entry.reimbursementStatus == .none && entry.tagIDs.isEmpty
        }
    }

    public func updateInstallmentEntryMetadata(confirming entry: LedgerEntry, reimbursable: Bool,
                                               excludeFromIncomeExpense: Bool, excludeFromBudget: Bool,
                                               tagIDs: Set<UUID>) -> String? {
        guard entryInActiveBook(for: LedgerSearchEntryIdentity(entry)) == entry else {
            return "分期账单已变化，请重新打开后再编辑。"
        }
        let draft = EntryDraft(kind: entry.kind, accounts: accounts, editing: entry)
        draft.discountAccountID = entry.discountAccountID
        draft.isReimbursable = reimbursable
        draft.excludeFromIncomeExpense = excludeFromIncomeExpense
        draft.excludeFromBudget = excludeFromBudget
        draft.tagIDs = tagIDs
        return saveInstallmentOwnerMetadata(draft, existing: entry)
    }

    func saveInstallmentOwnerMetadata(_ draft: EntryDraft, existing: LedgerEntry) -> String? {
        guard canEditInstallmentOwnerMetadata(for: existing),
              let activeBookID,
              draft.targetBookID == nil,
              draft.editingEntryID == existing.id,
              draft.kind == .expense,
              Money.parseMinorUnits(draft.amountText) == existing.amountMinor,
              draft.date == existing.date,
              draft.accountID == existing.accountID,
              draft.fromAccountID == existing.fromAccountID,
              draft.toAccountID == existing.toAccountID,
              draft.feeAccountID == existing.feeAccountID,
              Money.parseMinorUnits(draft.feeText) == existing.feeMinor,
              draft.discountAccountID == existing.discountAccountID,
              Money.parseMinorUnits(draft.discountText) == existing.discountMinor,
              draft.category == existing.category,
              draft.note == existing.note,
              draft.sourceExpenseID == existing.sourceExpenseID,
              !draft.isSplitPayment, draft.splitLines.isEmpty,
              draft.currencyCode == nil || draft.currencyCode == "CNY",
              draft.exchangeRate == nil,
              draft.imageSelection == nil,
              draft.pendingAmountOperation == nil else {
            return "分期流水仅支持修改经验证的元数据，金额、日期、账户、分类和关联信息必须保持不变。"
        }
        var document = documentByReplacingActiveBook()
        guard let index = document.entries.firstIndex(where: { $0.id == existing.id && $0 == existing }),
              let component = existing.installmentComponent else {
            return "分期流水已变化，请重新打开后再编辑。"
        }
        let selectedTagIDs = draft.tagIDs.sorted { $0.uuidString < $1.uuidString }
        guard Set(selectedTagIDs).count == selectedTagIDs.count,
              selectedTagIDs.allSatisfy({ id in
                  document.tags.contains { $0.id == id && $0.isAvailable(in: activeBookID) && $0.isArchived != true }
              }) else {
            return "请选择当前账本中未归档的标签。"
        }
        switch component {
        case .principal:
            guard existing.reimbursementStatus == .none || existing.reimbursementStatus == .pending,
                  !document.entries.contains(where: {
                      $0.id != existing.id && ($0.sourceExpenseID == existing.id || $0.claimSourceIDs.contains(existing.id))
                  }) else {
                return "已有报销或退款关联的分期本金不能更改报销设置。"
            }
            document.entries[index].excludeFromIncomeExpense = draft.excludeFromIncomeExpense
            document.entries[index].excludeFromBudget = draft.excludeFromBudget
            document.entries[index].isReimbursable = draft.isReimbursable
            document.entries[index].reimbursementStatus = draft.isReimbursable ? .pending : .none
            document.entries[index].reimbursementAmountMinor = 0
            document.entries[index].tagIDs = selectedTagIDs
        case .interest:
            guard !draft.isReimbursable, selectedTagIDs.isEmpty,
                  !existing.isReimbursable, existing.reimbursementStatus == .none else {
                return "分期利息暂只支持修改收支统计和预算排除选项。"
            }
            document.entries[index].excludeFromIncomeExpense = draft.excludeFromIncomeExpense
            document.entries[index].excludeFromBudget = draft.excludeFromBudget
        }
        document.entries[index].updatedAt = installmentPersistenceDate(Date())
        let requiredSchemaVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: document)
        document.schemaVersion = max(document.schemaVersion, requiredSchemaVersion)
        if let error = installmentCandidateError(document) { return error }
        do {
            if document.schemaVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            }
            try persistence.save(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期流水元数据未保存：\(error.localizedDescription)"
        }
    }

    func installmentOwnedEntryIDs(in document: LedgerDocument) -> Set<UUID> {
        Set((document.installmentPlans ?? []).flatMap { plan in
            plan.terms.flatMap { [$0.postedPrincipalEntryID, $0.postedInterestEntryID].compactMap { $0 } }
        })
    }
    public func createInstallmentPlan(_ draft: LedgerInstallmentPlanDraft, now: Date = Date()) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能创建分期计划。" }
        guard draft.firstPlannedAt.timeIntervalSinceReferenceDate.isFinite,
              now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: draft.firstPlannedAt)) else {
            return "请选择有效的首期日期和创建时间。"
        }
        var normalizedDraft = draft
        normalizedDraft.firstPlannedAt = installmentPersistenceDate(draft.firstPlannedAt)
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        let requestedTagIDs = draft.tagIDs ?? []
        guard Set(requestedTagIDs).count == requestedTagIDs.count else {
            return "标签重复，请重新选择后再创建分期计划。"
        }
        guard requestedTagIDs.allSatisfy({ id in
            document.tags.contains { $0.id == id && $0.isAvailable(in: activeBookID) && $0.isArchived != true }
        }) else {
            return "请选择当前账本中未归档的分期标签。"
        }
        do {
            let snapshots = installmentAccountSnapshots(for: document)
            let plan = try LedgerInstallmentDomain.makePlan(
                from: normalizedDraft,
                activeBookID: activeBookID,
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: snapshots,
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                existingPlans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard let account = snapshots.first(where: { $0.id == plan.creditAccountID }) else {
                return "找不到分期计划的信用卡账户。"
            }
            let entrySnapshots = LedgerInstallmentLedger.entrySnapshots(in: document)
            let available = try LedgerInstallmentDomain.availableCreditMinor(
                for: account, plans: plans, entries: entrySnapshots, asOf: nil
            )
            let requiredReservation = try LedgerInstallmentDomain.requiredCreditReservationMinor(for: plan)
            guard available >= requiredReservation else { return "可用额度不足以预留这笔分期本金及按设置占用的利息。" }
            document.installmentPlans = plans + [plan]
            let requiredVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: plan)
            document.schemaVersion = max(document.schemaVersion, requiredVersion)
            if let error = installmentCandidateError(document) { return error }
            if requiredVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            } else if requiredVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            } else if requiredVersion >= 22 && storedDocument.schemaVersion < 22 {
                _ = try persistence.createBackup(label: "before-installment-debt-modes")
            } else if requiredVersion >= 21 && storedDocument.schemaVersion < 21 {
                _ = try persistence.createBackup(label: "before-installment-start")
            } else if requiredVersion >= 20 && storedDocument.schemaVersion < 20 {
                _ = try persistence.createBackup(label: "before-installment-milles")
            } else if requiredVersion >= 19 && storedDocument.schemaVersion < 19 {
                _ = try persistence.createBackup(label: "before-installment-precision")
            } else if requiredVersion >= 17 && storedDocument.schemaVersion < 17 {
                _ = try persistence.createBackup(label: "before-installment-interest")
            } else if requiredVersion >= 16 && storedDocument.schemaVersion < 16 {
                _ = try persistence.createBackup(label: "before-installment-rules")
            } else if storedDocument.schemaVersion < 13 {
                _ = try persistence.createBackup(label: "before-installment-plans")
            }
            try persistence.save(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            return nil
        } catch {
            return "分期计划未保存：\(error.localizedDescription)"
        }
    }

    /// Atomically changes flags, tags, and/or note on a wholly unposted
    /// supported plan. Economic fields and term identities come only from the
    /// captured expectedPlan; callers cannot mix a core edit into this action.
    public func updateUnpostedInstallmentMetadata(
        expectedPlan: LedgerInstallmentPlan,
        expectedBookID: UUID,
        metadata: LedgerInstallmentPlanMetadataDraft,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == expectedBookID else {
            return "账本已切换或本地数据不可用，请重新打开分期计划后再编辑。"
        }
        guard expectedPlan.bookID == expectedBookID,
              now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "编辑计划或操作时间无效，请重新打开后再试。"
        }

        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let current = plans.first(where: { $0.id == expectedPlan.id }), current == expectedPlan else {
            return "分期计划已变化，请重新打开后编辑。"
        }
        let requestedTagIDs = metadata.tagIDs
        guard Set(requestedTagIDs).count == requestedTagIDs.count,
              requestedTagIDs.allSatisfy({ id in
                  document.tags.contains {
                      $0.id == id && $0.isAvailable(in: expectedBookID) && $0.isArchived != true
                  }
              }) else {
            return "请选择当前账本中未归档且不重复的标签。"
        }

        let persistedNow = installmentPersistenceDate(now)
        do {
            let updatedPlans = try LedgerInstallmentDomain.updatingUnpostedMetadata(
                expectedPlan: current,
                metadata: metadata,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard updatedPlans.contains(where: { $0.id == current.id }) else {
                return "元数据更新结果缺少分期计划，已取消保存。"
            }
            document.installmentPlans = updatedPlans
            document.schemaVersion = max(
                document.schemaVersion,
                LedgerInstallmentLedger.requiredSchemaVersion(for: document)
            )
            if let error = installmentCandidateError(document) { return error }

            if document.schemaVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            } else if document.schemaVersion >= 25 && storedDocument.schemaVersion < 25 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            }
            try persistence.save(document, allowingLifecycleAction: .updateUnpostedMetadata(
                planID: current.id, expectedPlan: current
            ))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期属性未保存，原计划保持不变：\(error.localizedDescription)"
        }
    }

    /// Updates only the note on a wholly unposted default plan. The caller must
    /// pass the exact plan snapshot captured when editing began.
    public func updateUnpostedInstallmentNote(
        expectedPlan: LedgerInstallmentPlan,
        expectedBookID: UUID,
        note: String,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == expectedBookID else {
            return "账本已切换或本地数据不可用，请重新打开分期计划后再编辑。"
        }
        guard expectedPlan.bookID == expectedBookID,
              now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "编辑计划或操作时间无效，请重新打开后再试。"
        }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let current = plans.first(where: { $0.id == expectedPlan.id }), current == expectedPlan else {
            return "分期计划已变化，请重新打开后编辑。"
        }
        let persistedNow = installmentPersistenceDate(now)
        do {
            let updatedPlans = try LedgerInstallmentDomain.updatingUnpostedNote(
                expectedPlan: current,
                newNote: note,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard updatedPlans.contains(where: { $0.id == current.id }) else {
                return "备注更新结果缺少分期计划，已取消保存。"
            }
            document.installmentPlans = updatedPlans
            document.schemaVersion = max(
                document.schemaVersion,
                LedgerInstallmentLedger.requiredSchemaVersion(for: document)
            )
            if let error = installmentCandidateError(document) { return error }
            if document.schemaVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            } else if document.schemaVersion >= 25 && storedDocument.schemaVersion < 25 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            }
            try persistence.save(document, allowingLifecycleAction: .updateUnpostedNote(
                planID: current.id, expectedPlan: current
            ))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "备注未保存，原分期计划保持不变：\(error.localizedDescription)"
        }
    }

    /// Changes only the three source-supported settings on a wholly unposted
    /// 2-decimal plan. The ledger candidate is validated and atomically saved
    /// before any published in-memory state changes.
    public func updateUnpostedInstallmentSettings(
        planID: UUID,
        roundingMode: String,
        interestBookingMode: String,
        interestCreditOccupancyMode: String,
        expectedPlan: LedgerInstallmentPlan? = nil
    ) -> String? {
        guard storageUsable, let activeBookID else {
            return "本地账本未能安全读取，当前不能编辑分期设置。"
        }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let oldPlan = plans.first(where: { $0.id == planID }), oldPlan.bookID == activeBookID else {
            return "分期计划不属于当前账本。"
        }
        if let expectedPlan, oldPlan != expectedPlan { return "分期计划已变化，请重新打开后编辑。" }
        guard oldPlan.archivedAt == nil,
              oldPlan.terms.allSatisfy({ $0.closedWithoutPostingAt == nil }) else {
            return "已完成或归档的分期计划不能更改未入账设置。"
        }
        guard LedgerInstallmentDomain.effectivePrecisionDigits(for: oldPlan) == 2 else {
            return "目前仅支持编辑 2 位精度的未入账分期设置。"
        }
        guard (oldPlan.startTerm ?? 1) == 1,
              oldPlan.terms.allSatisfy({ $0.isHistoricalBeforeStart != true }) else {
            return "从第 2 期或更后期开始的计划不能使用当前设置编辑。"
        }
        guard !LedgerInstallmentDomain.hasNonDefaultDebtSettings(oldPlan) else {
            return "本次仅支持创建、入账和删除新的欠款模式；此类计划暂不能编辑设置。"
        }
        guard oldPlan.terms.allSatisfy({
            $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil
        }) else {
            return "计划已有期数入账，不能更改其分配设置。"
        }
        if oldPlan.roundingMode == roundingMode,
           oldPlan.interestBookingMode == interestBookingMode,
           oldPlan.interestCreditOccupancyMode == interestCreditOccupancyMode {
            return nil
        }

        do {
            let accounts = installmentAccountSnapshots(for: document)
            let updatedPlans = try LedgerInstallmentDomain.replacingUnpostedPlanSettings(
                planID: planID,
                roundingMode: roundingMode,
                interestBookingMode: interestBookingMode,
                interestCreditOccupancyMode: interestCreditOccupancyMode,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: accounts,
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                calendar: .current
            )
            guard let updatedPlan = updatedPlans.first(where: { $0.id == planID }),
                  let account = accounts.first(where: { $0.id == updatedPlan.creditAccountID }) else {
                return "分期设置更新结果缺少计划或信用卡。"
            }
            let otherPlans = plans.filter { $0.id != planID }
            let availableWithoutTarget = try LedgerInstallmentDomain.availableCreditMinor(
                for: account, plans: otherPlans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document), asOf: nil
            )
            let requiredReservation = try LedgerInstallmentDomain.requiredCreditReservationMinor(for: updatedPlan)
            guard availableWithoutTarget >= requiredReservation else {
                return "可用额度不足以按新设置预留分期本金及利息。"
            }

            document.installmentPlans = updatedPlans
            let requiredVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan)
            document.schemaVersion = max(document.schemaVersion, requiredVersion)
            if let error = installmentCandidateError(document) { return error }
            if requiredVersion >= 19 && storedDocument.schemaVersion < 19 {
                _ = try persistence.createBackup(label: "before-installment-precision")
            } else if requiredVersion >= 17 && storedDocument.schemaVersion < 17 {
                _ = try persistence.createBackup(label: "before-installment-interest")
            } else if requiredVersion >= 16 && storedDocument.schemaVersion < 16 {
                _ = try persistence.createBackup(label: "before-installment-rules")
            }
            try persistence.save(document, allowingUnpostedInstallmentSettingsUpdate: planID)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期设置未保存，原计划保持不变：\(error.localizedDescription)"
        }
    }

    /// Atomically replaces the source-tested core fields of one unposted plan.
    /// The caller must return the full plan snapshot captured when editing began;
    /// any concurrent change or book switch invalidates the operation.
    public func replaceUnpostedInstallmentPlan(
        expectedPlan: LedgerInstallmentPlan,
        expectedBookID: UUID,
        draft: LedgerInstallmentPlanDraft,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == expectedBookID else {
            return "账本已切换或本地数据不可用，请重新打开分期计划后再编辑。"
        }
        guard expectedPlan.bookID == expectedBookID,
              draft.bookID == expectedBookID,
              draft.id == expectedPlan.id else {
            return "编辑计划或账本信息已变化，请重新打开后再试。"
        }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              draft.firstPlannedAt.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)),
              (1900...2100).contains(Calendar.current.component(.year, from: draft.firstPlannedAt)) else {
            return "编辑时间或首期日期无效，计划未保存。"
        }

        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let oldPlan = plans.first(where: { $0.id == expectedPlan.id }),
              oldPlan == expectedPlan,
              oldPlan.bookID == activeBookID else {
            return "分期计划已变化，请重新打开后编辑。"
        }
        guard LedgerInstallmentDomain.canReplaceUnpostedCore(oldPlan) else {
            return "仅支持编辑 2 位精度、无实际入账且未完结或归档的默认分期计划。"
        }

        var normalizedDraft = draft
        normalizedDraft.firstPlannedAt = installmentPersistenceDate(draft.firstPlannedAt)
        let persistedNow = installmentPersistenceDate(now)
        do {
            let priorEntries = LedgerInstallmentLedger.entrySnapshots(in: document)
            let accounts = installmentAccountSnapshots(for: document)
            let updatedPlans = try LedgerInstallmentDomain.replacingUnpostedPlanCore(
                expectedPlan: oldPlan,
                draft: normalizedDraft,
                plans: plans,
                entries: priorEntries,
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: accounts,
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard updatedPlans.count == plans.count,
                  let updatedPlan = updatedPlans.first(where: { $0.id == oldPlan.id }),
                  LedgerInstallmentLedger.entrySnapshots(in: document) == priorEntries,
                  plans.filter({ $0.id != oldPlan.id }) == updatedPlans.filter({ $0.id != oldPlan.id }) else {
                return "编辑结果改动了其他计划或账单，已取消保存。"
            }
            if updatedPlan == oldPlan { return nil }

            guard let account = accounts.first(where: { $0.id == updatedPlan.creditAccountID }) else {
                return "新选择的信用卡不存在，计划未保存。"
            }
            let otherPlans = plans.filter { $0.id != oldPlan.id }
            let availableWithoutTarget = try LedgerInstallmentDomain.availableCreditMinor(
                for: account,
                plans: otherPlans,
                entries: priorEntries,
                asOf: nil
            )
            let requiredReservation = try LedgerInstallmentDomain.requiredCreditReservationMinor(for: updatedPlan)
            guard availableWithoutTarget >= requiredReservation else {
                return "新信用卡的可用额度不足，原计划保持不变。"
            }

            document.installmentPlans = updatedPlans
            let requiredVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan)
            document.schemaVersion = max(document.schemaVersion, requiredVersion)
            if let error = installmentCandidateError(document) { return error }
            if requiredVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            } else if requiredVersion >= 22 && storedDocument.schemaVersion < 22 {
                _ = try persistence.createBackup(label: "before-installment-debt-modes")
            } else if requiredVersion >= 21 && storedDocument.schemaVersion < 21 {
                _ = try persistence.createBackup(label: "before-installment-start")
            } else if requiredVersion >= 20 && storedDocument.schemaVersion < 20 {
                _ = try persistence.createBackup(label: "before-installment-milles")
            } else if requiredVersion >= 19 && storedDocument.schemaVersion < 19 {
                _ = try persistence.createBackup(label: "before-installment-precision")
            } else if requiredVersion >= 17 && storedDocument.schemaVersion < 17 {
                _ = try persistence.createBackup(label: "before-installment-interest")
            } else if requiredVersion >= 16 && storedDocument.schemaVersion < 16 {
                _ = try persistence.createBackup(label: "before-installment-rules")
            }
            try persistence.save(
                document,
                allowingLifecycleAction: .replaceUnpostedCore(planID: oldPlan.id, expectedPlan: oldPlan)
            )
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期计划未保存，原计划和流水均已保留：\(error.localizedDescription)"
        }
    }

    /// Directly closes the still-pending tail of a plan without creating
    /// ledger entries. The caller supplies the book and the exact pending
    /// term IDs captured by the confirmation UI to reject stale actions.
    public func closePendingInstallmentTerms(
        planID: UUID,
        bookID: UUID,
        capturedTermIDs: [UUID],
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == bookID else {
            return "账本已切换或本地数据不可用，不能完结此分期计划。"
        }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "请选择有效的计划完结时间。"
        }
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == bookID }),
              plan.archivedAt == nil else {
            return "找不到当前账本中的活动分期计划。"
        }
        do {
            let priorEntrySnapshots = LedgerInstallmentLedger.entrySnapshots(in: document)
            let result = try LedgerInstallmentDomain.closePendingTerms(
                planID: planID,
                capturedTermIDs: capturedTermIDs,
                plans: plans,
                entries: priorEntrySnapshots,
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard result.entries == priorEntrySnapshots,
                  let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "完结结果改动了流水或缺少计划，已取消保存。"
            }
            document.installmentPlans = result.plans
            document.schemaVersion = max(document.schemaVersion,
                                         LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan))
            if let error = installmentCandidateError(document) { return error }
            if document.schemaVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            }
            try persistence.save(document, allowingLifecycleAction: .close(planID: planID))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "完结分期计划失败，原计划和流水均已保留：\(error.localizedDescription)"
        }
    }

    /// Archives or restores a completed plan. Restoration clears only the
    /// archive timestamp and never changes the plan's execution status.
    public func setInstallmentPlanArchived(
        planID: UUID,
        bookID: UUID,
        archived: Bool,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == bookID else {
            return "账本已切换或本地数据不可用，不能修改分期归档状态。"
        }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "请选择有效的归档操作时间。"
        }
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == bookID }) else {
            return "找不到当前账本中的分期计划。"
        }
        guard archived ? plan.archivedAt == nil : plan.archivedAt != nil else {
            return archived ? "此分期计划已经归档。" : "此分期计划当前未归档。"
        }
        do {
            let priorEntrySnapshots = LedgerInstallmentLedger.entrySnapshots(in: document)
            let result: LedgerInstallmentPlanLifecycleResult
            let action: LedgerInstallmentPlanLifecycleAction
            if archived {
                result = try LedgerInstallmentDomain.archivePlan(
                    planID: planID, plans: plans, entries: priorEntrySnapshots,
                    bookIDs: Set(document.books.map(\.id)),
                    accounts: installmentAccountSnapshots(for: document),
                    categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                    now: persistedNow, calendar: .current
                )
                action = .archive(planID: planID)
            } else {
                result = try LedgerInstallmentDomain.unarchivePlan(
                    planID: planID, plans: plans, entries: priorEntrySnapshots,
                    bookIDs: Set(document.books.map(\.id)),
                    accounts: installmentAccountSnapshots(for: document),
                    categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                    calendar: .current
                )
                action = .unarchive(planID: planID)
            }
            guard result.entries == priorEntrySnapshots,
                  let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "归档操作改动了流水或缺少计划，已取消保存。"
            }
            document.installmentPlans = result.plans
            document.schemaVersion = max(document.schemaVersion,
                                         LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan))
            if let error = installmentCandidateError(document) { return error }
            if document.schemaVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            }
            try persistence.save(document, allowingLifecycleAction: action)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "修改分期归档状态失败：\(error.localizedDescription)"
        }
    }

    /// Removes an archived plan while preserving its actual posted bills as
    /// ordinary entries with read-only, non-owning installment context.
    public func deleteArchivedInstallmentPlanKeepingBills(planID: UUID, bookID: UUID) -> String? {
        guard storageUsable, let activeBookID, activeBookID == bookID else {
            return "账本已切换或本地数据不可用，不能删除此归档计划。"
        }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == bookID }),
              plan.archivedAt != nil else {
            return "只可在当前账本的归档列表中执行此操作。"
        }
        do {
            let result = try LedgerInstallmentDomain.deleteArchivedPlanKeepingBills(
                planID: planID, plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                calendar: .current
            )
            let returnedEntries = Dictionary(uniqueKeysWithValues: result.entries.map { ($0.id, $0) })
            let expectedOwnerIDs = Set(plan.terms.flatMap {
                [$0.postedPrincipalEntryID, $0.postedInterestEntryID].compactMap { $0 }
            })
            guard result.detachedEntryIDs == expectedOwnerIDs,
                  result.detachedEntryIDs.allSatisfy({ returnedEntries[$0] != nil }),
                  !result.plans.contains(where: { $0.id == planID }) else {
                return "保留账单的删除结果与目标计划不一致，已取消保存。"
            }
            for index in document.entries.indices where result.detachedEntryIDs.contains(document.entries[index].id) {
                guard let snapshot = returnedEntries[document.entries[index].id] else {
                    return "找不到待解除关联的账单，已取消保存。"
                }
                document.entries[index].installmentPlanID = snapshot.installmentPlanID
                document.entries[index].installmentTermID = snapshot.installmentTermID
                document.entries[index].installmentComponent = snapshot.installmentComponent
                document.entries[index].retainedInstallmentContext = snapshot.retainedInstallmentContext
            }
            document.installmentPlans = result.plans
            if let error = installmentCandidateError(document) { return error }
            try persistence.save(document, allowingLifecycleAction: .deleteKeepingBills(planID: planID))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "保留账单并删除计划失败：\(error.localizedDescription)"
        }
    }

    public func postInstallmentTerms(planID: UUID, capturedTermIDs: [UUID], now: Date) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能入账分期。" }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "请选择有效的分期入账时间。"
        }
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID }), plan.bookID == activeBookID else {
            return "分期计划不属于当前账本。"
        }
        do {
            let result = try LedgerInstallmentDomain.postTerms(
                planID: planID,
                capturedTermIDs: capturedTermIDs,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            if result.wasIdempotentNoOp { return "所选期数已入账，账单未重复生成。" }
            guard let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "分期计划入账结果不完整。"
            }
            let category = document.categories.first(where: { $0.id == updatedPlan.categoryID && $0.bookID == activeBookID })
            for snapshot in result.newEntries {
                let isInterest = snapshot.installmentComponent == .interest
                let isReimbursable = !isInterest && (updatedPlan.isReimbursable == true)
                var entry = LedgerEntry(
                    id: snapshot.id,
                    date: persistedNow,
                    kind: .expense,
                    amountMinor: snapshot.amountMinor,
                    accountID: updatedPlan.creditAccountID,
                    category: isInterest ? "分期利息" : (category?.name ?? ""),
                    note: updatedPlan.note,
                    bookID: updatedPlan.bookID,
                    categoryID: isInterest ? nil : updatedPlan.categoryID,
                    tagIDs: isInterest ? [] : (updatedPlan.tagIDs ?? []),
                    currencyCode: "CNY",
                    excludeFromIncomeExpense: updatedPlan.excludeFromIncomeExpense == true,
                    excludeFromBudget: updatedPlan.excludeFromBudget == true,
                    isReimbursable: isReimbursable,
                    reimbursementStatus: isReimbursable ? .pending : .none,
                    reimbursementAmountMinor: 0,
                    createdAt: persistedNow,
                    updatedAt: persistedNow
                )
                entry.installmentPlanID = updatedPlan.id
                entry.installmentTermID = snapshot.installmentTermID
                entry.installmentComponent = snapshot.installmentComponent
                document.entries.append(entry)
            }
            document.installmentPlans = result.plans
            document.schemaVersion = max(document.schemaVersion, 13)
            if let error = installmentCandidateError(document) { return error }
            try persistence.save(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期入账失败，计划和流水均未保存：\(error.localizedDescription)"
        }
    }

    public func deleteInstallmentPlan(_ id: UUID) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能删除分期计划。" }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == id }), plan.bookID == activeBookID else {
            return "分期计划不属于当前账本。"
        }
        do {
            let result = try LedgerInstallmentDomain.deletePlan(
                planID: id,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                calendar: .current
            )
            let deletedIDs = result.deletedEntryIDs
            document.entries.removeAll { deletedIDs.contains($0.id) }
            document.installmentPlans = result.plans
            if let error = installmentCandidateError(document) { return error }
            try persistence.save(document, allowingInstallmentPlanRemoval: true)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "删除分期计划失败，原计划和流水均已保留：\(error.localizedDescription)"
        }
    }
}
