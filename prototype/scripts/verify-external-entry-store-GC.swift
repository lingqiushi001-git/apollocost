import Foundation

private enum GCStoreFailure: Error { case failed(String, passed: Int) }

@main enum GCExternalEntryStoreChecks {
    @MainActor static func main() {
        do { try run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor private static func run() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ApolloCostExternalGC-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        var suites: [(UserDefaults, String)] = []
        defer { for (suite, name) in suites { suite.removePersistentDomain(forName: name) } }
        var checks = 0
        func check(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else { throw GCStoreFailure.failed(label, passed: checks) }
            checks += 1
        }
        func rejected(_ label: String, _ action: () throws -> Void) throws {
            do { try action() } catch { checks += 1; return }
            throw GCStoreFailure.failed(label, passed: checks)
        }
        func encode<T: Encodable>(_ value: T) throws -> Data {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(value)
        }
        let now = Date(timeIntervalSince1970: 1_794_816_000.875)
        let book = LedgerBook(name: "GC虚构当前本", sortOrder: 0)
        let otherBook = LedgerBook(name: "GC保留旁本", sortOrder: 1)
        let cash = LedgerAccount(name: "GC现金", openingBalanceMinor: 100_000, bookID: book.id)
        let bank = LedgerAccount(name: "GC银行", openingBalanceMinor: 50_000, bookID: book.id, kind: .bank)
        let otherCash = LedgerAccount(name: "GC旁本现金", openingBalanceMinor: 77_777, bookID: otherBook.id)
        var shared = LedgerAccount(name: "GC显式共享", openingBalanceMinor: 1_000, bookID: otherBook.id)
        shared.sharedAcrossBooks = true
        var hidden = cash; hidden.id = UUID(); hidden.name = "GC隐藏"; hidden.isHidden = true
        var archived = cash; archived.id = UUID(); archived.name = "GC归档"; archived.isArchived = true
        var disabled = cash; disabled.id = UUID(); disabled.name = "GC不可记账"; disabled.selectableForRecords = false
        var foreign = cash; foreign.id = UUID(); foreign.name = "GC外币"; foreign.openingBalanceMinor = 0
        foreign.currencyCode = "HKD"; foreign.openingCurrencyCode = "HKD"; foreign.assetValuationRate = "0.85225192"
        var categories = LedgerDocument.defaultCategories(bookID: book.id) + LedgerDocument.defaultCategories(bookID: otherBook.id)
        let expense = categories.first { $0.bookID == book.id && $0.kind == .expense && $0.parentID == nil && $0.isOrdinaryEntryCategory }!
        let income = categories.first { $0.bookID == book.id && $0.kind == .income && $0.parentID == nil && $0.isOrdinaryEntryCategory }!
        let otherExpense = categories.first { $0.bookID == otherBook.id && $0.kind == .expense && $0.parentID == nil && $0.isOrdinaryEntryCategory }!
        var archivedCategory = expense; archivedCategory.id = UUID(); archivedCategory.name = "GC归档分类"; archivedCategory.isArchived = true
        var childOfArchived = expense; childOfArchived.id = UUID(); childOfArchived.name = "GC归档父级下子项"; childOfArchived.parentID = archivedCategory.id
        categories += [archivedCategory, childOfArchived]
        let old = LedgerEntry(date: now.addingTimeInterval(-86_400), kind: .expense, amountMinor: 55,
            accountID: cash.id, category: expense.name, note: "GC保留历史", bookID: book.id, categoryID: expense.id)
        let beside = LedgerEntry(date: now.addingTimeInterval(-172_800), kind: .expense, amountMinor: 66,
            accountID: otherCash.id, category: otherExpense.name, note: "GC保留旁本历史", bookID: otherBook.id, categoryID: otherExpense.id)
        let fixtureSchema = CommandLine.arguments.contains("--current-schema") ? LedgerDocument.currentSchemaVersion : 17
        let committedSchema = max(fixtureSchema, 18)
        var seed = LedgerDocument(schemaVersion: fixtureSchema, books: [book, otherBook],
            accounts: [cash, bank, otherCash, shared, hidden, archived, disabled, foreign],
            categories: categories, tags: [], entries: [old, beside])
        if fixtureSchema >= LedgerScreenshotImportReceipt.schemaVersion { seed.screenshotImportReceipts = [] }
        func prefs() -> UserDefaults {
            let name = "ApolloCost.GCExternalStore.\(UUID().uuidString)"
            let value = UserDefaults(suiteName: name)!
            value.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
            value.set("unchanged", forKey: "GC.outside-sentinel")
            suites.append((value, name)); return value
        }
        func ownedPreferences(_ value: UserDefaults) throws -> Data {
            let name = suites.first { $0.0 === value }!.1
            return try JSONSerialization.data(withJSONObject: value.persistentDomain(forName: name) ?? [:], options: [.sortedKeys])
        }
        func read(_ url: URL) throws -> LedgerDocument { try LedgerPersistence(fileURL: url).loadOrSeed() }
        func request(_ fields: [String: String] = [:], id: UUID = UUID()) throws -> LedgerExternalEntryRequest {
            var values = ["v": "1", "request_id": id.uuidString, "kind": "expense", "amount": "2.00"]
            values.merge(fields) { _, new in new }
            var url = URLComponents(); url.scheme = "apollocost"; url.host = "quick_record"
            url.queryItems = values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            return try LedgerExternalEntryRequest.parse(url.url!.absoluteString)
        }
        func state(_ store: LedgerStore) throws -> [Data] {
            try [encode(store.books), encode(store.accounts), encode(store.categories), encode(store.tags),
                 encode(store.entries), encode(store.currentInstallmentPlans), encode(store.currentRecurringPlans)]
        }
        let url = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: url).save(seed)
        let preferences = prefs()
        var store = LedgerStore(fileURL: url, preferences: preferences)
        let durableSeed = try read(url)
        let before = (try Data(contentsOf: url), try state(store), try ownedPreferences(preferences))
        let id = UUID()
        let parsed = try request(["book_id": book.id.uuidString, "account_id": cash.id.uuidString,
            "category_id": expense.id.uuidString, "amount": "12.01", "note": "Café & tea",
            "date": "2026-11-16T12:30:00-08:00"], id: id)
        let preview = try store.makeExternalEntryDraft(parsed, now: now)
        try check(store.canReceiveExternalEntry && preview.externalRequestID == id && preview.externalURLBookID == book.id &&
            preview.targetBookID == book.id && preview.currencyCode == "CNY", "request becomes a bound in-memory CNY draft")
        try check(preview.amountText == "12.01" && preview.note == "Café & tea" && preview.accountID == cash.id &&
            preview.category == expense.name && preview.date == parsed.date, "supplied amount/date/references and Unicode note survive bridging")
        let blank = try store.makeExternalEntryDraft(LedgerExternalEntryRequest.parse("apollocost://quick_record"), now: now)
        try check(blank.externalRequestID == nil && blank.externalURLBookID == book.id && blank.date == now && blank.amountText.isEmpty,
            "blank URL has no identity but captures now once and binds book")
        try check(try Data(contentsOf: url) == before.0 && state(store) == before.1 &&
            ownedPreferences(preferences) == before.2,
            "opening/canceling prefilled and blank drafts writes no ledger, preference or published state")

        for badAccount in [UUID(), hidden.id, archived.id, disabled.id, foreign.id, otherCash.id] {
            let candidate = try request(["account_id": badAccount.uuidString])
            try rejected("unknown/hidden/archived/disabled/foreign/nonshared outside-book account is never downgraded") {
                _ = try store.makeExternalEntryDraft(candidate, now: now)
            }
        }
        for badCategory in [UUID(), income.id, otherExpense.id, archivedCategory.id, childOfArchived.id] {
            let candidate = try request(["category_id": badCategory.uuidString])
            try rejected("category must exist, match kind/book and have available ancestry") {
                _ = try store.makeExternalEntryDraft(candidate, now: now)
            }
        }
        let wrongBook = try request(["book_id": otherBook.id.uuidString])
        try rejected("explicit book cannot select another book") { _ = try store.makeExternalEntryDraft(wrongBook, now: now) }
        let sharedRequest = try request(["account_id": shared.id.uuidString])
        try check(try store.makeExternalEntryDraft(sharedRequest, now: now).accountID == shared.id,
            "already-supported explicit CNY shared account remains usable")
        try check(try Data(contentsOf: url) == before.0 && state(store) == before.1 &&
            preferences.string(forKey: "ApolloCost.activeBookID") == book.id.uuidString,
            "all rejected references and shared preview remain zero-write")
        let stale = try store.makeExternalEntryDraft(request(["account_id": bank.id.uuidString,
            "category_id": expense.id.uuidString]), now: now)
        store.setAccountHidden(bank.id, hidden: true)
        let hiddenBytes = try Data(contentsOf: url), hiddenState = try state(store)
        try check(store.save(stale) != nil && (try Data(contentsOf: url)) == hiddenBytes && (try state(store)) == hiddenState,
            "save revalidates an account hidden after URL draft creation")
        store.setAccountHidden(bank.id, hidden: false)

        let scopeBytes = try Data(contentsOf: url)
        preview.targetBookID = otherBook.id
        try check(store.save(preview) != nil && store.activeBookID == book.id && (try Data(contentsOf: url)) == scopeBytes,
            "target-book drift is rejected before cross-book save dispatch")
        preview.targetBookID = book.id
        store.selectBook(otherBook.id)
        let switchedBytes = try Data(contentsOf: url)
        try check(store.save(blank) != nil && store.activeBookID == otherBook.id && (try Data(contentsOf: url)) == switchedBytes,
            "ID-less blank URL also rejects active-book drift without selecting back")
        store.selectBook(book.id)
        try check(store.save(preview) == nil, "explicit confirmation saves exactly one ordinary entry")
        let saved = store.externalEntry(for: id)!
        try check(saved.externalRequestID == id && saved.amountMinor == 1_201 && saved.bookID == book.id &&
            store.entries.count == 2 && (try read(url)).schemaVersion == committedSchema,
            "saved marker upgrades only on commit, preserving ordinary values")
        let hasMarkerUpgradeBackup = try fm.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("ledger.before-external-entry-url-") }
        try check(hasMarkerUpgradeBackup == (fixtureSchema < 18),
            "pre18 marker upgrade creates backup; current schema does not repeat upgrade")
        let savedBytes = try Data(contentsOf: url), savedState = try state(store)
        try check(store.save(preview) != nil && (try Data(contentsOf: url)) == savedBytes && (try state(store)) == savedState,
            "same URL cannot save a second entry in the current session")
        store = LedgerStore(fileURL: url, preferences: preferences)
        try check(store.externalEntry(for: id)?.id == saved.id, "request lookup persists across Store reload")
        let replay = try store.makeExternalEntryDraft(parsed, now: now.addingTimeInterval(60))
        try check(store.save(replay) != nil && (try Data(contentsOf: url)) == savedBytes,
            "replayed URL after reload is rejected without file rewrite")

