import Foundation

private enum GEStoreFailure: Error { case failed(String, passed: Int) }

@main enum GEInstallmentPrecisionStoreChecks {
    @MainActor static func main() {
        do { try run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor private static func run() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ApolloCostInstallmentPrecisionGE-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        var suites: [(UserDefaults, String)] = []
        defer { for (suite, name) in suites { suite.removePersistentDomain(forName: name) } }
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw GEStoreFailure.failed(label, passed: checks) }
            checks += 1
        }
        func rejected(_ label: String, _ action: () throws -> Void) throws {
            do { try action() } catch { checks += 1; return }
            throw GEStoreFailure.failed(label, passed: checks)
        }
        func encode<T: Encodable>(_ value: T) throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(value)
        }
        func state(_ store: LedgerStore) throws -> [Data] {
            try [encode(store.books), encode(store.accounts), encode(store.categories), encode(store.tags),
                 encode(store.entries), encode(store.currentInstallmentPlans), encode(store.currentRecurringPlans)]
        }
        func read(_ url: URL) throws -> LedgerDocument { try LedgerPersistence(fileURL: url).loadOrSeed() }
        func preferences(for bookID: UUID) -> UserDefaults {
            let name = "ApolloCost.GEPrecision.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: name)!
            suite.set(bookID.uuidString, forKey: "ApolloCost.activeBookID")
            suites.append((suite, name))
            return suite
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }
        let now = date(2026, 11, 16).addingTimeInterval(0.875)

        let book = LedgerBook(name: "GE虚构主账本", sortOrder: 0)
        let otherBook = LedgerBook(name: "GE保留旁账本", sortOrder: 1)
        let cash = LedgerAccount(name: "GE现金", openingBalanceMinor: 100_000, bookID: book.id)
        var card = LedgerAccount(name: "GE信用卡", openingBalanceMinor: 0, bookID: book.id,
            kind: .credit, creditLimitMinor: 100_000)
        card.typeIdentifier = "信用卡"
        let otherCash = LedgerAccount(name: "GE旁账本现金", openingBalanceMinor: 77_777, bookID: otherBook.id)
        var otherCard = LedgerAccount(name: "GE旁账本信用卡", openingBalanceMinor: 0, bookID: otherBook.id,
            kind: .credit, creditLimitMinor: 50_000)
        otherCard.typeIdentifier = "信用卡"
        let categories = LedgerDocument.defaultCategories(bookID: book.id) +
            LedgerDocument.defaultCategories(bookID: otherBook.id)
        let category = categories.first { $0.bookID == book.id && $0.kind == .expense && $0.name == "服饰" }!
        let otherCategory = categories.first { $0.bookID == otherBook.id && $0.kind == .income && $0.isOrdinaryEntryCategory }!
        let externalRequestID = UUID()
        let ordinary = LedgerEntry(date: date(2026, 10, 5), kind: .expense, amountMinor: 55,
            accountID: cash.id, category: category.name, note: "GE保留历史流水", bookID: book.id,
            categoryID: category.id, createdAt: date(2026, 10, 5), updatedAt: date(2026, 10, 5))
        let externalSentinel = LedgerEntry(date: date(2026, 10, 6), kind: .expense, amountMinor: 123,
            accountID: cash.id, category: category.name, note: "GE保留外部请求标记", bookID: book.id,
            categoryID: category.id, createdAt: date(2026, 10, 6), updatedAt: date(2026, 10, 6),
            externalRequestID: externalRequestID)
        let otherEntry = LedgerEntry(date: date(2026, 10, 7), kind: .income, amountMinor: 99,
            accountID: otherCash.id, category: otherCategory.name, note: "GE旁账本历史", bookID: otherBook.id,
            categoryID: otherCategory.id, createdAt: date(2026, 10, 7), updatedAt: date(2026, 10, 7))
        let seed = LedgerDocument(schemaVersion: 18, books: [book, otherBook],
            accounts: [cash, card, otherCash, otherCard], categories: categories, tags: [],
            entries: [ordinary, externalSentinel, otherEntry])

        func makeDraft(name: String, precision: Int = 2, integerInterest: Bool? = nil,
                       principal: Int64 = 1_037, interest: Int64 = 100) -> LedgerInstallmentPlanDraft {
            LedgerInstallmentPlanDraft(bookID: book.id, name: name, creditAccountID: card.id,
                categoryID: category.id, principalMinor: principal, termCount: 3, interestMinor: interest,
                roundingMode: "half-up-2dp-remainder-first", interestBookingMode: "period",
                interestCreditOccupancyMode: "period", firstPlannedAt: date(2027, 1, 31),
                note: "GE虚构精度验证", precisionDigits: precision,
                integerInterestRounding: integerInterest)
        }

        let fileURL = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: fileURL).save(seed)
        let prefs = preferences(for: book.id)
        var store = LedgerStore(fileURL: fileURL, preferences: prefs)
        let oldDraft = LedgerInstallmentPlanDraft(bookID: book.id, name: "GE保留GB-GD旧计划",
            creditAccountID: card.id, categoryID: category.id, principalMinor: 1_201,
            termCount: 3, interestMinor: 4, roundingMode: "floor-2dp-remainder-last",
            interestBookingMode: "first", interestCreditOccupancyMode: "upfront",
            firstPlannedAt: date(2027, 1, 31), note: "GE旧模式哨兵", precisionDigits: 2)
        try check(store.createInstallmentPlan(oldDraft, now: now) == nil &&
            (try read(fileURL)).schemaVersion == 18,
            "legacy GB/GD plan remains at schema18")
        let legacyPlan = store.currentInstallmentPlans.first { $0.name == oldDraft.name }!
        try check(legacyPlan.precisionDigits == nil && legacyPlan.integerInterestRounding == nil &&
            legacyPlan.terms.map(\.principalMinor) == [400, 400, 401] &&
            legacyPlan.terms.map(\.interestMinor) == [4, 0, 0],
            "legacy 2dp floor-last plan retains nil precision fields and [400,400,401]/[4,0,0]")
        try check(store.postInstallmentTerms(planID: legacyPlan.id,
            capturedTermIDs: [legacyPlan.terms[0].id], now: now) == nil,
            "legacy GB/GD sentinel has real principal and interest rows")

        let baseline = try read(fileURL)
        let baselineBytes = try Data(contentsOf: fileURL)
        let legacyPlanSnapshot = baseline.installmentPlans!.first { $0.id == legacyPlan.id }!
        let legacyEntries = baseline.entries
        let oldJSON = try JSONSerialization.jsonObject(with: baselineBytes) as! [String: Any]
        let oldPlansJSON = oldJSON["installmentPlans"] as! [[String: Any]]
        let oldPlanJSON = oldPlansJSON.first { ($0["id"] as? String) == legacyPlan.id.uuidString }!
        try check(baseline.schemaVersion == 18 && oldPlanJSON["precisionDigits"] == nil &&
            oldPlanJSON["integerInterestRounding"] == nil,
            "old 2dp JSON omits new precision keys at schema18")
        let beforeReload = try Data(contentsOf: fileURL)
        store = LedgerStore(fileURL: fileURL, preferences: prefs)
        let afterReload = try Data(contentsOf: fileURL)
        try check(beforeReload == afterReload && store.currentInstallmentPlans.first?.precisionDigits == nil &&
            (try read(fileURL)).schemaVersion == 18,
            "reload of legacy 2dp plan does not rewrite fields or upgrade schema")

        func assertLegacyPreserved(_ label: String) throws {
            let document = try read(fileURL)
            let restoredLegacy = document.installmentPlans?.first { $0.id == legacyPlan.id }
            let preservedEntries = document.entries.filter { Set(legacyEntries.map(\.id)).contains($0.id) }
            try check(restoredLegacy == legacyPlanSnapshot && preservedEntries == legacyEntries &&
                document.entries.first(where: { $0.externalRequestID == externalRequestID }) == externalSentinel &&
                document.entries.first(where: { $0.id == otherEntry.id }) == otherEntry,
                label)
        }

        let beforeFirst19 = try Data(contentsOf: fileURL)
        try check(store.createInstallmentPlan(makeDraft(name: "GE0位精度整数利息", precision: 0,
            integerInterest: true), now: now) == nil,
            "first precision-backed plan creates successfully")
        let integerPlan = store.currentInstallmentPlans.first { $0.name == "GE0位精度整数利息" }!
        try check(integerPlan.precisionDigits == 0 && integerPlan.integerInterestRounding == true &&
            integerPlan.terms.map(\.principalMinor) == [437, 300, 300] &&
            integerPlan.terms.map(\.interestMinor) == [100, 0, 0],
            "0dp integer interest allocates principal [437,300,300] and interest [100,0,0]")
        let upgraded = try read(fileURL)
        let first19BackupNames = try fm.contentsOfDirectory(atPath: root.path).filter {
            $0.hasPrefix("ledger.before-installment-")
        }
        try check(upgraded.schemaVersion == 19 && first19BackupNames.count == 1 &&
            first19BackupNames[0].hasPrefix("ledger.before-installment-precision-") &&
            (try Data(contentsOf: root.appendingPathComponent(first19BackupNames[0]))) == beforeFirst19,
            "first schema19 write takes an exact before-installment-precision backup")
        try assertLegacyPreserved("first precision upgrade preserves old rows, GB/GD plan and external request sentinel")

        try check(store.createInstallmentPlan(makeDraft(name: "GE0位精度分位利息", precision: 0,
            integerInterest: false), now: now) == nil,
            "0dp principal with cent-level interest creates")
        let centsPlan = store.currentInstallmentPlans.first { $0.name == "GE0位精度分位利息" }!
        try check(centsPlan.terms.map(\.principalMinor) == [437, 300, 300] &&
            centsPlan.terms.map(\.interestMinor) == [34, 33, 33],
            "0dp non-integer interest allocates [34,33,33]")

        try check(store.createInstallmentPlan(makeDraft(name: "GE1位精度", precision: 1), now: now) == nil,
            "1dp precision plan creates")
        let oneDigitPlan = store.currentInstallmentPlans.first { $0.name == "GE1位精度" }!
        try check(oneDigitPlan.precisionDigits == 1 &&
            oneDigitPlan.terms.map(\.principalMinor) == [337, 350, 350] &&
            oneDigitPlan.terms.map(\.interestMinor) == [40, 30, 30],
            "1dp allocates principal [337,350,350] and interest [40,30,30]")
        try assertLegacyPreserved("0dp and1dp plans preserve pre-existing GB/GD and URL-linked ledger data")

        let prePostBytes = try Data(contentsOf: fileURL)
        let firstTerm = integerPlan.terms[0].id
        let secondTerm = integerPlan.terms[1].id
        try check(store.postInstallmentTerms(planID: integerPlan.id, capturedTermIDs: [firstTerm], now: now) == nil,
            "first term with interest posts")
        var currentIntegerPlan = store.currentInstallmentPlans.first { $0.id == integerPlan.id }!
        let firstRows = store.entries.filter { $0.installmentPlanID == integerPlan.id }
        try check(firstRows.count == 2 &&
            firstRows.contains(where: { $0.installmentTermID == firstTerm && $0.installmentComponent == .principal && $0.amountMinor == 437 }) &&
            firstRows.contains(where: { $0.installmentTermID == firstTerm && $0.installmentComponent == .interest && $0.amountMinor == 100 }) &&
            currentIntegerPlan.terms[0].isPosted,
            "interest-bearing term creates the principal and interest components")
        let afterFirstPostBytes = try Data(contentsOf: fileURL)
        let afterFirstPostState = try state(store)
        try check(store.postInstallmentTerms(planID: integerPlan.id, capturedTermIDs: [firstTerm], now: now) != nil &&
            (try Data(contentsOf: fileURL)) == afterFirstPostBytes &&
            (try state(store)) == afterFirstPostState,
            "retry of two-component term rejects duplicate without changing disk or memory")

        try check(store.postInstallmentTerms(planID: integerPlan.id, capturedTermIDs: [secondTerm], now: now) == nil,
            "zero-interest term posts")
        currentIntegerPlan = store.currentInstallmentPlans.first { $0.id == integerPlan.id }!
        let secondRows = store.entries.filter { $0.installmentTermID == secondTerm }
        try check(secondRows.count == 1 && secondRows[0].installmentComponent == .principal &&
            secondRows[0].amountMinor == 300 && currentIntegerPlan.terms[1].isPosted,
            "zero-interest term creates only the principal component")
        let afterSecondPostBytes = try Data(contentsOf: fileURL)
        let afterSecondPostState = try state(store)
        try check(store.postInstallmentTerms(planID: integerPlan.id, capturedTermIDs: [secondTerm], now: now) != nil &&
            (try Data(contentsOf: fileURL)) == afterSecondPostBytes &&
            (try state(store)) == afterSecondPostState,
            "retry of one-component term rejects duplicate without changing disk or memory")
        try check(prePostBytes != afterSecondPostBytes &&
            store.entries.filter { $0.installmentPlanID == integerPlan.id }.count == 3,
            "successful two-component and one-component posts persist exactly three linked rows")

        let reloaded = LedgerStore(fileURL: fileURL, preferences: prefs)
        let reloadedDocument = try read(fileURL)
        try check(reloadedDocument.schemaVersion == 19 && reloaded.currentInstallmentPlans == store.currentInstallmentPlans &&
            reloaded.entries == store.entries && reloadedDocument.installmentPlans?.first(where: { $0.id == integerPlan.id })?.terms[1].postedPrincipalEntryID != nil,
            "real Store reload retains all precision plans and posted entry ownership")
        try assertLegacyPreserved("Store reload preserves all pre-existing ledger sentinels")

        let backupURL = root.appendingPathComponent("ge-v3-backup.json")
        try check(reloaded.exportBackup(to: backupURL) == nil, "schema19 precision ledger exports backup")
        let preview = try LedgerBackupInspector.preview(backupURL)
        try check(preview.backupSchemaVersion == 3 && preview.ledgerSchemaVersion == 19 &&
            preview.installmentPlanCount == 4 && preview.warnings.isEmpty,
            "v3 backup preview validates four plans and schema19")
        let restoreRoot = root.appendingPathComponent("ge-restored-copy")
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoreRoot)
        let restoredURL = restoreRoot.appendingPathComponent("ledger.json")
        let restoredDocument = try read(restoredURL)
        try check(restoredDocument.schemaVersion == 19 && (try encode(restoredDocument)) == (try encode(reloadedDocument)) &&
            restoredDocument.installmentPlans?.first(where: { $0.id == integerPlan.id })?.precisionDigits == 0 &&
            restoredDocument.installmentPlans?.first(where: { $0.id == integerPlan.id })?.integerInterestRounding == true,
            "independent v3 restore retains schema19 precision fields and exact ledger")
        let restoredStore = LedgerStore(fileURL: restoredURL, preferences: preferences(for: book.id))
        try check(restoredStore.currentInstallmentPlans == reloaded.currentInstallmentPlans &&
            restoredStore.entries == reloaded.entries,
            "restored real Store reload retains all precision/posting data")

        let stableBytes = try Data(contentsOf: fileURL)
        var badSchema = try read(fileURL)
        badSchema.schemaVersion = 18
        try rejected("schema18 cannot carry newly persisted precision fields") {
            try LedgerPersistence(fileURL: fileURL).save(badSchema)
        }
        var badPrecision = try read(fileURL)
        badPrecision.installmentPlans![badPrecision.installmentPlans!.firstIndex { $0.id == integerPlan.id }!].precisionDigits = 3
        try rejected("3dp precision is rejected without a schema fallback") {
            try LedgerPersistence(fileURL: fileURL).save(badPrecision)
        }
        try check((try Data(contentsOf: fileURL)) == stableBytes,
            "bad schema and precision attempts leave ledger bytes exact")

        var rewrittenLegacy = try read(fileURL)
        rewrittenLegacy.installmentPlans![rewrittenLegacy.installmentPlans!.firstIndex { $0.id == legacyPlan.id }!].precisionDigits = 2
        try rejected("an existing legacy plan cannot be rewritten with explicit precision metadata") {
            try LedgerPersistence(fileURL: fileURL).save(rewrittenLegacy)
        }
        try check((try Data(contentsOf: fileURL)) == stableBytes,
            "immutable-plan transition rejection leaves disk bytes exact")

        let beforeIOBytes = try Data(contentsOf: fileURL)
        let beforeIOState = try state(store)
        let heldURL = root.appendingPathComponent("ledger-held.json")
        try fm.moveItem(at: fileURL, to: heldURL)
        try fm.createDirectory(at: fileURL, withIntermediateDirectories: false)
        let thirdTerm = integerPlan.terms[2].id
        let failedPost = store.postInstallmentTerms(planID: integerPlan.id, capturedTermIDs: [thirdTerm], now: now)
        try check(failedPost != nil &&
            (try state(store)) == beforeIOState &&
            (try Data(contentsOf: heldURL)) == beforeIOBytes,
            "post I/O failure leaves published memory and held file exact")
        try fm.removeItem(at: fileURL)
        try fm.moveItem(at: heldURL, to: fileURL)
        try check((try Data(contentsOf: fileURL)) == beforeIOBytes,
            "I/O failure fixture restores original file bytes")
        try assertLegacyPreserved("final state preserves old GB/GD plan, old entries, and external request marker")

        print("PASS: \(checks) focused GE installment precision Store checks")
    }
}
