import Foundation

@main
struct VerifyRecurringMetadataGN {
    static var assertions = 0
    static let timestamp = Date(timeIntervalSince1970: 1_800_000_000)

    static func main() throws {
        let fixture = makeDocument()
        let book = fixture.books[0]
        let cash = fixture.accounts.first { $0.kind == .cash }!
        let category = fixture.categories.first { $0.bookID == book.id && $0.name == "餐饮" && $0.kind == .expense }!
        let context = LedgerRecurringLedger.context(in: fixture, activeBookID: book.id)
        let start = timestamp.addingTimeInterval(86_400)
        let tagA = fixture.tags[0].id
        let tagB = fixture.tags[1].id

        // Legacy-shaped plans keep nil defaults and remain readable after JSON roundtrip.
        var legacyDraft = draft(bookID: book.id, accountID: cash.id, categoryID: category.id,
                                startAt: start, name: "旧周期")
        legacyDraft.isReimbursable = false
        legacyDraft.excludeFromIncomeExpense = false
        legacyDraft.excludeFromBudget = false
        legacyDraft.tagIDs = []
        let legacyPlan = try LedgerRecurringDomain.makePlan(
            from: legacyDraft, context: context, existingPlans: [], now: timestamp
        )
        try check(legacyPlan.isReimbursable == nil && legacyPlan.excludeFromIncomeExpense == nil &&
                  legacyPlan.excludeFromBudget == nil && legacyPlan.tagIDs == nil,
                  "legacy false/empty defaults canonicalize to nil")
        try check(LedgerRecurringLedger.requiredSchemaVersion(for: legacyPlan) == 45,
                  "default daily plan requires v45")
        let encodedLegacy = try JSONEncoder().encode(legacyPlan)
        let legacyObject = try JSONSerialization.jsonObject(with: encodedLegacy) as! [String: Any]
        try check(["isReimbursable", "excludeFromIncomeExpense", "excludeFromBudget", "tagIDs"]
                  .allSatisfy { legacyObject[$0] == nil },
                  "legacy default JSON omits the new optional metadata keys")
        let decodedLegacy = try JSONDecoder().decode(LedgerRecurringPlan.self, from: encodedLegacy)
        try check(decodedLegacy == legacyPlan, "legacy plan JSON roundtrips exactly")

        // Full metadata creation canonicalizes tag order and requires schema 45.
        var metadataDraft = draft(bookID: book.id, accountID: cash.id, categoryID: category.id,
                                  startAt: start, name: "虚构周期GN")
        metadataDraft.isReimbursable = true
        metadataDraft.excludeFromIncomeExpense = true
        metadataDraft.excludeFromBudget = true
        metadataDraft.tagIDs = [tagB, tagA]
        let createdPlan = try LedgerRecurringDomain.makePlan(
            from: metadataDraft, context: context, existingPlans: [], now: timestamp
        )
        let sortedSelectedTags = [tagA, tagB].sorted { $0.uuidString < $1.uuidString }
        try check(createdPlan.isReimbursable == true && createdPlan.excludeFromIncomeExpense == true &&
                  createdPlan.excludeFromBudget == true && createdPlan.tagIDs == sortedSelectedTags,
                  "metadata creation stores the selected flags and deterministically sorted tags")
        try check(LedgerRecurringLedger.requiredSchemaVersion(for: createdPlan) == 45,
                  "any nondefault recurring metadata requires schema 45")

        var createdDocument = fixture
        createdDocument.schemaVersion = 45
        createdDocument.importHistory = []
        createdDocument.screenshotImportReceipts = []
        createdDocument.recurringPlans = [createdPlan]
        try LedgerRecurringLedger.validateTransition(
            from: fixture, to: createdDocument, action: .create(createdPlan.id)
        )
        try check(createdDocument.entries == fixture.entries && createdDocument.accounts == fixture.accounts,
                  "metadata plan creation does not change existing ledger entries or account balances")

        let reimbursableToken = try unwrap(createdPlan.pendingOccurrenceID, "reimbursable occurrence")
        let reimbursablePost = try LedgerRecurringDomain.postNext(
            planID: createdPlan.id, capturedOccurrenceID: reimbursableToken, plans: [createdPlan],
            context: context, now: start.addingTimeInterval(60)
        )
        let reimbursableOccurrence = reimbursablePost.occurrence!
        var reimbursableOwner = LedgerEntry(
            id: reimbursableOccurrence.entryID, date: reimbursableOccurrence.scheduledAt, kind: .expense,
            amountMinor: createdPlan.amountMinor, accountID: createdPlan.accountID,
            category: "餐饮", note: createdPlan.note, bookID: createdPlan.bookID,
            categoryID: createdPlan.categoryID, tagIDs: createdPlan.tagIDs ?? [],
            excludeFromIncomeExpense: true, excludeFromBudget: true,
            isReimbursable: true, reimbursementStatus: .pending, reimbursementAmountMinor: 0,
            createdAt: reimbursableOccurrence.postedAt, updatedAt: reimbursableOccurrence.postedAt
        )
        reimbursableOwner.recurringPlanID = createdPlan.id
        reimbursableOwner.recurringOccurrenceID = reimbursableOccurrence.id
        reimbursableOwner.recurringDayKey = reimbursableOccurrence.scheduledDayKey
        var reimbursableDocument = createdDocument
        reimbursableDocument.entries.append(reimbursableOwner)
        reimbursableDocument.recurringPlans = reimbursablePost.plans
        try LedgerRecurringLedger.validateTransition(
            from: createdDocument, to: reimbursableDocument,
            action: .post(planID: createdPlan.id, occurrenceID: reimbursableOccurrence.id, postedAt: reimbursableOccurrence.postedAt, revision: createdPlan.semanticRevision)
        )
        try check(reimbursableOwner.isReimbursable && reimbursableOwner.reimbursementStatus == .pending &&
                  reimbursableOwner.reimbursementAmountMinor == 0 && reimbursableOwner.tagIDs == createdPlan.tagIDs,
                  "reimbursable occurrence owner receives pending state and selected tags")

        var underVersion = createdDocument
        underVersion.schemaVersion = 25
        try expectFailure("metadata is rejected below schema 45") {
            try LedgerRecurringLedger.validate(underVersion)
        }

        // Duplicate, missing, cross-book, archived-new, and malformed persisted tags fail closed.
        var invalidDraft = metadataDraft
        invalidDraft.id = UUID()
        invalidDraft.tagIDs = [tagA, tagA]
        try expectFailure("duplicate selected tag is rejected") {
            _ = try LedgerRecurringDomain.makePlan(from: invalidDraft, context: context,
                                                   existingPlans: [], now: timestamp)
        }
        invalidDraft.tagIDs = [UUID()]
        try expectFailure("missing selected tag is rejected") {
            _ = try LedgerRecurringDomain.makePlan(from: invalidDraft, context: context,
                                                   existingPlans: [], now: timestamp)
        }
        let otherBook = LedgerBook(name: "第二虚构账本", sortOrder: 1)
        var crossBookTag = LedgerTag(bookID: otherBook.id, name: "跨账本标签")
        crossBookTag.sharedAcrossBooks = false
        var crossBookContext = context
        crossBookContext.bookIDs.insert(otherBook.id)
        crossBookContext.tags.append(LedgerRecurringTagSnapshot(
            id: crossBookTag.id, bookID: crossBookTag.bookID, isArchived: false, sharedAcrossBooks: false
        ))
        invalidDraft.tagIDs = [crossBookTag.id]
        try expectFailure("non-shared tag from another book is rejected") {
            _ = try LedgerRecurringDomain.makePlan(from: invalidDraft, context: crossBookContext,
                                                   existingPlans: [], now: timestamp)
        }
        crossBookContext.tags[crossBookContext.tags.count - 1].sharedAcrossBooks = true
        let sharedPlan = try LedgerRecurringDomain.makePlan(
            from: invalidDraft, context: crossBookContext, existingPlans: [], now: timestamp
        )
        try check(sharedPlan.tagIDs == [crossBookTag.id], "available shared tag can be selected across books")

        var archivedContext = context
        archivedContext.tags[0].isArchived = true
        invalidDraft.tagIDs = [tagA]
        try expectFailure("new plan cannot select an archived tag") {
            _ = try LedgerRecurringDomain.makePlan(from: invalidDraft, context: archivedContext,
                                                   existingPlans: [], now: timestamp)
        }
        try expectFailure("persisted duplicate tags are rejected") {
            var malformed = createdPlan
            malformed.tagIDs = [tagA, tagA]
            try LedgerRecurringDomain.validateGraph([malformed], context: context)
        }

        // An existing reference survives tag archival, while other metadata edits still rotate the token.
        var archivedDocument = createdDocument
        archivedDocument.tags[0].isArchived = true
        try LedgerRecurringLedger.validate(archivedDocument)
        var replacementDraft = metadataDraft
        replacementDraft.id = createdPlan.id
        replacementDraft.name = "修改后周期GN"
        replacementDraft.isReimbursable = false
        replacementDraft.excludeFromIncomeExpense = false
        replacementDraft.excludeFromBudget = true
        let changedPlans = try LedgerRecurringDomain.replaceUnexecutedPlan(
            planID: createdPlan.id, draft: replacementDraft,
            plans: [createdPlan], context: LedgerRecurringLedger.context(in: archivedDocument, activeBookID: book.id),
            now: timestamp.addingTimeInterval(10)
        )
        let changedPlan = changedPlans[0]
        try check(changedPlan.createdAt == createdPlan.createdAt && changedPlan.id == createdPlan.id &&
                  changedPlan.occurrences.isEmpty && changedPlan.tagIDs == createdPlan.tagIDs,
                  "metadata update preserves identity, creation time, history, and an archived existing tag")
        try check(changedPlan.isReimbursable == nil && changedPlan.excludeFromIncomeExpense == nil &&
                  changedPlan.excludeFromBudget == true && changedPlan.pendingOccurrenceID == createdPlan.pendingOccurrenceID && changedPlan.semanticRevision == 1,
                  "metadata edit canonicalizes false values and invalidates the old pending confirmation")
        var changedDocument = archivedDocument
        changedDocument.recurringPlans = changedPlans
        try LedgerRecurringLedger.validateTransition(
            from: archivedDocument, to: changedDocument, action: .update(createdPlan.id)
        )
        try check(changedDocument.entries == archivedDocument.entries && changedDocument.accounts == archivedDocument.accounts,
                  "metadata edit leaves all existing financial rows and account balances unchanged")

        // Pause/resume retain metadata. Posting produces one exact owner row; retries are non-mutating.
        let pausedPlans = try LedgerRecurringDomain.pause(
            planID: changedPlan.id, plans: changedPlans,
            context: LedgerRecurringLedger.context(in: changedDocument, activeBookID: book.id),
            now: timestamp.addingTimeInterval(20)
        )
        try check(pausedPlans[0].tagIDs == changedPlan.tagIDs && pausedPlans[0].excludeFromBudget == true &&
                  pausedPlans[0].isReimbursable == nil,
                  "pause preserves recurring metadata")
        let resumedPlans = try LedgerRecurringDomain.resume(
            planID: changedPlan.id, plans: pausedPlans,
            context: LedgerRecurringLedger.context(in: changedDocument, activeBookID: book.id),
            now: timestamp.addingTimeInterval(30)
        )
        try check(resumedPlans[0].tagIDs == changedPlan.tagIDs && resumedPlans[0].pendingOccurrenceID == changedPlan.pendingOccurrenceID,
                  "resume preserves metadata and pending occurrence")
        let beforePost = resumedPlans
        let token = try unwrap(changedPlan.pendingOccurrenceID, "pending occurrence")
        let posted = try LedgerRecurringDomain.postNext(
            planID: changedPlan.id, capturedOccurrenceID: token, capturedRevision: changedPlan.semanticRevision, plans: resumedPlans,
            context: LedgerRecurringLedger.context(in: changedDocument, activeBookID: book.id),
            now: start.addingTimeInterval(60)
        )
        try check(resumedPlans == beforePost && posted.plans[0].tagIDs == changedPlan.tagIDs &&
                  posted.plans[0].excludeFromBudget == true && posted.plans[0].occurrences.count == 1,
                  "posting changes only the returned candidate and preserves plan metadata")
        let retry = try LedgerRecurringDomain.postNext(
            planID: changedPlan.id, capturedOccurrenceID: token, capturedRevision: changedPlan.semanticRevision, plans: posted.plans,
            context: LedgerRecurringLedger.context(in: changedDocument, activeBookID: book.id),
            now: start.addingTimeInterval(61)
        )
        try check(retry.wasIdempotentNoOp && retry.plans == posted.plans,
                  "replaying a posted occurrence is an exact no-op")

        let occurrence = posted.occurrence!
        var owner = LedgerEntry(
            id: occurrence.entryID, date: occurrence.scheduledAt, kind: .expense,
            amountMinor: changedPlan.amountMinor, accountID: changedPlan.accountID,
            category: "餐饮", note: changedPlan.note, bookID: changedPlan.bookID,
            categoryID: changedPlan.categoryID, tagIDs: changedPlan.tagIDs ?? [],
            excludeFromIncomeExpense: changedPlan.excludeFromIncomeExpense == true,
            excludeFromBudget: changedPlan.excludeFromBudget == true,
            isReimbursable: changedPlan.isReimbursable == true,
            reimbursementStatus: changedPlan.isReimbursable == true ? .pending : .none,
            reimbursementAmountMinor: 0, createdAt: occurrence.postedAt, updatedAt: occurrence.postedAt
        )
        owner.recurringPlanID = changedPlan.id
        owner.recurringOccurrenceID = occurrence.id
        owner.recurringDayKey = occurrence.scheduledDayKey
        var postedDocument = changedDocument
        postedDocument.entries.append(owner)
        postedDocument.recurringPlans = posted.plans
        try LedgerRecurringLedger.validateTransition(
            from: changedDocument, to: postedDocument,
            action: .post(planID: changedPlan.id, occurrenceID: occurrence.id, postedAt: occurrence.postedAt, revision: changedPlan.semanticRevision)
        )
        try check(owner.tagIDs == changedPlan.tagIDs && owner.excludeFromBudget &&
                  !owner.excludeFromIncomeExpense && !owner.isReimbursable && owner.reimbursementStatus == .none,
                  "generated owner row inherits the configured tags and flags")

        var badOwner = postedDocument
        badOwner.entries[badOwner.entries.count - 1].tagIDs = []
        try expectFailure("owner row with missing inherited tags fails validation") {
            try LedgerRecurringLedger.validate(badOwner)
        }
        badOwner = postedDocument
        badOwner.entries[badOwner.entries.count - 1].excludeFromBudget = false
        try expectFailure("owner row with mismatched exclusion flag fails validation") {
            try LedgerRecurringLedger.validate(badOwner)
        }

        var deletedDocument = postedDocument
        deletedDocument.recurringPlans = []
        deletedDocument.entries[deletedDocument.entries.count - 1].recurringPlanID = nil
        deletedDocument.entries[deletedDocument.entries.count - 1].recurringOccurrenceID = nil
        deletedDocument.entries[deletedDocument.entries.count - 1].recurringDayKey = nil
        try LedgerRecurringLedger.validateTransition(
            from: postedDocument, to: deletedDocument, action: .delete(changedPlan.id)
        )
        let unlinked = deletedDocument.entries.last!
        try check(unlinked.amountMinor == owner.amountMinor && unlinked.tagIDs == owner.tagIDs &&
                  unlinked.isReimbursable == owner.isReimbursable &&
                  deletedDocument.entries.dropLast() == postedDocument.entries.dropLast(),
                  "deleting plan preserves generated financial rows and metadata after unlinking ownership")

        // Explicitly noncanonical persisted values must not bypass the adapter's schema guard.
        var explicitFalse = createdDocument
        explicitFalse.recurringPlans![0].excludeFromBudget = false
        try expectFailure("persisted explicit false is rejected instead of silently becoming legacy default") {
            try LedgerRecurringLedger.validate(explicitFalse)
        }

        print("PASS: \(assertions) focused assertions across GN recurring metadata, tag references, schema, owner propagation, and lifecycle")
    }