        store.selectBook(otherBook.id)
        try check(store.externalEntry(for: id)?.bookID == book.id, "lookup covers other books without changing selected book")
        let crossReplay = try store.makeExternalEntryDraft(request(["book_id": otherBook.id.uuidString,
            "account_id": otherCash.id.uuidString, "category_id": otherExpense.id.uuidString], id: id), now: now)
        try check(store.save(crossReplay) != nil && store.activeBookID == otherBook.id && (try Data(contentsOf: url)) == savedBytes,
            "request identity is globally unique across books")
        store.selectBook(book.id)

        let edit = store.makeDraft(kind: .expense, editing: saved.id)
        try check(edit.externalRequestID == id && edit.externalURLBookID == nil, "editing retains identity without marking an existing entry as a new URL draft")
        edit.note = "GC普通编辑保留身份"
        try check(store.save(edit) == nil && store.externalEntry(for: id)?.id == saved.id,
            "ordinary editing preserves marker and entry identity")
        for replacement in [UUID?.none, UUID?.some(UUID())] {
            let mutation = store.makeDraft(kind: .expense, editing: saved.id); mutation.externalRequestID = replacement
            let bytes = try Data(contentsOf: url), memory = try state(store)
            try check(store.save(mutation) != nil && (try Data(contentsOf: url)) == bytes && (try state(store)) == memory,
                "Store refuses removing or replacing an existing marker")
        }
        let addToOld = store.makeDraft(kind: .expense, editing: old.id); addToOld.externalRequestID = UUID()
        try check(store.save(addToOld) != nil, "Store refuses adding marker while editing a legacy entry")
        let template = LedgerRecordTemplate(bookID: book.id, name: "GC身份隔离模板", source: saved)
        try check(template.entry.externalRequestID == nil, "template snapshot strips external identity")
        let templateDraft = EntryDraft(templateEntry: saved, accounts: store.accounts)
        try check(templateDraft.externalRequestID == nil && templateDraft.externalURLBookID == nil,
            "new draft from template strips both external identities")
        let next = store.makeDraft(kind: .expense, editing: saved.id); next.externalURLBookID = book.id
        next.resetForNextRecord(accounts: store.visibleAccounts, defaultAccountID: cash.id)
        try check(next.externalRequestID == nil && next.externalURLBookID == nil && next.editingEntryID == nil,
            "continue-recording reset does not reuse URL identity or book binding")

