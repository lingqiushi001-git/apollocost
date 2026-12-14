import Foundation

private enum GARuleStoreFailure: Error { case failed(String, passed: Int) }

@main enum GARuleStoreChecks {
    @MainActor static func main() {
        do { try run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor private static func run() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ApolloCostRecurringRulesGA-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        var suites: [(UserDefaults, String)] = []
        defer { for (suite, name) in suites { suite.removePersistentDomain(forName: name) } }
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw GARuleStoreFailure.failed(label, passed: checks) }
            checks += 1
        }
        func rejected(_ label: String, _ action: () throws -> Void) throws {
            do { try action() }
            catch { checks += 1; return }
            throw GARuleStoreFailure.failed(label, passed: checks)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        let now = date(2026, 11, 16, 8)
        var book = LedgerBook(name: "GA虚构周期主本", sortOrder: 0)
        book.createdAt = date(2026, 1, 1)
        book.monthlyBudgetMinor = 50_000
        var otherBook = LedgerBook(name: "GA保留旁本", sortOrder: 1)
        otherBook.createdAt = book.createdAt
        let cash = LedgerAccount(name: "GA虚构现金", openingBalanceMinor: 100_000, bookID: book.id)
        let bank = LedgerAccount(name: "GA虚构银行", openingBalanceMinor: 50_000, bookID: book.id, kind: .bank)
        let categories = LedgerDocument.defaultCategories(bookID: book.id) + LedgerDocument.defaultCategories(bookID: otherBook.id)
        let roots = categories.filter { $0.bookID == book.id && $0.kind == .expense && $0.parentID == nil && $0.isOrdinaryEntryCategory }
        let category = roots[0]
        let otherCategory = roots[1]
        let ordinary = LedgerEntry(date: date(2026, 10, 5), kind: .expense, amountMinor: 55,
            accountID: cash.id, category: category.name, note: "GA普通历史sentinel", bookID: book.id,
            categoryID: category.id, createdAt: date(2026, 10, 5), updatedAt: date(2026, 10, 5))
        var seed = LedgerDocument(schemaVersion: 14, books: [book, otherBook], accounts: [cash, bank],
            categories: categories, tags: [], entries: [ordinary])
        seed.assetGroups = [LedgerAssetGroup(name: "GA保留资产分组", sortOrder: 3)]
        func preferences() -> UserDefaults {
            let name = "ApolloCost.GARuleStore.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: name)!
            suite.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
            suites.append((suite, name))
            return suite
        }
        func read(_ url: URL) throws -> LedgerDocument { try LedgerPersistence(fileURL: url).loadOrSeed() }
        func draft(name: String, amount: Int64, start: Date) -> LedgerRecurringPlanDraft {
            LedgerRecurringPlanDraft(bookID: book.id, name: name, accountID: cash.id,
                categoryID: category.id, amountMinor: amount, note: "GA虚构备注", startAt: start,
                totalOccurrences: 3, timeZoneIdentifier: "Etc/UTC")
        }
        func encode<T: Encodable>(_ value: T) throws -> Data {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .secondsSince1970
            return try encoder.encode(value)
        }
        func state(_ store: LedgerStore) throws -> [Data] {
            try [encode(store.books), encode(store.accounts), encode(store.categories), encode(store.tags),
                 encode(store.entries), encode(store.currentRecurringPlans), encode(store.currentInstallmentPlans)]
        }
        let ledgerURL = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: ledgerURL).save(seed)
        let prefs = preferences()
        var store = LedgerStore(fileURL: ledgerURL, preferences: prefs)

