import Foundation

@main struct InstallmentSettingsGHCheck {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostInstallmentSettingsGH-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var checks = 0
        var preferenceSuites: [(UserDefaults, String)] = []
        defer { for (suite, name) in preferenceSuites { suite.removePersistentDomain(forName: name) } }
        func expect(_ value: @autoclosure () -> Bool, _ name: String) {
            guard value() else { fputs("FAIL: \(name)\n", stderr); exit(1) }
            checks += 1
        }
        func preferences(_ suffix: String) -> UserDefaults {
            let name = "ApolloCost.InstallmentSettingsGH.\(suffix).\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: name)!
            suite.removePersistentDomain(forName: name)
            preferenceSuites.append((suite, name))
            return suite
        }
        func read(_ url: URL) throws -> LedgerDocument {
            try LedgerPersistence(fileURL: url).loadOrSeed()
        }
        func fixture() -> LedgerDocument {
            let bookID = UUID()
            let book = LedgerBook(id: bookID, name: "GH 虚构账本")
            let cash = LedgerAccount(id: UUID(), name: "现金", openingBalanceMinor: 20_000,
                                     bookID: bookID, kind: .cash)
            var card = LedgerAccount(id: UUID(), name: "信用卡", openingBalanceMinor: 0,
                                     bookID: bookID, kind: .credit, creditLimitMinor: 10_000)
            card.typeIdentifier = "信用卡"
            let categories = LedgerDocument.defaultCategories(bookID: bookID)
            let apparel = categories.first { $0.name == "服饰" && $0.kind == .expense }!
            let marker = LedgerEntry(
                date: Date(timeIntervalSince1970: 1_790_000_000), kind: .expense, amountMinor: 25,
                accountID: cash.id, category: apparel.name, note: "GC marker sentinel",
                bookID: bookID, categoryID: apparel.id, externalRequestID: UUID()
            )
            return LedgerDocument(schemaVersion: 18, books: [book], accounts: [cash, card],
                                  categories: categories, tags: [], entries: [marker])
        }
        func draft(_ document: LedgerDocument, name: String) -> LedgerInstallmentPlanDraft {
            let book = document.books[0]
            let card = document.accounts.first { $0.kind == .credit }!
            let apparel = document.categories.first { $0.name == "服饰" && $0.kind == .expense }!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
            return LedgerInstallmentPlanDraft(
                bookID: book.id, name: name, creditAccountID: card.id, categoryID: apparel.id,
                principalMinor: 1_201, termCount: 3, interestMinor: 4,
                firstPlannedAt: date, note: "GH settings test"
            )
        }
        func create(_ store: LedgerStore, _ document: LedgerDocument, _ name: String) -> UUID {
            let planDraft = draft(document, name: name)
            guard store.createInstallmentPlan(planDraft, now: Date(timeIntervalSince1970: 1_795_000_000)) == nil,
                  let plan = store.currentInstallmentPlans.first(where: { $0.name == name }) else {
                fputs("FAIL: fixture installment creation for \(name)\n", stderr); exit(1)
            }
            return plan.id
        }

