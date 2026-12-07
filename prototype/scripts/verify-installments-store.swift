import Foundation

@main struct InstallmentStoreCheck {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostInstallmentStore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var checks = 0
        var preferenceSuites: [(UserDefaults, String)] = []
        defer { for (suite, name) in preferenceSuites { suite.removePersistentDomain(forName: name) } }
        func expect(_ value: @autoclosure () -> Bool, _ name: String) {
            guard value() else { fputs("FAIL: \(name)\n", stderr); exit(1) }
            checks += 1
        }
        func preferences(_ name: String) -> UserDefaults {
            let suiteName = "ApolloCost.InstallmentTest.\(name).\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            suite.removePersistentDomain(forName: suiteName)
            preferenceSuites.append((suite, suiteName))
            return suite
        }
        func fixture(version: Int = 12, cashID: UUID = UUID(), cardID: UUID = UUID(), bookID: UUID = UUID()) -> LedgerDocument {
            let book = LedgerBook(id: bookID, name: "虚构测试账本")
            let cash = LedgerAccount(id: cashID, name: "现金", openingBalanceMinor: 0, bookID: bookID, kind: .cash)
            var card = LedgerAccount(id: cardID, name: "测试卡", openingBalanceMinor: 0, bookID: bookID, kind: .credit, creditLimitMinor: 10_000)
            card.typeIdentifier = "信用卡"
            let categories = LedgerDocument.defaultCategories(bookID: bookID)
            let apparel = categories.first { $0.name == "服饰" && $0.kind == .expense }!
            let oldEntries = (0..<11).map { offset in
                LedgerEntry(
                    id: UUID(), date: Date(timeIntervalSince1970: 1_700_000_000 + Double(offset)),
                    kind: .expense, amountMinor: Int64(offset + 1), accountID: cashID,
                    category: apparel.name, note: "原流水\(offset + 1)", bookID: bookID,
                    categoryID: apparel.id, createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(offset)),
                    updatedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(offset))
                )
            }
            return LedgerDocument(schemaVersion: version, books: [book], accounts: [cash, card], categories: categories,
                                  tags: [], entries: oldEntries)
        }
        func write(_ document: LedgerDocument, at url: URL) throws {
            try LedgerPersistence(fileURL: url).save(document)
        }
        func read(_ url: URL) throws -> LedgerDocument {
            try LedgerPersistence(fileURL: url).loadOrSeed()
        }
        func makeDraft(_ bookID: UUID, _ accountID: UUID, _ categoryID: UUID, _ firstDate: Date) -> LedgerInstallmentPlanDraft {
            LedgerInstallmentPlanDraft(bookID: bookID, name: "虚构相机分期", creditAccountID: accountID,
                categoryID: categoryID, principalMinor: 1_201, termCount: 3, interestMinor: 4,
                firstPlannedAt: firstDate, note: "隔离验证")
        }
        let sample = fixture()
        let sampleBook = sample.books[0]
        let sampleCash = sample.accounts.first { $0.kind == .cash }!
        let sampleCard = sample.accounts.first { $0.kind == .credit }!
        let apparel = sample.categories.first { $0.name == "服饰" && $0.kind == .expense }!
        let originalEntries = sample.entries
        let originalAccounts = sample.accounts
        let start = Date(timeIntervalSince1970: 1_801_411_440) // 2027-01-31 23:04 UTC
        let now = Date(timeIntervalSince1970: 1_794_816_000)

        // Schema 12 remains at 12 for an ordinary CNY write.
        let oldURL = root.appendingPathComponent("old-v12.json")
        try write(sample, at: oldURL)
        let oldPreferences = preferences("old")
        let oldStore = LedgerStore(fileURL: oldURL, preferences: oldPreferences)
        let ordinary = oldStore.makeDraft(kind: .expense, defaultAccountID: sampleCash.id)
        ordinary.amountText = "0.25"
        ordinary.category = apparel.name
        ordinary.note = "普通支出回归"
        expect(oldStore.save(ordinary) == nil, "ordinary expense still saves to an old schema ledger")
        let oldAfterWrite = try read(oldURL)
        expect(oldAfterWrite.schemaVersion == 12 && oldAfterWrite.installmentPlans == nil,
               "normal v12 write does not upgrade or add installment key")

        let ledgerURL = root.appendingPathComponent("ledger.json")
        try write(sample, at: ledgerURL)
        let prefs = preferences("main")
        let store = LedgerStore(fileURL: ledgerURL, preferences: prefs)
        expect(store.entries.count == 11 && store.accounts.count == 2, "fixture starts with exactly 11 entries and 2 accounts")
        let draft = makeDraft(sampleBook.id, sampleCard.id, apparel.id, start)
        expect(store.createInstallmentPlan(draft, now: now) == nil, "create plan succeeds")
        expect(store.entries.count == 11, "creating a plan creates no ledger entries")
        expect(store.currentInstallmentPlans.count == 1, "new plan is published after save")
        expect(store.balanceMinor(for: sampleCard.id) == 0 && store.assetBalanceMinor(for: sampleCard.id) == 0,
               "pending principal and interest do not affect balance or assets")
        expect(store.estimatedCreditAvailableMinor(for: sampleCard.id) == 8_799, "create reserves only 1201 principal minor units")
        let created = try read(ledgerURL)
        expect(created.schemaVersion == 13 && created.installmentPlans?.count == 1, "first plan migrates ledger to schema 13")
        expect(created.entries == originalEntries && created.accounts == originalAccounts, "create preserves every original row and account")
        let filesAfterCreate = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        expect(filesAfterCreate.contains(where: { $0.lastPathComponent.contains("before-installment-plans") }), "first plan creates a pre-migration backup")

        // Ordinary writes must preserve the full plan graph.
        let ordinaryDuringPlan = store.makeDraft(kind: .expense, defaultAccountID: sampleCash.id)
        ordinaryDuringPlan.amountText = "0.25"
        ordinaryDuringPlan.category = apparel.name
        ordinaryDuringPlan.note = "计划期间普通支出"
        expect(store.save(ordinaryDuringPlan) == nil, "unrelated ordinary expense still saves")
        let afterOrdinaryDuringPlan = try read(ledgerURL)
        expect(store.currentInstallmentPlans.count == 1 && afterOrdinaryDuringPlan.installmentPlans?.count == 1,
               "ordinary write preserves plans")

        let plan = store.currentInstallmentPlans[0]
        let captured = [plan.terms[0].id]
        expect(store.postInstallmentTerms(planID: plan.id, capturedTermIDs: captured, now: now) == nil,
               "first captured term posts")
        expect(store.entries.count == 14, "post adds separate principal and interest rows")
        let principal = store.entries.first { $0.installmentComponent == .principal }
        let interest = store.entries.first { $0.installmentComponent == .interest }
        expect(principal?.amountMinor == 401 && principal?.categoryID == apparel.id, "principal is ordinary categorized expense")
        expect(interest?.amountMinor == 2 && interest?.categoryID == nil && interest?.category == "分期利息",
               "interest is separate uncategorized expense row")
        expect(interest?.excludeFromIncomeExpense == false && interest?.excludeFromBudget == false,
               "interest remains included in statistics and budget")
        expect(store.balanceMinor(for: sampleCard.id) == -403, "posted principal plus interest creates 403 debt")
        expect(store.estimatedCreditAvailableMinor(for: sampleCard.id) == 8_797, "posted availability is 8797 with 800 principal still reserved")
        let duplicateMessage = store.postInstallmentTerms(planID: plan.id, capturedTermIDs: captured, now: now.addingTimeInterval(60))
        expect(duplicateMessage != nil && duplicateMessage!.contains("未重复生成"), "same captured term reports an idempotent retry")
        expect(store.entries.count == 14 && store.currentInstallmentPlans[0].terms[0].postedPrincipalEntryID == principal?.id,
               "retry does not duplicate rows or advance to another term")

        let backupURL = root.appendingPathComponent("installment-backup.json")
        expect(store.exportBackup(to: backupURL) == nil, "backup with installment graph exports")
        let backupPreview = try LedgerBackupInspector.preview(backupURL)
        expect(backupPreview.warnings.isEmpty && backupPreview.ledgerSchemaVersion == 13 && backupPreview.installmentPlanCount == 1,
               "backup inspector validates graph and reports plan count")
        let restoreParent = root.appendingPathComponent("restored", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreParent, withIntermediateDirectories: true)
        let restoreTarget = restoreParent.appendingPathComponent("copy", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoreTarget)
        let restoredURL = restoreTarget.appendingPathComponent("ledger.json")
        let restoredStore = LedgerStore(fileURL: restoredURL, preferences: preferences("restored"))
        expect(restoredStore.currentInstallmentPlans.count == 1 && restoredStore.entries.count == 14,
               "backup restore retains plan, terms, and both owned rows")
        expect(restoredStore.balanceMinor(for: sampleCard.id) == -403 &&
               restoredStore.estimatedCreditAvailableMinor(for: sampleCard.id) == 8_797,
               "restored balances and pending reservation match")

        let emptyPlanBackupURL = root.appendingPathComponent("empty-plan-backup.json")
        let beforePostingPlanBackup = root.appendingPathComponent("before-posting.json")
        try write(created, at: beforePostingPlanBackup)
        let beforePostingStore = LedgerStore(fileURL: beforePostingPlanBackup, preferences: preferences("before-post"))
        expect(beforePostingStore.exportBackup(to: emptyPlanBackupURL) == nil, "backup with only pending plan exports")
        let pendingOnlyPreview = try LedgerBackupInspector.preview(emptyPlanBackupURL)
        expect(pendingOnlyPreview.entryCount == 11 && pendingOnlyPreview.installmentPlanCount == 1,
               "backup summary includes plan even before any owned rows exist")

        // Owner mutations must reject while a plan references the card/category.
        store.beginCreditSettings(sampleCard.id)
        store.creditLimitDraft = "101"
        expect(store.saveCreditSettings() != nil, "credit-limit edit is rejected while plan exists")
        store.setAccountArchived(sampleCard.id, archived: true)
        expect(store.accounts.first { $0.id == sampleCard.id }?.isArchived == false,
               "account archive is rejected while plan exists")
        expect(store.archiveCategories([apparel.id]) != nil, "category archive is rejected while plan exists")
        let badOwner = try read(ledgerURL)
        var badLimit = badOwner
        badLimit.accounts[badLimit.accounts.firstIndex { $0.id == sampleCard.id }!].creditLimitMinor = 20_000
        do {
            try LedgerPersistence(fileURL: ledgerURL).save(badLimit)
            expect(false, "persistence rejects owner identity/limit mutation")
        } catch {
            expect(true, "persistence rejects owner identity/limit mutation")
        }

        // Invalid or incomplete marker graphs cannot be saved or inspected as valid backups.
        var broken = try read(ledgerURL)
        broken.entries.removeAll { $0.installmentComponent == .interest }
        do {
            try LedgerPersistence(fileURL: ledgerURL).save(broken)
            expect(false, "persistence rejects missing term-owned interest row")
        } catch {
            expect(true, "persistence rejects missing term-owned interest row")
        }
        let brokenBackup = root.appendingPathComponent("broken-backup.json")
        let brokenDocument = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: now,
                                                  ledger: broken, filters: [], templates: [])
        let brokenEncoder = JSONEncoder()
        brokenEncoder.dateEncodingStrategy = .iso8601
        try brokenEncoder.encode(brokenDocument).write(to: brokenBackup, options: .atomic)
        let brokenPreview = try LedgerBackupInspector.preview(brokenBackup)
        expect(brokenPreview.warnings.contains(where: { $0.contains("分期计划关联") }),
               "backup inspector reports malformed plan graph")

        // Remove the plan through its cascade; the unrelated record and legacy baseline survive.
        expect(store.deleteInstallmentPlan(plan.id) == nil, "plan deletion succeeds")
        expect(store.currentInstallmentPlans.isEmpty, "plan disappears after commit")
        expect(store.entries.count == 12, "plan deletion removes only its two owned rows")
        expect(store.estimatedCreditAvailableMinor(for: sampleCard.id) == 10_000, "delete restores all credit availability")
        let finalDocument = try read(ledgerURL)
        expect(finalDocument.entries.filter { originalEntries.contains($0) }.count == 11,
               "all 11 original entries remain exactly unchanged")
        expect(finalDocument.accounts == originalAccounts, "both original accounts remain exactly unchanged")
        expect(finalDocument.entries.contains(where: { $0.note == "计划期间普通支出" }), "unrelated entry survives installment deletion")

        // ISO8601 persistence stores whole seconds. New plan and owned-entry
        // dates are canonicalized once so ordinary writes remain compatible.
        let fractionalURL = root.appendingPathComponent("fractional-times.json")
        try write(sample, at: fractionalURL)
        let fractionalPrefs = preferences("fractional")
        let fractionalStore = LedgerStore(fileURL: fractionalURL, preferences: fractionalPrefs)
        let fractionalNow = now.addingTimeInterval(0.875)
        let fractionalStart = start.addingTimeInterval(0.625)
        let fractionalDraft = makeDraft(sampleBook.id, sampleCard.id, apparel.id, fractionalStart)
        expect(fractionalStore.createInstallmentPlan(fractionalDraft, now: fractionalNow) == nil,
               "fractional create timestamp plan saves")
        let fractionalCreated = try read(fractionalURL)
        let fractionalPlan = fractionalCreated.installmentPlans![0]
        expect(fractionalPlan.createdAt == Date(timeIntervalSince1970: floor(fractionalNow.timeIntervalSince1970)) &&
               fractionalPlan.terms[0].plannedAt == Date(timeIntervalSince1970: floor(fractionalStart.timeIntervalSince1970)),
               "plan timestamps match ISO8601 persisted precision")
        let beforePostDraft = fractionalStore.makeDraft(kind: .expense, defaultAccountID: sampleCash.id)
        beforePostDraft.amountText = "0.25";beforePostDraft.category = apparel.name;beforePostDraft.note = "fractional-before-post"
        expect(fractionalStore.save(beforePostDraft) == nil, "ordinary write after fractional plan create")
        expect(fractionalStore.postInstallmentTerms(planID: fractionalPlan.id,
               capturedTermIDs: [fractionalPlan.terms[0].id], now: fractionalNow.addingTimeInterval(1.375)) == nil,
               "fractional posting timestamp saves")
        let afterPostDraft = fractionalStore.makeDraft(kind: .expense, defaultAccountID: sampleCash.id)
        afterPostDraft.amountText = "0.50";afterPostDraft.category = apparel.name;afterPostDraft.note = "fractional-after-post"
        expect(fractionalStore.save(afterPostDraft) == nil, "ordinary write after fractional posting")
        expect(fractionalStore.deleteInstallmentPlan(fractionalPlan.id) == nil, "delete after fractional timestamps succeeds")
        let fractionalReopened = LedgerStore(fileURL: fractionalURL, preferences: fractionalPrefs)
        expect(fractionalReopened.currentInstallmentPlans.isEmpty && fractionalReopened.entries.count == 13,
               "reopen after fractional create/write/post/write/delete succeeds")
        let reopenedDraft = fractionalReopened.makeDraft(kind: .expense, defaultAccountID: sampleCash.id)
        reopenedDraft.amountText = "0.75";reopenedDraft.category = apparel.name;reopenedDraft.note = "fractional-after-reopen"
        expect(fractionalReopened.save(reopenedDraft) == nil,
               "ordinary write after reopening retains timestamp-compatible ledger")

        // A failed persistent write leaves the in-memory plan and rows unchanged.
        let failedURL = root.appendingPathComponent("write-failure.json")
        try write(sample, at: failedURL)
        let failedStore = LedgerStore(fileURL: failedURL, preferences: preferences("failure"))
        let failedDraft = makeDraft(sampleBook.id, sampleCard.id, apparel.id, start)
        expect(failedStore.createInstallmentPlan(failedDraft, now: now) == nil, "failure fixture plan setup")
        let failedPlan = failedStore.currentInstallmentPlans[0]
        try FileManager.default.removeItem(at: failedURL)
        try FileManager.default.createDirectory(at: failedURL, withIntermediateDirectories: false)
        let failure = failedStore.postInstallmentTerms(planID: failedPlan.id, capturedTermIDs: [failedPlan.terms[0].id], now: now)
        expect(failure != nil && failedStore.entries.count == 11 && failedStore.currentInstallmentPlans[0].terms[0].postedPrincipalEntryID == nil,
               "failed persistence does not publish postings or mutate plan state")

        // Cross-book and overflowing creation candidates are rejected without publishing.
        var wrongBook = makeDraft(sampleBook.id, sampleCard.id, apparel.id, start)
        wrongBook.bookID = UUID()
        let wrongBookError = store.createInstallmentPlan(wrongBook, now: now)
        expect(wrongBookError?.contains("计划必须属于当前有效账本") == true && store.currentInstallmentPlans.isEmpty,
               "cross-book plan is rejected")
        var overflowDraft = makeDraft(sampleBook.id, sampleCard.id, apparel.id, start)
        overflowDraft.principalMinor = Int64.max
        overflowDraft.termCount = 1
        let overflowError = store.createInstallmentPlan(overflowDraft, now: now)
        expect(overflowError?.contains("可用额度不足") == true && store.currentInstallmentPlans.isEmpty,
               "overflow or insufficient-credit plan is rejected")

        let boundaryURL = root.appendingPathComponent("asset-boundary.json")
        var boundaryFixture = fixture()
        let boundaryCardID = boundaryFixture.accounts.first { $0.kind == .credit }!.id
        boundaryFixture.accounts[boundaryFixture.accounts.firstIndex { $0.id == boundaryCardID }!].creditLimitMinor = Int64.max
        try write(boundaryFixture, at: boundaryURL)
        let boundaryStore = LedgerStore(fileURL: boundaryURL, preferences: preferences("boundary"))
        let boundaryBook = boundaryFixture.books[0]
        let boundaryCategory = boundaryFixture.categories.first { $0.name == "服饰" && $0.kind == .expense }!
        var boundaryDraft = makeDraft(boundaryBook.id, boundaryCardID, boundaryCategory.id, start)
        boundaryDraft.principalMinor = Int64.max - 10
        boundaryDraft.interestMinor = 20
        boundaryDraft.termCount = 1
        expect(boundaryStore.createInstallmentPlan(boundaryDraft, now: now) == nil,
               "near-limit pending plan can be persisted without changing balances")
        let boundaryPlan = boundaryStore.currentInstallmentPlans[0]
        let diskBeforeBoundaryPost = try read(boundaryURL)
        let entryCountBeforeBoundaryPost = boundaryStore.entries.count
        expect(boundaryStore.postInstallmentTerms(planID: boundaryPlan.id,
               capturedTermIDs: [boundaryPlan.terms[0].id], now: now) != nil,
               "posting beyond the supported signed account balance is rejected")
        let diskAfterBoundaryPost = try read(boundaryURL)
        expect(boundaryStore.entries.count == entryCountBeforeBoundaryPost &&
               boundaryStore.currentInstallmentPlans[0].terms[0].postedPrincipalEntryID == nil &&
               diskAfterBoundaryPost.entries == diskBeforeBoundaryPost.entries &&
               diskAfterBoundaryPost.installmentPlans == diskBeforeBoundaryPost.installmentPlans,
               "amount-boundary failure leaves memory and file unchanged")

        print("PASS: \(checks) Store assertions across schema compatibility, create/post/delete, backup/restore, mutation guards, and rollback")
    }
}
