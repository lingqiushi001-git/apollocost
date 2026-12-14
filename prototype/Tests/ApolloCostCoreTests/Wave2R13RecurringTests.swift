import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 2 R13 前台补记与恢复")
struct Wave2R13RecurringTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("R13-\(UUID())")
    private var url: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private var november: Date { date("2026-11-01T00:00:00+14:00") }
    private var december: Date { date("2026-12-01T00:00:00+14:00") }
    private var now: Date { date("2026-12-13T09:00:00+08:00") }

    private func fixture(_ count: Int = 1, path: URL? = nil) throws -> LedgerStore {
        let books = (0..<count).map { LedgerBook(name: "合成账本\($0)", sortOrder: $0) }
        let accounts = books.map { LedgerAccount(name: "现金", openingBalanceMinor: 50_000,
            bookID: $0.id, openingBalanceDate: .distantPast) }
        let categories = books.map { LedgerCategory(bookID: $0.id, name: "订阅", kind: .expense) }
        let store = try LedgerStartup.openLocalStore(at: path ?? url) {
            LedgerDocument(schemaVersion: 45, books: books, accounts: accounts, categories: categories, tags: [], entries: [])
        }
        store.selectBook(books[0].id)
        return store
    }

    private func draft(_ store: LedgerStore, count: Int = 2, start: Date? = nil) -> LedgerRecurringPlanDraft {
        LedgerRecurringPlanDraft(bookID: store.activeBookID!, name: "订阅", accountID: store.accounts.first!.id,
            categoryID: store.categories.first!.id, amountMinor: 100, startAt: start ?? november,
            totalOccurrences: count, timeZoneIdentifier: "Pacific/Kiritimati")
    }

    private func saved(_ error: String?, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(error == nil, Comment(rawValue: error ?? ""), sourceLocation: sourceLocation)
    }

    private func enable(_ store: LedgerStore) throws {
        try saved(store.setAutomaticRecurringExecution(true, bookID: store.activeBookID!))
    }

    @Test func c1ScheduledMonthsBudgetCarryAndSilentReplay() throws {
        defer { cleanup() }
        let s = try fixture()
        var d = draft(s)
        d.rule = .monthly(everyMonths: 1, monthDays: [1], includesLastDay: false)
        let report = try LedgerRecurringDomain.calendar(timeZoneIdentifier: "America/Los_Angeles")
        let first = date("2026-11-01T12:00:00-08:00")
        let second = date("2026-12-01T12:00:00-08:00")
        try saved(s.setBudget(amountText: "10", cycle: .month, for: first, calendar: report))
        try saved(s.setBudgetCarrySettings(cycle: .month, enabled: true, startDate: first,
                                            calendar: report, carriesSurplus: true, carriesDeficit: true))
        try saved(s.createRecurringPlan(d, now: november))
        try enable(s)
        #expect(s.runDueRecurringPlans(now: now.addingTimeInterval(0.99)) == 2)
        #expect(s.recurringExecutionMessage == nil && !s.recurringLimitReached && s.recurringFailures.isEmpty)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        let plan = try #require(reopened.currentRecurringPlans.first)
        #expect(plan.updatedAt == now && plan.isFinished)
        #expect(plan.occurrences.map(\.scheduledDayKey) == ["20261101", "20261201"])
        #expect(reopened.entries.map(\.date) == [november, december])
        for (entry, occurrence) in zip(reopened.entries, plan.occurrences) {
            #expect(entry.date == occurrence.scheduledAt && entry.createdAt == now && entry.updatedAt == now)
            #expect(occurrence.postedAt == now && occurrence.entryID == entry.id)
        }
        let monthRows = LedgerSearchEngine.filter(reopened.storedDocument, using: .init(time: .month),
                                                  asOf: first, calendar: report)
        #expect(monthRows.map(\.recurringDayKey) == ["20261101"])
        #expect(reopened.entriesForCalendarDay(second, calendar: report).map(\.recurringDayKey) == ["20261201"])
        #expect(reopened.dailyIncomeExpenseSummaries(for: first, calendar: report).first?.expense == 100)
        #expect(reopened.monthlyIncomeExpenseTrend(endingAt: second, count: 2, calendar: report).map(\.expense) == [100, 100])
        #expect(reopened.budgetSpentMinor(for: first, calendar: report) == 100)
        #expect(reopened.budgetSpentMinor(for: second, calendar: report) == 100)
        #expect(reopened.budgetBalance(cycle: .month, for: second, calendar: report).carried == 900)
        #expect(reopened.runDueRecurringPlans(now: now) == 0)
        try LedgerRecurringLedger.validate(reopened.storedDocument)
    }

    @Test func c2ThreeWindowsAllAuthorizedBooksAndRestoredCopy() async throws {
        defer { cleanup() }
        let s = try fixture(3)
        for (index, book) in s.books.enumerated() {
            s.selectBook(book.id)
            try saved(s.createRecurringPlan(draft(s, count: 6), now: november))
            if index < 2 { try enable(s) }
        }
        let active = s.activeBookID
        let backup = root.appendingPathComponent("backup.json")
        try saved(s.exportBackup(to: backup))
        let copy = root.appendingPathComponent("copy")
        try LedgerBackupRestore.restoreCopy(from: backup, to: copy)
        let restored = try LedgerStartup.openLocalStore(at: copy.appendingPathComponent("ledger.json"))
        #expect(restored.setAutomaticRecurringExecution(true, bookID: restored.activeBookID!) != nil)
        #expect(restored.runDueRecurringPlans(now: now) == 0)
        let peer = try LedgerStartup.openLocalStore(at: url)
        var reentered = false
        let first = await s.runForegroundRecurringPlans(now: now) {
            if !reentered && s.storedDocument.entries.count == 5 {
                reentered = true
                #expect(peer.runDueRecurringPlans(now: now) == 0)
                #expect(s.runDueRecurringPlans(now: now, continuing: true) == 0)
                #expect(peer.recurringExecutionMessage == nil)
            }
            return true
        }
        #expect(first == 12 && reentered && s.activeBookID == active && s.entries.isEmpty)
        let doc = try LedgerPersistence(fileURL: url).loadOrSeed()
        #expect(Set(doc.entries.map(\.id)).count == 12)
        #expect(doc.recurringPlans?.map(\.completedCount) == [6, 6, 0])
        let order = s.books.prefix(2).map { $0.id.uuidString }.sorted()
        #expect(doc.entries.prefix(4).map { $0.bookID!.uuidString } == order + order)
    }

    @Test func c2ReadOnlyLedgerCannotBeReplacedByAutomaticPosting() throws {
        defer { cleanup() }
        let s = try fixture()
        try saved(s.createRecurringPlan(draft(s), now: november))
        try enable(s)
        let before = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        #expect(s.runDueRecurringPlans(now: now) == 0)
        #expect(s.entries.isEmpty && s.currentRecurringPlans.first?.nextDueAt == november)
        #expect(try Data(contentsOf: url) == before)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(s.runDueRecurringPlans(now: now) == 2)
    }

    @Test(arguments: [1, 4])
    func c3SessionLimitsTimerAndExplicitContinuation(_ plans: Int) throws {
        defer { cleanup() }
        let s = try fixture()
        let count = plans == 1 ? 31 : 30
        for _ in 0..<plans { try saved(s.createRecurringPlan(draft(s, count: count), now: november)) }
        try enable(s)
        let cap = plans == 1 ? 30 : 100
        #expect(s.runDueRecurringPlans(now: now) == cap)
        #expect(s.currentRecurringPlans.allSatisfy { $0.completedCount == cap / plans })
        #expect(s.recurringLimitReached && s.recurringExecutionMessage?.contains("仍有到期账单") == true)
        #expect(s.runDueRecurringPlans(now: now.addingTimeInterval(30)) == 0)
        let peer = try LedgerStartup.openLocalStore(at: url)
        #expect(peer.runDueRecurringPlans(now: now.addingTimeInterval(60)) == 0)
        #expect(peer.runDueRecurringPlans(now: now.addingTimeInterval(90), continuing: true) == count * plans - cap)
        #expect(peer.recurringExecutionMessage == nil && !peer.recurringLimitReached)
        #expect(peer.currentRecurringPlans.allSatisfy { $0.isFinished && $0.completedCount == count })
        #expect(Set(peer.entries.map(\.id)).count == count * plans)
    }

    @Test func c4ResumeChoicesLeapMonthEndAndAuditContinuity() throws {
        defer { cleanup() }
        let s = try fixture()
        let start = date("2028-01-31T00:00:00-05:00")
        let leap = date("2028-02-29T00:00:00-05:00")
        let end = date("2028-03-31T00:00:00-04:00")
        var skip = draft(s, count: 3, start: start)
        skip.timeZoneIdentifier = "America/New_York"
        skip.rule = .monthly(everyMonths: 1, monthDays: [], includesLastDay: true)
        skip.endDate = end
        var catchUp = skip
        catchUp.id = UUID()
        for d in [skip, catchUp] {
            try saved(s.createRecurringPlan(d, now: start))
            try saved(s.setRecurringPlanPaused(d.id, paused: true, now: start))
        }
        try enable(s)
        #expect(s.runDueRecurringPlans(now: leap) == 0)
        let before = s.storedDocument
        try saved(s.setRecurringPlanPaused(skip.id, paused: false, now: leap, mode: .skipToNextFuture))
        let after = s.storedDocument
        #expect(throws: (any Error).self) {
            try LedgerRecurringLedger.validateTransition(from: before, to: after, action: .resume(skip.id, .catchUp, leap))
        }
        try saved(s.setRecurringPlanPaused(catchUp.id, paused: false, now: leap, mode: .catchUp))
        #expect(s.runDueRecurringPlans(now: leap) == 2)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        let plan = try #require(reopened.currentRecurringPlans.first { $0.id == skip.id })
        #expect(plan.nextDueAt == end && plan.remainingCount == 1 && plan.completedCount == 0)
        let audit = try #require(plan.skippedPeriods?.first)
        #expect(audit.firstDueAt == start && audit.lastDueAt == leap && audit.resumedAt == leap && audit.skippedCount == 2)
        let context = LedgerRecurringLedger.context(in: reopened.storedDocument)
        for records in [[], [audit, audit], [.init(firstDueAt: start, lastDueAt: leap, skippedCount: 1, resumedAt: leap)],
                        [.init(firstDueAt: start, lastDueAt: leap, skippedCount: 2, resumedAt: start)]] {
            var broken = plan
            broken.skippedPeriods = records.isEmpty ? nil : records
            #expect(throws: (any Error).self) { try LedgerRecurringDomain.validateGraph([broken], context: context) }
        }
        #expect(reopened.runDueRecurringPlans(now: end) == 2)
        #expect(reopened.currentRecurringPlans.allSatisfy { $0.isFinished && $0.nextDueAt == nil })
        #expect(reopened.entries.map(\.recurringDayKey) == ["20280131", "20280229", "20280331", "20280331"])
        try LedgerRecurringLedger.validate(try LedgerPersistence(fileURL: url).loadOrSeed())
    }

    @Test func c4MultipleSkipsAcrossDSTAndFiniteExhaustion() throws {
        defer { cleanup() }
        let s = try fixture()
        let start = date("2028-03-11T00:00:00-05:00")
        let dst = date("2028-03-12T00:00:00-05:00")
        let next = date("2028-03-13T00:00:00-04:00")
        var d = draft(s, count: 3, start: start)
        d.timeZoneIdentifier = "America/New_York"
        try saved(s.createRecurringPlan(d, now: start))
        try enable(s)
        #expect(s.runDueRecurringPlans(now: start) == 1)
        for day in [dst, next] {
            try saved(s.setRecurringPlanPaused(d.id, paused: true, now: day))
            try saved(s.setRecurringPlanPaused(d.id, paused: false, now: day, mode: .skipToNextFuture))
            if day == dst { #expect(s.currentRecurringPlans.first?.nextDueAt == next) }
        }
        let p = try #require(s.currentRecurringPlans.first)
        #expect(p.isFinished && p.remainingCount == 0 && p.skippedPeriods?.count == 2 && p.completedCount == 1)
        var forged = p
        forged.skippedPeriods?.reverse()
        #expect(throws: (any Error).self) {
            try LedgerRecurringDomain.validateGraph([forged], context: LedgerRecurringLedger.context(in: s.storedDocument))
        }
    }

    @Test func c5FailureIsolationClockRollbackAndAttemptBudget() throws {
        defer { cleanup() }
        let s = try fixture()
        var tiny = draft(s, count: 1)
        tiny.amountMinor = 7
        tiny.foreignAmount = .init(currencyCode: "USD", originalMinor: 1, exchangeRate: "7.00")
        let futureClock = draft(s, count: 1)
        try saved(s.createRecurringPlan(tiny, now: november))
        try saved(s.createRecurringPlan(futureClock, now: now.addingTimeInterval(5)))
        try saved(s.createRecurringPlan(draft(s, count: 1), now: november))
        try saved(s.setCustomRate("0.01", for: "USD"))
        try enable(s)
        #expect(s.runDueRecurringPlans(now: now) == 1)
        #expect(Set(s.recurringFailures.map(\.planID)) == [tiny.id, futureClock.id])
        #expect(s.recurringExecutionMessage != nil && s.entries.count == 1)
        #expect(s.currentRecurringPlans.first { $0.id == tiny.id }?.nextDueAt == november)
        for _ in 1..<30 { #expect(s.runDueRecurringPlans(now: now) == 0) }
        try saved(s.setCustomRate(nil, for: "USD"))
        #expect(s.runDueRecurringPlans(now: now.addingTimeInterval(10)) == 0 && s.recurringLimitReached)
        s.endRecurringForegroundSession()
        #expect(s.runDueRecurringPlans(now: now.addingTimeInterval(10)) == 2)
        let item = try #require(s.currentRecurringPlans.first { $0.id == tiny.id }?.occurrences.first)
        #expect(item.rateSource == .plan && item.executionExchangeRate == "7.00")
        #expect(s.recurringExecutionMessage == nil && !s.recurringLimitReached)
    }

    @Test func c5BookScopedValuationHistoryAndCustomQuotePriority() throws {
        defer { cleanup() }
        let seed = try fixture(2, path: root.appendingPathComponent("seed/ledger.json"))
        var document = seed.storedDocument
        let book = document.books[0].id
        var usd = LedgerAccount(name: "美元", openingBalanceMinor: 100, bookID: book,
                                kind: .cash, currencyCode: "USD", openingBalanceDate: .distantPast)
        usd.openingCurrencyCode = "USD"
        usd.assetValuationRate = "7.50"
        document.accounts.append(usd)
        let s = try LedgerStartup.openLocalStore(at: url) { document }
        s.selectBook(book)
        var plan = draft(s, count: 3)
        plan.amountMinor = 710
        plan.foreignAmount = .init(currencyCode: "USD", originalMinor: 100, exchangeRate: "7.10")
        try saved(s.createRecurringPlan(plan, now: november))
        try enable(s)
        #expect(s.runDueRecurringPlans(now: november) == 1)
        try saved(s.setCustomRate("8.00", for: "USD"))
        #expect(s.runDueRecurringPlans(now: november.addingTimeInterval(86_400)) == 1)
        try saved(s.setCustomRate(nil, for: "USD"))
        s.selectBook(document.books[1].id)
        var other = draft(s, count: 1)
        other.amountMinor = plan.amountMinor
        other.foreignAmount = plan.foreignAmount
        try saved(s.createRecurringPlan(other, now: november))
        try enable(s)
        #expect(s.runDueRecurringPlans(now: now) == 2)
        let persisted = try LedgerPersistence(fileURL: url).loadOrSeed()
        let plans = try #require(persisted.recurringPlans)
        let history = try #require(plans.first { $0.id == plan.id }?.occurrences)
        #expect(history.map(\.rateSource) == [.valuation, .custom, .history])
        #expect(history.map(\.executionExchangeRate) == ["7.50", "8.00", "8.00"])
        let fallback = try #require(plans.first { $0.id == other.id }?.occurrences.first)
        #expect(fallback.rateSource == .plan && fallback.executionExchangeRate == "7.10")
    }

    @Test func c5ThirdWriteConflictKeepsDurablePrefix() async throws {
        defer { cleanup() }
        let s = try fixture()
        try saved(s.createRecurringPlan(draft(s, count: 5), now: november))
        try enable(s)
        var injected = false
        let n = await s.runForegroundRecurringPlans(now: now) {
            if s.entries.count == 2 && !injected {
                // An independent writer changes only whitespace. JSON remains readable.
                do {
                    var data = try Data(contentsOf: url)
                    data.append(10)
                    try data.write(to: url, options: .atomic)
                    injected = true
                } catch { Issue.record("冲突注入失败") }
            }
            return true
        }
        #expect(injected && n == 2 && s.entries.count == 2 && s.recurringExecutionMessage != nil)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.entries.count == 2)
        #expect(reopened.runDueRecurringPlans(now: now) == 3)
        #expect(Set(reopened.entries.map(\.id)).count == 5)
    }

    @Test func c5StopBetweenCommitsWhenBackgroundedOrRevoked() async throws {
        defer { cleanup() }
        let s = try fixture()
        try saved(s.createRecurringPlan(draft(s, count: 4), now: november))
        try enable(s)
        let first = await s.runForegroundRecurringPlans(now: now) { s.entries.count < 1 }
        #expect(first == 1)
        let second = await s.runForegroundRecurringPlans(now: now) {
            if s.entries.count == 2 { #expect(s.setAutomaticRecurringExecution(false, bookID: s.activeBookID!) == nil) }
            return true
        }
        #expect(second == 1 && s.entries.count == 2)
        #expect(s.runDueRecurringPlans(now: now) == 0)
    }

    @Test func c6OfflineIdentityRevisionAndFrozenExchangeRate() throws {
        defer { cleanup() }
        let s = try fixture()
        var d = draft(s)
        d.id = UUID(uuidString: "00112233-4455-6677-8899-aabbccddeeff")!
        d.foreignAmount = .init(currencyCode: "USD", originalMinor: 100, exchangeRate: "7.00")
        d.amountMinor = 700
        try saved(s.createRecurringPlan(d, now: november))
        let original = try #require(s.currentRecurringPlans.first)
        let token = try #require(original.pendingOccurrenceID)
        #expect(token.uuidString == "ABA9F1F7-26CB-8577-A65E-C5FD94E4792F")
        d.note = "同日同金额修改"
        try saved(s.updateRecurringPlan(d, now: november))
        let edited = try #require(s.currentRecurringPlans.first)
        #expect(edited.pendingOccurrenceID == token && edited.semanticRevision == 1)
        #expect(s.postRecurringOccurrence(planID: d.id, capturedOccurrenceID: token,
            capturedRevision: original.semanticRevision, now: now, confirmedRate: "7.00") != nil)
        #expect(s.postRecurringOccurrence(planID: d.id, capturedOccurrenceID: token,
            capturedRevision: edited.semanticRevision, now: now) != nil)
        let peerURL = root.appendingPathComponent("peer/ledger.json")
        let peer = try LedgerStartup.openLocalStore(at: peerURL) { s.storedDocument }
        try saved(peer.setCustomRate("8.00", for: "USD"))
        for store in [s, peer] {
            try enable(store)
            #expect(store.runDueRecurringPlans(now: now) == 2)
            #expect(store.runDueRecurringPlans(now: now) == 0)
        }
        let a = try #require(s.currentRecurringPlans.first?.occurrences)
        let b = try #require(peer.currentRecurringPlans.first?.occurrences)
        #expect(a.map(\.id) == b.map(\.id) && a.map(\.entryID) == b.map(\.entryID))
        #expect(a[0].entryID.uuidString == "59E2F3EE-89E5-8C1C-8926-AFFDA475310F")
        #expect(a.map(\.rateSource) == [.plan, .plan] && b.map(\.rateSource) == [.custom, .custom])
        #expect(s.entries.map(\.amountMinor) == [700, 700] && peer.entries.map(\.amountMinor) == [800, 800])
        var duplicate = s.storedDocument
        duplicate.recurringPlans?[0].occurrences.append(b[0])
        duplicate.entries.append(peer.entries[0])
        #expect(LedgerRecurringLedger.validationMessage(duplicate) != nil)
    }

    @Test func c7ForgedTimesArchiveAndV3Restore() throws {
        defer { cleanup() }
        let s = try fixture(2)
        var d = draft(s, count: 4)
        d.amountMinor = 720
        d.foreignAmount = .init(currencyCode: "USD", originalMinor: 100, exchangeRate: "7.20")
        try saved(s.createRecurringPlan(d, now: november))
        d.note = "审核"
        try saved(s.updateRecurringPlan(d, now: november))
        s.setBookArchived(d.bookID, archived: true)
        #expect(s.activeBookID == d.bookID && s.activeBook?.isArchived == false && s.bookMessage != nil)
        try saved(s.setRecurringPlanPaused(d.id, paused: true, now: november))
        try saved(s.setRecurringPlanPaused(d.id, paused: false, now: november, mode: .skipToNextFuture))
        let previous = s.storedDocument
        let p = try #require(s.currentRecurringPlans.first)
        let token = try #require(p.pendingOccurrenceID)
        try saved(s.postRecurringOccurrence(planID: d.id, capturedOccurrenceID: token, capturedRevision: p.semanticRevision,
                                            now: now.addingTimeInterval(0.9), confirmedRate: "7.20"))
        let doc = s.storedDocument
        let action = LedgerRecurringPersistenceAction.post(planID: d.id, occurrenceID: token, postedAt: now,
                                                          revision: p.semanticRevision, rate: "7.20", source: .plan)
        try LedgerRecurringLedger.validateTransition(from: previous, to: doc, action: action)
        var old = doc
        old.entries[0].date = now
        #expect(LedgerRecurringLedger.validationMessage(old) != nil)
        for time in [now.addingTimeInterval(0.1), now.addingTimeInterval(60), november] {
            var bad = doc
            bad.recurringPlans?[0].updatedAt = time
            bad.recurringPlans?[0].occurrences[0].postedAt = time
            bad.entries[0].createdAt = time
            bad.entries[0].updatedAt = time
            #expect(throws: (any Error).self) {
                try LedgerRecurringLedger.validateTransition(from: previous, to: bad, action: action)
            }
            #expect(throws: (any Error).self) { try s.persistence.save(bad) }
        }
        let backup = root.appendingPathComponent("complete.json")
        try saved(s.exportBackup(to: backup))
        #expect(try LedgerBackupInspector.read(backup).schemaVersion == 3)
        let copy = root.appendingPathComponent("recovered")
        try LedgerBackupRestore.restoreCopy(from: backup, to: copy)
        let restored = try LedgerPersistence(fileURL: copy.appendingPathComponent("ledger.json")).loadOrSeed()
        #expect(restored.schemaVersion == 45 && restored.recurringPlans == doc.recurringPlans)
        #expect(restored.entries == doc.entries)
        try LedgerRecurringLedger.validate(restored)
    }
}
