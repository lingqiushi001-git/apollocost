import Foundation

@main struct InstallmentStartGGCheck {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostInstallmentStartGG-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var checks = 0
        var preferenceSuites: [(UserDefaults, String)] = []
        defer { for (suite, name) in preferenceSuites { suite.removePersistentDomain(forName: name) } }
        func expect(_ value: @autoclosure () -> Bool, _ label: String) {
            guard value() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
            checks += 1
        }
        func preferences(_ suffix: String) -> UserDefaults {
            let name = "ApolloCost.InstallmentStartGG.\(suffix).\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: name)!
            suite.removePersistentDomain(forName: name)
            preferenceSuites.append((suite, name))
            return suite
        }
        func readLedger(_ url: URL) throws -> LedgerDocument {
            try LedgerPersistence(fileURL: url).loadOrSeed()
        }
        func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 10) -> Date {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        func draft(
            bookID: UUID, cardID: UUID, categoryID: UUID, name: String,
            principal: Int64 = 1_200, interest: Int64 = 6, startTerm: Int = 1,
            precision: Int = 2
        ) -> LedgerInstallmentPlanDraft {
            LedgerInstallmentPlanDraft(
                bookID: bookID, name: name, creditAccountID: cardID, categoryID: categoryID,
                principalMinor: principal, termCount: 3, interestMinor: interest,
                startTerm: startTerm, firstPlannedAt: date(2026, 12, 16),
                note: "GG isolated store test", precisionDigits: precision
            )
        }
        func domainPlan(
            _ document: LedgerDocument, _ planDraft: LedgerInstallmentPlanDraft,
            existing: [LedgerInstallmentPlan], createdAt: Date
        ) throws -> LedgerInstallmentPlan {
            try LedgerInstallmentDomain.makePlan(
                from: planDraft, activeBookID: document.books[0].id,
                bookIDs: Set(document.books.map(\.id)),
                accounts: LedgerInstallmentLedger.accountSnapshots(in: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                existingPlans: existing,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                now: createdAt, calendar: .current
            )
        }
        func makeFixture() throws -> (document: LedgerDocument, sentinels: [LedgerInstallmentPlan], markerID: UUID,
                                      cashID: UUID, start2CardID: UUID, start3CardID: UUID, categoryID: UUID) {
            let bookID = UUID()
            let book = LedgerBook(id: bookID, name: "GG 虚构账本")
            let cashID = UUID()
            let cash = LedgerAccount(id: cashID, name: "虚构现金", openingBalanceMinor: 50_000,
                                     bookID: bookID, kind: .cash)
            func card(_ name: String) -> LedgerAccount {
                var result = LedgerAccount(id: UUID(), name: name, openingBalanceMinor: 0,
                                           bookID: bookID, kind: .credit, creditLimitMinor: 10_000)
                result.typeIdentifier = "信用卡"
                return result
            }
            let start2Card = card("GG 起始二期卡")
            let start3Card = card("GG 起始三期卡")
            let geCard = card("GE 旧精度卡")
            let gfCard = card("GF 厘值卡")
            let ghCard = card("GH 规则卡")
            let categories = LedgerDocument.defaultCategories(bookID: bookID)
            let apparel = categories.first { $0.name == "服饰" && $0.kind == .expense }!
            let entries = (0..<20).map { index in
                LedgerEntry(
                    date: date(2025, 1, 1 + index), kind: .expense, amountMinor: Int64(index + 1),
                    accountID: cashID, category: apparel.name, note: "旧账本哨兵-\(index + 1)",
                    bookID: bookID, categoryID: apparel.id,
                    externalRequestID: index == 0 ? UUID() : nil
                )
            }
            var document = LedgerDocument(
                schemaVersion: 20, books: [book],
                accounts: [cash, start2Card, start3Card, geCard, gfCard, ghCard],
                categories: categories, tags: [], entries: entries
            )
            var oldPlans: [LedgerInstallmentPlan] = []
            oldPlans.append(try domainPlan(document, draft(
                bookID: bookID, cardID: geCard.id, categoryID: apparel.id,
                name: "GE 旧 0 位哨兵", principal: 1_037, interest: 100, precision: 0
            ), existing: oldPlans, createdAt: date(2026, 1, 1)))
            oldPlans.append(try domainPlan(document, draft(
                bookID: bookID, cardID: gfCard.id, categoryID: apparel.id,
                name: "GF 旧厘值哨兵", principal: 1_036, interest: 100, precision: 3
            ), existing: oldPlans, createdAt: date(2026, 1, 2)))
            var ghDraft = draft(bookID: bookID, cardID: ghCard.id, categoryID: apparel.id,
                                name: "GH 旧设置哨兵", principal: 1_201, interest: 4)
            ghDraft.roundingMode = "floor-2dp-remainder-last"
            ghDraft.interestBookingMode = "first"
            ghDraft.interestCreditOccupancyMode = "upfront"
            oldPlans.append(try domainPlan(document, ghDraft, existing: oldPlans, createdAt: date(2026, 1, 3)))
            document.installmentPlans = oldPlans
            try LedgerInstallmentLedger.validate(document)
            return (document, oldPlans, entries[0].externalRequestID!, cashID,
                    start2Card.id, start3Card.id, apparel.id)
        }

        let fixture = try makeFixture()
        let oldEntries = fixture.document.entries
        let oldAccounts = fixture.document.accounts
        let oldPlans = fixture.sentinels
        let bookID = fixture.document.books[0].id
        let createNow = date(2026, 11, 16)

        // A start-at-2 plan records the first displayed period as history only.
        let ledgerURL = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: ledgerURL).save(fixture.document)
        let store = LedgerStore(fileURL: ledgerURL, preferences: preferences("main"))
        expect(store.activeBookID == bookID, "fixture opens its only book")
        expect(store.entries == oldEntries && store.accounts == oldAccounts,
               "20 old entries and all six accounts are intact before GG")
        let start2Draft = draft(bookID: bookID, cardID: fixture.start2CardID,
                                categoryID: fixture.categoryID, name: "GG 从第 2 期开始", startTerm: 2)
        let start2ID = start2Draft.id
        expect(store.createInstallmentPlan(start2Draft, now: createNow) == nil,
               "schema-21 start-at-2 plan creates")
        let start2 = store.currentInstallmentPlans.first { $0.id == start2ID }!
        expect(start2.startTerm == 2 && start2.terms.count == 3,
               "start-term identity persists as period 2 of 3")
        expect(start2.terms.map(\.principalMinor) == [400, 400, 400] &&
               start2.terms.map(\.interestMinor) == [2, 2, 2],
               "source vector allocates 12.00 principal and 0.06 interest evenly")
        expect(start2.terms[0].isHistoricalBeforeStart == true && start2.terms[0].isPosted &&
               !start2.terms[0].hasActualOwnerEntries &&
               start2.terms[0].postedPrincipalEntryID == nil && start2.terms[0].postedInterestEntryID == nil,
               "period 1 displays as posted history without real owner rows")
        expect(start2.terms[1].isHistoricalBeforeStart == nil && start2.terms[2].isHistoricalBeforeStart == nil,
               "periods 2 and 3 remain actual pending periods")
        expect(store.entries == oldEntries && !store.entries.contains(where: { $0.installmentPlanID == start2ID }),
               "creating start-at-2 does not synthesize history entries")
        let afterStart2Create = try readLedger(ledgerURL)
        expect(afterStart2Create.schemaVersion == 21 && afterStart2Create.installmentPlans?.count == 4,
               "first start-term plan upgrades schema 20 to 21")
        expect(afterStart2Create.installmentPlans?.filter { $0.id != start2ID } == oldPlans,
               "GE/GF/GH sentinel plans survive schema upgrade exactly")
        expect(afterStart2Create.entries == oldEntries && afterStart2Create.accounts == oldAccounts &&
               afterStart2Create.entries[0].externalRequestID == fixture.markerID,
               "GC request marker, entries, and account fields remain unchanged")
        expect(store.balanceMinor(for: fixture.start2CardID) == 0 &&
               store.estimatedCreditAvailableMinor(for: fixture.start2CardID) == 9_200,
               "history does not create card debt and only 8.00 pending principal reserves credit")
        let start2Plans = afterStart2Create.installmentPlans!
        let start2PendingPrincipal = try LedgerInstallmentDomain.pendingPrincipalMinor(for: fixture.start2CardID, in: start2Plans)
        let start2PendingInterest = try LedgerInstallmentDomain.pendingInterestMinor(for: fixture.start2CardID, in: start2Plans)
        expect(start2PendingPrincipal == 800 && start2PendingInterest == 4,
               "pending principal/interest exclude historical period 1")
        let backupFiles = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let startBackupURL = backupFiles.first { $0.lastPathComponent.contains("before-installment-start") }
        expect(startBackupURL != nil, "schema-21 migration creates the start-term backup first")
        let startBackup = try readLedger(startBackupURL!)
        expect(startBackup.schemaVersion == 20 && startBackup.installmentPlans == oldPlans &&
               startBackup.entries == oldEntries,
               "pre-upgrade backup contains exact v20 sentinels and no GG history plan")

        // History cannot be edited as an unposted GH plan or posted as a transaction.
        let beforeRejectedEdit = try Data(contentsOf: ledgerURL)
        let editError = store.updateUnpostedInstallmentSettings(
            planID: start2ID, roundingMode: "ceil-2dp-remainder-first",
            interestBookingMode: "period", interestCreditOccupancyMode: "period"
        )
        expect(editError != nil, "GH settings editor rejects start-term history plans")
        let afterRejectedEdit = try Data(contentsOf: ledgerURL)
        expect(afterRejectedEdit == beforeRejectedEdit, "history-plan edit rejection does not write")
        let historyPostError = store.postInstallmentTerms(
            planID: start2ID, capturedTermIDs: [start2.terms[0].id], now: date(2026, 12, 17)
        )
        expect(historyPostError != nil && store.entries == oldEntries,
               "capturing a historical term is rejected without creating an entry")
        let afterHistoryPostReject = try Data(contentsOf: ledgerURL)
        expect(afterHistoryPostReject == beforeRejectedEdit, "history posting rejection is disk-atomic")

        // Only the configured real period becomes a principal and interest pair.
        expect(store.postInstallmentTerms(
            planID: start2ID, capturedTermIDs: [start2.terms[1].id], now: date(2027, 1, 17)
        ) == nil, "start-at-2 posts only captured period 2")
        let start2Rows = store.entries.filter { $0.installmentPlanID == start2ID }
        expect(start2Rows.count == 2 && start2Rows.map(\.amountMinor).sorted() == [2, 400],
               "period 2 creates only 4.00 principal plus 0.02 interest")
        let start2Posted = store.currentInstallmentPlans.first { $0.id == start2ID }!
        expect(start2Posted.terms[0].postedPrincipalEntryID == nil &&
               start2Posted.terms[1].hasActualOwnerEntries && start2Posted.terms[1].isPosted,
               "history remains non-owning while period 2 has actual owner entries")
        expect(store.balanceMinor(for: fixture.start2CardID) == -402 &&
               store.estimatedCreditAvailableMinor(for: fixture.start2CardID) == 9_198,
               "post changes card debt by 4.02 and reserves only pending period 3")
        let postedStart2Bytes = try Data(contentsOf: ledgerURL)
        let duplicateStart2Error = store.postInstallmentTerms(
            planID: start2ID, capturedTermIDs: [start2.terms[1].id], now: date(2027, 1, 18)
        )
        expect(duplicateStart2Error != nil && store.entries == oldEntries + start2Rows,
               "reposting the same captured period is an idempotent no-op")
        let duplicateStart2Bytes = try Data(contentsOf: ledgerURL)
        expect(duplicateStart2Bytes == postedStart2Bytes,
               "idempotent duplicate does not rewrite the ledger file")
        let oldPlansAfterStart2Post = try readLedger(ledgerURL).installmentPlans!.filter { $0.id != start2ID }
        expect(oldPlansAfterStart2Post == oldPlans, "posting does not alter old GE/GF/GH plans")
        expect(store.deleteInstallmentPlan(start2ID) == nil, "start-at-2 plan cascades its actual rows")
        expect(store.entries == oldEntries && store.balanceMinor(for: fixture.start2CardID) == 0 &&
               store.estimatedCreditAvailableMinor(for: fixture.start2CardID) == 10_000,
               "delete removes only two actual rows; history never had rows and credit restores")

        // Positive-interest start-at-3 source vector: two displayed historical periods, one real period.
        let start3Draft = draft(bookID: bookID, cardID: fixture.start3CardID,
                                categoryID: fixture.categoryID, name: "GG 正息从第 3 期开始", startTerm: 3)
        let start3ID = start3Draft.id
        expect(store.createInstallmentPlan(start3Draft, now: createNow) == nil,
               "positive-interest start-at-3 plan creates")
        let start3 = store.currentInstallmentPlans.first { $0.id == start3ID }!
        expect(start3.startTerm == 3 && start3.terms.map(\.principalMinor) == [400, 400, 400] &&
               start3.terms.map(\.interestMinor) == [2, 2, 2],
               "start-at-3 retains the full 12.00/0.06 contract schedule")
        expect(start3.terms[0].isHistoricalBeforeStart == true && start3.terms[1].isHistoricalBeforeStart == true &&
               start3.terms[0].hasActualOwnerEntries == false && start3.terms[1].hasActualOwnerEntries == false &&
               start3.terms[0].postedPrincipalEntryID == nil && start3.terms[1].postedPrincipalEntryID == nil,
               "first two displayed periods are history only, with no owner markers")
        expect(store.entries == oldEntries, "start-at-3 creation adds no history or future entries")
        let start3Document = try readLedger(ledgerURL)
        let start3Plans = start3Document.installmentPlans!
        let start3PendingPrincipal = try LedgerInstallmentDomain.pendingPrincipalMinor(for: fixture.start3CardID, in: start3Plans)
        let start3PendingInterest = try LedgerInstallmentDomain.pendingInterestMinor(for: fixture.start3CardID, in: start3Plans)
        expect(start3PendingPrincipal == 400 && start3PendingInterest == 2,
               "start-at-3 pending totals are only period 3: 4.00 and 0.02")
        expect(store.balanceMinor(for: fixture.start3CardID) == 0 &&
               store.estimatedCreditAvailableMinor(for: fixture.start3CardID) == 9_600,
               "start-at-3 reserves 4.00, not the 12.00 contract total")
        let start3HistoryError = store.postInstallmentTerms(
            planID: start3ID, capturedTermIDs: [start3.terms[1].id], now: date(2027, 1, 17)
        )
        expect(start3HistoryError != nil && store.entries == oldEntries,
               "second historical term is not mistaken for an idempotent actual posting")
        expect(store.postInstallmentTerms(
            planID: start3ID, capturedTermIDs: [start3.terms[2].id], now: date(2027, 2, 17)
        ) == nil, "start-at-3 posts only the last actual term")
        let start3Rows = store.entries.filter { $0.installmentPlanID == start3ID }
        expect(start3Rows.count == 2 && start3Rows.map(\.amountMinor).sorted() == [2, 400],
               "last actual term creates only 4.00 principal and 0.02 interest")
        expect(store.balanceMinor(for: fixture.start3CardID) == -402 &&
               store.estimatedCreditAvailableMinor(for: fixture.start3CardID) == 9_598,
               "start-at-3 all-posted summary still has only one 4.02 real card debt")
        let completedStart3 = store.currentInstallmentPlans.first { $0.id == start3ID }!
        expect(completedStart3.terms.allSatisfy(\.isPosted) &&
               completedStart3.terms.filter(\.hasActualOwnerEntries).count == 1,
               "all three periods display posted but only period 3 owns actual entries")
        let reopenedStore = LedgerStore(fileURL: ledgerURL, preferences: preferences("reopened"))
        let reopenedStart3 = reopenedStore.currentInstallmentPlans.first { $0.id == start3ID }!
        expect(reopenedStart3 == completedStart3 && reopenedStore.entries == oldEntries + start3Rows,
               "process-style reopen preserves historical progress and only actual period-3 rows")

        // Backup v3 and restore preserve the history marker independently of owner rows.
        let backupURL = root.appendingPathComponent("gg-schema21-backup.json")
        expect(store.exportBackup(to: backupURL) == nil, "schema-21 historical plan exports in backup v3")
        let backupPreview = try LedgerBackupInspector.preview(backupURL)
        expect(backupPreview.warnings.isEmpty && backupPreview.backupSchemaVersion == 3 &&
               backupPreview.ledgerSchemaVersion == 21 && backupPreview.installmentPlanCount == 4 &&
               backupPreview.entryCount == oldEntries.count + 2,
               "backup inspector validates schema21 history graph and only two actual rows")
        let restoreParent = root.appendingPathComponent("restored", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreParent, withIntermediateDirectories: true)
        let restoreTarget = restoreParent.appendingPathComponent("copy", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoreTarget)
        let restoredURL = restoreTarget.appendingPathComponent("ledger.json")
        let restoredStore = LedgerStore(fileURL: restoredURL, preferences: preferences("restored"))
        let restoredStart3 = restoredStore.currentInstallmentPlans.first { $0.id == start3ID }!
        expect(restoredStart3 == completedStart3 && restoredStore.entries.count == oldEntries.count + 2,
               "restore recovers exact start-term graph and only actual owner rows")
        expect(restoredStore.balanceMinor(for: fixture.start3CardID) == -402 &&
               restoredStore.estimatedCreditAvailableMinor(for: fixture.start3CardID) == 9_598,
               "restored account debt and available credit match the original")

        let restoredRowsBeforeDelete = restoredStore.entries.filter { $0.installmentPlanID == start3ID }
        expect(restoredRowsBeforeDelete.count == 2, "restored start-at-3 plan owns exactly two real rows")
        expect(restoredStore.deleteInstallmentPlan(start3ID) == nil,
               "restored start-at-3 plan deletes successfully")
        expect(restoredStore.entries == oldEntries &&
               restoredStore.balanceMinor(for: fixture.start3CardID) == 0 &&
               restoredStore.estimatedCreditAvailableMinor(for: fixture.start3CardID) == 10_000,
               "cascade delete removes the only two real rows and restores the full limit")
        let restoredAfterDelete = try readLedger(restoredURL)
        expect(restoredAfterDelete.installmentPlans?.count == 3 && restoredAfterDelete.entries == oldEntries,
               "delete leaves the two displayed history periods as no fabricated transactions")

        // A failed atomic write must leave both memory and the on-disk ledger unchanged.
        let failureDraft = draft(bookID: bookID, cardID: fixture.start2CardID,
                                 categoryID: fixture.categoryID, name: "GG 写入失败回滚", startTerm: 2)
        let failurePlanID = failureDraft.id
        expect(store.createInstallmentPlan(failureDraft, now: createNow) == nil,
               "failure fixture start-at-2 plan creates")
        let failurePlan = store.currentInstallmentPlans.first { $0.id == failurePlanID }!
        let stableEntries = store.entries
        let stablePlans = store.currentInstallmentPlans
        let stableAccounts = store.accounts
        let stableBytes = try Data(contentsOf: ledgerURL)
        try FileManager.default.removeItem(at: ledgerURL)
        try FileManager.default.createDirectory(at: ledgerURL, withIntermediateDirectories: false)
        let writeError = store.postInstallmentTerms(
            planID: failurePlanID, capturedTermIDs: [failurePlan.terms[1].id], now: date(2027, 1, 18)
        )
        expect(writeError != nil && store.entries == stableEntries &&
               store.currentInstallmentPlans == stablePlans && store.accounts == stableAccounts,
               "failed posting does not publish entries, plan markers, or balances")
        try FileManager.default.removeItem(at: ledgerURL)
        try stableBytes.write(to: ledgerURL, options: .atomic)
        let afterFailedPost = try readLedger(ledgerURL)
        let stablePlansByID = stablePlans.sorted { $0.id.uuidString < $1.id.uuidString }
        let durablePlansByID = (afterFailedPost.installmentPlans ?? []).sorted { $0.id.uuidString < $1.id.uuidString }
        expect(afterFailedPost.entries == stableEntries &&
               durablePlansByID == stablePlansByID && afterFailedPost.accounts == stableAccounts,
               "failed posting leaves the prior durable ledger exactly recoverable")

        expect(store.postInstallmentTerms(
            planID: failurePlanID, capturedTermIDs: [failurePlan.terms[1].id], now: date(2027, 1, 18)
        ) == nil, "the same period can be retried after storage recovers")
        let retryRows = store.entries.filter { $0.installmentPlanID == failurePlanID }
        expect(retryRows.count == 2 && retryRows.map(\.amountMinor).sorted() == [2, 400],
               "successful retry writes one principal and one interest row")
        let afterRetry = try Data(contentsOf: ledgerURL)
        let duplicateError = store.postInstallmentTerms(
            planID: failurePlanID, capturedTermIDs: [failurePlan.terms[1].id], now: date(2027, 1, 19)
        )
        expect(duplicateError != nil && store.entries == stableEntries + retryRows,
               "a stale repeated captured term is not reported as a new successful posting")
        let afterDuplicatePost = try Data(contentsOf: ledgerURL)
        expect(afterDuplicatePost == afterRetry,
               "stale repeated captured term does not alter the ledger file")
        expect(store.deleteInstallmentPlan(failurePlanID) == nil && store.entries == stableEntries,
               "deleting a retried plan removes only its two actual rows")

        print("PASS: \(checks) GG installment start-term Store assertions")
    }
}
