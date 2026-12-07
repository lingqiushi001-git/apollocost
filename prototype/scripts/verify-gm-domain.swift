import Foundation

@main
struct VerifyGMDomain {
    static var checks = 0
    static let bookID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let tagID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }()
    static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 13) -> Date {
        var parts = DateComponents()
        parts.calendar = calendar; parts.timeZone = calendar.timeZone
        parts.year = year; parts.month = month; parts.day = day; parts.hour = hour
        return calendar.date(from: parts)!
    }
    static let now = date(2026, 11, 16)
    static let accounts = [LedgerInstallmentAccountSnapshot(
        id: accountID, bookID: bookID, kind: .credit, typeIdentifier: "信用卡",
        currencyCode: "CNY", creditLimitMinor: 10_000, balanceMinor: 0,
        isArchived: false, isHidden: false, selectableForRecords: true
    )]
    static let categories = [LedgerInstallmentCategorySnapshot(
        id: categoryID, bookID: bookID, kind: .expense, isArchived: false
    )]

    static func expect(_ ok: Bool, _ label: String) {
        guard ok else { fputs("FAIL: \(label)\n", stderr); exit(1) }
        checks += 1
    }
    static func rejects(_ body: () throws -> Void, _ label: String) {
        do { try body(); expect(false, label) }
        catch { expect(true, label) }
    }
    static func draft(
        id: UUID = UUID(), name: String = "GM fixture", principal: Int64 = 100,
        interest: Int64 = 0, terms: Int = 1, start: Int = 1, note: String = "未设置备注",
        reimbursable: Bool? = false, excludeIncome: Bool? = false,
        excludeBudget: Bool? = false, tagIDs: [UUID]? = [], noteEmpty: Bool? = nil,
        rounding: String = "half-up-2dp-remainder-first", booking: String = "period",
        occupancy: String = "period", precision: Int = 2,
        principalDebt: LedgerInstallmentDebtMode? = nil,
        interestDebt: LedgerInstallmentDebtMode? = nil
    ) -> LedgerInstallmentPlanDraft {
        LedgerInstallmentPlanDraft(
            id: id, bookID: bookID, name: name, creditAccountID: accountID, categoryID: categoryID,
            principalMinor: principal, termCount: terms, interestMinor: interest,
            roundingMode: rounding, interestBookingMode: booking,
            interestCreditOccupancyMode: occupancy, startTerm: start,
            firstPlannedAt: date(2026, 12, 16), note: note, precisionDigits: precision,
            principalDebtMode: principalDebt, interestDebtMode: interestDebt,
            isReimbursable: reimbursable, excludeFromIncomeExpense: excludeIncome,
            excludeFromBudget: excludeBudget, tagIDs: tagIDs, noteIsExplicitlyEmpty: noteEmpty
        )
    }
    static func make(_ value: LedgerInstallmentPlanDraft) throws -> LedgerInstallmentPlan {
        try LedgerInstallmentDomain.makePlan(
            from: value, activeBookID: bookID, bookIDs: [bookID], accounts: accounts,
            categories: categories, existingPlans: [], entries: [], now: now, calendar: calendar
        )
    }
    static func entry(_ value: LedgerInstallmentEntrySnapshot) -> LedgerEntry {
        var result = LedgerEntry(
            id: value.id, date: value.date, kind: .expense, amountMinor: value.amountMinor,
            accountID: value.accountID, category: value.installmentComponent == .interest ? "分期利息" : "购物",
            note: value.note, bookID: value.bookID, categoryID: value.categoryID,
            tagIDs: value.tagIDs, currencyCode: value.currencyCode,
            excludeFromIncomeExpense: value.excludeFromIncomeExpense,
            excludeFromBudget: value.excludeFromBudget, isReimbursable: value.isReimbursable,
            reimbursementStatus: value.isReimbursable ? .pending : .none
        )
        result.installmentPlanID = value.installmentPlanID
        result.installmentTermID = value.installmentTermID
        result.installmentComponent = value.installmentComponent
        result.retainedInstallmentContext = value.retainedInstallmentContext
        return result
    }
    static func document(_ plans: [LedgerInstallmentPlan], entries: [LedgerEntry] = [], schema: Int) -> LedgerDocument {
        let book = LedgerBook(id: bookID, name: "GM 虚构账本", createdAt: now)
        var account = LedgerAccount(id: accountID, name: "GM 虚构信用卡", openingBalanceMinor: 0,
                                    bookID: bookID, kind: .credit, openingBalanceDate: now, creditLimitMinor: 10_000)
        account.typeIdentifier = "信用卡"
        let category = LedgerCategory(id: categoryID, bookID: bookID, name: "购物", kind: .expense)
        let tag = LedgerTag(id: tagID, bookID: bookID, name: "家庭")
        return LedgerDocument(schemaVersion: schema, books: [book], accounts: [account],
                              categories: [category], tags: [tag], entries: entries, installmentPlans: plans)
    }
    static func edit(_ plan: LedgerInstallmentPlan, _ metadata: LedgerInstallmentPlanMetadataDraft,
                     plans: [LedgerInstallmentPlan]? = nil) throws -> [LedgerInstallmentPlan] {
        try LedgerInstallmentDomain.updatingUnpostedMetadata(
            expectedPlan: plan, metadata: metadata, plans: plans ?? [plan], entries: [],
            bookIDs: [bookID], accounts: accounts, categories: categories, now: date(2026, 11, 17), calendar: calendar
        )
    }

    static func main() throws {
        try fullMetadataEditIsAtomic()
        try explicitEmptyNoteAndSchema25()
        try legacyNoteWrapperAndCorePreservation()
        print("PASS: \(checks) GM-focused domain/adapter assertions across 3 groups")
    }

    static func fullMetadataEditIsAtomic() throws {
        let plan = try make(draft())
        expect(LedgerInstallmentDomain.canUpdateUnpostedMetadata(plan), "default wholly-unposted plan can edit metadata")
        let metadata = LedgerInstallmentPlanMetadataDraft(
            isReimbursable: true, excludeFromIncomeExpense: true, excludeFromBudget: true,
            tagIDs: [tagID], note: "GM 修改后的备注"
        )
        let updated = try edit(plan, metadata)[0]
        expect(updated.isReimbursable == true && updated.excludeFromIncomeExpense == true
               && updated.excludeFromBudget == true && updated.tagIDs == [tagID]
               && updated.note == "GM 修改后的备注" && updated.noteIsExplicitlyEmpty == nil,
               "one metadata edit stores all three flags, tag, and note")
        expect(updated.id == plan.id && updated.bookID == plan.bookID && updated.createdAt == plan.createdAt
               && updated.terms == plan.terms && updated.principalMinor == plan.principalMinor
               && updated.interestMinor == plan.interestMinor && updated.creditAccountID == plan.creditAccountID
               && updated.categoryID == plan.categoryID,
               "metadata-only edit preserves plan identity, economics, references, dates, and term IDs")

        let before = document([plan], schema: 13)
        let after = document([updated], schema: 24)
        try LedgerInstallmentLedger.validateTransition(from: before, to: after, allowPlanRemoval: false,
            allowingLifecycleAction: .updateUnpostedMetadata(planID: plan.id, expectedPlan: plan))
        expect(true, "explicit metadata action accepts only the target plan metadata update")

        var mixed = after
        mixed.installmentPlans![0].name += " core-change"
        rejects({ try LedgerInstallmentLedger.validateTransition(from: before, to: mixed,
            allowPlanRemoval: false, allowingLifecycleAction: .updateUnpostedMetadata(planID: plan.id, expectedPlan: plan)) },
            "metadata lifecycle action rejects mixed core changes")

        var stale = plan
        stale.name += " stale"
        rejects({ _ = try edit(stale, metadata, plans: [plan]) }, "metadata edit rejects stale expected snapshot")

        let noteUntouched = LedgerInstallmentPlanMetadataDraft(
            isReimbursable: false, excludeFromIncomeExpense: false, excludeFromBudget: true,
            tagIDs: [], note: nil
        )
        let clearedFlags = try edit(updated, noteUntouched)[0]
        expect(clearedFlags.isReimbursable == false && clearedFlags.excludeFromIncomeExpense == false
               && clearedFlags.excludeFromBudget == true && clearedFlags.tagIDs == nil
               && clearedFlags.note == updated.note && clearedFlags.noteIsExplicitlyEmpty == nil,
               "untouched note stays unchanged while flags and tags can be cleared")

        let duplicateTags = LedgerInstallmentPlanMetadataDraft(
            isReimbursable: false, excludeFromIncomeExpense: false, excludeFromBudget: false,
            tagIDs: [tagID, tagID], note: nil
        )
        rejects({ _ = try edit(plan, duplicateTags) }, "metadata update rejects duplicate tags")

        let badDraft = draft(note: "no explicit clear", noteEmpty: true)
        rejects({ _ = try make(badDraft) }, "explicit-empty marker cannot accompany nonempty plan note")
    }

    static func explicitEmptyNoteAndSchema25() throws {
        let plan = try make(draft(note: "原备注", reimbursable: true,
                                  excludeIncome: true, excludeBudget: true, tagIDs: [tagID]))
        let before = document([plan], schema: 24)
        let clearedMetadata = LedgerInstallmentPlanMetadataDraft(
            isReimbursable: false, excludeFromIncomeExpense: false, excludeFromBudget: false,
            tagIDs: [], note: ""
        )
        let cleared = try edit(plan, clearedMetadata)[0]
        expect(cleared.note.isEmpty && cleared.noteIsExplicitlyEmpty == true,
               "explicitly clearing a saved note records a marker distinct from never-set note")
        expect(LedgerInstallmentLedger.requiredSchemaVersion(for: cleared) == 25,
               "explicit-empty marker requires schema 25")
        let tooOld = document([cleared], schema: 24)
        rejects({ try LedgerInstallmentLedger.validate(tooOld) }, "schema 24 cannot erase explicit-empty plan display state")
        let after = document([cleared], schema: 25)
        try LedgerInstallmentLedger.validateTransition(from: before, to: after, allowPlanRemoval: false,
            allowingLifecycleAction: .updateUnpostedMetadata(planID: plan.id, expectedPlan: plan))
        expect(true, "metadata transaction upgrades schema 24 to 25 when setting explicit empty")
        try LedgerInstallmentLedger.validate(after)

        let encoded = try JSONEncoder().encode(plan)
        let object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        expect(object["noteIsExplicitlyEmpty"] == nil,
               "legacy/unset note does not emit the schema-25 marker")
        let decoded = try JSONDecoder().decode(LedgerInstallmentPlan.self, from: encoded)
        expect(decoded.noteIsExplicitlyEmpty == nil, "old plan JSON decodes with unset note marker")

        var invalidMarker = cleared
        invalidMarker.note = "text but marked empty"
        rejects({ try LedgerInstallmentDomain.validateGraph(plans: [invalidMarker], entries: [],
            bookIDs: [bookID], accounts: accounts, categories: categories, calendar: calendar) },
            "marker is invalid if plan note is nonempty")

        let posted = try LedgerInstallmentDomain.postTerms(
            planID: cleared.id, capturedTermIDs: [cleared.terms[0].id], plans: [cleared], entries: [],
            bookIDs: [bookID], accounts: accounts, categories: categories, now: now, calendar: calendar
        )
        expect(posted.newEntries.count == 1 && posted.newEntries[0].note.isEmpty,
               "posting an explicitly cleared note preserves the raw empty ledger note")
        try LedgerInstallmentDomain.validateGraph(plans: posted.plans, entries: posted.entries,
            bookIDs: [bookID], accounts: accounts, categories: categories, calendar: calendar)
        let postedDoc = document(posted.plans, entries: posted.entries.map(entry), schema: 25)
        try LedgerInstallmentLedger.validateTransition(from: after, to: postedDoc, allowPlanRemoval: false)
        expect(true, "schema-25 memo owner row remains valid and linked to the cleared-note plan")

        var oldSchema = after
        oldSchema.schemaVersion = 24
        oldSchema.installmentPlans![0].noteIsExplicitlyEmpty = nil
        oldSchema.installmentPlans![0].note = ""
        try LedgerInstallmentLedger.validate(oldSchema)
        expect(true, "schema-24 empty-but-unset note keeps its original meaning")
    }

    static func legacyNoteWrapperAndCorePreservation() throws {
        let plan = try make(draft(name: "GL wrapper", note: "旧备注", reimbursable: true,
                                  excludeIncome: true, excludeBudget: true, tagIDs: [tagID]))
        let wrapped = try LedgerInstallmentDomain.updatingUnpostedNote(
            expectedPlan: plan, newNote: "", plans: [plan], entries: [], bookIDs: [bookID],
            accounts: accounts, categories: categories, now: date(2026, 11, 17), calendar: calendar
        )[0]
        expect(wrapped.note.isEmpty && wrapped.noteIsExplicitlyEmpty == true
               && wrapped.isReimbursable == plan.isReimbursable
               && wrapped.excludeFromIncomeExpense == plan.excludeFromIncomeExpense
               && wrapped.excludeFromBudget == plan.excludeFromBudget && wrapped.tagIDs == plan.tagIDs,
               "legacy GL note-only wrapper marks explicit clear without changing other metadata")
        let wrappedBefore = document([plan], schema: 24)
        let wrappedAfter = document([wrapped], schema: 25)
        try LedgerInstallmentLedger.validateTransition(from: wrappedBefore, to: wrappedAfter,
            allowPlanRemoval: false, allowingLifecycleAction: .updateUnpostedNote(planID: plan.id, expectedPlan: plan))
        expect(true, "legacy note-only lifecycle action can make the schema-25 note transition")

        let restoredNote = try LedgerInstallmentDomain.updatingUnpostedNote(
            expectedPlan: wrapped, newNote: "恢复备注", plans: [wrapped], entries: [], bookIDs: [bookID],
            accounts: accounts, categories: categories, now: date(2026, 11, 18), calendar: calendar
        )[0]
        expect(restoredNote.note == "恢复备注" && restoredNote.noteIsExplicitlyEmpty == nil,
               "writing nonempty note clears the explicit-empty marker")

        let coreDraft = draft(id: wrapped.id, name: "改核心仍保留状态", principal: 200,
                              note: wrapped.note, reimbursable: wrapped.isReimbursable,
                              excludeIncome: wrapped.excludeFromIncomeExpense,
                              excludeBudget: wrapped.excludeFromBudget, tagIDs: wrapped.tagIDs,
                              noteEmpty: wrapped.noteIsExplicitlyEmpty)
        let coreUpdated = try LedgerInstallmentDomain.replacingUnpostedPlanCore(
            expectedPlan: wrapped, draft: coreDraft, plans: [wrapped], entries: [], bookIDs: [bookID],
            accounts: accounts, categories: categories, now: date(2026, 11, 19), calendar: calendar
        )[0]
        expect(coreUpdated.noteIsExplicitlyEmpty == true && coreUpdated.note.isEmpty
               && coreUpdated.id == wrapped.id && coreUpdated.createdAt == wrapped.createdAt,
               "GK core replacement preserves explicit-empty note marker and plan identity")
        let coreBefore = document([wrapped], schema: 25)
        let coreAfter = document([coreUpdated], schema: 25)
        try LedgerInstallmentLedger.validateTransition(from: coreBefore, to: coreAfter, allowPlanRemoval: false,
            allowingLifecycleAction: .replaceUnpostedCore(planID: wrapped.id, expectedPlan: wrapped))
        expect(true, "core replacement adapter accepts unchanged note marker only")

        let posted = try LedgerInstallmentDomain.postTerms(
            planID: wrapped.id, capturedTermIDs: [wrapped.terms[0].id], plans: [wrapped], entries: [],
            bookIDs: [bookID], accounts: accounts, categories: categories, now: now, calendar: calendar
        )
        expect(!LedgerInstallmentDomain.canUpdateUnpostedMetadata(posted.plans[0]),
               "full metadata editor closes after actual posting")
        rejects({ _ = try LedgerInstallmentDomain.updatingUnpostedMetadata(
            expectedPlan: posted.plans[0], metadata: LedgerInstallmentPlanMetadataDraft(
                isReimbursable: false, excludeFromIncomeExpense: false, excludeFromBudget: false,
                tagIDs: [], note: "too late"
            ), plans: posted.plans, entries: posted.entries, bookIDs: [bookID],
            accounts: accounts, categories: categories, now: now, calendar: calendar
        ) }, "metadata update after owner entry is rejected")
    }
}
