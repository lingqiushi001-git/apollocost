import Foundation

private enum GDStoreFailure: Error { case failed(String, passed: Int) }

@main enum GDInterestStoreChecks {
    @MainActor static func main() {
        do { try run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor private static func run() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ApolloCostInterestGD-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        var suites: [(UserDefaults, String)] = []
        defer { for (suite, name) in suites { suite.removePersistentDomain(forName: name) } }
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw GDStoreFailure.failed(label, passed: checks) }
            checks += 1
        }
        func rejected(_ label: String, _ action: () throws -> Void) throws {
            do { try action() } catch { checks += 1; return }
            throw GDStoreFailure.failed(label, passed: checks)
        }
        func encode<T: Encodable>(_ value: T) throws -> Data {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .secondsSince1970
            return try encoder.encode(value)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
        }
        let now = date(2026, 11, 16).addingTimeInterval(0.875)
        let book = LedgerBook(name: "GD虚构主本", sortOrder: 0)
        let otherBook = LedgerBook(name: "GD保留旁本", sortOrder: 1)
        let cash = LedgerAccount(name: "GD现金", openingBalanceMinor: 100_000, bookID: book.id)
        let otherCash = LedgerAccount(name: "GD旁本现金", openingBalanceMinor: 77_777, bookID: otherBook.id)
        var oldCard = LedgerAccount(name: "GD旧计划卡", openingBalanceMinor: 0,
            bookID: book.id, kind: .credit, creditLimitMinor: 100_000)
        oldCard.typeIdentifier = "信用卡"
        var card = LedgerAccount(name: "GD新来源组合卡", openingBalanceMinor: 0,
            bookID: book.id, kind: .credit, creditLimitMinor: 10_000)
        card.typeIdentifier = "信用卡"
        let categories = LedgerDocument.defaultCategories(bookID: book.id) + LedgerDocument.defaultCategories(bookID: otherBook.id)
        let category = categories.first { $0.bookID == book.id && $0.name == "服饰" && $0.kind == .expense }!
        let otherCategory = categories.first { $0.bookID == otherBook.id && $0.kind == .income && $0.isOrdinaryEntryCategory }!
        let ordinary = LedgerEntry(date: date(2026, 10, 5), kind: .expense, amountMinor: 55,
            accountID: cash.id, category: category.name, note: "GD普通历史", bookID: book.id,
            categoryID: category.id, createdAt: date(2026, 10, 5), updatedAt: date(2026, 10, 5))
        let otherEntry = LedgerEntry(date: date(2026, 10, 6), kind: .income, amountMinor: 99,
            accountID: otherCash.id, category: otherCategory.name, note: "GD旁本历史", bookID: otherBook.id,
            categoryID: otherCategory.id, createdAt: date(2026, 10, 6), updatedAt: date(2026, 10, 6))
        let seed = LedgerDocument(schemaVersion: 12, books: [book, otherBook], accounts: [cash, oldCard, card, otherCash],
            categories: categories, tags: [], entries: [ordinary, otherEntry])
        func prefs() -> UserDefaults {
            let name = "ApolloCost.GDInterestStore.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: name)!
            suite.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
            suites.append((suite, name)); return suite
        }
        func read(_ url: URL) throws -> LedgerDocument { try LedgerPersistence(fileURL: url).loadOrSeed() }
        func draft(booking: String = "first", occupancy: String = "period") -> LedgerInstallmentPlanDraft {
            LedgerInstallmentPlanDraft(bookID: book.id, name: "GD-\(booking)-\(occupancy)", creditAccountID: card.id,
                categoryID: category.id, principalMinor: 1_201, termCount: 3, interestMinor: 4,
                roundingMode: "floor-2dp-remainder-last", interestBookingMode: booking,
                interestCreditOccupancyMode: occupancy, firstPlannedAt: date(2027, 1, 31), note: "GD虚构利息")
        }
        func state(_ store: LedgerStore) throws -> [Data] {
            try [encode(store.books), encode(store.accounts), encode(store.categories), encode(store.tags),
                 encode(store.entries), encode(store.currentInstallmentPlans), encode(store.currentRecurringPlans)]
        }
        // Preserve one real old default graph, without replaying its matrix.
        let oldURL = root.appendingPathComponent("old-schema13.json")
        try LedgerPersistence(fileURL: oldURL).save(seed)
        let oldStore = LedgerStore(fileURL: oldURL, preferences: prefs())
        var oldDraft = draft(booking: "period", occupancy: "period")
        oldDraft.name = "GD保留旧默认"; oldDraft.creditAccountID = oldCard.id
        oldDraft.roundingMode = "half-up-2dp-remainder-first"
        try check(oldStore.createInstallmentPlan(oldDraft, now: now) == nil &&
            (try read(oldURL)).schemaVersion == 13, "legacy period/default still creates schema13")
        let oldID = oldStore.currentInstallmentPlans[0].id
        try check(oldStore.postInstallmentTerms(planID: oldID,
            capturedTermIDs: [oldStore.currentInstallmentPlans[0].terms[0].id], now: now) == nil,
            "legacy sentinel has real principal and interest history")
        let oldDocument = try read(oldURL)
        let oldPlan = oldDocument.installmentPlans![0]
        let originalEntries = oldDocument.entries
        var baseline = oldDocument; baseline.schemaVersion = 16
        let url = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: url).save(baseline)
        let preferences = prefs()
        var store = LedgerStore(fileURL: url, preferences: preferences)
        func preserved(_ label: String) throws {
            let document = try read(url)
            try check(document.books == baseline.books && document.accounts == baseline.accounts &&
                document.categories == baseline.categories && document.tags == baseline.tags &&
                document.installmentPlans?.first { $0.id == oldID } == oldPlan &&
                document.entries.filter { Set(originalEntries.map(\.id)).contains($0.id) } == originalEntries, label)
        }
        let legacy16URL = root.appendingPathComponent("period-v16.json")
        try LedgerPersistence(fileURL: legacy16URL).save(baseline)
        let legacy16Store = LedgerStore(fileURL: legacy16URL, preferences: prefs())
        try check(legacy16Store.createInstallmentPlan(draft(booking: "period"), now: now) == nil &&
            (try read(legacy16URL)).schemaVersion == 16, "period/period GB rounding does not force17")

        // Source saved/reopened these settings after editing one unexecuted plan.
        // Fresh first/period and first/upfront creation below is own validation.
        try check(store.createInstallmentPlan(draft(), now: now) == nil, "own fresh create uses source saved first/period settings")
        let periodPlan = store.currentInstallmentPlans.first { $0.id != oldID }!
        try check(periodPlan.terms.map(\.principalMinor) == [400, 400, 401] &&
            periodPlan.terms.map(\.interestMinor) == [4, 0, 0], "source first-booking allocation is stored")
        try check(store.balanceMinor(for: card.id) == 0 && store.estimatedCreditAvailableMinor(for: card.id) == 8_799 &&
            store.entries == originalEntries.filter { $0.bookID == book.id },
            "first/period creates no entries or debt; only principal is reserved")
        try check((try read(url)).schemaVersion == 17 &&
            LedgerInstallmentLedger.requiredSchemaVersion(for: periodPlan) == 17,
            "new booking requires17 despite period occupancy")
        try check(try fm.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("ledger.before-installment-interest-") },
            "first new interest mode makes pre17 interest protection backup")
        try check(try !fm.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("ledger.before-installment-rules-") },
            "interest backup takes priority over rounding backup")
        try preserved("first/period leaves old graph, objects and beside-book data intact")
        try check(store.deleteInstallmentPlan(periodPlan.id) == nil &&
            store.balanceMinor(for: card.id) == 0 && store.estimatedCreditAvailableMinor(for: card.id) == 10_000,
            "delete pending period plan releases principal without creating debt")

        try check(store.createInstallmentPlan(draft(occupancy: "upfront"), now: now) == nil,
            "own fresh create uses source saved first/upfront settings")
        let plan = store.currentInstallmentPlans.first { $0.id != oldID }!
        try check(store.balanceMinor(for: card.id) == 0 && store.estimatedCreditAvailableMinor(for: card.id) == 8_795 &&
            (try LedgerInstallmentDomain.requiredCreditReservationMinor(for: plan)) == 1_205,
            "upfront reserves principal+interest, without posting debt")
        let beforeBadSave = try Data(contentsOf: url)
        var badSchema = try read(url); badSchema.schemaVersion = 16
        try rejected("schema16 cannot carry first/upfront modes") { try LedgerInstallmentLedger.validate(badSchema) }
        try rejected("save refuses disguised old schema") { try LedgerPersistence(fileURL: url).save(badSchema) }
        var badMode = try read(url)
        badMode.installmentPlans![badMode.installmentPlans!.firstIndex { $0.id == plan.id }!].interestBookingMode = "unknown"
        try rejected("unknown interest mode has no fallback") { try LedgerPersistence(fileURL: url).save(badMode) }
        try check(try Data(contentsOf: url) == beforeBadSave, "invalid mode/schema leave disk bytes exact")

        let first = plan.terms[0].id
        try check(store.postInstallmentTerms(planID: plan.id, capturedTermIDs: [first], now: now) == nil,
            "source first400+interest4 posts")
        let postedRows = store.entries.filter { $0.installmentPlanID == plan.id }
        try check(postedRows.count == 2 && postedRows.first { $0.installmentComponent == .principal }?.amountMinor == 400 &&
            postedRows.first { $0.installmentComponent == .interest }?.amountMinor == 4,
            "first term creates separate400 principal and4 special-interest rows")
        let currentPlans = store.currentInstallmentPlans
        try check(store.balanceMinor(for: card.id) == -404 && store.estimatedCreditAvailableMinor(for: card.id) == 8_795 &&
            (try LedgerInstallmentDomain.pendingPrincipalMinor(for: card.id, in: currentPlans)) == 801 &&
            (try LedgerInstallmentDomain.pendingInterestMinor(for: card.id, in: currentPlans)) == 0 &&
            (try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: card.id, in: currentPlans)) == 0,
            "posted interest moves from reservation into debt exactly once")
        let afterPostBytes = try Data(contentsOf: url), afterPostState = try state(store)
        try check(store.postInstallmentTerms(planID: plan.id, capturedTermIDs: [first], now: now) != nil &&
            (try Data(contentsOf: url)) == afterPostBytes && (try state(store)) == afterPostState,
            "retry is idempotent for both owned rows and occupied interest")
        try preserved("source combination posting preserves legacy graph and beside-book objects")

        // Restore a partially posted graph whose later terms have zero interest.
        let backup = root.appendingPathComponent("gd-v3-backup.json")
        try check(store.exportBackup(to: backup) == nil, "schema17 interest graph exports v3 backup")
        let preview = try LedgerBackupInspector.preview(backup)
        try check(preview.warnings.isEmpty && preview.ledgerSchemaVersion == 17 && preview.installmentPlanCount == 2,
            "backup inspector validates new modes and old sentinel")
        let restoreRoot = root.appendingPathComponent("restored")
        try LedgerBackupRestore.restoreCopy(from: backup, to: restoreRoot)
        let restoredURL = restoreRoot.appendingPathComponent("ledger.json")
        let restored = LedgerStore(fileURL: restoredURL, preferences: prefs())
        try check(try encode(read(restoredURL)) == encode(read(url)) &&
            restored.balanceMinor(for: card.id) == -404 && restored.estimatedCreditAvailableMinor(for: card.id) == 8_795,
            "independent restore preserves entire graph, debt and pending occupancy")
        store = LedgerStore(fileURL: url, preferences: preferences)
        try check(store.currentInstallmentPlans.first { $0.id == plan.id }?.interestBookingMode == "first" &&
            store.currentInstallmentPlans.first { $0.id == plan.id }?.interestCreditOccupancyMode == "upfront" &&
            store.estimatedCreditAvailableMinor(for: card.id) == 8_795, "fresh Store retains new raw modes and exact availability")

        let held = root.appendingPathComponent("held-ledger.json")
        let beforeFailureBytes = try Data(contentsOf: url), beforeFailureState = try state(store)
        try fm.moveItem(at: url, to: held); try fm.createDirectory(at: url, withIntermediateDirectories: false)
        try check(store.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[1].id], now: now) != nil &&
            (try state(store)) == beforeFailureState, "late zero-interest post I/O failure leaves memory exact")
        var failedCreate = draft(occupancy: "upfront"); failedCreate.name = "GD失败后可创建候选"
        try check(store.createInstallmentPlan(failedCreate, now: now) != nil &&
            (try state(store)) == beforeFailureState && (try Data(contentsOf: held)) == beforeFailureBytes,
            "upfront create I/O failure leaves memory and held disk exact")
        try fm.removeItem(at: url); try fm.moveItem(at: held, to: url)
        try check(try Data(contentsOf: url) == beforeFailureBytes, "I/O fixture restores original disk bytes")
        try check(store.createInstallmentPlan(failedCreate, now: now) == nil,
            "same upfront creation candidate succeeds after obstruction is removed")
        let retryID = store.currentInstallmentPlans.first { $0.name == failedCreate.name }!.id
        try check(store.deleteInstallmentPlan(retryID) == nil, "retry-only new plan is removed")
        for index in 1...2 {
            let beforeCount = store.entries.count
            try check(store.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[index].id], now: now) == nil,
                "own-model later zero-interest term posts")
            let updated = store.currentInstallmentPlans.first { $0.id == plan.id }!.terms[index]
            try check(store.entries.count == beforeCount + 1 && updated.isPosted &&
                updated.postedPrincipalEntryID != nil && updated.postedInterestEntryID == nil &&
                store.estimatedCreditAvailableMinor(for: card.id) == 8_795,
                "zero-interest term owns only principal and preserves availability")
        }
        try check(store.balanceMinor(for: card.id) == -1_205, "all three own-model postings have1205 debt")
        try check(store.deleteInstallmentPlan(plan.id) == nil && store.balanceMinor(for: card.id) == 0 &&
            store.estimatedCreditAvailableMinor(for: card.id) == 10_000 && store.currentInstallmentPlans == [oldPlan] &&
            store.entries == originalEntries.filter { $0.bookID == book.id },
            "delete only new plan cascades its rows and fully releases reservation")
        try preserved("final old objects, plan, owned history and beside-book rows remain exact")

        func limitedStore(_ limit: Int64, name: String) throws -> (LedgerStore, URL) {
            var document = baseline
            document.accounts[document.accounts.firstIndex { $0.id == card.id }!].creditLimitMinor = limit
            let target = root.appendingPathComponent(name)
            try LedgerPersistence(fileURL: target).save(document)
            return (LedgerStore(fileURL: target, preferences: prefs()), target)
        }
        let (tight, tightURL) = try limitedStore(1_201, name: "only-principal-capacity.json")
        let tightBytes = try Data(contentsOf: tightURL), tightState = try state(tight)
        try check(tight.createInstallmentPlan(draft(occupancy: "upfront"), now: now) != nil &&
            (try Data(contentsOf: tightURL)) == tightBytes && (try state(tight)) == tightState,
            "principal-only capacity rejects extra upfront interest without schema/file/memory changes")
        try check(tight.createInstallmentPlan(draft(), now: now) == nil &&
            tight.estimatedCreditAvailableMinor(for: card.id) == 0,
            "same principal fits period occupancy exactly")
        let (exact, _) = try limitedStore(1_205, name: "exact-upfront-capacity.json")
        try check(exact.createInstallmentPlan(draft(occupancy: "upfront"), now: now) == nil &&
            exact.estimatedCreditAvailableMinor(for: card.id) == 0, "exact principal+interest capacity accepts without double deduction")
        let (overflow, overflowURL) = try limitedStore(Int64.max, name: "overflow-capacity.json")
        var huge = draft(occupancy: "upfront"); huge.principalMinor = Int64.max; huge.interestMinor = 1; huge.termCount = 1
        let overflowBytes = try Data(contentsOf: overflowURL), overflowState = try state(overflow)
        try check(overflow.createInstallmentPlan(huge, now: now) != nil &&
            (try Data(contentsOf: overflowURL)) == overflowBytes && (try state(overflow)) == overflowState,
            "principal+interest reservation overflow rejects without publishing")

        // Explicitly own-model-only combination: no source execution claim.
        let modelURL = root.appendingPathComponent("own-period-upfront.json")
        try LedgerPersistence(fileURL: modelURL).save(baseline)
        let model = LedgerStore(fileURL: modelURL, preferences: prefs())
        try check(model.createInstallmentPlan(draft(booking: "period", occupancy: "upfront"), now: now) == nil,
            "own-model period/upfront independent-field combination creates")
        let modelPlan = model.currentInstallmentPlans.first { $0.id != oldID }!
        try check(modelPlan.terms.map(\.interestMinor) == [1, 1, 2] &&
            model.estimatedCreditAvailableMinor(for: card.id) == 8_795 &&
            LedgerInstallmentLedger.requiredSchemaVersion(for: modelPlan) == 17,
            "own-model occupancy alone requires17 and reserves all pending interest")
        try check(model.postInstallmentTerms(planID: modelPlan.id,
            capturedTermIDs: [modelPlan.terms[0].id], now: now) == nil &&
            model.balanceMinor(for: card.id) == -401 && model.estimatedCreditAvailableMinor(for: card.id) == 8_795 &&
            (try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: card.id, in: model.currentInstallmentPlans)) == 3,
            "own-model partially posted period interest is not double-counted")
        print("PASS: \(checks) isolated GD installment-interest Store and persistence checks")
    }
}
