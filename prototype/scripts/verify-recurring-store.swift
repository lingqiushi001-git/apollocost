import Foundation

private struct RecurringStoreCheckFailure: Error { let label: String; let passedAssertions: Int }

@main struct RecurringStoreCheck {
    @MainActor static func main() async {
        do { try await runChecks() }
        catch let failure as RecurringStoreCheckFailure {
            fputs("FAIL after \(failure.passedAssertions) passed assertions: \(failure.label)\n", stderr)
            exit(1)
        } catch {
            fputs("ERROR: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    @MainActor private static func runChecks() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostRecurringStore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var assertions = 0
        var preferenceSuites: [(UserDefaults, String)] = []
        defer { for (suite, name) in preferenceSuites { suite.removePersistentDomain(forName: name) } }
        func expect(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else { fputs("FAIL: \(label)\n", stderr); throw RecurringStoreCheckFailure(label: label, passedAssertions: assertions) }
            assertions += 1
        }
        func preferences(_ label: String, activeBookID: UUID? = nil) -> UserDefaults {
            let name = "ApolloCost.RecurringTest.\(label).\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: name)!
            suite.removePersistentDomain(forName: name)
            if let activeBookID { suite.set(activeBookID.uuidString, forKey: "ApolloCost.activeBookID") }
            preferenceSuites.append((suite, name))
            return suite
        }
        func fixture(version: Int = 12, openingCash: Int64 = 100_000) -> LedgerDocument {
            let bookID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
            let secondBookID = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!
            let cashID = UUID(uuidString: "00000000-0000-0000-0000-000000000103")!
            let creditID = UUID(uuidString: "00000000-0000-0000-0000-000000000104")!
            let book = LedgerBook(id: bookID, name: "虚构测试账本", sortOrder: 0)
            let secondBook = LedgerBook(id: secondBookID, name: "待删除测试账本", sortOrder: 1)
            let cash = LedgerAccount(id: cashID, name: "测试现金", openingBalanceMinor: openingCash,
                                     bookID: bookID, kind: .cash, openingBalanceDate: .distantPast)
            var credit = LedgerAccount(id: creditID, name: "测试信用卡", openingBalanceMinor: 0,
                                       bookID: bookID, kind: .credit, openingBalanceDate: .distantPast,
                                       creditLimitMinor: 10_000)
            credit.typeIdentifier = "信用卡"
            let categories = LedgerDocument.defaultCategories(bookID: bookID) +
                LedgerDocument.defaultCategories(bookID: secondBookID)
            let apparel = categories.first { $0.bookID == bookID && $0.name == "服饰" && $0.kind == .expense }!
            let entries = (0..<11).map { offset in
                let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(offset))
                return LedgerEntry(
                    id: UUID(), date: date, kind: .expense, amountMinor: Int64(offset + 1),
                    accountID: cashID, category: apparel.name, note: "原流水\(offset + 1)",
                    bookID: bookID, categoryID: apparel.id, createdAt: date, updatedAt: date
                )
            }
            return LedgerDocument(schemaVersion: version, books: [book, secondBook], accounts: [cash, credit],
                                  categories: categories, tags: [], entries: entries)
        }
        func write(_ document: LedgerDocument, at url: URL) throws {
            try LedgerPersistence(fileURL: url).save(document)
        }
        func read(_ url: URL) throws -> LedgerDocument {
            try LedgerPersistence(fileURL: url).loadOrSeed()
        }
        @MainActor func publishedState(_ store: LedgerStore) throws -> [Data] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .secondsSince1970
            return try [encoder.encode(store.books), encoder.encode(store.accounts),
                        encoder.encode(store.categories), encoder.encode(store.tags),
                        encoder.encode(store.entries), encoder.encode(store.currentRecurringPlans),
                        encoder.encode(store.currentInstallmentPlans)]
        }
        @MainActor func snapshot(_ store: LedgerStore, at url: URL) throws -> (disk: Data, published: [Data]) {
            (try Data(contentsOf: url), try publishedState(store))
        }
        @MainActor func expectUnchanged(_ before: (disk: Data, published: [Data]),
                                       store: LedgerStore, at url: URL, _ label: String) throws {
            try expect(try Data(contentsOf: url) == before.disk, label + " leaves disk byte-exact")
            try expect(try publishedState(store) == before.published, label + " leaves published financial state exact")
        }
        func recurringDraft(_ document: LedgerDocument, bookID: UUID, accountID: UUID,
                            startAt: Date, name: String = "虚构日常周期", amount: Int64 = 100) -> LedgerRecurringPlanDraft {
            let category = document.categories.first { $0.bookID == bookID && $0.name == "服饰" && $0.kind == .expense }!
            return LedgerRecurringPlanDraft(bookID: bookID, name: name, accountID: accountID,
                categoryID: category.id, amountMinor: amount, note: "隔离验证",
                startAt: startAt, totalOccurrences: 2, timeZoneIdentifier: "Etc/UTC")
        }

        let sample = fixture()
        let bookID = sample.books[0].id
        let secondBookID = sample.books[1].id
        let cash = sample.accounts.first { $0.kind == .cash }!
        let card = sample.accounts.first { $0.kind == .credit }!
        let apparel = sample.categories.first { $0.bookID == bookID && $0.name == "服饰" && $0.kind == .expense }!
        let originalEntries = sample.entries
        let originalAccounts = sample.accounts
        let now = Date(timeIntervalSince1970: 1_794_816_000.987)
        let due = Date(timeIntervalSince1970: 1_797_408_000.345)

        if CommandLine.arguments.contains("--foreign-transfer") {
            var document = sample
            document.schemaVersion = 45
            document.importHistory = []
            document.screenshotImportReceipts = []
            let destination = LedgerAccount(name: "虚构币种转入账户", openingBalanceMinor: 20_000,
                bookID: bookID, kind: .bank, openingBalanceDate: .distantPast)
            var usd = LedgerAccount(name: "虚构外币账户", openingBalanceMinor: 0,
                bookID: bookID, kind: .cash, openingBalanceDate: .distantPast)
            usd.currencyCode = "USD"
            document.accounts += [destination, usd]
            let legacy = LedgerRecurringPlanDraft(bookID: bookID, name: "v34 外部账户周期",
                kind: .transfer, accountID: nil, categoryID: nil, amountMinor: 120,
                startAt: due, totalOccurrences: 1, timeZoneIdentifier: "Etc/UTC",
                transfer: LedgerRecurringTransfer(fromAccountID: cash.id, toAccountID: nil))
            let legacyPlan = try LedgerRecurringDomain.makePlan(from: legacy,
                context: LedgerRecurringLedger.context(in: document, activeBookID: bookID),
                existingPlans: [], now: now)
            document.recurringPlans = [legacyPlan]
            let url = root.appendingPathComponent("foreign-transfer-ledger.json")
            let prefs = preferences("foreign-transfer", activeBookID: bookID)
            var beforePlan = document
            beforePlan.recurringPlans = nil
            beforePlan.schemaVersion = LedgerRecurringDomain.externalTransferSchemaVersion
            beforePlan.importHistory = nil
            try write(beforePlan, at: url)
            let baselineBytes = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            try expect(store.createRecurringPlan(legacy, now: now) == nil, "create v45 external transfer first")
            let before = try snapshot(store, at: url)
            let sourceBefore = store.balanceMinor(for: cash.id)
            let targetBefore = store.balanceMinor(for: destination.id)
            var draft = LedgerRecurringPlanDraft(bookID: bookID, name: "虚构美元周期转账",
                kind: .transfer, accountID: nil, categoryID: nil, amountMinor: 1_800,
                startAt: due, totalOccurrences: 1, timeZoneIdentifier: "Etc/UTC",
                foreignAmount: LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 250, exchangeRate: "7.20"),
                transfer: LedgerRecurringTransfer(fromAccountID: cash.id, toAccountID: destination.id))
            var invalid = draft
            invalid.amountMinor += 1
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("不一致") == true, "mismatched conversion rejects")
            invalid = draft
            invalid.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 250, exchangeRate: "0")
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "zero quote rejects")
            invalid = draft
            invalid.transfer?.fromAccountID = usd.id
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("普通账户") == true, "foreign endpoint rejects")
            invalid = draft
            invalid.transfer?.feeMinor = 100
            invalid.transfer?.feeAccountID = nil
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "fee without an account rejects")
            try expectUnchanged(before, store: store, at: url, "invalid foreign transfer drafts")
            draft.transfer?.feeMinor = 15
            draft.transfer?.feeAccountID = destination.id
            draft.transfer?.discountMinor = 7
            draft.transfer?.discountAccountID = cash.id
            let createError = store.createRecurringPlan(draft, now: now)
            try expect(createError == nil, createError ?? "create the foreign transfer")
            let created = try read(url)
            try expect(created.schemaVersion == 45 &&
                       created.entries == document.entries && created.recurringPlans?.first == legacyPlan,
                       "v45 appends only the foreign transfer and preserves the first plan")
            let backupFiles = try FileManager.default.contentsOfDirectory(atPath: root.path)
            try expect(try backupFiles.first(where: { $0.contains("before-recurring-v45") }).map { try Data(contentsOf: root.appendingPathComponent($0)) } == baselineBytes, "pre-v45 migration retains exact backup")
            var mislabeled = created
            mislabeled.schemaVersion = LedgerRecurringDomain.externalTransferSchemaVersion
            try expect(LedgerRecurringLedger.validationMessage(mislabeled)?.contains("45") == true, "v34 rejects the foreign transfer")
            let reopened = LedgerStore(fileURL: url, preferences: prefs)
            let plan = reopened.currentRecurringPlans.first { $0.id == draft.id }!
            try expect(plan.foreignAmount == draft.foreignAmount && plan.occurrences.isEmpty, "quote and nominal denomination survive restart")
            var executionRates = LedgerLocalPreferenceSnapshot.RecordValues()
            executionRates.customCurrencyRates = ["USD": "invalid"]
            prefs.set(try JSONEncoder().encode(executionRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            try expect(reopened.recurringExecutionRate(plan.foreignAmount!, bookID: bookID) == "7.20", "invalid cached quote falls back to stored plan rate")
            executionRates.customCurrencyRates = ["USD": "0.01"]
            prefs.set(try JSONEncoder().encode(executionRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let postTime = plan.nextDueAt!.addingTimeInterval(1)
            let token = plan.pendingOccurrenceID!
            let beforeTinyQuote = try snapshot(reopened, at: url)
            try expect(reopened.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: token, now: postTime,
                confirmedRate: "0.01")?.contains("折算后超出") == true,
                "reject a quote that rounds a nonzero fee or discount to zero")
            try expectUnchanged(beforeTinyQuote, store: reopened, at: url, "zero-rounded extras do not consume the occurrence")
            executionRates.customCurrencyRates = ["USD": "8.00"]
            prefs.set(try JSONEncoder().encode(executionRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let beforeForeignWriteFailure = try snapshot(reopened, at: url)
            let heldForeignLedger = root.appendingPathComponent("held-foreign-ledger.json")
            try FileManager.default.moveItem(at: url, to: heldForeignLedger)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            let failedForeignPost = reopened.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: token, now: postTime, confirmedRate: "8.00")
            try expect(failedForeignPost != nil && (try publishedState(reopened)) == beforeForeignWriteFailure.published,
                       "foreign posting write failure preserves published plan and financial state")
            try expect(try Data(contentsOf: heldForeignLedger) == beforeForeignWriteFailure.disk,
                       "foreign posting write failure preserves recoverable ledger bytes")
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: heldForeignLedger, to: url)
            try expectUnchanged(beforeForeignWriteFailure, store: reopened, at: url, "foreign write failure restored before retry")
            let postError = reopened.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: token, now: postTime, confirmedRate: "8.00")
            try expect(postError == nil, postError ?? "post the confirmed quote")
            let posted = try read(url)
            let entry = posted.entries.last!
            try expect(entry.kind == .transfer && entry.fromAccountID == cash.id && entry.toAccountID == destination.id &&
                       entry.currencyCode == "USD" && entry.originalAmountMinor == 250 &&
                       entry.exchangeRate == "8.00" && entry.amountMinor == 2_000 &&
                       entry.originalFeeMinor == 15 && entry.feeMinor == 120 &&
                       entry.originalDiscountMinor == 7 && entry.discountMinor == 56 &&
                       posted.entries == document.entries + [entry], "principal, fee and discount use the same execution quote")
            try expect(reopened.balanceMinor(for: cash.id) == sourceBefore - 2_000 + 56 &&
                       reopened.balanceMinor(for: destination.id) == targetBefore + 2_000 - 120, "RMB accounts use converted principal and extras")
            let stats = reopened.incomeExpenseStatistics(from: entry.accountingDate.addingTimeInterval(-1), to: entry.accountingDate.addingTimeInterval(1))
            try expect(stats.income == 56 && stats.expense == 120, "only converted extras enter income and expense")
            var amountSearch = LedgerSearchFilter()
            amountSearch.bookIDs = [bookID]
            amountSearch.query = "2.50"
            try expect(LedgerSearchEngine.filter(posted, using: amountSearch, asOf: postTime).map(\.id) == [entry.id],
                "search finds the recurring transfer by its original principal")
            for query in ["20.00", "0.15", "0.07"] {
                amountSearch.query = query
                try expect(!LedgerSearchEngine.filter(posted, using: amountSearch, asOf: postTime).contains { $0.id == entry.id },
                    "principal keyword does not match converted amounts or extras")
            }
            let savedBytes = try Data(contentsOf: url)
            let exported = root.appendingPathComponent("foreign-recurring-transfer.xlsx")
            try expect(reopened.exportExcel(to: exported) == nil, "export the current foreign posting")
            let reader = Process()
            reader.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            reader.arguments = ["-p", exported.path, "xl/worksheets/sheet1.xml"]
            let output = Pipe()
            reader.standardOutput = output
            try reader.run()
            let xml = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            reader.waitUntilExit()
            let row = posted.entries.count + 1
            try expect(reader.terminationStatus == 0 && xml.contains("原币手续费") && xml.contains("原币优惠") &&
                xml.contains("<c r=\"X\(row)\"><v>0.15</v></c>") && xml.contains("<c r=\"Y\(row)\"><v>0.07</v></c>") &&
                xml.contains("<c r=\"L\(row)\"><v>1.20</v></c>") && xml.contains("<c r=\"M\(row)\"><v>0.56</v></c>"),
                "workbook distinguishes raw currency extras from reference currency extras")
            let exportBytes = try Data(contentsOf: exported)
            let exportPreview = await reopened.previewCSVImport(data: exportBytes, fileName: exported.lastPathComponent)
            try expect(!exportPreview.canCommit && exportPreview.errors.contains { $0.contains("一张") } &&
                (try Data(contentsOf: url)) == savedBytes, "inspection workbook is refused by the single-sheet import with no writes")
            try expect(reopened.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: token, now: postTime, confirmedRate: "8.00") != nil &&
                       (try Data(contentsOf: url)) == savedBytes, "replaying the confirmed plan leaves the original write unchanged")
            let backup = root.appendingPathComponent("foreign-recurring-transfer-backup.json")
            let restored = root.appendingPathComponent("foreign-transfer-restore")
            try expect(reopened.exportBackup(to: backup) == nil, "foreign transfer backs up")
            try LedgerBackupRestore.restoreCopy(from: backup, to: restored)
            try expect(try read(restored.appendingPathComponent("ledger.json")) == posted, "restore retains currency, historical plans, and entry links")
            try expect(reopened.deleteRecurringPlan(plan.id) == nil, "deleting the plan retains the converted posting")
            let afterDelete = LedgerStore(fileURL: url, preferences: prefs)
            try expect(afterDelete.storageMessage == nil && afterDelete.entries.last?.originalFeeMinor == 15 &&
                       afterDelete.entries.last?.originalDiscountMinor == 7 &&
                       afterDelete.balanceMinor(for: destination.id) == targetBefore + 2_000 - 120,
                       "detached foreign transfer preserves original amounts and balance on reopen")
            print("PASS: \(assertions) recurring foreign-currency transfer checks")
            return
        }

        if CommandLine.arguments.contains("--external-transfer") {
            var document = sample
            document.schemaVersion = 45
            document.importHistory = []
            document.screenshotImportReceipts = []
            let other = LedgerAccount(name: "虚构转入", openingBalanceMinor: 20_000,
                bookID: bookID, kind: .cash, openingBalanceDate: .distantPast)
            document.accounts.append(other)
            let dual = LedgerRecurringPlanDraft(bookID: bookID, name: "历史双账户周期",
                kind: .transfer, accountID: nil, categoryID: nil, amountMinor: 120, startAt: due,
                totalOccurrences: 1, timeZoneIdentifier: "Etc/UTC",
                transfer: LedgerRecurringTransfer(fromAccountID: cash.id, toAccountID: other.id))
            let context = LedgerRecurringLedger.context(in: document, activeBookID: bookID)
            let olderPlan = try LedgerRecurringDomain.makePlan(from: dual, context: context, existingPlans: [], now: now)
            document.recurringPlans = [olderPlan]
            let url = root.appendingPathComponent("external-transfer.json")
            try write(document, at: url)
            let prefs = preferences("external-transfer", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let initialCash = store.balanceMinor(for: cash.id)
            let initialOther = store.balanceMinor(for: other.id)
            let baseline = try read(url)
            let initialBytes = try Data(contentsOf: url)
            func externalDraft(_ name: String, from: UUID?, to: UUID?) -> LedgerRecurringPlanDraft {
                LedgerRecurringPlanDraft(bookID: bookID, name: name, kind: .transfer,
                    accountID: nil, categoryID: nil, amountMinor: 120, startAt: due,
                    totalOccurrences: 1, timeZoneIdentifier: "Etc/UTC",
                    transfer: LedgerRecurringTransfer(fromAccountID: from, toAccountID: to))
            }
            let missing = externalDraft("两端均为空", from: nil, to: nil)
            try expect(store.createRecurringPlan(missing, now: now)?.contains("不能同时") == true &&
                       (try Data(contentsOf: url)) == initialBytes, "two external ends are rejected without writing")
            let outgoing = externalDraft("虚构转出", from: cash.id, to: nil)
            let incoming = externalDraft("虚构转入", from: nil, to: other.id)
            for draft in [outgoing, incoming] {
                let error = store.createRecurringPlan(draft, now: now)
                try expect(error == nil, error ?? "save one external endpoint")
            }
            let created = try read(url)
            try expect(created.schemaVersion == 45 &&
                       created.entries == baseline.entries && created.accounts == baseline.accounts &&
                       created.recurringPlans?.first == olderPlan, "v45 save only updates plans")
            var downgraded = created
            downgraded.schemaVersion = LedgerRecurringDomain.transferSchemaVersion
            try expect(LedgerRecurringLedger.validationMessage(downgraded)?.contains("45") == true, "v33 cannot claim to store external endpoints")
            let reopened = LedgerStore(fileURL: url, preferences: prefs)
            for draft in [outgoing, incoming] {
                let plan = reopened.currentRecurringPlans.first { $0.id == draft.id }!
                try expect(plan.transfer == draft.transfer && plan.occurrences.isEmpty, "one-sided selection survives restart")
                let error = reopened.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: plan.pendingOccurrenceID!,
                    now: plan.nextDueAt!.addingTimeInterval(60))
                try expect(error == nil, error ?? "post supported one-sided transfer")
            }
            let posted = try read(url)
            let out = posted.entries[posted.entries.count - 2]
            let incomingEntry = posted.entries.last!
            try expect(out.fromAccountID == cash.id && out.toAccountID == nil &&
                       incomingEntry.fromAccountID == nil && incomingEntry.toAccountID == other.id &&
                       posted.entries == baseline.entries + [out, incomingEntry],
                       "only the two correct one-sided transfer rows are appended")
            try expect(reopened.balanceMinor(for: cash.id) == initialCash - 120 &&
                       reopened.balanceMinor(for: other.id) == initialOther + 120, "only the local endpoint is debited or credited")
            let backup = root.appendingPathComponent("external-transfer-backup.json")
            let restored = root.appendingPathComponent("external-transfer-restore")
            try expect(reopened.exportBackup(to: backup) == nil, "back up the external-endpoint plans")
            try LedgerBackupRestore.restoreCopy(from: backup, to: restored)
            try expect(try read(restored.appendingPathComponent("ledger.json")) == posted,
                       "backup and restore retain the exact historical and external transfer data")
            print("PASS: \(assertions) recurring external-endpoint transfer checks")
            return
        }

        if CommandLine.arguments.contains("--receipt-isolation") {
            var document = sample
            document.schemaVersion = 45
            document.importHistory = []
            let receipt = LedgerScreenshotImportReceipt(
                imageHash: String(repeating: "1", count: 64),
                recognitionHash: String(repeating: "2", count: 64),
                bookID: bookID, rowCount: 2, confirmedRows: [0]
            )
            document.screenshotImportReceipts = [receipt]
            let url = root.appendingPathComponent("recurring-receipts.json")
            try write(document, at: url)
            let prefs = preferences("recurring-receipts", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let draft = recurringDraft(document, bookID: bookID, accountID: cash.id, startAt: due)
            let original = try read(url)
            let bytes = try Data(contentsOf: url)
            let persistence = LedgerPersistence(fileURL: url)
            _ = try persistence.loadOrSeed()
            let context = LedgerRecurringLedger.context(in: original, activeBookID: bookID)
            let plan = try LedgerRecurringDomain.makePlan(from: draft, context: context, existingPlans: [], now: now)
            var tampered = original
            tampered.recurringPlans = [plan]
            tampered.screenshotImportReceipts?[0].confirmedRows = [0, 1]
            // The receipt's generic write gate permits incremental row confirmations.
            // A recurring operation must preserve those receipts exactly.
            try LedgerScreenshotImportReceipt.validateTransition(from: original, to: tampered)
            do {
                try persistence.save(tampered, recurringAction: .create(plan.id))
                try expect(false, "recurring save must reject a forged screenshot confirmation")
            } catch {
                try expect(error.localizedDescription.contains("新建周期操作"), "the recurring gate rejects changing a screenshot receipt")
            }
            try expect(try Data(contentsOf: url) == bytes, "rejected combined write preserves the original bytes")
            let error = store.createRecurringPlan(draft, now: now)
            try expect(error == nil, error ?? "ordinary plan saves with the historical receipt")
            let created = try read(url)
            try expect(created.screenshotImportReceipts == [receipt] && created.entries == original.entries,
                       "creating a plan preserves the import proof and original rows")
            let selected = store.currentRecurringPlans.first { $0.id == plan.id }!
            try expect(store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: selected.pendingOccurrenceID!,
                now: selected.nextDueAt!.addingTimeInterval(1)) == nil, "the plan posts a legitimate recurring row")
            let saved = try read(url)
            try expect(saved.screenshotImportReceipts == [receipt] && saved.entries.dropLast().elementsEqual(original.entries),
                       "posting preserves the exact previous receipt and ledger history")
            let reopened = LedgerStore(fileURL: url, preferences: prefs)
            try expect(reopened.currentRecurringPlans.first?.occurrences.count == 1 &&
                       (try read(url)).screenshotImportReceipts == [receipt],
                       "reopen retains the one remaining screenshot row and one posted occurrence")
            print("PASS: \(assertions) recurring screenshot receipt isolation checks")
            return
        }

        if CommandLine.arguments.contains("--transfer") {
            var document = sample
            document.schemaVersion = 45
            document.importHistory = []
            document.screenshotImportReceipts = []
            let destination = LedgerAccount(name: "虚构转入 B", openingBalanceMinor: 50_300,
                bookID: bookID, kind: .cash, openingBalanceDate: .distantPast)
            let extras = LedgerAccount(name: "虚构第三账户", openingBalanceMinor: 12_000,
                bookID: bookID, kind: .bank, openingBalanceDate: .distantPast)
            let otherCash = LedgerAccount(name: "虚构乙账账户", openingBalanceMinor: 19_000,
                bookID: secondBookID, kind: .cash, openingBalanceDate: .distantPast)
            document.accounts += [destination, extras, otherCash]
            let legacy = recurringDraft(document, bookID: bookID, accountID: cash.id, startAt: due, name: "旧版虚构周期")
            let legacyPlan = try LedgerRecurringDomain.makePlan(from: legacy,
                context: LedgerRecurringLedger.context(in: document, activeBookID: bookID), existingPlans: [], now: now)
            document.recurringPlans = [legacyPlan]
            let url = root.appendingPathComponent("transfer-ledger.json")
            try write(document, at: url)
            let baseline = try read(url)
            let prefs = preferences("transfer", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let sourceBefore = store.balanceMinor(for: cash.id)
            let before = try snapshot(store, at: url)
            var transfer = LedgerRecurringTransfer(fromAccountID: cash.id, toAccountID: destination.id,
                feeMinor: 15, feeAccountID: destination.id, discountMinor: 7, discountAccountID: cash.id)
            var draft = LedgerRecurringPlanDraft(bookID: bookID, name: "虚构周期转账", kind: .transfer,
                accountID: nil, categoryID: nil, amountMinor: 340, note: "隔离转账样本",
                startAt: due, totalOccurrences: 2, timeZoneIdentifier: "Etc/UTC", transfer: transfer)

            var invalid = draft
            invalid.transfer?.toAccountID = cash.id
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("不能相同") == true, "same account rejects")
            invalid = draft
            invalid.transfer?.feeAccountID = otherCash.id
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("关联账本") == true, "other-ledger fee account rejects")
            invalid.transfer?.feeAccountID = card.id
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("普通账户") == true, "unsupported credit fee account rejects")
            invalid.transfer?.feeAccountID = nil
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("归属") == true, "fee needs an account")
            invalid = draft
            invalid.transfer?.discountMinor = 341
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("优惠大于") == true, "oversized discount rejects")
            invalid = draft
            invalid.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 50, exchangeRate: "6.80")
            invalid.transfer?.discountMinor = 51
            try expect(store.createRecurringPlan(invalid, now: now)?.contains("优惠大于") == true, "discount cannot exceed the original foreign principal")
            invalid = draft
            invalid.accountID = cash.id
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "ordinary and transfer account fields cannot mix")
            try expectUnchanged(before, store: store, at: url, "invalid transfer saves")

            let createdError = store.createRecurringPlan(draft, now: now)
            try expect(createdError == nil, createdError ?? "create transfer")
            let created = try read(url)
            var expectedCreate = baseline
            expectedCreate.schemaVersion = 45
            expectedCreate.recurringPlans = created.recurringPlans
            try expect(created == expectedCreate && created.recurringPlans?.first == legacyPlan &&
                       created.recurringPlans?.last?.transfer == transfer, "v45 saves only the new plan")
            var mislabeled = created
            mislabeled.schemaVersion = LedgerRecurringDomain.foreignAmountSchemaVersion
            try expect(LedgerRecurringLedger.validationMessage(mislabeled)?.contains("45") == true, "v32 forbids transfer plan data")
            let reopened = LedgerStore(fileURL: url, preferences: prefs)
            let initialPlan = reopened.currentRecurringPlans.last!
            try expect(initialPlan.transfer == transfer && initialPlan.occurrences.isEmpty &&
                       reopened.balanceMinor(for: cash.id) == sourceBefore, "reopen retains transfer draft and original balances")
            let createdBytes = try Data(contentsOf: url)
            try expect(reopened.deleteAccountSafely(destination.id) != nil &&
                       (try Data(contentsOf: url)) == createdBytes, "unused destination cannot be deleted while referenced")

            transfer.feeAccountID = extras.id
            draft.transfer = transfer
            let editError = reopened.updateRecurringPlan(draft, now: now.addingTimeInterval(1))
            try expect(editError == nil, editError ?? "change only fee account")
            let edited = reopened.currentRecurringPlans.last!
            try expect(edited.transfer == transfer && edited.semanticRevision == 1 && edited.pendingOccurrenceID == initialPlan.pendingOccurrenceID,
                       "changing fee account invalidates an already displayed confirmation")
            let editedBytes = try Data(contentsOf: url)
            try expect(reopened.deleteAccountSafely(extras.id) != nil &&
                       (try Data(contentsOf: url)) == editedBytes, "third account cannot be deleted while referenced")
            let token = edited.pendingOccurrenceID!
            let postTime = edited.nextDueAt!.addingTimeInterval(60)
            try expect(reopened.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, capturedRevision: edited.semanticRevision, now: now) != nil &&
                       reopened.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: initialPlan.pendingOccurrenceID!, now: postTime) != nil &&
                       (try Data(contentsOf: url)) == editedBytes, "early and stale confirmations both leave disk unchanged")
            reopened.selectBook(secondBookID)
            try expect(reopened.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, capturedRevision: edited.semanticRevision, now: postTime) != nil &&
                       reopened.balanceMinor(for: otherCash.id) == 19_000 &&
                       (try Data(contentsOf: url)) == editedBytes, "other ledger cannot execute the plan")
            reopened.selectBook(bookID)
            let postError = reopened.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, capturedRevision: edited.semanticRevision, now: postTime)
            try expect(postError == nil, postError ?? "post the due transfer once")
            let posted = try read(url)
            let entry = posted.entries.last!
            try expect(posted.entries == baseline.entries + [entry] && entry.recurringOccurrenceID == token &&
                       entry.bookID == bookID && entry.kind == .transfer && entry.amountMinor == 340 &&
                       entry.fromAccountID == cash.id && entry.toAccountID == destination.id &&
                       entry.feeMinor == 15 && entry.feeAccountID == extras.id &&
                       entry.discountMinor == 7 && entry.discountAccountID == cash.id &&
                       entry.accountID == nil && entry.categoryID == nil,
                       "one transfer with correct references is appended to untouched history")
            try expect(reopened.balanceMinor(for: cash.id) == sourceBefore - 333 &&
                       reopened.balanceMinor(for: destination.id) == 50_640 &&
                       reopened.balanceMinor(for: extras.id) == 11_985, "principal, fee and discount reach the precise accounts")
            let report = reopened.incomeExpenseStatistics(from: entry.accountingDate.addingTimeInterval(-1), to: entry.accountingDate.addingTimeInterval(1))
            try expect(report.income == 7 && report.expense == 15, "only fee and discount enter income and expense totals")
            let postedBytes = try Data(contentsOf: url)
            let restarted = LedgerStore(fileURL: url, preferences: prefs)
            try expect(restarted.currentRecurringPlans.last?.occurrences.count == 1 && restarted.balanceMinor(for: extras.id) == 11_985 &&
                       restarted.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, capturedRevision: edited.semanticRevision, now: postTime) != nil &&
                       (try Data(contentsOf: url)) == postedBytes, "restart preserves and cannot replay the confirmed occurrence")
            var tampered = posted
            tampered.entries[tampered.entries.count - 1].feeAccountID = destination.id
            try expect(LedgerRecurringLedger.validationMessage(tampered) != nil, "tampered fee ownership is detected")
            let backup = root.appendingPathComponent("recurring-transfer-backup.json")
            let restoreTarget = root.appendingPathComponent("recurring-transfer-copy")
            try expect(restarted.exportBackup(to: backup) == nil, "transfer plan exports in a portable backup")
            try LedgerBackupRestore.restoreCopy(from: backup, to: restoreTarget)
            try expect(try read(restoreTarget.appendingPathComponent("ledger.json")) == posted, "restoring retains the entire transfer, ledger and plan")
            try expect(restarted.deleteRecurringPlan(draft.id) == nil, "delete the executed plan without removing the transfer")
            let detached = try read(url)
            var expectedEntry = entry
            expectedEntry.recurringPlanID = nil
            expectedEntry.recurringOccurrenceID = nil
            expectedEntry.recurringDayKey = nil
            try expect(detached.recurringPlans == [legacyPlan] && detached.entries == baseline.entries + [expectedEntry],
                       "plan deletion detaches only its occurrence and preserves amount and routing")
            print("PASS: \(assertions) targeted recurring transfer checks")
            return
        }

        if CommandLine.arguments.contains("--exact-recurring-writes") {
            var document = sample
            document.schemaVersion = 26
            let targetCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 4_190,
                bookID: secondBookID, kind: .cash, openingBalanceDate: .distantPast)
            document.accounts.insert(targetCash, at: 1)
            let salary = document.categories.first { $0.bookID == secondBookID && $0.name == "工资" }!
            let historicalDate = document.entries[0].date
            document.entries[0].isReimbursable = true
            document.entries[0].reimbursementStatus = .pending
            let oldExpense = document.entries[0]
            let refund = LedgerEntry(date: historicalDate.addingTimeInterval(60), kind: .refund,
                amountMinor: oldExpense.amountMinor, accountID: cash.id, sourceExpenseID: oldExpense.id,
                category: "退款", note: "虚构旧款全退", bookID: bookID,
                createdAt: historicalDate, updatedAt: historicalDate)
            let peer = LedgerEntry(id: document.entries[2].id, date: historicalDate, kind: .income,
                amountMinor: 151, accountID: targetCash.id, category: salary.name, note: "虚构乙账同号",
                bookID: secondBookID, categoryID: salary.id, createdAt: historicalDate, updatedAt: historicalDate)
            document.entries.insert(peer, at: 1)
            document.entries.insert(refund, at: 3)
            let url = root.appendingPathComponent("exact-period-writes.json")
            try write(document, at: url)
            let baseline = try read(url)
            let originalBytes = try Data(contentsOf: url)
            let prefs = preferences("exact-period-writes", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            try expect(store.entries.first { $0.id == oldExpense.id }?.reimbursementStatus == .refunded &&
                       baseline.entries.first?.reimbursementStatus == .pending, "the loaded historical refund has a derived view state")
            let sourceBalance = store.balanceMinor(for: cash.id)
            var draft = LedgerRecurringPlanDraft(bookID: secondBookID, name: "虚构乙账周期收入", kind: .income,
                accountID: targetCash.id, categoryID: salary.id, amountMinor: 2_025,
                startAt: due, totalOccurrences: 2, timeZoneIdentifier: "Etc/UTC")
            draft.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 250, exchangeRate: "8.10")

            func financialSnapshot(_ value: LedgerDocument, entries: [LedgerEntry]) -> LedgerDocument {
                var expected = baseline
                expected.entries = entries
                expected.schemaVersion = value.schemaVersion
                expected.recurringPlans = value.recurringPlans
                expected.screenshotImportReceipts = value.screenshotImportReceipts
                expected.importHistory = value.importHistory
                return expected
            }
            let createError = store.createRecurringPlan(draft, now: now, originatingBookID: bookID)
            try expect(createError == nil, createError ?? "source book creates the selected destination plan")
            let created = try read(url)
            try expect(created == financialSnapshot(created, entries: baseline.entries),
                       "creation preserves interleaved balances, objects and exact stored history")
            try expect(store.activeBookID == bookID && store.currentRecurringPlans.isEmpty &&
                       created.recurringPlans?.first?.bookID == secondBookID &&
                       store.balanceMinor(for: cash.id) == sourceBalance, "creation keeps the source book and cash untouched")
            let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            let backup = files.first { $0.lastPathComponent.contains("before-recurring-v45") }
            try expect(try backup.map { try Data(contentsOf: $0) } == originalBytes,
                       "the first FX plan upgrades with an exact legacy backup")

            var badOrder = created
            badOrder.entries.swapAt(0, 1)
            try expect((try? LedgerRecurringLedger.validateTransition(from: baseline, to: badOrder, action: .create(draft.id))) == nil,
                       "the persistence guard rejects interleaved historical entry reordering")
            badOrder = created
            badOrder.accounts.swapAt(0, 1)
            try expect((try? LedgerRecurringLedger.validateTransition(from: baseline, to: badOrder, action: .create(draft.id))) == nil,
                       "the persistence guard rejects unrelated account reordering")

            store.selectBook(secondBookID)
            let initialTargetBalance = store.balanceMinor(for: targetCash.id)
            draft.note = "虚构编辑后收入"
            let editTime = now.addingTimeInterval(60)
            let updateError = store.updateRecurringPlan(draft, now: editTime)
            try expect(updateError == nil, updateError ?? "update the unexecuted destination plan")
            let edited = try read(url)
            try expect(edited == financialSnapshot(edited, entries: baseline.entries),
                       "editing only changes the destination plan")
            try expect(store.setRecurringPlanPaused(draft.id, paused: true, now: editTime.addingTimeInterval(1)) == nil,
                       "pause the selected plan")
            let paused = try read(url)
            try expect(paused == financialSnapshot(paused, entries: baseline.entries),
                       "pausing preserves every other field and order")
            try expect(store.setRecurringPlanPaused(draft.id, paused: false, now: editTime.addingTimeInterval(2)) == nil,
                       "resume the selected plan")
            let resumed = try read(url)
            try expect(resumed == financialSnapshot(resumed, entries: baseline.entries),
                       "resuming preserves every other field and order")
            let ready = store.currentRecurringPlans.first { $0.id == draft.id }!
            let dueTime = ready.nextDueAt!.addingTimeInterval(60)
            let occurrence = ready.pendingOccurrenceID!
            let postError = store.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: occurrence, capturedRevision: ready.semanticRevision, now: dueTime, confirmedRate: "8.10")
            try expect(postError == nil, postError ?? "post the current destination occurrence")
            let posted = try read(url)
            let added = posted.entries.last!
            try expect(posted == financialSnapshot(posted, entries: baseline.entries + [added]) &&
                       added.bookID == secondBookID && added.originalAmountMinor == 250 &&
                       added.amountMinor == 2_025 && added.exchangeRate == "8.10" &&
                       added.recurringPlanID == draft.id && added.recurringOccurrenceID == occurrence,
                       "posting is one exact append with the target book and rate")
            try expect(store.balanceMinor(for: targetCash.id) == initialTargetBalance + 2_025, "only target cash receives the income")
            let postedBytes = try Data(contentsOf: url)
            try expect(store.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: occurrence, capturedRevision: ready.semanticRevision, now: dueTime, confirmedRate: "8.10") != nil &&
                       (try Data(contentsOf: url)) == postedBytes, "duplicate confirmation is rejected without writing")

            let deleteError = store.deleteRecurringPlan(draft.id)
            try expect(deleteError == nil, deleteError ?? "delete the selected plan while keeping the posted income")
            let removed = try read(url)
            var detached = added
            detached.recurringPlanID = nil
            detached.recurringOccurrenceID = nil
            detached.recurringDayKey = nil
            try expect(removed == financialSnapshot(removed, entries: baseline.entries + [detached]) &&
                       removed.recurringPlans?.isEmpty == true, "deletion detaches only recurring markers and preserves order")
            let reopened = LedgerStore(fileURL: url, preferences: prefs)
            try expect(reopened.balanceMinor(for: targetCash.id) == initialTargetBalance + 2_025 &&
                       reopened.entries.contains(peer) && reopened.currentRecurringPlans.isEmpty,
                       "reopening the target book retains the same-ID peer and detached income")
            reopened.selectBook(bookID)
            try expect(reopened.balanceMinor(for: cash.id) == sourceBalance &&
                       (try read(url)).entries.first?.reimbursementStatus == .pending,
                       "reopening the source book keeps its balance and historical original reimbursement state")
            print("PASS: \(assertions) targeted recurring write scope checks")
            return
        }

        if CommandLine.arguments.contains("--linked-book-rates") {
            var document = sample
            document.schemaVersion = 26
            let targetCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 12_000,
                bookID: secondBookID, kind: .cash, openingBalanceDate: .distantPast)
            document.accounts.append(targetCash)
            func historicalQuote(_ code: String, rate: String, minor: Int64, account: LedgerAccount,
                                 date: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> LedgerEntry {
                let category = document.categories.first { $0.bookID == account.bookID && $0.name == "服饰" && $0.kind == .expense }!
                var entry = LedgerEntry(date: date, kind: .expense, amountMinor: minor,
                    accountID: account.id, category: category.name, note: "虚构历史汇率",
                    bookID: account.bookID, categoryID: category.id, createdAt: date, updatedAt: date)
                entry.currencyCode = code
                entry.originalAmountMinor = 100
                entry.exchangeRate = rate
                return entry
            }
            document.entries += [
                historicalQuote("USD", rate: "7.20", minor: 720, account: cash),
                historicalQuote("GBP", rate: "9.10", minor: 910, account: cash),
                historicalQuote("USD", rate: "8.10", minor: 810, account: targetCash),
                historicalQuote("USD", rate: "9.90", minor: 990, account: targetCash,
                    date: Date(timeIntervalSince1970: 1_950_000_000))
            ]
            let url = root.appendingPathComponent("linked-book-rates.json")
            try write(document, at: url)
            let prefs = preferences("linked-book-rates", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let before = try snapshot(store, at: url)
            try expect(store.cachedCurrencyRate("USD") == "7.20", "ordinary draft still uses the active book")
            try expect(store.cachedCurrencyRate("USD", in: secondBookID) == "8.10", "new linked draft uses the target's nonfuture quote")
            try expect(store.cachedCurrencyRate("GBP", in: secondBookID).isEmpty, "no target quote stays blank")
            try expect(store.cachedCurrencyRate("USD", in: UUID()).isEmpty, "unknown destination cannot inherit a reference")
            try expectUnchanged(before, store: store, at: url, "linked quote lookup")

            let newRate = store.cachedCurrencyRate("USD", in: secondBookID)
            var draft = recurringDraft(document, bookID: secondBookID, accountID: targetCash.id,
                startAt: due, name: "虚构乙美元周期", amount: 1_620)
            draft.foreignAmount = .init(currencyCode: "USD", originalMinor: 200, exchangeRate: newRate)
            try expect(store.createRecurringPlan(draft, now: now, originatingBookID: bookID) == nil, "save linked plan with target quote")
            let saved = try read(url)
            let savedEntries = saved.entries.sorted { $0.id.uuidString < $1.id.uuidString }
            let originalByID = document.entries.sorted { $0.id.uuidString < $1.id.uuidString }
            try expect(store.activeBookID == bookID && savedEntries == originalByID &&
                saved.recurringPlans?.first?.foreignAmount?.exchangeRate == "8.10", "save retains source book and does not post")

            var manual = LedgerLocalPreferenceSnapshot.RecordValues()
            manual.customCurrencyRates = ["USD": "8.50"]
            let encoded = try JSONEncoder().encode(manual)
            prefs.set(encoded, forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            try expect(store.cachedCurrencyRate("USD", in: secondBookID) == "8.50" &&
                store.cachedCurrencyRate("USD") == "8.50", "explicit shared setting overrides both book references")

            store.selectBook(secondBookID)
            let plan = store.currentRecurringPlans.first!
            let executionTime = plan.nextDueAt!.addingTimeInterval(60)
            let balance = store.balanceMinor(for: targetCash.id)
            let beforeExecution = try snapshot(store, at: url)
            try expect(store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: plan.pendingOccurrenceID!,
                now: executionTime, confirmedRate: "8.10")?.contains("汇率已变化") == true,
                "a stale confirmation must be reviewed again")
            try expectUnchanged(beforeExecution, store: store, at: url, "stale quote confirmation")
            try expect(store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: plan.pendingOccurrenceID!,
                now: executionTime, confirmedRate: "8.50") == nil, "post the explicitly confirmed rate in the destination")
            let posted = try read(url)
            let new = posted.entries.first { $0.recurringPlanID == plan.id }
            try expect(new?.bookID == secondBookID && new?.exchangeRate == "8.50" &&
                new?.originalAmountMinor == 200 && new?.amountMinor == 1_700 &&
                store.balanceMinor(for: targetCash.id) == balance - 1_700, "execution uses the current custom quote")
            try expect(posted.entries.filter { $0.bookID == bookID } == saved.entries.filter { $0.bookID == bookID },
                "source book entries stay untouched")
            try expect(posted.recurringPlans?.first?.foreignAmount?.exchangeRate == "8.10" &&
                posted.recurringPlans?.first?.occurrences.first?.executionExchangeRate == "8.50",
                "execution snapshot does not modify the plan quote")
            manual.customCurrencyRates = ["USD": "9.10"]
            prefs.set(try JSONEncoder().encode(manual), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let reopened = LedgerStore(fileURL: url, preferences: prefs)
            try expect(reopened.storageMessage == nil && reopened.balanceMinor(for: targetCash.id) == balance - 1_700 &&
                reopened.entries.first { $0.recurringPlanID == plan.id }?.exchangeRate == "8.50",
                "a later quote does not change validation or posted balances on reopen")
            let secondDue = reopened.currentRecurringPlans.first!.nextDueAt!.addingTimeInterval(60)
            try expect(reopened.setAutomaticRecurringExecution(true, bookID: secondBookID) == nil,
                "enable execution on the isolated target book")
            try expect(reopened.runDueRecurringPlans(now: secondDue) == 1,
                "automatic execution posts the second occurrence with the current quote")
            let twoPeriods = try read(url)
            let rows = twoPeriods.entries.filter { $0.recurringPlanID == plan.id }
            try expect(rows.count == 2 && rows.first == new && rows.last?.exchangeRate == "9.10" &&
                rows.last?.amountMinor == 1_820 && reopened.balanceMinor(for: targetCash.id) == balance - 3_520,
                "two quotes are applied independently and the first posting is untouched")
            try expect(twoPeriods.recurringPlans?.first?.occurrences.compactMap(\.executionExchangeRate) == ["8.50", "9.10"] &&
                reopened.runDueRecurringPlans(now: secondDue) == 0, "both snapshots are retained and finished plans never replay")
            var alteredHistory = twoPeriods
            alteredHistory.recurringPlans?[0].occurrences[0].executionExchangeRate = "9.10"
            try expect(LedgerRecurringLedger.validationMessage(alteredHistory) != nil,
                "changing only the first occurrence quote invalidates its historical posting")
            alteredHistory = twoPeriods
            alteredHistory.recurringPlans?[0].occurrences[0].executionExchangeRate = nil
            try expect(LedgerRecurringLedger.validationMessage(alteredHistory) != nil,
                "removing a changed execution quote cannot silently reprice an existing posting")
            let backup = root.appendingPathComponent("two-execution-quotes.json")
            let restore = root.appendingPathComponent("two-execution-quotes-restored")
            try expect(reopened.exportBackup(to: backup) == nil, "export quoted occurrence history")
            try LedgerBackupRestore.restoreCopy(from: backup, to: restore)
            try expect(try read(restore.appendingPathComponent("ledger.json")) == twoPeriods,
                "restore preserves both snapshots and their independent postings")
            print("PASS: \(assertions) isolated recurring target rate checks")
            return
        }

        if CommandLine.arguments.contains("--currency") {
            var document = sample
            document.schemaVersion = 26
            var usd = LedgerAccount(name: "虚构美元现金", openingBalanceMinor: 1_000, bookID: bookID,
                kind: .cash, currencyCode: "USD", openingBalanceDate: .distantPast)
            usd.openingCurrencyCode = "USD"
            usd.assetValuationRate = "7.50"
            let hkdWithoutRate = LedgerAccount(name: "虚构无估值港币账户", openingBalanceMinor: 0,
                bookID: bookID, kind: .cash, currencyCode: "HKD")
            document.accounts += [usd, hkdWithoutRate]
            let url = root.appendingPathComponent("recurring-currency.json")
            try write(document, at: url)
            let prefs = preferences("recurring-currency", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let cashBefore = store.balanceMinor(for: cash.id)
            let preUpgrade = try Data(contentsOf: url)
            let legacy = recurringDraft(document, bookID: bookID, accountID: cash.id, startAt: due.addingTimeInterval(7 * 86_400))
            try expect(store.createRecurringPlan(legacy, now: now) == nil, "legacy CNY expense still saves without a foreign payload")
            let legacyPlan = store.currentRecurringPlans.first!
            let before = try snapshot(store, at: url)
            var expense = recurringDraft(document, bookID: bookID, accountID: usd.id, startAt: due, name: "虚构美元订阅", amount: 5220)
            expense.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 725, exchangeRate: "7.20")
            try expect(store.recurringSelectableAccounts(in: bookID, currencyCode: expense.foreignAmount?.currencyCode).map(\.id).contains(usd.id) &&
                       !store.recurringSelectableAccounts(in: bookID, currencyCode: expense.foreignAmount?.currencyCode).map(\.id).contains(hkdWithoutRate.id) &&
                       store.recurringAccountBalance(for: usd.id, in: bookID, currencyCode: expense.foreignAmount?.currencyCode) == 1_000,
                       "selector scopes native balances and excludes accounts of other currencies")
            var invalid = expense
            invalid.amountMinor = 5_219
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "reject inconsistent base conversion")
            invalid = expense
            invalid.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 725, exchangeRate: "")
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "reject missing rate")
            invalid = expense
            invalid.isReimbursable = true
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "reject foreign-account reimbursement")
            invalid = expense
            invalid.accountID = hkdWithoutRate.id
            invalid.amountMinor = 90
            invalid.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "HKD", originalMinor: 100, exchangeRate: "0.9")
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "reject the unvalued account before execution")
            try expectUnchanged(before, store: store, at: url, "invalid recurring conversion")
            let createError = store.createRecurringPlan(expense, now: now)
            try expect(createError == nil, createError ?? "valid foreign plan saves")
            let upgraded = try read(url)
            try expect(upgraded.schemaVersion == 45 &&
                       upgraded.screenshotImportReceipts == [] && upgraded.recurringPlans?.contains(legacyPlan) == true,
                       "v26 upgrades with required metadata while preserving the old plan")
            let upgradeBackups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("recurring-currency.before-recurring-v45-") }
            let backupBytes = try upgradeBackups.first.map { try Data(contentsOf: $0) }
            try expect(upgradeBackups.count == 1 && backupBytes == preUpgrade, "upgrade backup matches original bytes")
            try expect(store.entries.count == originalEntries.count && store.balanceMinor(for: usd.id) == 1_000, "creation does not post")
            let oldToken = store.currentRecurringPlans.first { $0.id == expense.id }!.pendingOccurrenceID!
            expense.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 700, exchangeRate: "7.4571428571")
            try expect(store.updateRecurringPlan(expense, now: now.addingTimeInterval(1)) == nil, "edit valid native values without changing the base amount")
            let edited = store.currentRecurringPlans.first { $0.id == expense.id }!
            try expect(edited.amountMinor == 5_220 && edited.semanticRevision == 1 && edited.pendingOccurrenceID == oldToken && edited.foreignAmount == expense.foreignAmount,
                       "changing the foreign snapshot invalidates the old confirmation")

            let salary = document.categories.first { $0.bookID == bookID && $0.kind == .income && $0.parentID == nil }!
            let example = LedgerRecurringForeignAmount(currencyCode: "GBP", originalMinor: 250, exchangeRate: "9.10")
            let income = LedgerRecurringPlanDraft(bookID: bookID, name: "虚构英镑收入周期", kind: .income,
                accountID: cash.id, categoryID: salary.id, amountMinor: 2_275, startAt: due,
                totalOccurrences: 1, timeZoneIdentifier: "Etc/UTC", foreignAmount: example)
            try expect(store.createRecurringPlan(income, now: now) == nil, "foreign receipt can use CNY account")
            var executionRates = LedgerLocalPreferenceSnapshot.RecordValues()
            executionRates.customCurrencyRates = ["USD": "7.60", "GBP": "9.10"]
            prefs.set(try JSONEncoder().encode(executionRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let postTime = edited.nextDueAt!.addingTimeInterval(60)
            try expect(store.postRecurringOccurrence(planID: expense.id, capturedOccurrenceID: oldToken, now: postTime) != nil,
                       "old foreign confirmation does not post")
            try expect(store.postRecurringOccurrence(planID: expense.id, capturedOccurrenceID: edited.pendingOccurrenceID!, capturedRevision: edited.semanticRevision, now: postTime, confirmedRate: "7.60") == nil,
                       "post native foreign expense")
            let incomePlan = store.currentRecurringPlans.first { $0.id == income.id }!
            try expect(store.postRecurringOccurrence(planID: income.id, capturedOccurrenceID: incomePlan.pendingOccurrenceID!, now: postTime, confirmedRate: "9.10") == nil,
                       "post foreign receipt to CNY account")
            let rows = Dictionary(uniqueKeysWithValues: store.entries.compactMap { entry in
                entry.recurringPlanID.map { ($0, entry) }
            })
            let debit = rows[expense.id]!, credit = rows[income.id]!
            try expect(debit.currencyCode == "USD" && debit.amountMinor == 5_320 &&
                       debit.originalAmountMinor == 700 && debit.exchangeRate == "7.60" &&
                       store.balanceMinor(for: usd.id) == 300, "USD account debits 700 native cents while the base expense uses the execution quote")
            try expect(credit.currencyCode == "GBP" && credit.amountMinor == 2_275 &&
                       credit.originalAmountMinor == 250 && credit.exchangeRate == "9.10" &&
                       store.balanceMinor(for: cash.id) == cashBefore + 2_275, "CNY account credits the exact converted amount")
            let report = store.incomeExpenseStatistics(from: debit.accountingDate.addingTimeInterval(-1), to: debit.accountingDate.addingTimeInterval(1))
            try expect(report.income == 2_275 && report.expense == 5_320, "statistics use the correct book amounts")
            let final = try read(url)
            var altered = final
            let index = altered.entries.firstIndex { $0.id == debit.id }!
            altered.entries[index].exchangeRate = "7.50"
            try expect(LedgerRecurringLedger.validationMessage(altered) != nil, "reject corrupted generated entry rate")
            let reopened = LedgerStore(fileURL: url, preferences: prefs)
            try expect(reopened.balanceMinor(for: usd.id) == 300 && reopened.entries.count == originalEntries.count + 2,
                       "reopen preserves both foreign occurrences and their effect")
            let backup = root.appendingPathComponent("foreign-complete-backup.json")
            try expect(reopened.exportBackup(to: backup) == nil, "export supported foreign plans")
            let destination = root.appendingPathComponent("foreign-restored")
            try LedgerBackupRestore.restoreCopy(from: backup, to: destination)
            try expect(try read(destination.appendingPathComponent("ledger.json")) == final, "restore preserves snapshots and original receipts")
            print("PASS: \(assertions) isolated recurring currency checks")
            return
        }

        if CommandLine.arguments.contains("--linked-book") {
            var document = sample
            document.schemaVersion = 26
            let otherCash = LedgerAccount(name: "另一虚构现金", openingBalanceMinor: 1_200,
                bookID: secondBookID, kind: .cash, openingBalanceDate: .distantPast)
            var hidden = LedgerAccount(name: "隐藏虚构钱包", openingBalanceMinor: 0, bookID: secondBookID, kind: .cash)
            hidden.isHidden = true
            document.accounts += [otherCash, hidden]
            let ownTag = LedgerTag(bookID: bookID, name: "原本标签")
            let targetTag = LedgerTag(bookID: secondBookID, name: "目标标签")
            document.tags = [ownTag, targetTag]
            let url = root.appendingPathComponent("linked-books.json")
            try write(document, at: url)
            let prefs = preferences("linked-books", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let stale = LedgerStore(fileURL: url, preferences: prefs)
            let before = try snapshot(store, at: url)
            let sourceBalance = store.balanceMinor(for: cash.id)
            try expect(store.recurringSelectableAccounts(in: secondBookID).map(\.id) == [otherCash.id] &&
                       store.recurringAccountBalance(for: otherCash.id, in: secondBookID) == 1_200 &&
                       store.recurringAccountBalance(for: cash.id, in: secondBookID) == nil,
                       "target account selector reads correct balance without exposing old or hidden accounts")
            try expect(store.tags(in: secondBookID).map(\.id) == [targetTag.id], "target scope lists its own private tag")
            try expectUnchanged(before, store: store, at: url, "looking up alternative books")
            var targetDraft = recurringDraft(document, bookID: secondBookID, accountID: otherCash.id, startAt: due)
            targetDraft.tagIDs = [targetTag.id]
            var bad = targetDraft
            bad.tagIDs = [ownTag.id]
            try expect(store.createRecurringPlan(bad, now: now, originatingBookID: bookID) != nil,
                       "reject a private origin tag in target book")
            bad = targetDraft
            bad.accountID = cash.id
            try expect(store.createRecurringPlan(bad, now: now, originatingBookID: bookID) != nil,
                       "reject the original private account after changing target")
            try expect(store.createRecurringPlan(targetDraft, now: now) != nil, "legacy call cannot accidentally write another book")
            try expectUnchanged(before, store: store, at: url, "rejected scopes")
            let targetCreateError = store.createRecurringPlan(targetDraft, now: now, originatingBookID: bookID)
            try expect(targetCreateError == nil, targetCreateError ?? "explicit target plan saves")
            try expect(store.activeBookID == bookID && store.currentRecurringPlans.isEmpty &&
                       store.entries.count == originalEntries.count && store.balanceMinor(for: cash.id) == sourceBalance,
                       "save does not switch the visible book or post an entry")
            let saved = try read(url)
            try expect(saved.recurringPlans?.first?.bookID == secondBookID &&
                       saved.recurringPlans?.first?.tagIDs == [targetTag.id], "plan belongs to destination")
            var competing = targetDraft
            competing.id = UUID()
            try expect(stale.createRecurringPlan(competing, now: now, originatingBookID: bookID) != nil,
                       "old session cannot overwrite a plan saved in another book")

            var sourceDraft = recurringDraft(document, bookID: bookID, accountID: cash.id, startAt: due)
            sourceDraft.tagIDs = [ownTag.id]
            try expect(store.createRecurringPlan(sourceDraft, now: now) == nil, "new source plan uses legacy call")
            let sourcePlan = store.currentRecurringPlans.first!
            var movedDraft = targetDraft
            movedDraft.id = sourcePlan.id
            movedDraft.name = sourcePlan.name
            let moveError = store.updateRecurringPlan(movedDraft, now: now.addingTimeInterval(1), originatingBookID: bookID)
            try expect(moveError == nil, moveError ?? "unexecuted plan can be moved")
            try expect(store.activeBookID == bookID && store.currentRecurringPlans.isEmpty,
                       "moving a plan does not publish destination")
            store.selectBook(secondBookID)
            let moved = store.currentRecurringPlans.first { $0.id == sourcePlan.id }!
            try expect(moved.bookID == secondBookID && moved.createdAt == sourcePlan.createdAt &&
                       moved.semanticRevision == 1 && moved.pendingOccurrenceID == sourcePlan.pendingOccurrenceID && moved.tagIDs == [targetTag.id] &&
                       moved.occurrences.isEmpty, "move keeps identity but invalidates outstanding source confirmation")
            let postTime = moved.nextDueAt!.addingTimeInterval(60)
            try expect(store.postRecurringOccurrence(planID: moved.id, capturedOccurrenceID: sourcePlan.pendingOccurrenceID!, now: postTime) != nil,
                       "old source confirmation cannot post in new book")
            try expect(store.postRecurringOccurrence(planID: moved.id, capturedOccurrenceID: moved.pendingOccurrenceID!, capturedRevision: moved.semanticRevision, now: postTime) == nil,
                       "post in the owning book")
            try expect(store.entries.count == 1 && store.entries[0].bookID == secondBookID &&
                       store.entries[0].accountID == otherCash.id && store.entries[0].tagIDs == [targetTag.id] &&
                       store.balanceMinor(for: otherCash.id) == 1_100, "new expense affects target book and account once")
            let beforeIllegalMove = try snapshot(store, at: url)
            try expect(store.updateRecurringPlan(sourceDraft, now: postTime, originatingBookID: secondBookID) != nil,
                       "reject moving an executed plan")
            try expectUnchanged(beforeIllegalMove, store: store, at: url, "executed-plan move")
            store.selectBook(bookID)
            try expect(store.entries.count == originalEntries.count && store.balanceMinor(for: cash.id) == sourceBalance,
                       "origin ledger and balance stayed exact")
            let backup = root.appendingPathComponent("linked-book-backup.json")
            try expect(store.exportBackup(to: backup) == nil, "write complete local backup")
            let recovery = root.appendingPathComponent("linked-book-recovery")
            try LedgerBackupRestore.restoreCopy(from: backup, to: recovery)
            func orderedDocument(_ value: LedgerDocument) -> LedgerDocument {
                var document = value
                document.accounts.sort { $0.id.uuidString < $1.id.uuidString }
                document.categories.sort { $0.id.uuidString < $1.id.uuidString }
                document.tags.sort { $0.id.uuidString < $1.id.uuidString }
                document.entries.sort { $0.id.uuidString < $1.id.uuidString }
                return document
            }
            try expect(try orderedDocument(read(recovery.appendingPathComponent("ledger.json"))) == orderedDocument(read(url)),
                       "restore keeps both books, original plan, moved plan, and link")
            print("PASS: \(assertions) isolated recurring linked-book checks")
            return
        }

        if CommandLine.arguments.contains("--income") {
            let url = root.appendingPathComponent("income.json")
            var legacyFixture = sample
            legacyFixture.schemaVersion = 26
            try write(legacyFixture, at: url)
            let prefs = preferences("income", activeBookID: bookID)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let salary = sample.categories.first { $0.bookID == bookID && $0.kind == .income && $0.parentID == nil }!
            let otherSalary = sample.categories.first { $0.bookID == secondBookID && $0.kind == .income }!
            let expense = recurringDraft(sample, bookID: bookID, accountID: cash.id, startAt: due.addingTimeInterval(7 * 86_400))
            let preUpgrade = try Data(contentsOf: url)
            let createExpenseError = store.createRecurringPlan(expense, now: now)
            try expect(createExpenseError == nil, "legacy expense plan can still save: \(createExpenseError ?? "OK")")
            let legacyExpense = store.currentRecurringPlans.first { $0.id == expense.id }!
            let before = try snapshot(store, at: url)
            let stale = LedgerStore(fileURL: url, preferences: prefs)
            let openingCash = store.balanceMinor(for: cash.id)
            var income = LedgerRecurringPlanDraft(bookID: bookID, name: "虚构工资周期", kind: .income,
                accountID: cash.id, categoryID: salary.id, amountMinor: 520, note: "固定虚构收入",
                startAt: due, totalOccurrences: 2, timeZoneIdentifier: "Etc/UTC")
            var invalid = income
            invalid.categoryID = apparel.id
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "income rejects expense category")
            invalid.categoryID = otherSalary.id
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "income rejects a category from another book")
            invalid = income
            invalid.isReimbursable = true
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "income rejects reimbursement")
            invalid = income
            invalid.excludeFromBudget = true
            try expect(store.createRecurringPlan(invalid, now: now) != nil, "income rejects expense budget flags")
            try expectUnchanged(before, store: store, at: url, "invalid recurring income")
            let createIncomeError = store.createRecurringPlan(income, now: now)
            try expect(createIncomeError == nil, "income plan saves without posting: \(createIncomeError ?? "OK")")
            let created = try read(url)
            try expect(created.schemaVersion == 45, "income uses schema 45")
            try expect(created.screenshotImportReceipts == [], "upgrade initializes the existing screenshot receipt section without importing any rows")
            try expect(created.recurringPlans?.contains(legacyExpense) == true, "legacy expense remains exactly the same")
            try expect(store.entries.count == sample.entries.count && store.balanceMinor(for: cash.id) == openingCash,
                       "create changes only plans")

            var otherIncome = income
            otherIncome.id = UUID()
            try expect(stale.createRecurringPlan(otherIncome, now: now) != nil, "stale session cannot write a competing income upgrade")
            let upgradeFiles = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("income.before-recurring-v45-") }
            try expect(upgradeFiles.count == 1, "only the winning upgrade generates a backup")
            try expect(try Data(contentsOf: upgradeFiles[0]) == preUpgrade, "upgrade backup preserves original bytes")

            let firstPlan = store.currentRecurringPlans.first { $0.id == income.id }!
            income.amountMinor = 525
            try expect(store.updateRecurringPlan(income, now: now.addingTimeInterval(2)) == nil, "unposted income can be edited")
            let edited = store.currentRecurringPlans.first { $0.id == income.id }!
            try expect(edited.kind == .income && edited.amountMinor == 525 &&
                       edited.semanticRevision == 1 && edited.pendingOccurrenceID == firstPlan.pendingOccurrenceID, "edit preserves kind and increments revision")
            let postTime = edited.nextDueAt!.addingTimeInterval(60)
            try expect(store.postRecurringOccurrence(planID: income.id, capturedOccurrenceID: firstPlan.pendingOccurrenceID!, now: postTime) != nil,
                       "stale token cannot post")
            try expect(store.postRecurringOccurrence(planID: income.id, capturedOccurrenceID: edited.pendingOccurrenceID!, capturedRevision: edited.semanticRevision, now: postTime) == nil,
                       "manually confirm one income occurrence")
            let row = store.entries.first { $0.recurringPlanID == income.id }!
            try expect(row.kind == .income && row.amountMinor == 525 && row.accountID == cash.id && row.categoryID == salary.id &&
                       row.note == income.note && !row.isReimbursable && row.reimbursementStatus == .none, "correct positive income entry")
            try expect(store.balanceMinor(for: cash.id) == openingCash + 525, "manual income credits cash")
            let report = store.incomeExpenseStatistics(from: row.accountingDate.addingTimeInterval(-1), to: row.accountingDate.addingTimeInterval(1))
            try expect(report.income == 525 && report.expense == 0, "manual occurrence contributes to income only")
            try expect(store.postRecurringOccurrence(planID: income.id, capturedOccurrenceID: edited.pendingOccurrenceID!, capturedRevision: edited.semanticRevision, now: postTime) != nil,
                       "repeat confirm is rejected")
            try expect(store.updateRecurringPlan(income, now: postTime) != nil, "posted plan cannot be rewritten")

            let reloaded = LedgerStore(fileURL: url, preferences: prefs)
            let next = reloaded.currentRecurringPlans.first { $0.id == income.id }!
            try expect(next.occurrences.count == 1 && next.kind == .income, "reopen preserves linked income and plan")
            reloaded.selectBook(secondBookID)
            try expect(reloaded.currentRecurringPlans.isEmpty, "another book never sees the plan")
            reloaded.selectBook(bookID)
            try expect(reloaded.setAutomaticRecurringExecution(true, bookID: bookID) == nil, "enable foreground execution on owning book")
            let nextTime = next.nextDueAt!.addingTimeInterval(60)
            try expect(reloaded.runDueRecurringPlans(now: nextTime) == 1, "second due income uses foreground execution")
            try expect(reloaded.runDueRecurringPlans(now: nextTime) == 0 && reloaded.balanceMinor(for: cash.id) == openingCash + 1_050,
                       "same-day repeat cannot credit twice")
            try expect(reloaded.currentRecurringPlans.contains(legacyExpense), "ordinary unexecuted expense retains every field")

            let backup = root.appendingPathComponent("income-backup.json")
            try expect(reloaded.exportBackup(to: backup) == nil, "income backup exports")
            let recovery = root.appendingPathComponent("income-recovery")
            try LedgerBackupRestore.restoreCopy(from: backup, to: recovery)
            try expect(try read(recovery.appendingPathComponent("ledger.json")) == read(url), "backup recovery preserves income and expense graph")
            var corrupt = try read(url)
            corrupt.schemaVersion = 30
            try expect(LedgerRecurringLedger.validationMessage(corrupt) != nil, "income mislabeled with older schema is rejected")
            print("PASS: \(assertions) isolated recurring income checks")
            return
        }

        // An empty isolated ledger proves future creation creates no transaction at all.
        var emptyFixture = fixture()
        emptyFixture.entries = []
        let emptyURL = root.appendingPathComponent("empty-future.json")
        try write(emptyFixture, at: emptyURL)
        let emptyStore = LedgerStore(fileURL: emptyURL, preferences: preferences("empty", activeBookID: bookID))
        let emptyDraft = recurringDraft(emptyFixture, bookID: bookID, accountID: cash.id, startAt: due)
        try expect(emptyStore.createRecurringPlan(emptyDraft, now: now) == nil,
                   "future plan creates in an otherwise empty isolated ledger")
        let emptyCreated = try read(emptyURL)
        try expect(emptyStore.entries.isEmpty && emptyCreated.entries.isEmpty &&
                   emptyCreated.recurringPlans?.count == 1 && emptyStore.balanceMinor(for: cash.id) == 100_000,
                   "future creation saves only the plan with no entries or balance change")

        // Legacy schema 12 remains unchanged after an ordinary write.
        let oldURL = root.appendingPathComponent("old-v12.json")
        try write(sample, at: oldURL)
        let oldStore = LedgerStore(fileURL: oldURL, preferences: preferences("old", activeBookID: bookID))
        let oldDraft = oldStore.makeDraft(kind: .expense, defaultAccountID: cash.id)
        oldDraft.amountText = "0.25"; oldDraft.category = apparel.name; oldDraft.note = "旧账本普通支出"
        try expect(oldStore.save(oldDraft) == nil, "ordinary write succeeds on a schema 12 ledger")
        let oldAfterWrite = try read(oldURL)
        try expect(oldAfterWrite.schemaVersion == 12 && oldAfterWrite.recurringPlans == nil,
               "ordinary schema 12 write neither upgrades nor adds recurring data")
        try expect(oldAfterWrite.entries.count == 12 && oldAfterWrite.accounts.count == 2,
               "legacy ledger retains its original two accounts and adds only the requested expense")

        // Existing installment and recurring plans coexist in one schema 45 document.
        let ledgerURL = root.appendingPathComponent("ledger.json")
        try write(sample, at: ledgerURL)
        let prefs = preferences("main", activeBookID: bookID)
        var store = LedgerStore(fileURL: ledgerURL, preferences: prefs)
        let installmentStart = Date(timeIntervalSince1970: 1_797_408_000.75)
        let installmentDraft = LedgerInstallmentPlanDraft(
            bookID: bookID, name: "并存分期计划", creditAccountID: card.id, categoryID: apparel.id,
            principalMinor: 1_201, termCount: 3, interestMinor: 4,
            firstPlannedAt: installmentStart, note: "只验证共存"
        )
        try expect(store.createInstallmentPlan(installmentDraft, now: now) == nil,
               "existing installment feature creates its pending plan before recurring migration")
        try expect(store.entries.count == 11 && store.accounts.count == 2,
               "pending installment plan leaves original rows and accounts intact")
        let installmentPlan = store.currentInstallmentPlans[0]
        try expect(store.estimatedCreditAvailableMinor(for: card.id) == 8_799,
               "existing installment plan reserves its principal in the shared ledger")

        let recurring = recurringDraft(sample, bookID: bookID, accountID: cash.id, startAt: due)
        try expect(store.createRecurringPlan(recurring, now: now) == nil, "fractional-time recurring plan creates")
        try expect(store.currentRecurringPlans.count == 1 && store.entries.count == 11,
               "creating a recurring plan publishes it without creating a ledger entry")
        let created = try read(ledgerURL)
        try expect(created.schemaVersion == 45 && created.recurringPlans?.count == 1 && created.installmentPlans?.count == 1,
               "first recurring plan upgrades schema 13 to 45 while retaining installment data")
        try expect(created.entries == originalEntries && created.accounts == originalAccounts &&
                   created.installmentPlans?.first == installmentPlan,
               "recurring creation preserves all 11 original entries and both original accounts")
        try expect(created.recurringPlans![0].createdAt == Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)) &&
               created.recurringPlans![0].startAt == Date(timeIntervalSince1970: 1_797_379_200),
               "new plan timestamps match the persisted whole-second and local-day precision")
        let migrationBackups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        try expect(migrationBackups.contains(where: { $0.lastPathComponent.contains("before-recurring-v45") }),
               "schema 13 to 45 recurring migration creates a pre-migration backup")

        // Normal writes preserve plans, and a real edit invalidates a stale confirmation.
        let ordinary = store.makeDraft(kind: .expense, defaultAccountID: cash.id)
        ordinary.amountText = "0.25"; ordinary.category = apparel.name; ordinary.note = "周期期间普通支出"
        try expect(store.save(ordinary) == nil, "normal entry write succeeds while plans exist")
        let afterOrdinary = try read(ledgerURL)
        try expect(afterOrdinary.schemaVersion == 45 && afterOrdinary.recurringPlans?.count == 1 &&
               afterOrdinary.installmentPlans?.count == 1,
               "normal write preserves both plan types without changing the schema")
        try expect(store.entries.count == 12 && store.balanceMinor(for: cash.id) == 99_909,
               "normal expense affects only its cash account as expected")

        let plan = store.currentRecurringPlans[0]
        let staleToken = plan.pendingOccurrenceID!
        var editedDraft = recurringDraft(afterOrdinary, bookID: bookID, accountID: cash.id,
                                         startAt: plan.startAt, name: "修改后的周期", amount: 200)
        editedDraft.id = plan.id
        let editError = store.updateRecurringPlan(editedDraft, now: now.addingTimeInterval(2.765))
        if editError != nil {
            let diskRows = Dictionary(uniqueKeysWithValues: afterOrdinary.entries.map { ($0.id, $0) })
            for entry in store.entries where diskRows[entry.id] != entry {
                guard let diskEntry = diskRows[entry.id] else { continue }
                fputs("DIAGNOSTIC date precision, fictional entry \(entry.id): memory(date,created,updated)=\(entry.date.timeIntervalSince1970),\(entry.createdAt.timeIntervalSince1970),\(entry.updatedAt.timeIntervalSince1970); disk=\(diskEntry.date.timeIntervalSince1970),\(diskEntry.createdAt.timeIntervalSince1970),\(diskEntry.updatedAt.timeIntervalSince1970)\n", stderr)
            }
        }
        try expect(editError == nil, "pre-execution amount and name edit saves: \(editError ?? "no error")")
        let edited = store.currentRecurringPlans[0]
        try expect(edited.id == plan.id && edited.createdAt == plan.createdAt && edited.amountMinor == 200 &&
               edited.name == "修改后的周期" && edited.nextDueAt == plan.nextDueAt,
               "edit keeps plan identity, creation time, and due date while changing amount/name")
        try expect(edited.semanticRevision == 1 && edited.pendingOccurrenceID == staleToken,
               "edit increments the confirmation revision so a stale modal cannot post the edited amount")
        let beforeRejectedChanges = try snapshot(store, at: ledgerURL)
        var invalidDraft = editedDraft
        invalidDraft.name = "   "
        let invalidError = store.updateRecurringPlan(invalidDraft, now: now.addingTimeInterval(3))
        try expect(invalidError?.isEmpty == false, "a whitespace-only plan name is rejected explicitly")
        try expectUnchanged(beforeRejectedChanges, store: store, at: ledgerURL, "invalid-name rejection")
        try expect(store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: staleToken,
                                             now: due.addingTimeInterval(60)) != nil && store.entries.count == 12,
               "stale confirmation cannot create a row or consume an occurrence")
        try expectUnchanged(beforeRejectedChanges, store: store, at: ledgerURL, "stale-token rejection")

        try expect(store.setRecurringPlanPaused(plan.id, paused: true, now: now.addingTimeInterval(4.789)) == nil,
               "pause saves through a named recurring transition")
        let paused = store.currentRecurringPlans[0]
        try expect(paused.isPaused && paused.nextDueAt == edited.nextDueAt && paused.remainingCount == 2,
               "pause preserves due date and remaining count")
        let beforePausedPost = try snapshot(store, at: ledgerURL)
        try expect(store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: paused.pendingOccurrenceID!, capturedRevision: paused.semanticRevision,
                                                 now: due.addingTimeInterval(60)) != nil,
                   "paused plan rejects a due occurrence through the Store")
        try expectUnchanged(beforePausedPost, store: store, at: ledgerURL, "paused-post rejection")
        try expect(store.setRecurringPlanPaused(plan.id, paused: false, now: now.addingTimeInterval(5.456)) == nil,
               "resume saves through a named recurring transition")
        let resumed = store.currentRecurringPlans[0]
        try expect(!resumed.isPaused && resumed.pendingOccurrenceID == edited.pendingOccurrenceID,
               "resume preserves the current due occurrence")

        // Owners and generated entries remain plan-managed.
        let beforeOwnerRejections = try snapshot(store, at: ledgerURL)
        store.setBookArchived(bookID, archived: true)
        try expect(store.books.first { $0.id == bookID }?.isArchived == false,
               "book archive is rejected while a recurring plan references it")
        store.setAccountArchived(cash.id, archived: true)
        try expect(store.accounts.first { $0.id == cash.id }?.isArchived == false,
               "account archive is rejected while a recurring plan references it")
        try expect(store.archiveCategories([apparel.id]) != nil,
               "category archive is rejected while a recurring plan references it")
        try expectUnchanged(beforeOwnerRejections, store: store, at: ledgerURL, "referenced-owner archive rejections")

        let tokenToPost = resumed.pendingOccurrenceID!
        try expect(store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: tokenToPost, capturedRevision: resumed.semanticRevision,
                                             now: due.addingTimeInterval(60.875)) == nil,
               "manual confirmed occurrence posts one ordinary expense")
        try expect(store.entries.count == 13 && store.balanceMinor(for: cash.id) == 99_709,
               "post adds one 200-minor expense and updates cash balance once")
        let posted = store.entries.first { $0.recurringPlanID == plan.id }!
        try expect(posted.kind == .expense && posted.amountMinor == 200 && posted.accountID == cash.id &&
               posted.categoryID == apparel.id && posted.currencyCode == "CNY" && posted.note == "隔离验证",
               "generated record is an ordinary CNY expense with the captured plan fields")
        try expect(store.makeDraft(kind: .expense, editing: posted.id).editingEntryID == posted.id,
               "generated row can be selected for a draft but remains protected at save")
        let beforeOwnedEntryRejections = try snapshot(store, at: ledgerURL)
        let blockedEdit = store.makeDraft(kind: .expense, editing: posted.id)
        blockedEdit.amountText = "3"
        try expect(store.save(blockedEdit) != nil, "direct edit of a recurring-owned entry is rejected")
        store.pendingDeleteID = posted.id
        store.deletePendingEntry()
        try expect(store.entries.contains(where: { $0.id == posted.id }) && store.pendingDeleteID == nil,
               "single delete is rejected and selection is cleared")
        try expect(store.saveRecordTemplate(entryID: posted.id, name: "不允许复制") != nil,
               "recurring-owned entries cannot be copied into templates")
        try expectUnchanged(beforeOwnedEntryRejections, store: store, at: ledgerURL, "owned-entry edit/delete/template rejections")

        let beforeDuplicate = try snapshot(store, at: ledgerURL)
        let duplicate = store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: tokenToPost, capturedRevision: resumed.semanticRevision,
                                                      now: due.addingTimeInterval(120))
        try expect(duplicate?.isEmpty == false && store.entries.count == 13,
               "retrying a completed captured token is a nonnil no-op and creates no duplicate")
        try expectUnchanged(beforeDuplicate, store: store, at: ledgerURL, "duplicate-post no-op")
        let afterPost = try read(ledgerURL)
        try expect(afterPost.recurringPlans![0].occurrences.count == 1 &&
               afterPost.recurringPlans![0].remainingCount == 1 && afterPost.installmentPlans?.count == 1,
               "post atomically saves one occurrence while preserving the other plan graph")

        // Persistence rejects malformed owner graphs and leaves the file unchanged.
        let diskBeforeCorruption = try Data(contentsOf: ledgerURL)
        var broken = afterPost
        let ownedIndex = broken.entries.firstIndex { $0.id == posted.id }!
        broken.entries[ownedIndex].recurringOccurrenceID = nil
        var malformedRejected = false
        do { try LedgerPersistence(fileURL: ledgerURL).save(broken) }
        catch { malformedRejected = true }
        try expect(malformedRejected, "ledger persistence rejects a one-way recurring marker")
        try expect(try Data(contentsOf: ledgerURL) == diskBeforeCorruption,
                   "failed malformed-graph save leaves disk bytes unchanged")
        let brokenBackupURL = root.appendingPathComponent("broken-recurring-backup.json")
        let brokenBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2,
            createdAt: now, ledger: broken, filters: [], templates: [])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(brokenBackup).write(to: brokenBackupURL, options: .atomic)
        let brokenPreview = try LedgerBackupInspector.preview(brokenBackupURL)
        try expect(!brokenPreview.warnings.isEmpty,
               "backup inspector reports a malformed recurring graph")

        let rejectedRestoreTarget = root.appendingPathComponent("rejected-copy", isDirectory: true)
        var malformedRestoreRejected = false
        do { try LedgerBackupRestore.restoreCopy(from: brokenBackupURL, to: rejectedRestoreTarget) }
        catch { malformedRestoreRejected = true }
        try expect(malformedRestoreRejected && !FileManager.default.fileExists(atPath: rejectedRestoreTarget.path),
                   "malformed backup cannot publish a partial recovered directory")

        // A fresh Store really reloads disk before an ordinary entry write.
        store = LedgerStore(fileURL: ledgerURL, preferences: preferences("reopened", activeBookID: bookID))
        let reloadedPlan = store.currentRecurringPlans[0]
        let reloadedEntry = store.entries.first { $0.id == posted.id }
        try expect(reloadedPlan == afterPost.recurringPlans![0] && reloadedEntry == posted,
                   "fresh Store preserves occurrence token, whole-second dates, entry identity and values")
        try expect(reloadedEntry?.createdAt == Date(timeIntervalSince1970: 1_797_408_061) &&
                   reloadedPlan.occurrences[0].postedAt == reloadedEntry?.createdAt && reloadedEntry?.date == reloadedPlan.startAt,
                   "fractional posting time persists as the confirmed whole second on entry and occurrence")
        let afterRestartWrite = store.makeDraft(kind: .expense, defaultAccountID: cash.id)
        afterRestartWrite.amountText = "0.50"; afterRestartWrite.category = apparel.name
        afterRestartWrite.note = "重开后普通支出"
        try expect(store.save(afterRestartWrite) == nil, "ordinary write succeeds after a real Store reload")
        let afterRestartDocument = try read(ledgerURL)
        try expect(store.entries.count == 14 && store.balanceMinor(for: cash.id) == 99_659 &&
                   afterRestartDocument.recurringPlans == afterPost.recurringPlans &&
                   afterRestartDocument.installmentPlans == afterPost.installmentPlans,
                   "reloaded ordinary write preserves both graphs and changes cash only by 50 minor units")

        // Backup, summary, restore, and restart retain both feature graphs.
        let backupURL = root.appendingPathComponent("valid-backup.json")
        try expect(store.exportBackup(to: backupURL) == nil, "backup export accepts the valid mixed plan document")
        let preview = try LedgerBackupInspector.preview(backupURL)
        try expect(preview.warnings.isEmpty && preview.recurringPlanCount == 1 && preview.installmentPlanCount == 1,
               "backup summary counts both recurring and installment plans")
        let restoreParent = root.appendingPathComponent("restored", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreParent, withIntermediateDirectories: true)
        let restoreTarget = restoreParent.appendingPathComponent("copy", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoreTarget)
        let restoredURL = restoreTarget.appendingPathComponent("ledger.json")
        let restored = LedgerStore(fileURL: restoredURL, preferences: preferences("restored", activeBookID: bookID))
        try expect(restored.currentRecurringPlans.count == 1 && restored.currentInstallmentPlans.count == 1 &&
               restored.entries.count == 14,
               "backup restore and fresh Store load retain plan graphs and generated row")
        try expect(try read(restoredURL).recurringPlans == afterRestartDocument.recurringPlans &&
                   (try read(restoredURL)).installmentPlans == afterRestartDocument.installmentPlans,
                   "backup restore retains the exact plan/term/occurrence/entry identity graphs")
        try expect(restored.balanceMinor(for: cash.id) == store.balanceMinor(for: cash.id),
               "restored balance matches the source ledger")

        // Inject a persistence failure while retaining the exact original bytes for recovery.
        let nextPlan = store.currentRecurringPlans[0]
        let nextToken = nextPlan.pendingOccurrenceID!
        let beforeWriteFailure = try snapshot(store, at: ledgerURL)
        let bytesBeforeFailure = beforeWriteFailure.disk
        let heldLedger = root.appendingPathComponent("held-ledger.json")
        try FileManager.default.moveItem(at: ledgerURL, to: heldLedger)
        try FileManager.default.createDirectory(at: ledgerURL, withIntermediateDirectories: false)
        let plansBeforeFailure = store.currentRecurringPlans
        let rowsBeforeFailure = store.entries
        let failedPost = store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: nextToken, capturedRevision: nextPlan.semanticRevision,
                                                       now: nextPlan.nextDueAt!.addingTimeInterval(60))
        try expect(failedPost != nil && store.currentRecurringPlans == plansBeforeFailure && store.entries == rowsBeforeFailure,
               "file-write failure leaves in-memory plan and entries unchanged")
        try expect(try publishedState(store) == beforeWriteFailure.published,
                   "file-write failure preserves every captured published financial collection")
        try expect(try Data(contentsOf: heldLedger) == bytesBeforeFailure,
               "file-write failure leaves original ledger bytes recoverable and unchanged")
        try FileManager.default.removeItem(at: ledgerURL)
        try FileManager.default.moveItem(at: heldLedger, to: ledgerURL)
        try expectUnchanged(beforeWriteFailure, store: store, at: ledgerURL, "restored write-failure fixture")

        // Plan deletion detaches, but does not erase, already posted ordinary history.
        let postedCount = store.entries.count
        try expect(store.deleteRecurringPlan(plan.id) == nil, "plan delete succeeds with one posted occurrence")
        try expect(store.currentRecurringPlans.isEmpty && store.entries.count == postedCount,
               "deleting a plan preserves the already posted expense row")
        let detached = store.entries.first { $0.id == posted.id }!
        try expect(detached.recurringPlanID == nil && detached.recurringOccurrenceID == nil &&
               detached.amountMinor == 200 && detached.note == "隔离验证" &&
               detached.id == posted.id && detached.date == posted.date && detached.kind == posted.kind &&
               detached.accountID == posted.accountID && detached.categoryID == posted.categoryID &&
               detached.currencyCode == posted.currencyCode,
               "plan deletion atomically clears ownership markers and preserves row values")
        let afterPlanDelete = try read(ledgerURL)
        let detachedOnDisk = afterPlanDelete.entries.first { $0.id == posted.id }
        try expect(afterPlanDelete.recurringPlans?.isEmpty == true && detachedOnDisk == detached &&
                   afterPlanDelete.installmentPlans == afterRestartDocument.installmentPlans &&
                   store.balanceMinor(for: cash.id) == 99_659,
                   "persisted deletion keeps history/balance and the independent installment graph intact")

        // Book deletion is a separate named transaction that removes that book's plans and rows.
        store.selectBook(secondBookID)
        store.accountNameDraft = "待删除账本测试现金"
        store.accountOpeningBalanceDraft = "10"
        store.accountKindDraft = .cash
        store.addAccount()
        let secondCash = store.accounts.first { $0.name == "待删除账本测试现金" }!
        let secondBook = try read(ledgerURL).books.first { $0.id == secondBookID }!
        let secondDraft = recurringDraft(try read(ledgerURL), bookID: secondBookID,
                                         accountID: secondCash.id, startAt: due)
        try expect(store.createRecurringPlan(secondDraft, now: now) == nil,
               "recurring plan can be created in a second active book")
        let secondPlanID = store.currentRecurringPlans[0].id
        try expect(store.deleteBook(secondBookID) == nil, "book deletion removes its recurring plan in the same ledger transaction")
        let afterBookDelete = try read(ledgerURL)
        try expect(!afterBookDelete.books.contains(where: { $0.id == secondBook.id }) &&
               afterBookDelete.recurringPlans?.contains(where: { $0.id == secondPlanID }) == false &&
               !afterBookDelete.accounts.contains(where: { $0.id == secondCash.id }),
               "book deletion leaves no plan, account, or book reference behind")
        try expect(afterBookDelete.entries.filter { originalEntries.contains($0) }.count == 11 &&
               afterBookDelete.accounts.filter { originalAccounts.contains($0) } == originalAccounts,
               "original 11 rows and both original accounts survive the full lifecycle")

        // Restore of a v1 backup without recurring fields remains valid and reports zero plans.
        let oldBackupURL = root.appendingPathComponent("legacy-v1-backup.json")
        let oldBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1,
            createdAt: now, ledger: oldAfterWrite, filters: [])
        try encoder.encode(oldBackup).write(to: oldBackupURL, options: .atomic)
        let legacyPreview = try LedgerBackupInspector.preview(oldBackupURL)
        try expect(legacyPreview.warnings.isEmpty && legacyPreview.recurringPlanCount == 0,
               "v1 backup without recurring data remains compatible and reports zero plans")

        // Posting cannot move an account below Int64 bounds; failed candidate is not published.
        let overflowURL = root.appendingPathComponent("overflow.json")
        let overflowFixture = fixture(version: 12, openingCash: Int64.min + 100)
        try write(overflowFixture, at: overflowURL)
        let overflowPrefs = preferences("overflow", activeBookID: bookID)
        let overflowStore = LedgerStore(fileURL: overflowURL, preferences: overflowPrefs)
        let overflowDraft = recurringDraft(overflowFixture, bookID: bookID,
            accountID: overflowFixture.accounts.first { $0.kind == .cash }!.id,
            startAt: due, name: "余额边界周期", amount: 100)
        try expect(overflowStore.createRecurringPlan(overflowDraft, now: now) == nil,
               "pending plan itself does not change an account balance")
        let overflowPlan = overflowStore.currentRecurringPlans[0]
        let overflowBefore = try snapshot(overflowStore, at: overflowURL)
        let overflowBytes = overflowBefore.disk
        let overflowError = overflowStore.postRecurringOccurrence(
            planID: overflowPlan.id, capturedOccurrenceID: overflowPlan.pendingOccurrenceID!,
            now: due.addingTimeInterval(60)
        )
        try expect(overflowError?.isEmpty == false && overflowStore.entries.count == 11 &&
               overflowStore.currentRecurringPlans[0].remainingCount == 2,
               "out-of-range posting is rejected without publishing a row or consuming count")
        try expect(try Data(contentsOf: overflowURL) == overflowBytes,
               "out-of-range posting leaves persisted bytes unchanged")
        try expectUnchanged(overflowBefore, store: overflowStore, at: overflowURL, "out-of-range rejection")

        // A late posting preserves both the original due date and the actual posting date on reload.
        let lateURL = root.appendingPathComponent("late-recurring.json")
        let lateFixture = fixture()
        try write(lateFixture, at: lateURL)
        let latePrefs = preferences("late", activeBookID: bookID)
        let lateStore = LedgerStore(fileURL: lateURL, preferences: latePrefs)
        let lateDraft = recurringDraft(lateFixture, bookID: bookID, accountID: cash.id,
                                       startAt: due, name: "逾期虚构周期")
        try expect(lateStore.createRecurringPlan(lateDraft, now: now) == nil, "late fixture plan creates")
        let latePlan = lateStore.currentRecurringPlans[0]
        let latePostTime = due.addingTimeInterval(3 * 86_400 + 60)
        let persistedLatePostTime = Date(timeIntervalSince1970: floor(latePostTime.timeIntervalSince1970))
        try expect(lateStore.postRecurringOccurrence(planID: latePlan.id,
                    capturedOccurrenceID: latePlan.pendingOccurrenceID!, now: latePostTime) == nil,
                   "late fixture posts one occurrence")
        let lateReopened = LedgerStore(fileURL: lateURL, preferences: preferences("late-reopen", activeBookID: bookID))
        let lateOccurrence = lateReopened.currentRecurringPlans[0].occurrences[0]
        let lateEntry = lateReopened.entries.first { $0.id == lateOccurrence.entryID }
        try expect(lateOccurrence.scheduledAt == latePlan.startAt && lateOccurrence.postedAt == persistedLatePostTime,
                   "reopen retains distinct scheduled and late posting dates")
        try expect(lateEntry?.date == latePlan.startAt && lateEntry?.createdAt == persistedLatePostTime && lateEntry?.updatedAt == persistedLatePostTime &&
                   lateReopened.currentRecurringPlans[0].remainingCount == 1,
                   "reopened late entry uses scheduled date and consumes one occurrence")

        // Old empty recurring arrays stay absent in v12 files and backup restore remains conservative.
        let legacyBackup = try LedgerBackupInspector.read(oldBackupURL)
        try expect(legacyBackup.ledger.recurringPlans == nil,
               "legacy v1 backup does not acquire an empty recurring key on decode")

        print("PASS: \(assertions) assertions across recurring Store lifecycle and failure boundaries")
    }
}