        let valid = try read(url)
        let validBytes = try Data(contentsOf: url)
        for replacement in [UUID?.none, UUID?.some(UUID())] {
            var mutation = valid
            mutation.entries[mutation.entries.firstIndex { $0.id == saved.id }!].externalRequestID = replacement
            try rejected("Persistence rejects marker removal/replacement by other write paths") { try LedgerPersistence(fileURL: url).save(mutation) }
        }
        var addMarker = valid; addMarker.entries[addMarker.entries.firstIndex { $0.id == old.id }!].externalRequestID = UUID()
        try rejected("Persistence rejects marker addition to existing row") { try LedgerPersistence(fileURL: url).save(addMarker) }
        var downgraded = valid; downgraded.schemaVersion = 17
        downgraded.screenshotImportReceipts = nil; downgraded.importHistory = nil
        try rejected("schema17 cannot serialize request identity") { try LedgerPersistence(fileURL: url).save(downgraded) }
        var duplicate = valid; var duplicateEntry = saved; duplicateEntry.id = UUID(); duplicateEntry.bookID = otherBook.id
        duplicateEntry.accountID = otherCash.id; duplicateEntry.categoryID = otherExpense.id; duplicateEntry.category = otherExpense.name
        duplicate.entries.append(duplicateEntry)
        try rejected("direct save rejects global duplicate request IDs") { try LedgerPersistence(fileURL: url).save(duplicate) }
        for mutate in [
            { (entry: inout LedgerEntry) in entry.installmentPlanID = UUID() },
            { (entry: inout LedgerEntry) in entry.recurringPlanID = UUID() },
            { (entry: inout LedgerEntry) in entry.relatedLoanAccountID = UUID() },
            { (entry: inout LedgerEntry) in entry.sourceExpenseID = old.id },
            { (entry: inout LedgerEntry) in entry.kind = .balanceAdjustment }
        ] {
            var special = valid
            let index = special.entries.firstIndex { $0.id == saved.id }!
            mutate(&special.entries[index])
            try rejected("marker cannot be attached to plan-owned or special-derived entry") { try LedgerExternalEntryMarkers.validate(special) }
        }
        try check(try Data(contentsOf: url) == validBytes, "all invalid graph/transition candidates leave disk exact")
        let badURL = root.appendingPathComponent("invalid-duplicate.json")
        try encode(duplicate).write(to: badURL)
        let badBytes = try Data(contentsOf: badURL)
        try rejected("loading duplicate identities fails closed") { _ = try LedgerPersistence(fileURL: badURL).loadOrSeed() }
        let badStore = LedgerStore(fileURL: badURL, preferences: prefs())
        try check(!badStore.canReceiveExternalEntry && badStore.storageMessage != nil && (try Data(contentsOf: badURL)) == badBytes,
            "invalid ledger cannot accept URL or seed over corrupt original")

