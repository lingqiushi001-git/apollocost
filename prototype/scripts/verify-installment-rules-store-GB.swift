import Foundation

private enum GBStoreFailure: Error { case failed(String, passed: Int) }

@main enum GBInstallmentRuleStoreChecks {
    @MainActor static func main() {
        do { try run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor private static func run() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ApolloCostInstallmentRulesGB-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        var suites: [(UserDefaults, String)] = []
        defer { for (suite, name) in suites { suite.removePersistentDomain(forName: name) } }
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw GBStoreFailure.failed(label, passed: checks) }
            checks += 1
        }
        func rejected(_ label: String, _ action: () throws -> Void) throws {
            do { try action() } catch { checks += 1; return }
            throw GBStoreFailure.failed(label, passed: checks)
        }
        func encode<T: Encodable>(_ value: T) throws -> Data {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .secondsSince1970
            return try encoder.encode(value)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }
        let now = date(2026, 11, 16).addingTimeInterval(0.875)
        let firstDate = date(2027, 1, 31)
        let book = LedgerBook(name: "GB虚构主本", sortOrder: 0)
        let otherBook = LedgerBook(name: "GB保留旁本", sortOrder: 1)
        let cash = LedgerAccount(name: "GB现金", openingBalanceMinor: 100_000, bookID: book.id)
        let otherCash = LedgerAccount(name: "GB旁本现金", openingBalanceMinor: 77_777, bookID: otherBook.id)
        var card = LedgerAccount(name: "GB普通信用卡", openingBalanceMinor: 0,
            bookID: book.id, kind: .credit, creditLimitMinor: 100_000)
        card.typeIdentifier = "信用卡"
        let categories = LedgerDocument.defaultCategories(bookID: book.id) + LedgerDocument.defaultCategories(bookID: otherBook.id)
        let category = categories.first { $0.bookID == book.id && $0.name == "服饰" && $0.kind == .expense }!
        let otherCategory = categories.first { $0.bookID == otherBook.id && $0.kind == .income && $0.isOrdinaryEntryCategory }!
        let ordinary = LedgerEntry(date: date(2026, 10, 5), kind: .expense, amountMinor: 55,
            accountID: cash.id, category: category.name, note: "GB保留普通历史", bookID: book.id,
            categoryID: category.id, createdAt: date(2026, 10, 5), updatedAt: date(2026, 10, 5))
        let otherEntry = LedgerEntry(date: date(2026, 10, 6), kind: .income, amountMinor: 99,
            accountID: otherCash.id, category: otherCategory.name, note: "GB旁本历史", bookID: otherBook.id,
            categoryID: otherCategory.id, createdAt: date(2026, 10, 6), updatedAt: date(2026, 10, 6))
        let seed = LedgerDocument(schemaVersion: 12, books: [book, otherBook], accounts: [cash, card, otherCash],
            categories: categories, tags: [], entries: [ordinary, otherEntry])
        func preferences() -> UserDefaults {
            let name = "ApolloCost.GBRuleStore.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: name)!
            suite.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
            suites.append((suite, name)); return suite
        }
        func read(_ url: URL) throws -> LedgerDocument { try LedgerPersistence(fileURL: url).loadOrSeed() }
        func draft(_ mode: String = "half-up-2dp-remainder-first") -> LedgerInstallmentPlanDraft {
            var value = LedgerInstallmentPlanDraft(bookID: book.id, name: "GB-\(mode)", creditAccountID: card.id,
                categoryID: category.id, principalMinor: 1_201, termCount: 3, interestMinor: 4,
                firstPlannedAt: firstDate, note: "GB独立虚构舍入验证")
            value.roundingMode = mode
            return value
        }
        func state(_ store: LedgerStore) throws -> [Data] {
            try [encode(store.books), encode(store.accounts), encode(store.categories), encode(store.tags),
                 encode(store.entries), encode(store.currentInstallmentPlans), encode(store.currentRecurringPlans)]
        }