        // One already-posted legacy daily graph is a sentinel, not a replay of
        // the prior daily test matrix. Every GA action must leave it unchanged.
        var legacyDraft = draft(name: "GA保留旧每日计划", amount: 75, start: date(2026, 10, 31))
        legacyDraft.totalOccurrences = 2
        try check(store.createRecurringPlan(legacyDraft, now: date(2026, 10, 1)) == nil, "legacy nil-field daily plan creates in schema45")
        let legacyID = store.currentRecurringPlans[0].id
        let legacyToken = store.currentRecurringPlans[0].pendingOccurrenceID!
        try check(store.postRecurringOccurrence(planID: legacyID, capturedOccurrenceID: legacyToken,
            now: date(2026, 10, 31, 9)) == nil, "legacy fixture has one real owned historical row")
        try check(store.setRecurringPlanPaused(legacyID, paused: true, now: date(2026, 10, 31, 10)) == nil,
            "legacy pending daily sentinel can remain paused during GA work")
        let baseline45 = try read(ledgerURL)
        let legacyPlan = baseline45.recurringPlans!.first { $0.id == legacyID }!
        let legacyEntry = baseline45.entries.first { $0.recurringPlanID == legacyID }!
        try check(baseline45.schemaVersion == 45 && legacyPlan.rule == nil && legacyPlan.isUnlimited == nil &&
            legacyPlan.remainingCount == 1, "old daily representation remains schema45 with nil extension fields")
        func legacyUnchanged(_ url: URL, _ label: String) throws {
            let document = try read(url)
            try check(document.recurringPlans?.first { $0.id == legacyID } == legacyPlan &&
                document.entries.first { $0.id == legacyEntry.id } == legacyEntry &&
                document.entries.first { $0.id == ordinary.id } == ordinary, label)
        }

        // Legacy-only edits keep45; an encoding-only equivalent upgrade keeps45
        // without invalidating a semantically identical pending confirmation.
        let equivalentURL = root.appendingPathComponent("equivalent-upgrade.json")
        try LedgerPersistence(fileURL: equivalentURL).save(baseline45)
        let equivalentStore = LedgerStore(fileURL: equivalentURL, preferences: preferences())
        var equivalentDraft = draft(name: "GA旧未执行编辑", amount: 90, start: date(2026, 12, 20))
        try check(equivalentStore.createRecurringPlan(equivalentDraft, now: now) == nil, "new legacy daily plan still uses45")
        let equivalentID = equivalentStore.currentRecurringPlans.first { $0.id != legacyID }!.id
        equivalentDraft.id = equivalentID
        equivalentDraft.name = "GA旧名称已修改"
        try check(equivalentStore.updateRecurringPlan(equivalentDraft, now: now.addingTimeInterval(1)) == nil &&
            (try read(equivalentURL)).schemaVersion == 45, "legacy finite name edit retains v45")
        let equivalentToken = equivalentStore.currentRecurringPlans.first { $0.id == equivalentID }!.pendingOccurrenceID
        equivalentDraft.rule = .daily(everyDays: 1)
        equivalentDraft.isUnlimited = false
        try check(equivalentStore.updateRecurringPlan(equivalentDraft, now: now.addingTimeInterval(2)) == nil,
            "equivalent explicit daily/finite encoding upgrades safely")
        let equivalentDocument = try read(equivalentURL)
        try check(equivalentDocument.schemaVersion == 45 &&
            equivalentDocument.recurringPlans!.first { $0.id == equivalentID }!.pendingOccurrenceID == equivalentToken,
            "v45 representation-only update preserves pending token")
        try legacyUnchanged(equivalentURL, "equivalent upgrade preserves old daily graph and ordinary history")