        let source = fixture()
        let sourceMarker = source.entries[0].externalRequestID!
        let sourceEntry = source.entries[0]
        let sourceAccounts = source.accounts
        let ledgerURL = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: ledgerURL).save(source)
        let store = LedgerStore(fileURL: ledgerURL, preferences: preferences("main"))
        expect(store.activeBookID == source.books[0].id, "fixture opens the expected active book")
        let targetID = create(store, source, "GH settings target")
        let otherID = create(store, source, "GH untouched plan")
        let createdDocument = try read(ledgerURL)
        let createdTarget = createdDocument.installmentPlans!.first { $0.id == targetID }!
        let createdOther = createdDocument.installmentPlans!.first { $0.id == otherID }!
        let stableTermIDs = createdTarget.terms.map(\.id)
        let stableDates = createdTarget.terms.map(\.plannedAt)
        let totalEntryIDs = createdDocument.entries.map(\.id)
        expect(createdDocument.schemaVersion == 18, "existing rule schema is not needlessly upgraded")
        expect(store.entries.count == 1 && store.accounts == sourceAccounts, "plan creation leaves original entries and accounts unchanged")

        let modes: [(String, [Int64], [Int64])] = [
            ("half-up-2dp-remainder-first", [401, 400, 400], [2, 1, 1]),
            ("half-up-2dp-remainder-last", [400, 400, 401], [1, 1, 2]),
            ("ceil-2dp-remainder-first", [399, 401, 401], [0, 2, 2]),
            ("ceil-2dp-remainder-last", [401, 401, 399], [2, 2, 0]),
            ("floor-2dp-remainder-first", [401, 400, 400], [2, 1, 1]),
            ("floor-2dp-remainder-last", [400, 400, 401], [1, 1, 2])
        ]
        for (mode, expectedPrincipal, expectedInterest) in modes {
            expect(store.updateUnpostedInstallmentSettings(
                planID: targetID, roundingMode: mode,
                interestBookingMode: "period", interestCreditOccupancyMode: "period"
            ) == nil, "unposted plan accepts \(mode)")
            let updated = store.currentInstallmentPlans.first { $0.id == targetID }!
            expect(updated.terms.map(\.principalMinor) == expectedPrincipal, "\(mode) produces exact principal allocation")
            expect(updated.terms.map(\.interestMinor) == expectedInterest, "\(mode) produces exact interest allocation")
            expect(updated.terms.reduce(Int64(0)) { $0 + $1.principalMinor } == 1_201,
                   "\(mode) preserves principal total")
            expect(updated.terms.reduce(Int64(0)) { $0 + $1.interestMinor } == 4,
                   "\(mode) preserves interest total")
        }

        expect(store.updateUnpostedInstallmentSettings(
            planID: targetID, roundingMode: "ceil-2dp-remainder-first",
            interestBookingMode: "first", interestCreditOccupancyMode: "period"
        ) == nil, "first-term interest booking is editable")
        var target = store.currentInstallmentPlans.first { $0.id == targetID }!
        expect(target.terms.map(\.interestMinor) == [4, 0, 0], "first booking places all interest in term one")
        let cardID = target.creditAccountID
        expect(store.estimatedCreditAvailableMinor(for: cardID) == 7_598,
               "period occupancy keeps both plans' principal reservations only")

        expect(store.updateUnpostedInstallmentSettings(
            planID: targetID, roundingMode: "floor-2dp-remainder-last",
            interestBookingMode: "first", interestCreditOccupancyMode: "upfront"
        ) == nil, "upfront interest occupancy is editable")
        target = store.currentInstallmentPlans.first { $0.id == targetID }!
        expect(target.terms.map(\.principalMinor) == [400, 400, 401] && target.terms.map(\.interestMinor) == [4, 0, 0],
               "new settings reallocate amounts while keeping total principal and interest")
        expect(store.estimatedCreditAvailableMinor(for: cardID) == 7_594,
               "upfront occupancy reserves the target plan's four minor units of interest")
        expect(target.id == createdTarget.id && target.bookID == createdTarget.bookID &&
               target.creditAccountID == createdTarget.creditAccountID && target.categoryID == createdTarget.categoryID &&
               target.name == createdTarget.name && target.note == createdTarget.note &&
               target.principalMinor == createdTarget.principalMinor && target.interestMinor == createdTarget.interestMinor &&
               target.createdAt == createdTarget.createdAt && target.terms.map(\.id) == stableTermIDs &&
               target.terms.map(\.plannedAt) == stableDates,
               "settings edit preserves plan and term identity, endpoints, dates, name, note, and totals")
        expect(store.currentInstallmentPlans.first { $0.id == otherID } == createdOther,
               "settings edit preserves the other plan exactly")
        expect(store.entries.map(\.id) == totalEntryIDs && store.entries.first?.externalRequestID == sourceMarker,
               "settings edit preserves existing GC request marker and creates no entries")

        let successBytes = try Data(contentsOf: ledgerURL)
        let successDoc = try read(ledgerURL)
        let reopenedStore = LedgerStore(fileURL: ledgerURL, preferences: preferences("reopened"))
        expect(reopenedStore.currentInstallmentPlans.first { $0.id == targetID } == target,
               "settings survive a real close and reopen")
        expect(successDoc.entries.first == sourceEntry && successDoc.accounts == sourceAccounts,
               "saved ledger keeps original marker-bearing row and accounts byte model")
        let unknownModeBytes = try Data(contentsOf: ledgerURL)
        let unknownModeError = reopenedStore.updateUnpostedInstallmentSettings(
            planID: targetID, roundingMode: "unknown-policy",
            interestBookingMode: "period", interestCreditOccupancyMode: "period"
        )
        expect(unknownModeError != nil && reopenedStore.currentInstallmentPlans.first { $0.id == targetID } == target,
               "unknown rounding raw value is rejected without publishing")
        let unknownModeAfter = try Data(contentsOf: ledgerURL)
        expect(unknownModeAfter == unknownModeBytes, "invalid mode does not write the ledger")
        var alteredPlan = successDoc
        let alteredPlanIndex = alteredPlan.installmentPlans!.firstIndex { $0.id == targetID }!
        alteredPlan.installmentPlans![alteredPlanIndex].note = "unauthorized note edit"
        do {
            try LedgerPersistence(fileURL: ledgerURL).save(
                alteredPlan, allowingUnpostedInstallmentSettingsUpdate: targetID
            )
            expect(false, "settings persistence action rejects unrelated plan field mutation")
        } catch {
            expect(true, "settings persistence action rejects unrelated plan field mutation")
        }
        var alteredEntry = successDoc
        alteredEntry.entries[0].note = "unauthorized ordinary entry edit"
        do {
            try LedgerPersistence(fileURL: ledgerURL).save(
                alteredEntry, allowingUnpostedInstallmentSettingsUpdate: targetID
            )
            expect(false, "settings persistence action rejects unrelated ledger mutation")
        } catch {
            expect(true, "settings persistence action rejects unrelated ledger mutation")
        }
        let afterTransitionReject = try read(ledgerURL)
        expect(afterTransitionReject.installmentPlans!.first { $0.id == targetID } == target,
               "rejected transition mutations leave the saved plan unchanged")

        // Force save's pre-write read to fail using only this temporary ledger.
        let parkedLedger = root.appendingPathComponent("ledger-parked.json")
        try FileManager.default.moveItem(at: ledgerURL, to: parkedLedger)
        try FileManager.default.createDirectory(at: ledgerURL, withIntermediateDirectories: false)
        let beforeFailedSave = reopenedStore.currentInstallmentPlans
        let failure = reopenedStore.updateUnpostedInstallmentSettings(
            planID: targetID, roundingMode: "half-up-2dp-remainder-first",
            interestBookingMode: "period", interestCreditOccupancyMode: "period"
        )
        expect(failure != nil, "filesystem read/write failure is surfaced")
        expect(reopenedStore.currentInstallmentPlans == beforeFailedSave,
               "failed persistence does not publish new in-memory settings")
        try FileManager.default.removeItem(at: ledgerURL)
        try FileManager.default.moveItem(at: parkedLedger, to: ledgerURL)
        let restoredBytes = try Data(contentsOf: ledgerURL)
        expect(restoredBytes == successBytes,
               "failed persistence leaves the saved ledger bytes unchanged")

        let beforePost = try read(ledgerURL)
        let liveStore = LedgerStore(fileURL: ledgerURL, preferences: preferences("post"))
        let otherFirstTermID = liveStore.currentInstallmentPlans.first { $0.id == otherID }!.terms[0].id
        let otherPostFailure = liveStore.postInstallmentTerms(
            planID: otherID, capturedTermIDs: [otherFirstTermID],
            now: Date(timeIntervalSince1970: 1_798_800_000)
        )
        expect(otherPostFailure == nil, "a different existing GE plan remains postable after settings edit: \(otherPostFailure ?? "ok")")
        let postedOther = liveStore.currentInstallmentPlans.first { $0.id == otherID }!
        expect(postedOther.terms[0].postedPrincipalEntryID != nil,
               "normal posting can add a marker after settings edit")
        let firstTermID = liveStore.currentInstallmentPlans.first { $0.id == targetID }!.terms[0].id
        let postFailure = liveStore.postInstallmentTerms(
            planID: targetID, capturedTermIDs: [firstTermID],
            now: Date(timeIntervalSince1970: 1_798_800_000)
        )
        expect(postFailure == nil, "fixture can post a term before testing edit rejection: \(postFailure ?? "ok")")
        let postedBytes = try Data(contentsOf: ledgerURL)
        let postedPlan = liveStore.currentInstallmentPlans.first { $0.id == targetID }!
        expect(postedPlan.terms[0].postedPrincipalEntryID != nil, "one term is now posted")
        let postedError = liveStore.updateUnpostedInstallmentSettings(
            planID: targetID, roundingMode: "half-up-2dp-remainder-first",
            interestBookingMode: "period", interestCreditOccupancyMode: "period"
        )
        expect(postedError != nil && liveStore.currentInstallmentPlans.first { $0.id == targetID } == postedPlan,
               "posted plan settings are rejected without publishing changes")
        let afterPostedRejectBytes = try Data(contentsOf: ledgerURL)
        expect(afterPostedRejectBytes == postedBytes,
               "rejected posted-plan edit does not write the ledger")
        expect(beforePost.entries.count == 1, "post fixture begins with only the external-marker row")

        // Schema 13 plans can move into the already-defined rule schemas;
        // each first use retains the same pre-upgrade backup behavior as create.
        var upgradeFixture = fixture()
        upgradeFixture.schemaVersion = 13
        upgradeFixture.entries = []
        let upgradeURL = root.appendingPathComponent("schema-upgrade.json")
        try LedgerPersistence(fileURL: upgradeURL).save(upgradeFixture)
        let upgradeStore = LedgerStore(fileURL: upgradeURL, preferences: preferences("upgrade"))
        let upgradeID = create(upgradeStore, upgradeFixture, "GH schema upgrade")
        let createdAt13 = try read(upgradeURL)
        expect(createdAt13.schemaVersion == 13, "default plan remains on schema 13")
        expect(upgradeStore.updateUnpostedInstallmentSettings(
            planID: upgradeID, roundingMode: "ceil-2dp-remainder-first",
            interestBookingMode: "period", interestCreditOccupancyMode: "period"
        ) == nil, "first nondefault allocation rule updates successfully")
        let afterRulesUpgrade = try read(upgradeURL)
        expect(afterRulesUpgrade.schemaVersion == 16, "rule edit raises schema 13 to schema 16")
        let rulesBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .contains { $0.lastPathComponent.contains("before-installment-rules") }
        expect(rulesBackup, "schema 16 rule edit keeps a pre-upgrade backup")
        expect(upgradeStore.updateUnpostedInstallmentSettings(
            planID: upgradeID, roundingMode: "ceil-2dp-remainder-first",
            interestBookingMode: "first", interestCreditOccupancyMode: "upfront"
        ) == nil, "first/upfront interest settings update successfully")
        let afterInterestUpgrade = try read(upgradeURL)
        expect(afterInterestUpgrade.schemaVersion == 17, "interest edit raises schema 16 to schema 17")
        let interestBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .contains { $0.lastPathComponent.contains("before-installment-interest") }
        expect(interestBackup, "schema 17 interest edit keeps a pre-upgrade backup")

        // 0/1-decimal plans are valid existing data, but this editor refuses them.
        for precision in [0, 1] {
            let precisionDoc = fixture()
            let precisionURL = root.appendingPathComponent("precision-\(precision).json")
            try LedgerPersistence(fileURL: precisionURL).save(precisionDoc)
            let precisionStore = LedgerStore(fileURL: precisionURL, preferences: preferences("precision-\(precision)"))
            var precisionDraft = draft(precisionDoc, name: "GH precision \(precision)")
            precisionDraft.precisionDigits = precision
            expect(precisionStore.createInstallmentPlan(
                precisionDraft, now: Date(timeIntervalSince1970: 1_795_000_000)
            ) == nil, "\(precision)-decimal plan fixture is valid")
            let planID = precisionStore.currentInstallmentPlans[0].id
            expect(precisionStore.updateUnpostedInstallmentSettings(
                planID: planID, roundingMode: "half-up-2dp-remainder-first",
                interestBookingMode: "period", interestCreditOccupancyMode: "period"
            ) != nil, "\(precision)-decimal plan edit is explicitly rejected")
        }

        let validPlan = createdOther
        var unsupportedThreeDigit = validPlan
        unsupportedThreeDigit.precisionDigits = 3
        let accountSnapshots = LedgerInstallmentLedger.accountSnapshots(in: source)
        let categorySnapshots = LedgerInstallmentLedger.categorySnapshots(in: source)
        do {
            _ = try LedgerInstallmentDomain.replacingUnpostedPlanSettings(
                planID: unsupportedThreeDigit.id,
                roundingMode: "half-up-2dp-remainder-first", interestBookingMode: "period",
                interestCreditOccupancyMode: "period", plans: [unsupportedThreeDigit], entries: [],
                bookIDs: Set(source.books.map(\.id)), accounts: accountSnapshots,
                categories: categorySnapshots, calendar: .current
            )
            expect(false, "3-decimal plan is rejected by the domain boundary")
        } catch {
            expect(true, "3-decimal plan is rejected by the domain boundary")
        }

        print("PASS: \(checks) focused GH installment-settings checks")
    }
}