        // Transfer requests clear both makeDraft defaults before filling exactly
        // the specified endpoints, including an intentional external endpoint.
        let transferID = UUID()
        let transfer = try store.makeExternalEntryDraft(request(["kind": "transfer", "to_account_id": bank.id.uuidString], id: transferID), now: now)
        try check(transfer.fromAccountID == nil && transfer.toAccountID == bank.id && transfer.accountID == nil,
            "one-sided transfer preserves nil source instead of a default account")
        try check(store.save(transfer) == nil && store.externalEntry(for: transferID)?.fromAccountID == nil &&
            store.externalEntry(for: transferID)?.toAccountID == bank.id, "one-sided ordinary transfer commits explicit endpoints only")
        let incomeID = UUID()
        let incomeDraft = try store.makeExternalEntryDraft(request(["kind": "income", "account_id": bank.id.uuidString,
            "category_id": income.id.uuidString], id: incomeID), now: now)
        try check(store.save(incomeDraft) == nil && store.externalEntry(for: incomeID)?.kind == .income,
            "ordinary CNY income uses same confirmation/identity path")

        let failureDraft = try store.makeExternalEntryDraft(request(["account_id": cash.id.uuidString,
            "category_id": expense.id.uuidString]), now: now)
        let failedID = failureDraft.externalRequestID!
        let bytesBeforeFailure = try Data(contentsOf: url), stateBeforeFailure = try state(store)
        let held = root.appendingPathComponent("held-ledger.json")
        try fm.moveItem(at: url, to: held); try fm.createDirectory(at: url, withIntermediateDirectories: false)
        try check(store.save(failureDraft) != nil && store.externalEntry(for: failedID) == nil &&
            (try state(store)) == stateBeforeFailure && (try Data(contentsOf: held)) == bytesBeforeFailure,
            "failed save publishes no entry/identity and preserves original disk bytes")
        try fm.removeItem(at: url); try fm.moveItem(at: held, to: url)
        try check(store.save(failureDraft) == nil && store.externalEntry(for: failedID) != nil,
            "same request can retry after I/O failure without a consumed-ID tombstone")

