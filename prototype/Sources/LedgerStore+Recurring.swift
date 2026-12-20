import Foundation

public struct LedgerRecurringFailure: Equatable {
    public let bookID: UUID
    public let planID: UUID
    public let dueAt: Date
    public let reason: String
}

private struct RecurringQuote {
    let rate: String
    let source: LedgerRecurringRateSource
}

private struct QuoteKey: Hashable {
    let book: UUID
    let currency: String
}

@MainActor private final class RecurringSession {
    static var directories: [String: RecurringSession] = [:]
    var running = false
    var ended = false
    var attempts = 0
    var counts: [UUID: Int] = [:]

    func limited(_ id: UUID) -> Bool { attempts >= 100 || counts[id, default: 0] >= 30 }
}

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
        let previous = document.schemaVersion
        document.schemaVersion = max(previous, LedgerDocument.wave2RulesSchemaVersion)
        if document.screenshotImportReceipts == nil { document.screenshotImportReceipts = [] }
        if document.importHistory == nil { document.importHistory = [] }
        return previous < document.schemaVersion ? "before-recurring-v45" : nil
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

    public func setRecurringPlanPaused(_ id: UUID, paused: Bool, now: Date = Date(),
                                       mode: LedgerRecurringResumeMode = .catchUp) -> String? {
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
                : LedgerRecurringDomain.resume(planID: id, plans: plans, context: context, now: now, mode: mode)
            document.recurringPlans = updated
            let backupLabel = prepareRecurringSchema(in: &document)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: paused ? .pause(current.id) : .resume(current.id, mode, now), backupLabel: backupLabel)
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

    private func referenceQuote(_ code: String, bookID: UUID, now: Date) -> RecurringQuote? {
        if let rate = customRate(for: code), LedgerCurrency.isValidCustomRate(rate, for: code) {
            return .init(rate: rate, source: .custom)
        }
        if let rate = LedgerCurrency.offlineReferenceRate(code, bookID: bookID, entries: storedDocument.entries,
                                                         accounts: [], now: now),
           LedgerCurrency.isValidCustomRate(rate, for: code) {
            return .init(rate: rate, source: .history)
        }
        if let rate = LedgerCurrency.offlineReferenceRate(code, bookID: bookID, entries: [],
                                                         accounts: storedDocument.accounts, now: now),
           LedgerCurrency.isValidCustomRate(rate, for: code) {
            return .init(rate: rate, source: .valuation)
        }
        return nil
    }

    public func recurringExecutionRate(_ foreign: LedgerRecurringForeignAmount, bookID: UUID, now: Date = Date()) -> String {
        referenceQuote(foreign.currencyCode, bookID: bookID, now: now)?.rate ?? foreign.exchangeRate
    }

    public func postRecurringOccurrence(planID: UUID, capturedOccurrenceID: UUID, capturedRevision: Int = 0,
                                        now: Date, confirmedRate: String? = nil) -> String? {
        guard storageUsable, let activeBookID, let plan = currentRecurringPlans.first(where: { $0.id == planID }) else {
            return "周期计划不属于当前可用账本。"
        }
        do {
            let revision = try (preferences as? LedgerFilePreferences)?.checkedRevisionToken()
            let quote = plan.foreignAmount.map {
                referenceQuote($0.currencyCode, bookID: activeBookID, now: now) ?? .init(rate: $0.exchangeRate, source: .plan)
            }
            guard confirmedRate == quote?.rate else { return "周期执行汇率已变化，请重新核对后确认入账。" }
            return try postRecurringOccurrence(targetBookID: activeBookID, planID: planID,
                capturedOccurrenceID: capturedOccurrenceID, capturedRevision: capturedRevision, now: now,
                quote: quote, preferenceRevision: revision)
        } catch {
            return "周期账单未生成，计划和流水均未保存：\(error.localizedDescription)"
        }
    }

    // Plan-specific failures return a reason. Integrity, revision and I/O failures throw
    // and terminate the scan without rolling back previously committed occurrences.
    private func postRecurringOccurrence(targetBookID: UUID, planID: UUID, capturedOccurrenceID: UUID,
                                         capturedRevision: Int, now: Date, quote: RecurringQuote?,
                                         preferenceRevision: Data?) throws -> String? {
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == targetBookID }),
              document.books.contains(where: { $0.id == targetBookID && !$0.isArchived }) else {
            return "周期计划所属账本不可用。"
        }
        guard plan.postingAmounts(at: quote?.rate) != nil else { return "周期本金、手续费或优惠折算后超出可保存范围。" }
        let result: LedgerRecurringPostResult
        do {
            result = try LedgerRecurringDomain.postNext(
                planID: planID,
                capturedOccurrenceID: capturedOccurrenceID, capturedRevision: capturedRevision,
                plans: plans,
                context: LedgerRecurringLedger.context(in: document, activeBookID: targetBookID),
                now: now,
                executionExchangeRate: quote?.rate, rateSource: quote?.source
            )
        } catch let error as LedgerRecurringDomainError {
            return error.localizedDescription
        }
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
            $0.id == updatedPlan.categoryID && $0.bookID == targetBookID && !$0.isArchived
        }) {
            categoryName = category.name
        } else {
            return "周期账单生成结果不完整，未保存。"
        }
        var entry = LedgerEntry(
            id: occurrence.entryID,
            date: occurrence.scheduledAt,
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
        entry.recurringDayKey = occurrence.scheduledDayKey
        document.entries.append(entry)
        document.recurringPlans = result.plans
        let backupLabel = prepareRecurringSchema(in: &document)
        guard updatedPlan.nextDueAt.map({ $0 > occurrence.scheduledAt }) ?? true else { return "周期日期没有推进。" }
        try LedgerRecurringLedger.validate(document)
        if let error = LedgerAccountValuation.validationError(in: document) { return error }
        guard accountDocumentFitsAssetTotals(document) else { return "账户余额或资产合计超出支持范围。" }
        try persistence.save(document, recurringAction: .post(planID: planID, occurrenceID: capturedOccurrenceID,
            postedAt: Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)), revision: capturedRevision,
            rate: quote?.rate, source: quote?.source), backupLabel: backupLabel, validatingCompanion: {
                try (preferences as? LedgerFilePreferences)?.verifyRevisionTokenUnderDirectoryLock(preferenceRevision)
            })
        storedDocument = document
        if activeBookID == targetBookID { publishActiveBookEntries() }
        publishRecurringPlans()
        return nil
    }

    var recurringLedgerPath: String { fileURL.resolvingSymlinksInPath().standardizedFileURL.path }

    public func setAutomaticRecurringExecution(_ enabled: Bool, bookID: UUID) -> String? {
        guard storageUsable, !LedgerBackupRestore.isRestoredCopy(fileURL), activeBookID == bookID, activeBook?.isArchived == false else {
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
        return nil
    }

    @discardableResult
    public func authorizeDefaultAutomaticRecurringIfUnset() -> String? {
        guard storageUsable,
              !LedgerBackupRestore.isRestoredCopy(fileURL),
              preferences.object(forKey: LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey) == nil,
              let bookID = activeBookID ?? books.first(where: { !$0.isArchived })?.id else {
            return nil
        }
        return setAutomaticRecurringExecution(true, bookID: bookID)
    }

    public func recurringFailureDetail(_ failure: LedgerRecurringFailure) -> String {
        let book = books.first { $0.id == failure.bookID }?.name ?? "账本"
        let plan = storedDocument.recurringPlans?.first { $0.id == failure.planID }
        let calendar = plan.flatMap { try? LedgerRecurringDomain.calendar(timeZoneIdentifier: $0.timeZoneIdentifier) }
        let key = calendar.map { LedgerRecurringDomain.dayKey(failure.dueAt, calendar: $0) } ?? ""
        return "\(book) / \(plan?.name ?? "周期计划") · \(key) · \(failure.reason)"
    }

    private var recurringDirectory: String {
        fileURL.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
    }

    public func endRecurringForegroundSession() {
        let key = recurringDirectory
        if let session = RecurringSession.directories[key] {
            session.ended = true
            if !session.running { RecurringSession.directories[key] = nil }
        }
    }

    @MainActor private final class Round {
        let session: RecurringSession
        let now: Date
        let books: Set<UUID>
        let plans: [LedgerRecurringPlan]
        var quotes: [QuoteKey: RecurringQuote] = [:]
        var custom: [String: String] = [:]
        var failures: [LedgerRecurringFailure] = []
        var cursor = 0
        var posted = 0
        var stopped: String?

        init(session: RecurringSession, now: Date, books: Set<UUID>, plans: [LedgerRecurringPlan]) {
            self.session = session
            self.now = now
            self.books = books
            self.plans = plans
        }
    }

    private func authorizedRecurringBooks() throws -> Set<UUID> {
        if let error = preferences.lastErrorMessage { throw LedgerFilePreferenceError.unresolvedSaveFailure(error) }
        let key = LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey
        guard let value = preferences.object(forKey: key) else { return [] }
        guard let data = value as? Data,
              let auth = try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.AutomaticRecurringExecution.self, from: data),
              auth.isValid else { throw LedgerFilePreferenceError.invalidStagedBytes }
        guard auth.ledgerPath == recurringLedgerPath else { return [] }
        return Set(auth.bookIDs).intersection(automaticallyExecutingRecurringBooks)
            .intersection(storedDocument.books.filter { !$0.isArchived }.map(\.id))
    }

    // Atomic replacement can otherwise overwrite a read-only ledger in a writable directory.
    private var allowsAutomaticPosting: Bool {
        storageUsable && !LedgerBackupRestore.isRestoredCopy(fileURL) &&
            FileManager.default.isWritableFile(atPath: fileURL.path) &&
            FileManager.default.isWritableFile(atPath: recurringDirectory)
    }

    private func beginRound(now: Date, continuing: Bool) -> Round? {
        let key = recurringDirectory
        guard allowsAutomaticPosting,
              RecurringSession.directories[key]?.running != true else { return nil }
        let session = RecurringSession.directories[key] ?? RecurringSession()
        RecurringSession.directories[key] = session
        session.running = true
        if continuing { session.attempts = 0; session.counts.removeAll() }
        do {
            let authorized = try authorizedRecurringBooks()
            let plans = (storedDocument.recurringPlans ?? []).filter {
                authorized.contains($0.bookID) && !$0.isPaused && !$0.isFinished && $0.pendingOccurrenceID != nil &&
                    LedgerRecurringDomain.hasDueDate($0, now: now)
            }.sorted { ($0.bookID.uuidString, $0.id.uuidString) < ($1.bookID.uuidString, $1.id.uuidString) }
            let round = Round(session: session, now: now, books: authorized, plans: plans)
            if !plans.isEmpty {
                try LedgerRecurringLedger.validate(storedDocument)
                _ = try (preferences as? LedgerFilePreferences)?.checkedRevisionToken()
            }
            var frozen = Set<QuoteKey>()
            for plan in plans {
                guard let code = plan.foreignAmount?.currencyCode else { continue }
                let key = QuoteKey(book: plan.bookID, currency: code)
                guard frozen.insert(key).inserted else { continue }
                round.custom[code] = customRate(for: code)
                round.quotes[key] = referenceQuote(code, bookID: plan.bookID, now: now)
            }
            return round
        } catch {
            session.running = false
            recurringExecutionMessage = "自动补记已停止 · " + error.localizedDescription
            return nil
        }
    }

    /// Exactly one attempt per step, rotating through the stable snapshot of plan IDs.
    private func step(_ round: Round) -> Bool {
        let session = round.session
        guard !session.ended else { return false }
        guard allowsAutomaticPosting else {
            round.stopped = "自动补记已停止 · 账本不可写"
            return false
        }
        do {
            guard try authorizedRecurringBooks() == round.books else { return false }
            for _ in round.plans.indices {
                let initial = round.plans[round.cursor]
                round.cursor = (round.cursor + 1) % round.plans.count
                guard !session.limited(initial.id), !round.failures.contains(where: { $0.planID == initial.id }),
                      let plan = storedDocument.recurringPlans?.first(where: { $0.id == initial.id }),
                      plan.bookID == initial.bookID, plan.semanticRevision == initial.semanticRevision,
                      !plan.isPaused, !plan.isFinished, let token = plan.pendingOccurrenceID, let due = plan.nextDueAt,
                      LedgerRecurringDomain.hasDueDate(plan, now: round.now) else { continue }
                session.attempts += 1
                session.counts[plan.id, default: 0] += 1
                func fail(_ reason: String) {
                    round.failures.append(.init(bookID: plan.bookID, planID: plan.id, dueAt: due, reason: reason))
                }
                guard round.now >= plan.updatedAt else { fail("设备时间早于上次计划变更"); return true }
                let revision = try (preferences as? LedgerFilePreferences)?.checkedRevisionToken()
                var quote: RecurringQuote?
                if let foreign = plan.foreignAmount {
                    let code = foreign.currencyCode
                    guard customRate(for: code) == round.custom[code] else { fail("参考汇率已变化，请重新补记"); return true }
                    quote = round.quotes[.init(book: plan.bookID, currency: code)]
                        ?? .init(rate: foreign.exchangeRate, source: .plan)
                }
                if let error = try postRecurringOccurrence(targetBookID: plan.bookID, planID: plan.id,
                    capturedOccurrenceID: token, capturedRevision: plan.semanticRevision, now: round.now,
                    quote: quote, preferenceRevision: revision) {
                    fail(error)
                } else {
                    round.posted += 1
                }
                return true
            }
        } catch {
            round.stopped = "自动补记已停止 · " + error.localizedDescription
        }
        return false
    }

    private func finish(_ round: Round) -> Int {
        let session = round.session
        session.running = false
        if session.ended {
            RecurringSession.directories[recurringDirectory] = nil
            return round.posted
        }
        let pending = (storedDocument.recurringPlans ?? []).filter {
            automaticallyExecutingRecurringBooks.contains($0.bookID) && !$0.isPaused && !$0.isFinished &&
                LedgerRecurringDomain.hasDueDate($0, now: round.now)
        }
        let limited = pending.contains { session.limited($0.id) }
        let failures = round.failures + recurringFailures.filter { old in
            pending.contains { $0.id == old.planID && $0.nextDueAt == old.dueAt && session.limited($0.id) } &&
                !round.failures.contains { $0.planID == old.planID }
        }
        var messages = [round.stopped].compactMap { $0 }
        if let failure = failures.first {
            let name = pending.first { $0.id == failure.planID }?.name ?? "周期计划"
            let book = books.first { $0.id == failure.bookID }?.name ?? "账本"
            messages.append("\(failures.count) 个计划需处理 · \(book) / \(name) · \(failure.reason)")
        }
        if limited { messages.append("仍有到期账单") }
        let message = messages.isEmpty ? nil : messages.joined(separator: " · ")
        if recurringFailures != failures { recurringFailures = failures }
        if recurringLimitReached != limited { recurringLimitReached = limited }
        if recurringExecutionMessage != message { recurringExecutionMessage = message }
        return round.posted
    }

    @discardableResult
    public func runDueRecurringPlans(now: Date, continuing: Bool = false) -> Int {
        guard let round = beginRound(now: now, continuing: continuing) else { return 0 }
        while step(round) {}
        return finish(round)
    }

    @discardableResult
    public func runForegroundRecurringPlans(now: Date, continuing: Bool = false,
                                            isActive: @MainActor () -> Bool) async -> Int {
        guard isActive(), !Task.isCancelled, let round = beginRound(now: now, continuing: continuing) else { return 0 }
        var attempts = 0
        while !Task.isCancelled, isActive(), step(round) {
            attempts += 1
            if attempts.isMultiple(of: 5) { await Task.yield() }
        }
        return finish(round)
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
            document.entries[index].recurringDayKey = nil
        }
        let backupLabel = prepareRecurringSchema(in: &document)
        if let error = recurringCandidateError(document) { return error }
        do {
            try persistence.save(document, recurringAction: .delete(id), backupLabel: backupLabel)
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
