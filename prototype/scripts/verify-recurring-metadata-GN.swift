import Foundation

@main struct RecurringMetadataGNCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            fputs("expected the isolated fictional recurring fixture directory\n", stderr)
            exit(2)
        }
        let fixtureURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fixtureLedgerURL = fixtureURL.appendingPathComponent("ledger.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let seed = try decoder.decode(LedgerDocument.self, from: Data(contentsOf: fixtureLedgerURL))
        guard let book = seed.books.first(where: { $0.name == "实验iCost1024" }),
              let account = seed.accounts.first(where: { $0.name == "实验A20261024" }),
              let category = seed.categories.first(where: {
                  $0.bookID == book.id && $0.kind == .expense && $0.name == "购物"
              }) else {
            fputs("GN fixture is missing its fictional book, account, or category\n", stderr)
            exit(2)
        }
        let tag = LedgerTag(bookID: book.id, name: "实验GN未引用标签",
                            sortOrder: (seed.tags.map(\.sortOrder).max() ?? 0) + 1)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostRecurringMetadataGN-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var suites: [(UserDefaults, String)] = []
        defer { for (suite, name) in suites { suite.removePersistentDomain(forName: name) } }
        func defaults(_ label: String) -> UserDefaults {
            let name = "ApolloCost.RecurringMetadataGN.\(label).\(UUID().uuidString)"
            let value = UserDefaults(suiteName: name)!
            value.removePersistentDomain(forName: name)
            suites.append((value, name))
            return value
        }
        func localDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        func expect(_ condition: Bool, _ label: String, checks: inout Int) {
            guard condition else { fputs("FAIL: \(label)\n", stderr); exit(1) }
            checks += 1
        }
        func directRead(_ url: URL) throws -> LedgerDocument {
            try decoder.decode(LedgerDocument.self, from: Data(contentsOf: url))
        }
        func copyFixture(_ name: String) throws -> URL {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.copyItem(at: fixtureURL, to: directory)
            let url = directory.appendingPathComponent("ledger.json")
            var document = try directRead(url)
            document.tags.append(tag)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(document).write(to: url, options: .atomic)
            return url
        }
        func makeStore(_ url: URL, _ label: String) -> LedgerStore {
            let prefs = defaults(label)
            prefs.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
            return LedgerStore(fileURL: url, preferences: prefs)
        }
        func draft(
            id: UUID = UUID(), name: String = "实验属性GN周期-20261116",
            amountMinor: Int64 = 100, note: String = "GN本机周期备注",
            isReimbursable: Bool? = nil, excludeIncomeExpense: Bool? = nil,
            excludeBudget: Bool? = nil, tagIDs: [UUID]? = nil,
            rule: LedgerRecurringRule? = nil
        ) -> LedgerRecurringPlanDraft {
            LedgerRecurringPlanDraft(
                id: id, bookID: book.id, name: name, accountID: account.id,
                categoryID: category.id, amountMinor: amountMinor, note: note,
                startAt: localDate(2026, 12, 16), intervalDays: 1,
                totalOccurrences: 2, timeZoneIdentifier: TimeZone.current.identifier,
                rule: rule, isUnlimited: nil,
                isReimbursable: isReimbursable,
                excludeFromIncomeExpense: excludeIncomeExpense,
                excludeFromBudget: excludeBudget, tagIDs: tagIDs
            )
        }
        func fromPlan(
            _ plan: LedgerRecurringPlan,
            isReimbursable: Bool? = nil, excludeIncomeExpense: Bool? = nil,
            excludeBudget: Bool? = nil, tagIDs: [UUID]? = nil,
            amountMinor: Int64? = nil, note: String? = nil, name: String? = nil
        ) -> LedgerRecurringPlanDraft {
            LedgerRecurringPlanDraft(
                id: plan.id, bookID: plan.bookID, name: name ?? plan.name,
                accountID: plan.accountID, categoryID: plan.categoryID,
                amountMinor: amountMinor ?? plan.amountMinor, note: note ?? plan.note,
                startAt: plan.startAt, endDate: plan.endDate,
                intervalDays: plan.intervalDays, totalOccurrences: plan.totalOccurrences,
                timeZoneIdentifier: plan.timeZoneIdentifier, rule: plan.rule,
                isUnlimited: plan.isUnlimited,
                isReimbursable: isReimbursable,
                excludeFromIncomeExpense: excludeIncomeExpense,
                excludeFromBudget: excludeBudget, tagIDs: tagIDs
            )
        }
        func metadataBackups(in directory: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("ledger.before-recurring-metadata-") }
        }
        func rewriteSchema(_ url: URL, to version: Int) throws {
            var document = try directRead(url)
            document.schemaVersion = version
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(document).write(to: url, options: .atomic)
        }

        var checks = 0

        // New non-default plan metadata upgrades directly to schema 26, while
        // preserving the exact prior ledger in a before-recurring-metadata copy.
        let createURL = try copyFixture("create-metadata")
        let createStore = makeStore(createURL, "create-metadata")
        let createBefore = try Data(contentsOf: createURL)
        let createEntriesBefore = createStore.entries
        let balanceBeforePost = createStore.balanceMinor(for: account.id)
        expect(!createEntriesBefore.contains(where: { $0.tagIDs.contains(tag.id) }),
               "test tag starts with no ledger-entry reference", checks: &checks)
        let createDraft = draft(
            isReimbursable: true, excludeIncomeExpense: true, excludeBudget: true, tagIDs: [tag.id]
        )
        expect(createStore.createRecurringPlan(createDraft, now: localDate(2026, 11, 16, hour: 12)) == nil,
               "create plan with all three metadata flags and a valid local tag", checks: &checks)
        var createdPlan = createStore.currentRecurringPlans.first { $0.id == createDraft.id }!
        var createDocument = try directRead(createURL)
        expect(createDocument.schemaVersion == 26 && createdPlan.isReimbursable == true &&
               createdPlan.excludeFromIncomeExpense == true && createdPlan.excludeFromBudget == true &&
               createdPlan.tagIDs == [tag.id] && createdPlan.occurrences.isEmpty &&
               createStore.entries == createEntriesBefore,
               "schema-26 create persists metadata without generating a bill", checks: &checks)
        let createBackups = try metadataBackups(in: createURL.deletingLastPathComponent())
        guard let createBackupURL = createBackups.first else {
            fputs("FAIL: schema-26 create did not make a before-recurring-metadata backup\n", stderr)
            exit(1)
        }
        let createBackupBytes = try Data(contentsOf: createBackupURL)
        expect(createBackups.count == 1 && createBackupBytes == createBefore,
               "first metadata create backs up exact pre-upgrade ledger bytes", checks: &checks)

        let beforeReferencedTagDelete = try Data(contentsOf: createURL)
        let referencedTagError = createStore.deleteUnusedTag(tag.id)
        let afterReferencedTagDelete = try Data(contentsOf: createURL)
        expect(referencedTagError != nil && afterReferencedTagDelete == beforeReferencedTagDelete,
               "unused-tag deletion refuses a tag referenced by a recurring plan", checks: &checks)

        expect(createStore.setTagArchived(tag.id, archived: true) == nil,
               "archive may retain a historical recurring-plan tag reference", checks: &checks)
        let afterArchive = try Data(contentsOf: createURL)
        let archivedCreateError = createStore.createRecurringPlan(
            draft(name: "不得新选已归档标签", tagIDs: [tag.id]), now: localDate(2026, 11, 16, hour: 12)
        )
        let afterArchivedCreateAttempt = try Data(contentsOf: createURL)
        expect(archivedCreateError != nil && afterArchivedCreateAttempt == afterArchive,
               "new plans cannot select an archived tag", checks: &checks)

        let untaggedDraft = draft(name: "GN编辑不得新选归档标签")
        expect(createStore.createRecurringPlan(untaggedDraft, now: localDate(2026, 11, 16, hour: 12)) == nil,
               "prepare a separate untagged plan for the archived-tag edit guard", checks: &checks)
        let untaggedPlan = createStore.currentRecurringPlans.first { $0.id == untaggedDraft.id }!
        let beforeArchivedEdit = try Data(contentsOf: createURL)
        let archivedEditError = createStore.updateRecurringPlan(
            fromPlan(untaggedPlan, isReimbursable: true, excludeIncomeExpense: true,
                     excludeBudget: true, tagIDs: [tag.id]),
            now: localDate(2026, 11, 17, hour: 12)
        )
        let afterArchivedEdit = try Data(contentsOf: createURL)
        expect(archivedEditError != nil && afterArchivedEdit == beforeArchivedEdit,
               "an edit cannot newly attach an archived tag", checks: &checks)

        let archivedPlan = createStore.currentRecurringPlans.first { $0.id == createDraft.id }!
        let preserveArchivedDraft = fromPlan(
            archivedPlan, isReimbursable: true, excludeIncomeExpense: true,
            excludeBudget: true, tagIDs: [tag.id], note: "保留已归档标签引用"
        )
        expect(createStore.updateRecurringPlan(preserveArchivedDraft, now: localDate(2026, 11, 17, hour: 12)) == nil,
               "editing may preserve its own archived tag reference unchanged", checks: &checks)
        createdPlan = createStore.currentRecurringPlans.first { $0.id == createDraft.id }!
        expect(createdPlan.tagIDs == [tag.id] && createdPlan.note == "保留已归档标签引用",
               "archived reference remains valid when retained by the same plan", checks: &checks)

        let dueDate = createdPlan.nextDueAt!
        let capturedOccurrence = createdPlan.pendingOccurrenceID!
        expect(createStore.postRecurringOccurrence(
            planID: createdPlan.id, capturedOccurrenceID: capturedOccurrence,
            now: dueDate.addingTimeInterval(3600)
        ) == nil, "manual posting of the due metadata-bearing occurrence succeeds", checks: &checks)
        createDocument = try directRead(createURL)
        let owner = createStore.entries.first { $0.recurringPlanID == createdPlan.id }!
        expect(owner.isReimbursable && owner.reimbursementStatus == .pending &&
               owner.reimbursementAmountMinor == 0 && owner.excludeFromIncomeExpense &&
               owner.excludeFromBudget && owner.tagIDs == [tag.id] && owner.note == createdPlan.note,
               "manual posted entry inherits plan metadata with a pending zero-amount reimbursement state", checks: &checks)
        expect(createStore.balanceMinor(for: account.id) == balanceBeforePost - createdPlan.amountMinor,
               "only the explicit manual expense posting changes the account balance", checks: &checks)
        expect(createDocument.schemaVersion == 26 && createDocument.entries.contains(where: { $0.id == owner.id }) &&
               createDocument.recurringPlans?.first { $0.id == createdPlan.id }?.occurrences.count == 1,
               "metadata owner entry and occurrence marker persist together", checks: &checks)
        let beforeExecutedEdit = try Data(contentsOf: createURL)
        let executedEditError = createStore.updateRecurringPlan(
            fromPlan(createdPlan, isReimbursable: false, excludeIncomeExpense: false,
                     excludeBudget: false, tagIDs: []),
            now: dueDate.addingTimeInterval(7200)
        )
        let afterExecutedEdit = try Data(contentsOf: createURL)
        expect(executedEditError != nil && afterExecutedEdit == beforeExecutedEdit,
               "posted plans reject metadata edits without changing ledger bytes", checks: &checks)

        // Metadata editing of an unexecuted legacy plan is an explicit update;
        // all financial fields remain fixed and the pending token is rotated.
        let updateURL = try copyFixture("update-metadata")
        let updateStore = makeStore(updateURL, "update-metadata")
        let originalDraft = draft(name: "GN未执行编辑", note: "原备注")
        expect(updateStore.createRecurringPlan(originalDraft, now: localDate(2026, 11, 16, hour: 12)) == nil,
               "prepare an unexecuted legacy plan for metadata editing", checks: &checks)
        let legacyPlan = updateStore.currentRecurringPlans.first { $0.id == originalDraft.id }!
        let updateEntriesBefore = updateStore.entries
        expect(legacyPlan.isReimbursable == nil && legacyPlan.excludeFromIncomeExpense == nil &&
               legacyPlan.excludeFromBudget == nil && legacyPlan.tagIDs == nil,
               "default legacy plan stores metadata keys as nil", checks: &checks)
        let beforeUpdateBytes = try Data(contentsOf: updateURL)
        let requestedFlags = fromPlan(
            legacyPlan, isReimbursable: true, excludeIncomeExpense: true,
            excludeBudget: true, tagIDs: [tag.id]
        )
        expect(updateStore.updateRecurringPlan(requestedFlags, now: localDate(2026, 11, 17, hour: 12)) == nil,
               "update an unexecuted plan with all metadata fields", checks: &checks)
        var updatedPlan = updateStore.currentRecurringPlans.first { $0.id == legacyPlan.id }!
        let updateDocument = try directRead(updateURL)
        expect(updateDocument.schemaVersion == 26 && updatedPlan.id == legacyPlan.id &&
               updatedPlan.createdAt == legacyPlan.createdAt && updatedPlan.bookID == legacyPlan.bookID &&
               updatedPlan.accountID == legacyPlan.accountID && updatedPlan.categoryID == legacyPlan.categoryID &&
               updatedPlan.amountMinor == legacyPlan.amountMinor && updatedPlan.note == legacyPlan.note &&
               updatedPlan.startAt == legacyPlan.startAt && updatedPlan.endDate == legacyPlan.endDate &&
               updatedPlan.intervalDays == legacyPlan.intervalDays &&
               updatedPlan.totalOccurrences == legacyPlan.totalOccurrences &&
               updatedPlan.timeZoneIdentifier == legacyPlan.timeZoneIdentifier &&
               updatedPlan.rule == legacyPlan.rule && updatedPlan.isUnlimited == legacyPlan.isUnlimited &&
               updatedPlan.isPaused == legacyPlan.isPaused && updatedPlan.nextDueAt == legacyPlan.nextDueAt &&
               updatedPlan.occurrences == legacyPlan.occurrences,
               "metadata update preserves plan identity and economic/scheduling fields", checks: &checks)
        expect(updatedPlan.pendingOccurrenceID != legacyPlan.pendingOccurrenceID &&
               updatedPlan.isReimbursable == true && updatedPlan.excludeFromIncomeExpense == true &&
               updatedPlan.excludeFromBudget == true && updatedPlan.tagIDs == [tag.id],
               "metadata semantic change rotates the pending token and stores selected values", checks: &checks)
        let updateBackups = try metadataBackups(in: updateURL.deletingLastPathComponent())
        guard let updateBackupURL = updateBackups.first else {
            fputs("FAIL: schema-26 update did not make a before-recurring-metadata backup\n", stderr)
            exit(1)
        }
        let updateBackupBytes = try Data(contentsOf: updateBackupURL)
        let updateBackupDocument = try directRead(updateBackupURL)
        expect(updateBackups.count == 1 && updateBackupBytes == beforeUpdateBytes &&
               updateBackupDocument.schemaVersion == 14,
               "schema-14 to schema-26 update preserves the exact pre-metadata backup", checks: &checks)

        let clearDraft = fromPlan(
            updatedPlan, isReimbursable: false, excludeIncomeExpense: false,
            excludeBudget: true, tagIDs: []
        )
        let priorToken = updatedPlan.pendingOccurrenceID
        expect(updateStore.updateRecurringPlan(clearDraft, now: localDate(2026, 11, 18, hour: 12)) == nil,
               "clear selected tags and turn off only the selected flags", checks: &checks)
        updatedPlan = updateStore.currentRecurringPlans.first { $0.id == legacyPlan.id }!
        expect(updatedPlan.isReimbursable == nil && updatedPlan.excludeFromIncomeExpense == nil &&
               updatedPlan.excludeFromBudget == true && updatedPlan.tagIDs == nil &&
               updatedPlan.pendingOccurrenceID != priorToken && updateStore.entries == updateEntriesBefore,
               "cleared defaults normalize to nil and metadata edits do not create entries", checks: &checks)
        let updateReopened = makeStore(updateURL, "update-reopened")
        let reopenedPlan = updateReopened.currentRecurringPlans.first { $0.id == legacyPlan.id }
        expect(updateReopened.storageMessage == nil && reopenedPlan == updatedPlan,
               "edited metadata reopens with the saved flags and empty tag set", checks: &checks)

        // Existing schema 14, 15, and 25 plans without GN metadata stay at
        // their old schema and omit the new optional fields.
        let v14URL = try copyFixture("legacy-v14")
        let v14Store = makeStore(v14URL, "legacy-v14")
        let v14Draft = draft(name: "GN schema14 sentinel")
        let v14CreateError = v14Store.createRecurringPlan(v14Draft, now: localDate(2026, 11, 16, hour: 12))
        let v14AfterCreate = try directRead(v14URL)
        expect(v14CreateError == nil && v14AfterCreate.schemaVersion == 14,
               "default daily plan keeps the legacy schema-14 format", checks: &checks)
        let v14Plan = v14Store.currentRecurringPlans.first { $0.id == v14Draft.id }!
        let v14UpdateError = v14Store.updateRecurringPlan(
            fromPlan(v14Plan, isReimbursable: false, excludeIncomeExpense: false,
                     excludeBudget: false, tagIDs: []), now: localDate(2026, 11, 17, hour: 12)
        )
        let v14AfterUpdate = try directRead(v14URL)
        expect(v14UpdateError == nil && v14AfterUpdate.schemaVersion == 14,
        "writing default metadata values does not upgrade an old nil-metadata plan", checks: &checks)
        let v14BeforePost = v14Store.currentRecurringPlans.first { $0.id == v14Draft.id }!
        let v14PostError = v14Store.postRecurringOccurrence(
            planID: v14Plan.id, capturedOccurrenceID: v14BeforePost.pendingOccurrenceID!,
            now: v14BeforePost.nextDueAt!.addingTimeInterval(3600)
        )
        let v14AfterPost = try directRead(v14URL)
        expect(v14PostError == nil && v14AfterPost.schemaVersion == 14,
        "legacy schema-14 plan still posts without being upgraded to schema 26", checks: &checks)
        let v14Owner = v14Store.entries.first { $0.recurringPlanID == v14Plan.id }!
        expect(!v14Owner.isReimbursable && v14Owner.tagIDs.isEmpty &&
               v14Owner.reimbursementStatus == .none && !v14Owner.excludeFromIncomeExpense &&
               !v14Owner.excludeFromBudget,
               "legacy posted owner retains ordinary default metadata", checks: &checks)

        let v15URL = try copyFixture("legacy-v15")
        let v15Store = makeStore(v15URL, "legacy-v15")
        let weekly = draft(name: "GN schema15 sentinel", rule: .weekly(everyWeeks: 1, isoWeekdays: [1]))
        let v15CreateError = v15Store.createRecurringPlan(weekly, now: localDate(2026, 11, 16, hour: 12))
        let v15AfterCreate = try directRead(v15URL)
        expect(v15CreateError == nil && v15AfterCreate.schemaVersion == 15,
               "explicit weekly rule keeps its established schema-15 requirement", checks: &checks)
        let v15Plan = v15Store.currentRecurringPlans.first { $0.id == weekly.id }!
        expect(v15Plan.isReimbursable == nil && v15Plan.excludeFromIncomeExpense == nil &&
               v15Plan.excludeFromBudget == nil && v15Plan.tagIDs == nil,
               "schema-15 legacy plans omit all GN metadata keys", checks: &checks)

        let v25URL = try copyFixture("legacy-v25")
        let v25Store = makeStore(v25URL, "legacy-v25")
        let v25Draft = draft(name: "GN schema25 nil sentinel")
        expect(v25Store.createRecurringPlan(v25Draft, now: localDate(2026, 11, 16, hour: 12)) == nil,
               "prepare a default recurring plan for a schema-25 compatibility check", checks: &checks)
        try rewriteSchema(v25URL, to: 25)
        let v25Reopened = makeStore(v25URL, "legacy-v25-reopened")
        let v25Plan = v25Reopened.currentRecurringPlans.first { $0.id == v25Draft.id }!
        expect(v25Reopened.storageMessage == nil && v25Plan.isReimbursable == nil && v25Plan.tagIDs == nil,
               "schema-25 nil-metadata plan remains readable", checks: &checks)
        let v25UpdateError = v25Reopened.updateRecurringPlan(
            fromPlan(v25Plan, isReimbursable: false, excludeIncomeExpense: false,
                     excludeBudget: false, tagIDs: []), now: localDate(2026, 11, 17, hour: 12)
        )
        let v25AfterUpdate = try directRead(v25URL)
        expect(v25UpdateError == nil && v25AfterUpdate.schemaVersion == 25,
        "legacy schema-25 plan remains schema 25 when metadata stays at defaults", checks: &checks)

        for (name, version) in [("legacy-v1", 1), ("legacy-v12", 12)] {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var legacy = LedgerDocument.starter()
            legacy.schemaVersion = version
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let url = directory.appendingPathComponent("ledger.json")
            try encoder.encode(legacy).write(to: url, options: .atomic)
            let bytesBeforeOpen = try Data(contentsOf: url)
            let legacyStore = makeStore(url, name)
            let afterOpen = try directRead(url)
            if version == 1 {
                expect(legacyStore.storageMessage == nil && afterOpen.schemaVersion == LedgerDocument.baseSchemaVersion &&
                       afterOpen.recurringPlans == nil,
                       "schema-1 legacy migration remains at its historical base", checks: &checks)
            } else {
                let afterOpenBytes = try Data(contentsOf: url)
                expect(legacyStore.storageMessage == nil && afterOpen.schemaVersion == 12 &&
                       afterOpen.recurringPlans == nil && afterOpenBytes == bytesBeforeOpen,
                       "opening schema-12 ordinary data does not add recurring metadata", checks: &checks)
            }
        }

        // A same-version I/O error leaves both the plan and ledger unchanged.
        let ioURL = try copyFixture("io-failure")
        let ioStore = makeStore(ioURL, "io-failure")
        let ioDraft = draft(name: "GN属性写入失败", isReimbursable: true,
                            excludeIncomeExpense: true, excludeBudget: true, tagIDs: [tag.id])
        expect(ioStore.createRecurringPlan(ioDraft, now: localDate(2026, 11, 16, hour: 12)) == nil,
               "prepare an isolated schema-26 plan for the I/O rollback check", checks: &checks)
        let ioPlan = ioStore.currentRecurringPlans.first { $0.id == ioDraft.id }!
        let ioBefore = try Data(contentsOf: ioURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ioURL.deletingLastPathComponent().path)
        let ioError = ioStore.updateRecurringPlan(
            fromPlan(ioPlan, isReimbursable: false, excludeIncomeExpense: false,
                     excludeBudget: true, tagIDs: []),
            now: localDate(2026, 11, 17, hour: 12)
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ioURL.deletingLastPathComponent().path)
        let ioAfter = try Data(contentsOf: ioURL)
        expect(ioError != nil && ioAfter == ioBefore &&
               ioStore.currentRecurringPlans.first { $0.id == ioPlan.id } == ioPlan,
               "real file-write failure leaves plan memory and persisted bytes unchanged", checks: &checks)

        print("PASS: \(checks) GN recurring metadata Store assertions")
    }
}