        // One old default plan with a real owned posting protects backward
        // compatibility without repeating the old installment test matrix.
        let oldURL = root.appendingPathComponent("default-v12.json")
        try LedgerPersistence(fileURL: oldURL).save(seed)
        let oldStore = LedgerStore(fileURL: oldURL, preferences: preferences())
        try check(oldStore.createInstallmentPlan(draft(), now: now) == nil, "default creates from schema12")
        let defaultPlanID = oldStore.currentInstallmentPlans[0].id
        try check((try read(oldURL)).schemaVersion == 13 &&
            LedgerInstallmentLedger.requiredSchemaVersion(for: oldStore.currentInstallmentPlans[0]) == 13,
            "default retains schema13 compatibility instead of forcing16")
        try check(oldStore.postInstallmentTerms(planID: defaultPlanID,
            capturedTermIDs: [oldStore.currentInstallmentPlans[0].terms[0].id], now: now) == nil,
            "default sentinel owns one principal and interest posting")
        var baseline = try read(oldURL)
        let defaultPlan = baseline.installmentPlans![0]
        let preservedEntries = baseline.entries
        baseline.schemaVersion = 15
        let url = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: url).save(baseline)
        let prefs = preferences()
        var store = LedgerStore(fileURL: url, preferences: prefs)
        func preserved(_ label: String) throws {
            let document = try read(url)
            try check(document.books == baseline.books && document.accounts == baseline.accounts &&
                document.categories == baseline.categories && document.tags == baseline.tags &&
                document.installmentPlans?.first { $0.id == defaultPlanID } == defaultPlan &&
                document.entries.filter { Set(preservedEntries.map(\.id)).contains($0.id) } == preservedEntries,
                label)
        }
        let default15URL = root.appendingPathComponent("default-v15.json")
        try LedgerPersistence(fileURL: default15URL).save(baseline)
        let default15Store = LedgerStore(fileURL: default15URL, preferences: preferences())
        try check(default15Store.createInstallmentPlan(draft(), now: now) == nil &&
            (try read(default15URL)).schemaVersion == 15, "default on schema15 does not force16 or downgrade")

        let examples: [(String, [Int64], [Int64])] = [
            ("half-up-2dp-remainder-last", [400, 400, 401], [1, 1, 2]),
            ("ceil-2dp-remainder-first", [399, 401, 401], [0, 2, 2]),
            ("ceil-2dp-remainder-last", [401, 401, 399], [2, 2, 0]),
            ("floor-2dp-remainder-first", [401, 400, 400], [2, 1, 1]),
            ("floor-2dp-remainder-last", [400, 400, 401], [1, 1, 2])
        ]
        var newPlanIDs: [UUID] = []
        for (mode, principal, interest) in examples {
            let previousEntries = store.entries
            try check(store.createInstallmentPlan(draft(mode), now: now) == nil, "\(mode) creates")
            let plan = store.currentInstallmentPlans.first { $0.name == "GB-\(mode)" }!
            newPlanIDs.append(plan.id)
            try check(plan.terms.map(\.principalMinor) == principal && plan.terms.map(\.interestMinor) == interest,
                "\(mode) stores independently specified 1201/4/3 allocations")
            try check(LedgerInstallmentLedger.requiredSchemaVersion(for: plan) == 16 &&
                (try read(url)).schemaVersion == 16 && store.entries == previousEntries,
                "\(mode) requires16 and future creation writes no entries")
            try preserved("\(mode) preserves old default graph, objects and other book")
        }
        try check(try fm.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("ledger.before-installment-rules-") },
            "15-to16 transition creates before-installment-rules protection copy")

        let beforeDowngrade = try Data(contentsOf: url)
        var downgraded = try read(url); downgraded.schemaVersion = 15
        try rejected("new mode cannot masquerade as schema15") { try LedgerInstallmentLedger.validate(downgraded) }
        try rejected("persistence rejects schema15 downgrade") { try LedgerPersistence(fileURL: url).save(downgraded) }
        try check(try Data(contentsOf: url) == beforeDowngrade, "downgrade leaves disk exact")

        // Changing default to floor-first gives identical amounts for this
        // fixture, so only the existing-plan rule protection can permit/reject it.
        var changedOldRule = try read(url)
        changedOldRule.installmentPlans![changedOldRule.installmentPlans!.firstIndex { $0.id == defaultPlanID }!]
            .roundingMode = "floor-2dp-remainder-first"
        try LedgerInstallmentLedger.validate(changedOldRule)
        try rejected("otherwise-valid existing plan mode cannot be rewritten") {
            try LedgerPersistence(fileURL: url).save(changedOldRule)
        }
        try check(try Data(contentsOf: url) == beforeDowngrade, "rule mutation leaves disk exact")

        for id in newPlanIDs {
            let plan = store.currentInstallmentPlans.first { $0.id == id }!
            let captured = [plan.terms[0].id]
            let before = store.entries
            try check(store.postInstallmentTerms(planID: id, capturedTermIDs: captured, now: now) == nil,
                "\(plan.roundingMode) posts captured first term")
            let rows = store.entries.filter { $0.installmentPlanID == id }
            try check(rows.first { $0.installmentComponent == .principal }?.amountMinor == plan.terms[0].principalMinor &&
                rows.filter { $0.installmentComponent == .interest }.map(\.amountMinor) ==
                    (plan.terms[0].interestMinor == 0 ? [] : [plan.terms[0].interestMinor]) &&
                store.entries.count == before.count + (plan.terms[0].interestMinor == 0 ? 1 : 2),
                "\(plan.roundingMode) posts native principal/interest; zero interest creates no row")
            let postedBytes = try Data(contentsOf: url), postedState = try state(store)
            try check(store.postInstallmentTerms(planID: id, capturedTermIDs: captured,
                now: now.addingTimeInterval(1)) != nil &&
                (try Data(contentsOf: url)) == postedBytes && (try state(store)) == postedState,
                "\(plan.roundingMode) retry neither duplicates nor advances or rewrites")
        }
        try preserved("all new-mode postings leave old objects and beside-book history exact")

        let durable = try read(url)
        store = LedgerStore(fileURL: url, preferences: prefs)
        try check(try encode(store.currentInstallmentPlans.sorted { $0.id.uuidString < $1.id.uuidString }) ==
            encode(durable.installmentPlans!.sorted { $0.id.uuidString < $1.id.uuidString }) &&
            store.entries == durable.entries.filter { $0.bookID == book.id },
            "fresh Store reload preserves every mode, term and linked posting")

        // Deliberately obstruct only the temporary ledger path. Keep its exact
        // prior bytes held aside, and restore the file after the failed commit.
        let held = root.appendingPathComponent("held-original.json")
        let originalBytes = try Data(contentsOf: url), originalState = try state(store)
        try fm.moveItem(at: url, to: held)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        let failurePlan = store.currentInstallmentPlans.first { $0.id == newPlanIDs[0] }!
        try check(store.postInstallmentTerms(planID: failurePlan.id,
            capturedTermIDs: [failurePlan.terms[1].id], now: now) != nil && (try state(store)) == originalState,
            "post I/O failure leaves all published memory exact")
        var failedCreateDraft = draft("ceil-2dp-remainder-last")
        failedCreateDraft.name = "GB恢复后可创建的独立候选"
        try check(store.createInstallmentPlan(failedCreateDraft, now: now) != nil &&
            (try state(store)) == originalState && (try Data(contentsOf: held)) == originalBytes,
            "create I/O failure leaves memory and held original disk exact")
        try fm.removeItem(at: url); try fm.moveItem(at: held, to: url)
        try check(try Data(contentsOf: url) == originalBytes, "failure fixture restores exact original bytes")
        try check(store.postInstallmentTerms(planID: failurePlan.id,
            capturedTermIDs: [failurePlan.terms[1].id], now: now) == nil,
            "same captured posting succeeds after I/O obstruction is removed")
        try check(store.createInstallmentPlan(failedCreateDraft, now: now) == nil,
            "same creation candidate succeeds after I/O obstruction is removed")
        let recoveredCreateID = store.currentInstallmentPlans.first { $0.name == failedCreateDraft.name }!.id
        try check(store.deleteInstallmentPlan(recoveredCreateID) == nil,
            "only the extra retry-created temporary plan is removed")

        let backupURL = root.appendingPathComponent("gb-v3-backup.json")
        try check(store.exportBackup(to: backupURL) == nil, "v3 backup exports all six modes and postings")
        let preview = try LedgerBackupInspector.preview(backupURL)
        try check(preview.warnings.isEmpty && preview.ledgerSchemaVersion == 16 && preview.installmentPlanCount == 6,
            "backup inspector accepts schema16 full plan graph")
        let restoredURL = root.appendingPathComponent("restored")
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoredURL)
        let restoredLedger = restoredURL.appendingPathComponent("ledger.json")
        let restoredDocument = try read(restoredLedger)
        let restored = LedgerStore(fileURL: restoredLedger, preferences: preferences())
        try check(try encode(restoredDocument) == encode(read(url)) &&
            restored.balanceMinor(for: card.id) == store.balanceMinor(for: card.id) &&
            restored.estimatedCreditAvailableMinor(for: card.id) == store.estimatedCreditAvailableMinor(for: card.id),
            "independent restored copy retains exact ledger graph, debt and reservation")

        for id in newPlanIDs {
            let remaining = store.currentInstallmentPlans.filter { $0.id != id }
            let unrelatedRows = store.entries.filter { $0.installmentPlanID != id }
            try check(store.deleteInstallmentPlan(id) == nil && store.currentInstallmentPlans == remaining &&
                store.entries == unrelatedRows, "delete removes only selected new plan and its owned rows")
        }
        try check(store.currentInstallmentPlans == [defaultPlan] &&
            store.entries == preservedEntries.filter { $0.bookID == book.id } &&
            (try read(url)).schemaVersion == 16, "new-plan cleanup leaves default sentinel and history, without downgrade")
        try preserved("final objects and other book remain exact")
        print("PASS: \(checks) isolated GB installment-rule Store and persistence checks")
    }
}