    static func makeDocument() -> LedgerDocument {
        var document = LedgerDocument.starter()
        document.schemaVersion = 25
        document.entries = []
        let bookID = document.books[0].id
        let tagA = LedgerTag(bookID: bookID, name: "家庭", sortOrder: 0)
        let tagB = LedgerTag(bookID: bookID, name: "必要", sortOrder: 1)
        document.tags = [tagA, tagB]
        document.recurringPlans = []
        return document
    }

    static func draft(bookID: UUID, accountID: UUID, categoryID: UUID,
                      startAt: Date, name: String) -> LedgerRecurringPlanDraft {
        LedgerRecurringPlanDraft(
            bookID: bookID, name: name, accountID: accountID, categoryID: categoryID,
            amountMinor: 500, note: "虚构备注GN", startAt: startAt,
            totalOccurrences: 2, timeZoneIdentifier: "Etc/UTC"
        )
    }

    static func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        guard try condition() else { throw CheckFailure(label: label) }
        assertions += 1
    }

    static func expectFailure(_ label: String, _ operation: () throws -> Void) throws {
        do { try operation() }
        catch { assertions += 1; return }
        throw CheckFailure(label: label)
    }

    static func unwrap<T>(_ value: T?, _ label: String) throws -> T {
        guard let value else { throw CheckFailure(label: "missing \(label)") }
        return value
    }
}

private struct CheckFailure: Error, CustomStringConvertible {
    var label: String
    var description: String { "FAIL after focused GN checks: \(label)" }
}
