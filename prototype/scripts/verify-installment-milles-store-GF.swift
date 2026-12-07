import Foundation

private enum GFFailure: Error { case failed(String, Int) }

@main enum GFStoreChecks {
    @MainActor static func main() {
        do { try run() } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }
    @MainActor private static func run() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ApolloCost-GF-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        var prefsNames: [String] = []
        defer { for n in prefsNames { UserDefaults(suiteName: n)?.removePersistentDomain(forName: n) } }
        var passed = 0
        func check(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else { throw GFFailure.failed(label, passed) }; passed += 1
        }
        func rejects(_ label: String, _ block: () throws -> Void) throws {
            do { try block() } catch { passed += 1; return }; throw GFFailure.failed(label, passed)
        }
        func encoded<T: Encodable>(_ x: T) throws -> Data {
            let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]
            return try e.encode(x)
        }
        func preferences(_ id: UUID) -> UserDefaults {
            let n = "ApolloCost.GF.\(UUID())"; prefsNames.append(n)
            let p = UserDefaults(suiteName: n)!; p.set(id.uuidString, forKey: "ApolloCost.activeBookID"); return p
        }
        let now = ISO8601DateFormatter().date(from: "2026-11-16T12:00:00Z")!
        let first = ISO8601DateFormatter().date(from: "2027-01-16T12:00:00Z")!
        let book = LedgerBook(name: "GF独立虚构账本", sortOrder: 0)
        let cash = LedgerAccount(name: "GF现金", openingBalanceMinor: 10000, bookID: book.id)
        var card = LedgerAccount(name: "GF卡", openingBalanceMinor: 0, bookID: book.id,
                                 kind: .credit, creditLimitMinor: 10000)
        card.typeIdentifier = "信用卡"
        let categories = LedgerDocument.defaultCategories(bookID: book.id)
        let category = categories.first { $0.kind == .expense && $0.isOrdinaryEntryCategory }!
        let request = UUID()
        let sentinel = LedgerEntry(date: now, kind: .expense, amountMinor: 237,
            accountID: cash.id, category: category.name, note: "GC保留标记", bookID: book.id,
            categoryID: category.id, createdAt: now, updatedAt: now, externalRequestID: request)
        let file = root.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: file)
        try persistence.save(LedgerDocument(schemaVersion: 19, books: [book], accounts: [cash, card],
            categories: categories, tags: [], entries: [sentinel]))
        let prefs = preferences(book.id)
        var store = LedgerStore(fileURL: file, preferences: prefs)
        func draft(_ name: String, _ precision: Int, _ principal: Int64 = 1036) -> LedgerInstallmentPlanDraft {
            LedgerInstallmentPlanDraft(bookID: book.id, name: name, creditAccountID: card.id,
                categoryID: category.id, principalMinor: principal, termCount: 3, interestMinor: 100,
                firstPlannedAt: first, note: "GF独立虚构验证", precisionDigits: precision,
                integerInterestRounding: precision == 0 ? false : nil)
        }
        try check(store.createInstallmentPlan(draft("保留GE整数", 0, 1037), now: now) == nil, "GE sentinel created")
        let legacy = try persistence.loadOrSeed()
        let oldPlan = legacy.installmentPlans!.first!
        let before = try Data(contentsOf: file)
        try check(store.createInstallmentPlan(draft("GF厘级", 3), now: now) == nil, "3dp Store create")
        var doc = try persistence.loadOrSeed()
        let plan = doc.installmentPlans!.first { $0.name == "GF厘级" }!
        try check(doc.schemaVersion == 20 && plan.precisionDigits == 3, "schema20 actual document")
        try check(plan.terms.map(\.principalMilles) == [3454,3453,3453] &&
                  plan.terms.map(\.interestMilles) == [334,333,333], "exact source GF allocation")
        try check(plan.terms.map(\.principalMinor) == [345,345,345] &&
                  plan.terms.map(\.interestMinor) == [33,33,33], "component cent posting projections")
        try check(doc.entries == legacy.entries && doc.installmentPlans!.first { $0.id == oldPlan.id } == oldPlan,
                  "create preserves old GE plan/GC marker and creates no entries")
        let backupNames = try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("ledger.before-installment-milles-") }
        try check(backupNames.count == 1 && (try Data(contentsOf: root.appendingPathComponent(backupNames[0]))) == before,
                  "first schema20 write exact before-milles backup")
        func financial(_ step: Int, _ debt: Int64, _ pending: Int64) throws {
            let ordinaryAvailable: Int64 = 10000 - 1037 // preserved GE0/off reservation
            try check(store.balanceMinor(for: card.id) == -debt, "source debt after \(step) periods")
            try check(store.estimatedCreditAvailableMinor(for: card.id) == ordinaryAvailable - debt - pending,
                      "exact pending aggregate reservation after \(step)")
        }
        try financial(0, 0, 1036)
        for (i, pending) in [Int64(691),345,0].enumerated() {
            try check(store.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[i].id], now: now) == nil,
                      "post GF period \(i+1)")
            try financial(i+1, Int64(i+1)*378, pending)
            let stable = try Data(contentsOf: file)
            try check(store.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[i].id], now: now) != nil &&
                      (try Data(contentsOf: file)) == stable, "repeat period rejects byte-exact")
        }
        doc = try persistence.loadOrSeed()
        let complete = doc.installmentPlans!.first { $0.id == plan.id }!
        let exact = try LedgerInstallmentDomain.exactSummary(for: complete)
        try check(exact.postedPrincipalMilles == 10360 && exact.postedInterestMilles == 1000 &&
                  exact.pendingPrincipalMilles == 0 && exact.pendingInterestMilles == 0,
                  "plan contract exact totals differ explicitly from account debt1134")
        try check(store.entries.filter { $0.installmentPlanID == plan.id }.count == 6 &&
                  store.entries.first { $0.externalRequestID == request } == sentinel,
                  "exact six projected owner entries plus original external marker")
        let stable = try Data(contentsOf: file)
        store = LedgerStore(fileURL: file, preferences: prefs)
        try check((try Data(contentsOf: file)) == stable && store.balanceMinor(for: card.id) == -1134,
                  "Store restart preserves account projection and exact plan")
        let exported = root.appendingPathComponent("gf-v3.json")
        try check(store.exportBackup(to: exported) == nil, "export v3 schema20")
        let preview = try LedgerBackupInspector.preview(exported)
        try check(preview.backupSchemaVersion == 3 && preview.ledgerSchemaVersion == 20 && preview.warnings.isEmpty,
                  "inspector validates schema20 graph")
        let recovered = root.appendingPathComponent("recovery")
        try LedgerBackupRestore.restoreCopy(from: exported, to: recovered)
        let restoredFile = recovered.appendingPathComponent("ledger.json")
        let restored = try LedgerPersistence(fileURL: restoredFile).loadOrSeed()
        try check(try encoded(restored) == encoded(doc), "restored whole document exact")
        let restoredStore = LedgerStore(fileURL: restoredFile, preferences: preferences(book.id))
        try check(restoredStore.balanceMinor(for: card.id) == -1134 &&
                  restoredStore.estimatedCreditAvailableMinor(for: card.id) == 10000-1037-1134,
                  "restored Store financial values exact")
        var bad = doc; bad.schemaVersion = 19
        try rejects("schema19 cannot carry milles graph") { try persistence.save(bad) }
        bad = doc
        let index = bad.installmentPlans!.firstIndex { $0.id == plan.id }!
        bad.installmentPlans![index].terms[0].principalMilles = 3455
        try rejects("exact term mutation rejected before write") { try persistence.save(bad) }
        try check((try Data(contentsOf: file)) == stable, "bad schema/milles leave original bytes")
        let held = root.appendingPathComponent("held.json")
        let mem = try encoded(store.currentInstallmentPlans)
        try fm.moveItem(at: file, to: held); try fm.createDirectory(at: file, withIntermediateDirectories: false)
        try check(store.deleteInstallmentPlan(plan.id) != nil &&
                  (try encoded(store.currentInstallmentPlans)) == mem &&
                  (try Data(contentsOf: held)) == stable, "delete IO failure preserves memory/file")
        try fm.removeItem(at: file); try fm.moveItem(at: held, to: file)
        try check(store.deleteInstallmentPlan(plan.id) == nil && store.balanceMinor(for: card.id) == 0 &&
                  store.estimatedCreditAvailableMinor(for: card.id) == 10000-1037,
                  "delete projected rows restores debt and existing reservation")
        let final = try persistence.loadOrSeed()
        try check(final.entries == legacy.entries && final.installmentPlans == legacy.installmentPlans &&
                  final.accounts == legacy.accounts && final.categories == legacy.categories,
                  "final old entities/GE plan/GC marker exact")
        print("PASS: \(passed) focused GF milles Store checks")
    }
}
