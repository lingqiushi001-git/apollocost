import Foundation

@main struct InstallmentMetadataGMCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            fputs("expected the isolated GL fixture directory\n", stderr)
            exit(2)
        }
        let fixtureURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fixtureLedgerURL = fixtureURL.appendingPathComponent("ledger.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let seed = try decoder.decode(LedgerDocument.self, from: Data(contentsOf: fixtureLedgerURL))
        guard let book = seed.books.first(where: { $0.name == "实验iCost1024" }),
              let card = seed.accounts.first(where: { $0.name == "实验属性GL本机卡" }),
              let category = seed.categories.first(where: {
                  $0.bookID == book.id && $0.kind == .expense && $0.name == "餐饮"
              }),
              let tag = seed.tags.first(where: { $0.bookID == book.id && $0.name == "实验标签甲" }) else {
            fputs("GM test fixture is missing its fictional book, card, category, or tag\n", stderr)
            exit(2)
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostInstallmentMetadataGM-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var suites: [(UserDefaults, String)] = []
        defer { for (suite, name) in suites { suite.removePersistentDomain(forName: name) } }
        func defaults(_ label: String) -> UserDefaults {
            let name = "ApolloCost.InstallmentMetadataGM.\(label).\(UUID().uuidString)"
            let value = UserDefaults(suiteName: name)!
            value.removePersistentDomain(forName: name)
            suites.append((value, name))
            return value
        }
        func fixedDate(_ day: Int, hour: Int = 12) -> Date {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
        }
        func dueDate(_ month: Int, _ day: Int, hour: Int = 12) -> Date {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        }
        func expect(_ condition: @autoclosure () -> Bool, _ label: String, checks: inout Int) {
            guard condition() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
            checks += 1
        }
        func read(_ url: URL) throws -> LedgerDocument {
            try LedgerPersistence(fileURL: url).loadOrSeed()
        }
        func copyFixture(_ name: String) throws -> URL {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.copyItem(at: fixtureURL, to: directory)
            return directory.appendingPathComponent("ledger.json")
        }
        func makeDraft(id: UUID = UUID(), note: String = "GM原备注") -> LedgerInstallmentPlanDraft {
            LedgerInstallmentPlanDraft(
                id: id, bookID: book.id, name: "实验改属GM分期-20261116",
                creditAccountID: card.id, categoryID: category.id,
                principalMinor: 100, termCount: 1, interestMinor: 0,
                firstPlannedAt: dueDate(12, 16), note: note
            )
        }
        func metadata(
            reimbursable: Bool, excludeIncomeExpense: Bool, excludeBudget: Bool,
            tagIDs: [UUID], note: String?
        ) -> LedgerInstallmentPlanMetadataDraft {
            LedgerInstallmentPlanMetadataDraft(
                isReimbursable: reimbursable,
                excludeFromIncomeExpense: excludeIncomeExpense,
                excludeFromBudget: excludeBudget,
                tagIDs: tagIDs,
                note: note
            )
        }

        var checks = 0
        let ledgerURL = try copyFixture("main")
        let prefs = defaults("main")
        prefs.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
        let store = LedgerStore(fileURL: ledgerURL, preferences: prefs)
        let initialEntries = store.entries
        let initialPlanByID = Dictionary(uniqueKeysWithValues: (seed.installmentPlans ?? []).map { ($0.id, $0) })
        let planDraft = makeDraft()
        expect(store.createInstallmentPlan(planDraft, now: fixedDate(16)) == nil,
               "create a default, wholly unposted GM plan", checks: &checks)
        var plan = store.currentInstallmentPlans.first { $0.id == planDraft.id }!
        var document = try read(ledgerURL)
        expect(document.schemaVersion == seed.schemaVersion && plan.note == "GM原备注" && plan.noteIsExplicitlyEmpty == nil &&
               plan.isReimbursable == nil && plan.excludeFromIncomeExpense == nil &&
               plan.excludeFromBudget == nil && plan.tagIDs == nil,
               "default plan keeps legacy nil metadata and schema 23", checks: &checks)

        let coreBefore = plan
        let firstMetadata = metadata(
            reimbursable: true, excludeIncomeExpense: true, excludeBudget: true,
            tagIDs: [tag.id], note: "独立改属GM备注-20261116"
        )
        expect(store.updateUnpostedInstallmentMetadata(
            expectedPlan: plan, expectedBookID: book.id, metadata: firstMetadata, now: fixedDate(17)
        ) == nil, "save the full source-observed unposted metadata edit", checks: &checks)
        plan = store.currentInstallmentPlans.first { $0.id == planDraft.id }!
        document = try read(ledgerURL)
        expect(document.schemaVersion == max(seed.schemaVersion, 24) && plan.id == coreBefore.id && plan.bookID == coreBefore.bookID &&
               plan.creditAccountID == coreBefore.creditAccountID && plan.categoryID == coreBefore.categoryID &&
               plan.principalMinor == coreBefore.principalMinor && plan.interestMinor == coreBefore.interestMinor &&
               plan.terms == coreBefore.terms && plan.createdAt == coreBefore.createdAt &&
               plan.isReimbursable == true && plan.excludeFromIncomeExpense == true &&
               plan.excludeFromBudget == true && plan.tagIDs == [tag.id] &&
               plan.note == "独立改属GM备注-20261116" && plan.noteIsExplicitlyEmpty == nil,
               "full metadata edit preserves plan economics, term identities, and unset-note state", checks: &checks)
        expect(store.entries == initialEntries &&
               Dictionary(uniqueKeysWithValues: (document.installmentPlans ?? []).filter { $0.id != plan.id }.map { ($0.id, $0) }) ==
                   initialPlanByID,
               "metadata edit changes no entries or other plans", checks: &checks)

        let stalePlan = coreBefore
        let beforeStale = try Data(contentsOf: ledgerURL)
        let staleError = store.updateUnpostedInstallmentMetadata(
            expectedPlan: stalePlan, expectedBookID: book.id,
            metadata: metadata(reimbursable: false, excludeIncomeExpense: false,
                               excludeBudget: false, tagIDs: [], note: "stale"),
            now: fixedDate(18)
        )
        let afterStale = try Data(contentsOf: ledgerURL)
        expect(staleError != nil && afterStale == beforeStale,
               "stale full-plan snapshot cannot overwrite current metadata", checks: &checks)

        let invalidTagBefore = try Data(contentsOf: ledgerURL)
        let invalidTagError = store.updateUnpostedInstallmentMetadata(
            expectedPlan: plan, expectedBookID: book.id,
            metadata: metadata(reimbursable: true, excludeIncomeExpense: true,
                               excludeBudget: true, tagIDs: [UUID()], note: nil),
            now: fixedDate(18)
        )
        let afterInvalidTag = try Data(contentsOf: ledgerURL)
        expect(invalidTagError != nil && afterInvalidTag == invalidTagBefore,
               "unknown tag is rejected before publishing metadata", checks: &checks)
        let duplicateTagError = store.updateUnpostedInstallmentMetadata(
            expectedPlan: plan, expectedBookID: book.id,
            metadata: metadata(reimbursable: true, excludeIncomeExpense: true,
                               excludeBudget: true, tagIDs: [tag.id, tag.id], note: nil),
            now: fixedDate(18)
        )
        let afterDuplicateTag = try Data(contentsOf: ledgerURL)
        expect(duplicateTagError != nil && afterDuplicateTag == invalidTagBefore,
               "duplicate tag IDs are rejected without a disk change", checks: &checks)

        let notePreservingUpdate = metadata(
            reimbursable: false, excludeIncomeExpense: false, excludeBudget: true,
            tagIDs: [], note: nil
        )
        expect(store.updateUnpostedInstallmentMetadata(
            expectedPlan: plan, expectedBookID: book.id, metadata: notePreservingUpdate, now: fixedDate(18)
        ) == nil, "nil note leaves the existing note unchanged", checks: &checks)
        plan = store.currentInstallmentPlans.first { $0.id == planDraft.id }!
        expect(plan.note == "独立改属GM备注-20261116" && plan.noteIsExplicitlyEmpty == nil &&
               plan.isReimbursable == false && plan.excludeFromIncomeExpense == false && plan.excludeFromBudget == true &&
               (plan.tagIDs == nil || plan.tagIDs?.isEmpty == true),
               "metadata-only update distinguishes nil note from explicit clearing", checks: &checks)

        let pre25Bytes = try Data(contentsOf: ledgerURL)
        let pre25Plan = plan
        expect(store.updateUnpostedInstallmentMetadata(
            expectedPlan: plan, expectedBookID: book.id,
            metadata: metadata(reimbursable: false, excludeIncomeExpense: false,
                               excludeBudget: true, tagIDs: [], note: ""),
            now: fixedDate(19)
        ) == nil, "explicitly clear the note", checks: &checks)
        plan = store.currentInstallmentPlans.first { $0.id == planDraft.id }!
        document = try read(ledgerURL)
        expect(document.schemaVersion == 25 && plan.note.isEmpty && plan.noteIsExplicitlyEmpty == true,
               "explicit-empty note is persisted under schema 25", checks: &checks)
        expect(plan.id == pre25Plan.id && plan.createdAt == pre25Plan.createdAt &&
               plan.principalMinor == pre25Plan.principalMinor && plan.terms == pre25Plan.terms &&
               store.entries == initialEntries,
               "schema-25 transition preserves plan identity/economics and all entries", checks: &checks)
        let backups = try FileManager.default.contentsOfDirectory(at: ledgerURL.deletingLastPathComponent(),
                                                                  includingPropertiesForKeys: [.contentModificationDateKey])
            .filter { $0.lastPathComponent.hasPrefix("ledger.before-installment-metadata-") }
        guard let latestBackup = backups.max(by: {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }) else {
            fputs("FAIL: schema 24 to 25 metadata change did not create its pre-change backup\n", stderr)
            exit(1)
        }
        let backupBytes = try Data(contentsOf: latestBackup)
        let backupDocument = try decoder.decode(LedgerDocument.self, from: backupBytes)
        expect(backupBytes == pre25Bytes && backupDocument.schemaVersion == 24 &&
               backupDocument.installmentPlans?.first { $0.id == plan.id } == pre25Plan,
               "schema-25 backup exactly matches the pre-change schema-24 bytes", checks: &checks)

        let reopenedPrefs = defaults("reopened")
        reopenedPrefs.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
        let reopened = LedgerStore(fileURL: ledgerURL, preferences: reopenedPrefs)
        var reopenedPlan = reopened.currentInstallmentPlans.first { $0.id == plan.id }
        expect(reopened.storageMessage == nil && reopenedPlan == plan &&
               reopenedPlan?.noteIsExplicitlyEmpty == true,
               "schema-25 explicit-empty state survives reopening", checks: &checks)
        expect(reopened.updateUnpostedInstallmentMetadata(
            expectedPlan: reopenedPlan!, expectedBookID: book.id,
            metadata: metadata(reimbursable: false, excludeIncomeExpense: false,
                               excludeBudget: true, tagIDs: [], note: "GM重新填写备注"),
            now: fixedDate(20)
        ) == nil, "a later nonempty edit can restore the plan note", checks: &checks)
        reopenedPlan = reopened.currentInstallmentPlans.first { $0.id == plan.id }
        let afterNoteRestore = try read(ledgerURL)
        expect(reopenedPlan?.note == "GM重新填写备注" && reopenedPlan?.noteIsExplicitlyEmpty == nil &&
               afterNoteRestore.schemaVersion == 25,
               "restoring text clears only the explicit-empty marker and never downgrades schema", checks: &checks)
        expect(reopened.updateUnpostedInstallmentMetadata(
            expectedPlan: reopenedPlan!, expectedBookID: book.id,
            metadata: metadata(reimbursable: false, excludeIncomeExpense: false,
                               excludeBudget: true, tagIDs: [], note: ""),
            now: fixedDate(20)
        ) == nil, "explicitly clear the note again before posting", checks: &checks)
        reopenedPlan = reopened.currentInstallmentPlans.first { $0.id == plan.id }
        expect(reopenedPlan?.note.isEmpty == true && reopenedPlan?.noteIsExplicitlyEmpty == true,
               "second explicit clear restores the blank-plan state", checks: &checks)
        let capturedTermID = plan.terms[0].id
        expect(reopened.postInstallmentTerms(planID: plan.id, capturedTermIDs: [capturedTermID], now: fixedDate(20)) == nil,
               "posting the explicitly-cleared plan succeeds", checks: &checks)
        let principal = reopened.entries.first { $0.installmentPlanID == plan.id && $0.installmentComponent == .principal }
        let principalDisplayNote = principal.map { reopened.installmentDisplayNote(for: $0) }
        expect(principal?.note.isEmpty == true && principalDisplayNote ==
               "消费分期 · 实验改属GM分期-20261116",
               "posted raw note stays empty while the existing display-only memo fallback remains visible", checks: &checks)
        let postedPlan = reopened.currentInstallmentPlans.first { $0.id == plan.id }!
        let postMetadataError = reopened.updateUnpostedInstallmentMetadata(
            expectedPlan: postedPlan, expectedBookID: book.id,
            metadata: metadata(reimbursable: false, excludeIncomeExpense: false,
                               excludeBudget: false, tagIDs: [], note: "不应修改"),
            now: fixedDate(21)
        )
        expect(postMetadataError != nil,
               "metadata editor rejects a plan once an owner entry has posted", checks: &checks)

        // A legacy schema-12 ordinary ledger with no installment key stays
        // untouched when merely opened; no new plan key/version is inferred.
        let legacyDirectory = root.appendingPathComponent("legacy-v12", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)
        var legacy = LedgerDocument.starter()
        legacy.schemaVersion = 12
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let legacyBytes = try encoder.encode(legacy)
        let legacyURL = legacyDirectory.appendingPathComponent("ledger.json")
        try legacyBytes.write(to: legacyURL, options: .atomic)
        let legacyPrefs = defaults("legacy-v12")
        legacyPrefs.set(legacy.books[0].id.uuidString, forKey: "ApolloCost.activeBookID")
        let legacyStore = LedgerStore(fileURL: legacyURL, preferences: legacyPrefs)
        let legacyAfterOpen = try Data(contentsOf: legacyURL)
        expect(legacyStore.storageMessage == nil && legacyStore.currentInstallmentPlans.isEmpty &&
               legacyAfterOpen == legacyBytes,
               "opening an ordinary schema-12 document does not upgrade or add installment state", checks: &checks)

        let v1Directory = root.appendingPathComponent("legacy-v1", isDirectory: true)
        try FileManager.default.createDirectory(at: v1Directory, withIntermediateDirectories: true)
        var v1 = LedgerDocument.starter()
        v1.schemaVersion = 1
        let v1URL = v1Directory.appendingPathComponent("ledger.json")
        try encoder.encode(v1).write(to: v1URL, options: .atomic)
        let v1Prefs = defaults("legacy-v1")
        v1Prefs.set(v1.books[0].id.uuidString, forKey: "ApolloCost.activeBookID")
        let v1Store = LedgerStore(fileURL: v1URL, preferences: v1Prefs)
        let migratedV1 = try read(v1URL)
        expect(v1Store.storageMessage == nil && migratedV1.schemaVersion == LedgerDocument.baseSchemaVersion &&
               migratedV1.installmentPlans == nil && v1Store.currentInstallmentPlans.isEmpty,
               "legacy schema-1 migration remains at the historical base and adds no installment feature", checks: &checks)

        // A real filesystem failure during a same-schema metadata edit must
        // leave the published plan and ledger bytes unchanged.
        let ioURL = try copyFixture("io")
        let ioPrefs = defaults("io")
        ioPrefs.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
        let ioStore = LedgerStore(fileURL: ioURL, preferences: ioPrefs)
        let ioPlanDraft = makeDraft(note: "GM IO 原备注")
        expect(ioStore.createInstallmentPlan(ioPlanDraft, now: fixedDate(16)) == nil,
               "prepare a fictional plan for the I/O-failure check", checks: &checks)
        var ioPlan = ioStore.currentInstallmentPlans.first { $0.id == ioPlanDraft.id }!
        expect(ioStore.updateUnpostedInstallmentMetadata(
            expectedPlan: ioPlan, expectedBookID: book.id,
            metadata: metadata(reimbursable: true, excludeIncomeExpense: true,
                               excludeBudget: true, tagIDs: [tag.id], note: ioPlan.note),
            now: fixedDate(17)
        ) == nil, "prepare schema-24 metadata before forcing an I/O failure", checks: &checks)
        ioPlan = ioStore.currentInstallmentPlans.first { $0.id == ioPlanDraft.id }!
        let ioBefore = try Data(contentsOf: ioURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ioURL.deletingLastPathComponent().path)
        let ioError = ioStore.updateUnpostedInstallmentMetadata(
            expectedPlan: ioPlan, expectedBookID: book.id,
            metadata: metadata(reimbursable: false, excludeIncomeExpense: false,
                               excludeBudget: true, tagIDs: [], note: "写入失败不发布"),
            now: fixedDate(18)
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ioURL.deletingLastPathComponent().path)
        let ioAfter = try Data(contentsOf: ioURL)
        expect(ioError != nil && ioAfter == ioBefore &&
               ioStore.currentInstallmentPlans.first { $0.id == ioPlan.id } == ioPlan,
               "real file-write failure keeps both memory and disk metadata unchanged", checks: &checks)

        print("PASS: \(checks) GM installment metadata Store assertions")
    }
}