        let backup = root.appendingPathComponent("gc-v3-backup.json")
        try check(store.exportBackup(to: backup) == nil, "v3 backup exports ordinary request identities")
        let inspected = try LedgerBackupInspector.preview(backup)
        try check(inspected.warnings.isEmpty && inspected.ledgerSchemaVersion == committedSchema, "backup inspector validates fixture identity graph without schema downgrade")
        let restoredRoot = root.appendingPathComponent("restored")
        try LedgerBackupRestore.restoreCopy(from: backup, to: restoredRoot)
        let restoredURL = restoredRoot.appendingPathComponent("ledger.json")
        let restored = LedgerStore(fileURL: restoredURL, preferences: prefs())
        try check(try encode(read(restoredURL)) == encode(read(url)) && restored.externalEntry(for: id)?.id == saved.id,
            "independent restored copy retains complete graph and deduplication identity")
        let restoredBytes = try Data(contentsOf: restoredURL)
        try check(restored.save(restored.makeExternalEntryDraft(parsed, now: now)) != nil &&
            (try Data(contentsOf: restoredURL)) == restoredBytes, "replay remains blocked after independent restore")
        store.pendingDeleteID = saved.id; store.deletePendingEntry()
        try check(store.externalEntry(for: id) == nil, "deleting original entry removes its request identity")
        try check(store.save(store.makeExternalEntryDraft(parsed, now: now)) == nil &&
            store.externalEntry(for: id)?.id != saved.id, "same request ID may create again after original entry deletion")
        let final = try read(url)
        try check(final.entries.first { $0.id == old.id } == durableSeed.entries.first { $0.id == old.id },
            "legacy entry fields remain intact")
        try check(final.entries.first { $0.id == beside.id } == durableSeed.entries.first { $0.id == beside.id },
            "beside-book history fields remain intact")
        // Switching books replaces/appends the active and shared account block
        // in the document. Compare identities and all fields (including the UI
        // sortOrder) rather than requiring that storage-array block order.
        try check(final.accounts.sorted { $0.id.uuidString < $1.id.uuidString } ==
            durableSeed.accounts.sorted { $0.id.uuidString < $1.id.uuidString },
            "all account IDs, values and sortOrder fields remain intact across book switches")
        try check(preferences.string(forKey: "GC.outside-sentinel") == "unchanged",
            "explicit-suite sentinel remains intact")

        let plainURL = root.appendingPathComponent("blank-no-marker-v17.json")
        try LedgerPersistence(fileURL: plainURL).save(seed)
        let plain = LedgerStore(fileURL: plainURL, preferences: prefs())
        let blankConfirmed = try plain.makeExternalEntryDraft(LedgerExternalEntryRequest.parse("apollocost://quick_record"), now: now)
        blankConfirmed.amountText = "1.00"; blankConfirmed.category = expense.name
        try check(plain.save(blankConfirmed) == nil && (try read(plainURL)).schemaVersion == fixtureSchema &&
            (try read(plainURL)).entries.allSatisfy { $0.externalRequestID == nil },
            "confirming an ID-less blank URL preserves fixture schema")
        var ambiguousSeed = seed
        var repeated = expense; repeated.id = UUID()
        ambiguousSeed.categories.append(repeated)
        let ambiguousURL = root.appendingPathComponent("ambiguous-category.json")
        try LedgerPersistence(fileURL: ambiguousURL).save(ambiguousSeed)
        let ambiguous = LedgerStore(fileURL: ambiguousURL, preferences: prefs())
        try rejected("explicit categoryID is not silently mapped to another same-name category") {
            _ = try ambiguous.makeExternalEntryDraft(request(["category_id": expense.id.uuidString]), now: now)
        }
        print("PASS: \(checks) isolated GC external-entry Store and persistence checks (fixture schema \(fixtureSchema))")
    }
}