        var weekly = draft(name: "GA每周虚构", amount: 100, start: date(2026, 12, 14, 11))
        weekly.rule = .weekly(everyWeeks: 1, isoWeekdays: [2, 5])
        weekly.isUnlimited = false
        try check(store.createRecurringPlan(weekly, now: now.addingTimeInterval(0.875)) == nil, "weekly rule creates through Store")
        let weeklyID = store.currentRecurringPlans.first { $0.id != legacyID }!.id
        let createdWeekly = store.currentRecurringPlans.first { $0.id == weeklyID }!
        let createdDocument = try read(ledgerURL)
        try check(createdDocument.schemaVersion == 45 && createdWeekly.nextDueAt == date(2026, 12, 15),
            "weekly Tuesday/Friday next date is persisted under schema45")
        try check(createdDocument.entries == baseline45.entries && store.balanceMinor(for: cash.id) == 99_870,
            "future weekly create makes no transaction or balance change")
        try check(try manager.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("ledger.before-recurring-v45-") },
            "v45 Store transition creates a before-recurring-v45 protection copy")
        try legacyUnchanged(ledgerURL, "weekly creation preserves legacy graph and owned history")

        // Exercise persistence guards with valid surrounding graphs, rather than
        // mirroring the schedule implementation in the adapter test.
        var probeIndex = 0
        func rejectedSave(previous: LedgerDocument, candidate: LedgerDocument,
                          action: LedgerRecurringPersistenceAction, label: String) throws {
            probeIndex += 1
            let url = root.appendingPathComponent("rejected-\(probeIndex).json")
            try LedgerPersistence(fileURL: url).save(previous)
            let bytes = try Data(contentsOf: url)
            try rejected(label) { try LedgerPersistence(fileURL: url).save(candidate, recurringAction: action) }
            try check(try Data(contentsOf: url) == bytes, "rejected transition preserves original ledger bytes: " + label)
        }
        var invalid = createdDocument
        invalid.schemaVersion = 14
        try rejectedSave(previous: baseline45, candidate: invalid, action: .create(weeklyID), label: "new fields cannot be written under14")
        invalid = createdDocument; invalid.schemaVersion = 46
        try rejectedSave(previous: baseline45, candidate: invalid, action: .create(weeklyID), label: "create cannot make an unrelated schema jump")
        invalid = createdDocument
        invalid.recurringPlans![invalid.recurringPlans!.firstIndex { $0.id == weeklyID }!].pendingOccurrenceID = UUID()
        try rejectedSave(previous: createdDocument, candidate: invalid, action: .update(weeklyID), label: "semantic no-op cannot rotate pending token")
        invalid = createdDocument
        invalid.recurringPlans![invalid.recurringPlans!.firstIndex { $0.id == weeklyID }!].name = "GA改名未失效令牌"
        try rejectedSave(previous: createdDocument, candidate: invalid, action: .update(weeklyID), label: "semantic edit cannot retain stale token")
        invalid = createdDocument
        invalid.entries[invalid.entries.firstIndex { $0.id == ordinary.id }!].note = "GA拒绝篡改普通历史"
        try rejectedSave(previous: createdDocument, candidate: invalid, action: .update(weeklyID), label: "update cannot alter unrelated ordinary entry")
        invalid = createdDocument
        invalid.recurringPlans![invalid.recurringPlans!.firstIndex { $0.id == legacyID }!].name = "GA拒绝改其他计划"
        try rejectedSave(previous: createdDocument, candidate: invalid, action: .update(weeklyID), label: "update cannot alter another plan")
        invalid = createdDocument; invalid.accounts[0].name = "GA拒绝改账户元数据"
        try rejectedSave(previous: createdDocument, candidate: invalid, action: .update(weeklyID), label: "update cannot alter nonrecurring content")
        invalid = createdDocument
        invalid.recurringPlans![invalid.recurringPlans!.firstIndex { $0.id == weeklyID }!].isPaused.toggle()
        try rejectedSave(previous: createdDocument, candidate: invalid, action: .update(weeklyID), label: "update cannot secretly perform pause action")

        try check(store.setRecurringPlanPaused(weeklyID, paused: true, now: now.addingTimeInterval(3)) == nil,
            "schema45 weekly plan pauses")
        let paused = store.currentRecurringPlans.first { $0.id == weeklyID }!
        let staleToken = paused.pendingOccurrenceID!
        weekly.id = weeklyID
        weekly.name = "GA每月修改后"
        weekly.accountID = bank.id
        weekly.categoryID = otherCategory.id
        weekly.amountMinor = 200
        weekly.note = "GA账户分类备注均已修改"
        weekly.startAt = date(2026, 12, 1, 12)
        weekly.endDate = date(2027, 2, 28)
        weekly.rule = .monthly(everyMonths: 1, monthDays: [15], includesLastDay: true)
        weekly.totalOccurrences = 4
        try check(store.updateRecurringPlan(weekly, now: now.addingTimeInterval(4.5)) == nil,
            "unexecuted weekly plan can change full transaction and monthly schedule fields")
        let monthly = store.currentRecurringPlans.first { $0.id == weeklyID }!
        try check(monthly.id == paused.id && monthly.bookID == paused.bookID && monthly.createdAt == paused.createdAt && monthly.isPaused,
            "full edit preserves identity/book/creation/pause state")
        try check(monthly.accountID == bank.id && monthly.categoryID == otherCategory.id && monthly.note == weekly.note &&
            monthly.amountMinor == 200 && monthly.pendingOccurrenceID == staleToken && monthly.semanticRevision == paused.semanticRevision + 1 && monthly.nextDueAt == date(2026, 12, 15),
            "full edit publishes new fields/derived due and rotates confirmation token")
        try check(try read(ledgerURL).schemaVersion == 45, "editing v45 never downgrades schema")
        try check(store.setRecurringPlanPaused(weeklyID, paused: false, now: now.addingTimeInterval(5)) == nil,
            "monthly plan resumes without downgrading v45")
        let beforeStale = (try Data(contentsOf: ledgerURL), try state(store))
        try check(store.postRecurringOccurrence(planID: weeklyID, capturedOccurrenceID: staleToken,
            now: date(2026, 12, 15, 9)) != nil, "stale pre-edit token cannot post into changed account/category")
        try check(try Data(contentsOf: ledgerURL) == beforeStale.0 && state(store) == beforeStale.1,
            "stale confirmation rejection keeps disk and published state exact")
        let token = store.currentRecurringPlans.first { $0.id == weeklyID }!.pendingOccurrenceID!
        try check(store.postRecurringOccurrence(planID: weeklyID, capturedOccurrenceID: token, capturedRevision: monthly.semanticRevision,
            now: date(2026, 12, 15, 9).addingTimeInterval(0.625)) == nil, "monthly occurrence posts through real Store persistence")
        let posted = store.entries.first { $0.recurringPlanID == weeklyID }!
        let afterMonthlyPost = store.currentRecurringPlans.first { $0.id == weeklyID }!
        try check(posted.accountID == bank.id && posted.categoryID == otherCategory.id && posted.note == weekly.note && posted.amountMinor == 200,
            "monthly posting uses edited native transaction fields")
        try check(afterMonthlyPost.nextDueAt == date(2026, 12, 31) && afterMonthlyPost.remainingLimit == 3 && store.balanceMinor(for: bank.id) == 49_800,
            "monthly last-day member advances toDec31 and affects only edited account")
        let beforeDuplicate = (try Data(contentsOf: ledgerURL), try state(store))
        try check(store.postRecurringOccurrence(planID: weeklyID, capturedOccurrenceID: token, capturedRevision: monthly.semanticRevision,
            now: date(2026, 12, 15, 10)) != nil, "duplicate completed token reports a no-op")
        try check(try Data(contentsOf: ledgerURL) == beforeDuplicate.0 && state(store) == beforeDuplicate.1,
            "duplicate token creates no repeated row or state change")
        weekly.amountMinor = 300
        try check(store.updateRecurringPlan(weekly, now: date(2026, 12, 15, 11)) != nil,
            "executed monthly plan rejects full rule/transaction edit")
        try check(try Data(contentsOf: ledgerURL) == beforeDuplicate.0 && state(store) == beforeDuplicate.1,
            "executed-plan edit rejection preserves all old files and state")
        try legacyUnchanged(ledgerURL, "monthly edit/post cannot alter legacy daily graph or history")

        var unlimited = draft(name: "GA不限次数有结束日", amount: 30, start: date(2026, 12, 14))
        unlimited.rule = .daily(everyDays: 1)
        unlimited.isUnlimited = true
        unlimited.totalOccurrences = 0
        unlimited.endDate = date(2026, 12, 16)
        try check(store.createRecurringPlan(unlimited, now: now) == nil, "unlimited-with-end-date creates without synthetic finite count")
        let unlimitedID = store.currentRecurringPlans.first { $0.name == unlimited.name }!.id
        let unlimitedOldToken = store.currentRecurringPlans.first { $0.id == unlimitedID }!.pendingOccurrenceID!
        unlimited.id = unlimitedID
        unlimited.rule = .weekly(everyWeeks: 1, isoWeekdays: [1, 3])
        try check(store.updateRecurringPlan(unlimited, now: now.addingTimeInterval(6)) == nil, "unexecuted unlimited daily plan can become weekly")
        let unlimitedReady = store.currentRecurringPlans.first { $0.id == unlimitedID }!
        try check(unlimitedReady.totalOccurrences == 0 && unlimitedReady.remainingLimit == nil &&
            unlimitedReady.pendingOccurrenceID == unlimitedOldToken && unlimitedReady.semanticRevision == 1, "unlimited representation and rule-edit token are persisted")
        try check(store.postRecurringOccurrence(planID: unlimitedID, capturedOccurrenceID: unlimitedReady.pendingOccurrenceID!, capturedRevision: unlimitedReady.semanticRevision,
            now: date(2026, 12, 14, 8)) == nil, "unlimited weekly first occurrence posts")
        let lastUnlimited = store.currentRecurringPlans.first { $0.id == unlimitedID }!
        try check(lastUnlimited.nextDueAt == date(2026, 12, 16) && lastUnlimited.remainingLimit == nil,
            "unlimited weekly skips Tuesday without inventing remaining count")
        try check(store.postRecurringOccurrence(planID: unlimitedID, capturedOccurrenceID: lastUnlimited.pendingOccurrenceID!, capturedRevision: lastUnlimited.semanticRevision,
            now: date(2026, 12, 16, 8)) == nil, "unlimited weekly end-date occurrence posts")
        let ended = store.currentRecurringPlans.first { $0.id == unlimitedID }!
        try check(ended.isFinished && ended.nextDueAt == nil && ended.pendingOccurrenceID == nil && ended.remainingLimit == nil &&
            ended.totalOccurrences == 0 && ended.occurrences.count == 2, "end date ends unlimited plan without converting it to finite")
        try check(store.balanceMinor(for: cash.id) == 99_810, "two30-minor unlimited rows change cash exactly once each")
        try legacyUnchanged(ledgerURL, "unlimited lifecycle preserves old daily owned history")

        // Save failure of a still-unexecuted GA edit must not publish a candidate.
        var failureDraft = draft(name: "GA保存失败候选", amount: 40, start: date(2027, 1, 1))
        failureDraft.rule = .monthly(everyMonths: 1, monthDays: [1], includesLastDay: false)
        failureDraft.isUnlimited = false
        try check(store.createRecurringPlan(failureDraft, now: now) == nil, "unexecuted GA failure fixture creates")
        failureDraft.id = store.currentRecurringPlans.first { $0.name == failureDraft.name }!.id
        let beforeFailure = (try Data(contentsOf: ledgerURL), try state(store))
        let held = root.appendingPathComponent("held-original.json")
        try manager.moveItem(at: ledgerURL, to: held)
        try manager.createDirectory(at: ledgerURL, withIntermediateDirectories: false)
        failureDraft.note = "GA不得发布的新备注"
        let saveFailure = store.updateRecurringPlan(failureDraft, now: now.addingTimeInterval(7))
        try check(saveFailure != nil && (try state(store)) == beforeFailure.1,
            "I/O failure does not publish edited plan or token")
        try check(try Data(contentsOf: held) == beforeFailure.0,
            "I/O failure leaves held original ledger bytes exact")
        try manager.removeItem(at: ledgerURL)
        try manager.moveItem(at: held, to: ledgerURL)
        try check(try Data(contentsOf: ledgerURL) == beforeFailure.0 && state(store) == beforeFailure.1,
            "restored failure fixture retains disk and published graph exact")

        let beforeReload = try read(ledgerURL)
        store = LedgerStore(fileURL: ledgerURL, preferences: prefs)
        try check(try encode(store.currentRecurringPlans.sorted { $0.id.uuidString < $1.id.uuidString }) ==
            encode(beforeReload.recurringPlans!.sorted { $0.id.uuidString < $1.id.uuidString }), "fresh Store reload preserves all rule kinds, limits, IDs and history")
        try check(try read(ledgerURL).schemaVersion == 45, "reload preserves schema45")
        try legacyUnchanged(ledgerURL, "final reload retains legacy daily graph and owned history exact")
        print("PASS: \(checks) isolated GA recurring-rule Store and transition checks")
    }
}
