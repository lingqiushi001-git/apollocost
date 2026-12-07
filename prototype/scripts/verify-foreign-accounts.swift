import Foundation

@main struct ForeignAccountChecks {
    @MainActor static func main() throws {
        if CommandLine.arguments.contains("--account-write-scope") {
            try verifyAccountWriteScope()
            return
        }
        if CommandLine.arguments.contains("--usd-cny-debit") {
            try verifyUSDSavingsCardTransfers()
            return
        }
        var count = 0
        func check(_ ok: Bool, _ label: String) { precondition(ok, label);count += 1 }
        check(LedgerCurrency.convertSigned(1000, rate: "6.68507154") == 6685, "source ten-dollar base valuation")
        check(LedgerCurrency.convertSigned(-1000, rate: "6.68507154") == -6685, "negative native balance remains debt")
        check(LedgerCurrency.convertSigned(-1, rate: "0.5") == -1, "negative half-cent rounds away from zero")
        check(LedgerCurrency.convertSigned(Int64.min, rate: "1") == Int64.min, "minimum signed identity does not negate or overflow")
        check(LedgerCurrency.convertSigned(Int64.max, rate: "1") == Int64.max, "maximum signed identity is exact")
        check(LedgerCurrency.convertSigned(Int64.min, rate: "2") == nil && LedgerCurrency.convertSigned(Int64.max, rate: "2") == nil, "both conversion overflow directions rejected")
        check(LedgerCurrency.convertSigned(0, rate: "NaN") == nil, "zero amount cannot legitimize invalid rate")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-native-fx-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("ledger.json")
        let store = LedgerStore(fileURL: path), book = store.activeBookID!
        let baseline = try LedgerPersistence(fileURL: path).loadOrSeed(), initial = store.totalBalanceMinor
        let before = try Data(contentsOf: path)
        check(store.createReplicaAccount(name: "实验无汇率", note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true) != nil && (try? Data(contentsOf: path)) == before, "missing rate cannot persist unconverted native amount")
        check(store.createReplicaAccount(name: "实验美元", note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "6.68507154") == nil, "ten-dollar cash account commits")
        let id = store.accounts.first { $0.name == "实验美元" }!.id
        let account = store.accounts.first { $0.id == id }!
        check(account.openingCurrencyCode == "USD" && account.assetValuationRate == "6.68507154", "immutable opening currency and valuation persist separately")
        check(store.balanceMinor(for: id) == 1000 && store.assetBalanceMinor(for: id) == 6685 && store.totalBalanceMinor == initial + 6685, "native and base totals never share units")
        let persisted = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(persisted.schemaVersion == 11, "foreign format promotes only this independent document")
        check(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.contains("before-foreign-account") }, "format promotion creates recovery backup")
        check(baseline.accounts.allSatisfy { old in persisted.accounts.contains(old) } && baseline.entries.allSatisfy { old in persisted.entries.contains(old) }, "every prior account and entry remains exact")
        let stable = try Data(contentsOf: path)
        check(store.saveReplicaAccountProfile(id, name: account.name, note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true) == nil && (try? Data(contentsOf: path)) == stable, "unchanged foreign profile is byte preserving")
        let reloaded = LedgerStore(fileURL: path)
        check(reloaded.balanceMinor(for: id) == 1000 && reloaded.totalBalanceMinor == initial + 6685, "native value and valuation survive reload")
        check(reloaded.saveReplicaAccountProfile(id, name: account.name, note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "HKD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "0.85215242") == nil, "source dollar-to-HKD account edit commits")
        let changed = reloaded.accounts.first { $0.id == id }!
        let changedDoc = try LedgerPersistence(fileURL: path).loadOrSeed()
        let resets = changedDoc.entries.filter { $0.accountID == id }
        check(changed.currencyCode == "HKD" && changed.openingCurrencyCode == "USD" && changed.openingBalanceMinor == 1000 && changed.nativeOpeningBalanceMinor == 0, "HKD profile retains original dollar opening history")
        check(resets.count == 1 && resets[0].kind == .balanceAdjustment && resets[0].currencyCode == "HKD" && resets[0].amountMinor == 1000, "same numeral in different currency still generates a native reset")
        check(reloaded.balanceMinor(for: id) == 1000 && reloaded.totalBalanceMinor == initial + 852, "source HKD10 becomes CNY8.52")
        check(reloaded.accountLedgerRows(id).first?.balance == 1000 && reloaded.accountFlowTotal(reloaded.accountLedgerRows(id), incoming: true) == 0, "native resets are excluded from ordinary flow totals")
        check(try LedgerBackupInspector.preview(LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1, createdAt: Date(), ledger: changedDoc, filters: [])).warnings.isEmpty, "valid foreign backup has complete valuation metadata")
        let beforeTransaction = try Data(contentsOf: path)
        let draft = reloaded.makeDraft(kind: .expense, defaultAccountID: id);draft.amountText = "1";draft.currencyCode = "CNY";draft.exchangeRate = nil
        check(reloaded.save(draft) != nil && (try? Data(contentsOf: path)) == beforeTransaction, "mismatched base-currency payment never subtracts base cents as native cents")
        check(reloaded.recordBalanceAdjustment(accountID: id, targetBalanceText: "20", note: "") == nil && reloaded.balanceMinor(for: id) == 2000 && reloaded.assetBalanceMinor(for: id) == 1704, "absolute native balance adjustment updates base valuation once")
        let afterAdjustment = try Data(contentsOf: path)
        check(reloaded.recordBalanceAdjustment(accountID: id, targetBalanceText: "19", note: "", countsAsIncomeExpense: true) != nil && (try? Data(contentsOf: path)) == afterAdjustment, "unsupported foreign adjustment-to-income is atomic")
        check(reloaded.saveReplicaAccountProfile(id, name: account.name, note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "6.68507154") == nil && reloaded.balanceMinor(for: id) == 1000 && reloaded.assetBalanceMinor(for: id) == 6685, "currency round trip ignores prior other-currency reset amounts")
        check(reloaded.updateCreditOpeningRecord(id, debtText: "12") == nil && reloaded.accounts.first { $0.id == id }?.openingBalanceMinor == 1200 && reloaded.balanceMinor(for: id) == 1000, "opening edit preserves signed native amount and later absolute reset")
        let badRateBytes = try Data(contentsOf: path)
        check(reloaded.saveReplicaAccountProfile(id, name: account.name, note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "HKD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "0") != nil && (try? Data(contentsOf: path)) == badRateBytes, "invalid replacement rate preserves history and money")
        check(reloaded.createReplicaAccount(name: "实验外币信用", note: "", typeID: "信用卡", balanceText: "10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "6.68507154") != nil && (try? Data(contentsOf: path)) == badRateBytes, "unverified foreign credit logic remains protected")
        check(reloaded.createReplicaAccount(name: "实验负美元", note: "", typeID: "现金钱包", balanceText: "-10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "6.68507154") == nil && reloaded.totalLiabilitiesMinor >= 6685, "negative foreign cash becomes base-denominated liability")
        let negID = reloaded.accounts.first { $0.name == "实验负美元" }!.id
        check(reloaded.balanceMinor(for: negID) == -1000 && reloaded.assetBalanceMinor(for: negID) == -6685, "negative native header and base debt remain separate")
        check(reloaded.deleteAccountSafely(negID) == nil, "unused new foreign account cleans without touching other objects")
        for entry in reloaded.entries.filter({ $0.accountID == id }) { reloaded.pendingDeleteID = entry.id;reloaded.deletePendingEntry() }
        check(reloaded.deleteAccountSafely(id) == nil, "foreign account cleans after its new resets are removed")
        let final = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(final.accounts == baseline.accounts && final.entries == baseline.entries && final.books == baseline.books && final.categories == baseline.categories && final.tags == baseline.tags, "all baseline collections exact after cleanup")
        var invalid = baseline
        var missing = LedgerAccount(name: "实验缺失汇率", openingBalanceMinor: 1000, bookID: book, currencyCode: "USD");missing.openingCurrencyCode = "USD"
        invalid.schemaVersion = 7;invalid.accounts.append(missing)
        let invalidPath = root.appendingPathComponent("invalid.json");try LedgerPersistence(fileURL: invalidPath).save(invalid)
        let invalidBytes = try Data(contentsOf: invalidPath), unreadable = LedgerStore(fileURL: invalidPath)
        check(unreadable.storageMessage != nil && (try? Data(contentsOf: invalidPath)) == invalidBytes, "missing valuation snapshot is not silently read as CNY or zero")
        let failPath = root.appendingPathComponent("failure.json");try LedgerPersistence(fileURL: failPath).save(baseline)
        let failed = LedgerStore(fileURL: failPath), oldAccounts = failed.accounts
        try FileManager.default.removeItem(at: failPath);try FileManager.default.createDirectory(at: failPath, withIntermediateDirectories: false)
        check(failed.createReplicaAccount(name: "实验失败美元", note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "6.68507154") != nil && failed.accounts == oldAccounts, "failed backup or persistence publishes no foreign account")
        print("PASS: \(count) isolated native foreign-account checks")
    }

    @MainActor private static func verifyUSDSavingsCardTransfers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-usd-debit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "USDSavingsCardTransfer", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            print("PASS: \(label)")
        }

        let quote = "6.67709760"
        let book = LedgerBook(name: "虚构跨币种本")
        let otherBook = LedgerBook(name: "虚构对照本")
        var usd = LedgerAccount(name: "USDTest1124", openingBalanceMinor: 1_000, bookID: book.id, currencyCode: "USD")
        usd.openingCurrencyCode = "USD"
        usd.assetValuationRate = quote
        var debit = LedgerAccount(name: "CNYDebit1124", openingBalanceMinor: 10_000, bookID: book.id, kind: .bank)
        debit.typeIdentifier = "储蓄卡"
        let credit = LedgerAccount(name: "虚构信用卡", openingBalanceMinor: -300, bookID: book.id, kind: .credit)
        let other = LedgerAccount(name: "虚构另本账户", openingBalanceMinor: 1_000, bookID: otherBook.id)
        let date = Date(timeIntervalSince1970: 1_799_000_000)
        let sentinel = LedgerEntry(date: date, kind: .income, amountMinor: 77, accountID: other.id,
                                   category: "对照", note: "不参与两次转账", bookID: otherBook.id)
        let document = LedgerDocument(schemaVersion: 11, books: [book, otherBook], accounts: [usd, debit, credit, other],
                                      categories: [], tags: [], entries: [sentinel])
        let path = folder.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: path)
        try persistence.save(document)
        let baseline = try persistence.loadOrSeed()
        let suite = "ApolloCost.USDSavingsCard." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = LedgerStore(fileURL: path, preferences: preferences)
        store.selectBook(book.id)

        func draft(_ from: LedgerAccount, _ to: LedgerAccount, amount: String, note: String) -> EntryDraft {
            let draft = store.makeDraft(kind: .transfer)
            store.selectTransferSourceAccount(from.id, draft: draft)
            draft.toAccountID = to.id
            draft.amountText = amount
            draft.date = date
            draft.note = note
            return draft
        }

        try require(store.balanceMinor(for: usd.id) == 1_000 && store.balanceMinor(for: debit.id) == 10_000,
                    "fixture starts at USD 10 and CNY 100")
        let outward = draft(usd, debit, amount: "2", note: "FXDebit1124-A")
        try require(outward.currencyCode == "USD" && outward.exchangeRate == quote && store.save(outward) == nil,
                    "USD 2 transfer to CNY savings card accepts the source-local rate")
        let first = try requireEntry(store.entries, note: outward.note)
        try require(first.amountMinor == 1_335 && first.originalAmountMinor == 200 && first.exchangeRate == quote &&
                    first.foreignTransfer == LedgerForeignTransfer(destinationCurrencyCode: "CNY",
                        destinationAmountMinor: 1_335, destinationRate: quote),
                    "forward transfer records the original USD 2 and credited CNY 13.35")
        try require(store.balanceMinor(for: usd.id) == 800 && store.balanceMinor(for: debit.id) == 11_335,
                    "forward balances agree with the reference")
        let returning = draft(debit, usd, amount: "7", note: "FXDebit1124-B")
        try require(store.save(returning) == nil, "CNY 7 transfer to USD wallet saves from the savings card")
        let second = try requireEntry(store.entries, note: returning.note)
        try require(second.currencyCode == "CNY" && second.amountMinor == 700 && second.originalAmountMinor == nil &&
                    second.foreignTransfer == LedgerForeignTransfer(destinationCurrencyCode: "USD",
                        destinationAmountMinor: 105, destinationRate: "0.14976567"),
                    "reverse transfer records CNY 7 and a separate USD 1.05 posting")
        try require(store.balanceMinor(for: usd.id) == 905 && store.balanceMinor(for: debit.id) == 10_635 &&
                    store.balanceMinor(for: credit.id) == -300,
                    "round trip ends at USD 9.05 and CNY 106.35 without touching the credit card")
        let saved = try persistence.loadOrSeed()
        try require(saved.accounts == baseline.accounts && saved.books == baseline.books &&
                    saved.entries.filter { $0.bookID == otherBook.id } == baseline.entries,
                    "account definitions and the other ledger's entry retain their original values")
        let totals = LedgerSearchEngine.summary(store.entries, document: saved)
        try require(totals?.income == 0 && totals?.expense == 0, "neither leg creates ordinary income or expense")
        let bytes = try Data(contentsOf: path)
        let withFee = draft(usd, debit, amount: "2", note: "unsupported fee")
        withFee.feeText = "1"
        withFee.feeAccountID = debit.id
        try require(store.save(withFee) != nil && Data(contentsOf: path) == bytes,
                    "unsupported foreign fee is rejected without changing bytes")
        try require(store.save(draft(usd, credit, amount: "2", note: "unsupported USD credit repayment")) != nil &&
                    Data(contentsOf: path) == bytes, "USD credit repayment remains denied without writing")
        let reopened = LedgerStore(fileURL: path, preferences: preferences)
        try require(reopened.storageMessage == nil && reopened.balanceMinor(for: usd.id) == 905 &&
                    reopened.balanceMinor(for: debit.id) == 10_635 && Data(contentsOf: path) == bytes,
                    "reopen preserves both balances and the exact document")
        let backup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1, createdAt: date, ledger: saved, filters: [])
        try require(try LedgerBackupInspector.preview(backup).warnings.isEmpty, "backup preflight accepts both currency snapshots")
        for entry in [second, first] {
            reopened.pendingDeleteID = entry.id
            reopened.deletePendingEntry()
        }
        try require(reopened.balanceMinor(for: usd.id) == 1_000 && reopened.balanceMinor(for: debit.id) == 10_000 &&
                    persistence.loadOrSeed().entries == baseline.entries,
                    "removing only the two test transfers restores opening balances and leaves the other ledger intact")
    }

    private static func requireEntry(_ entries: [LedgerEntry], note: String) throws -> LedgerEntry {
        guard let entry = entries.first(where: { $0.note == note }) else {
            throw NSError(domain: "USDSavingsCardTransfer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing transfer \(note)"])
        }
        return entry
    }

    @MainActor private static func verifyAccountWriteScope() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-account-scope-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "AccountWriteScope", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            checks += 1
            print("PASS: \(label)")
        }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let book = LedgerBook(name: "虚构甲账户", createdAt: date)
        let other = LedgerBook(name: "虚构乙账户", createdAt: date, sortOrder: 1)
        let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 10_000, bookID: book.id)
        let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 20_000, bookID: other.id, sortOrder: 1)
        var hkd = LedgerAccount(name: "虚构港币现金", openingBalanceMinor: 1_000, bookID: book.id, kind: .cash, currencyCode: "HKD", sortOrder: 2)
        hkd.openingCurrencyCode = "HKD"
        hkd.assetValuationRate = "0.85"
        let credit = LedgerAccount(name: "虚构人民币信用卡", openingBalanceMinor: -10_000, bookID: book.id,
                                   kind: .credit, sortOrder: 3, creditLimitMinor: 100_000)
        let category = LedgerCategory(bookID: book.id, name: "虚构购物", kind: .expense)
        let otherCategory = LedgerCategory(bookID: other.id, name: "虚构工资", kind: .income)
        let tag = LedgerTag(bookID: book.id, name: "虚构原标签")
        let otherTag = LedgerTag(bookID: other.id, name: "虚构乙标签")
        let history = LedgerEntry(date: date, kind: .expense, amountMinor: 150, accountID: cash.id,
                                  category: category.name, note: "虚构未选历史报销", bookID: book.id, categoryID: category.id,
                                  isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 150, accountID: cash.id,
                                 sourceExpenseID: history.id, category: "退款", note: "虚构未选历史退款", bookID: book.id,
                                 createdAt: date, updatedAt: date)
        let otherIncome = LedgerEntry(date: date, kind: .income, amountMinor: 250, accountID: otherCash.id,
                                      category: otherCategory.name, note: "虚构乙收入", bookID: other.id, categoryID: otherCategory.id,
                                      tagIDs: [otherTag.id], createdAt: date, updatedAt: date)
        var repayment = LedgerEntry(date: date, kind: .transfer, amountMinor: 170, fromAccountID: hkd.id, toAccountID: credit.id,
                                    category: "还款", note: "虚构港币还款", bookID: book.id, currencyCode: "HKD",
                                    exchangeRate: "0.85", originalAmountMinor: 200, createdAt: date, updatedAt: date)
        repayment.foreignTransfer = LedgerForeignTransfer(destinationCurrencyCode: "CNY", destinationAmountMinor: 170, destinationRate: "0.85")
        let original = LedgerDocument(schemaVersion: 11, books: [book, other], accounts: [cash, otherCash, hkd, credit],
                                      categories: [category, otherCategory], tags: [tag, otherTag],
                                      entries: [history, otherIncome, repayment, refund])
        let file = root.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: file)
        try persistence.save(original)
        let suite = "ApolloCost.AccountWriteScope." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = LedgerStore(fileURL: file, preferences: preferences)
        try require(store.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded &&
                    store.balanceMinor(for: hkd.id) == 800 && store.balanceMinor(for: credit.id) == -9_830,
                    "fixture derives reimbursed history and applies HKD repayment to the CNY card")

        var expected = original
        try require(store.createReplicaAccount(name: "虚构美元储蓄卡", note: "", typeID: "储蓄卡", balanceText: "10",
                                               currencyCode: "USD", ownerBookID: book.id, includesInAssets: true,
                                               selectableForRecords: true, bankName: "中国银行", valuationRate: "7.20") == nil,
                    "create a fictional USD savings account with a verified local rate")
        guard let bank = store.accounts.first(where: { $0.name == "虚构美元储蓄卡" }) else { throw CocoaError(.fileReadCorruptFile) }
        let afterCreate = try persistence.loadOrSeed()
        guard let savedBank = afterCreate.accounts.first(where: { $0.id == bank.id }) else { throw CocoaError(.fileReadCorruptFile) }
        expected.accounts.append(savedBank)
        try require(afterCreate == expected, "account creation only appends the selected account, keeping all original rows in place")
        try require(store.balanceMinor(for: bank.id) == 1_000 && store.assetBalanceMinor(for: bank.id) == 7_200,
                    "new USD account keeps USD 10.00 and base ¥72.00 separate")
        let bankIndex = expected.accounts.count - 1
        try require(store.saveReplicaAccountProfile(bank.id, name: "虚构美元储蓄卡改名", note: "虚构资料", typeID: "储蓄卡",
                                                    balanceText: "10", currencyCode: "USD", ownerBookID: book.id,
                                                    includesInAssets: true, selectableForRecords: true, bankName: "中国银行") == nil,
                    "edit a USD bank profile without manufacturing a balance adjustment")
        expected.accounts[bankIndex].name = "虚构美元储蓄卡改名"
        expected.accounts[bankIndex].note = "虚构资料"
        try require(try persistence.loadOrSeed() == expected, "full account editor changes only the chosen metadata")
        try require(store.saveAccountProfile(bank.id, name: "虚构美元储蓄卡改名", note: "虚构速改", includesInAssets: false,
                                             selectableForRecords: true) == nil, "quick account profile commit succeeds")
        expected.accounts[bankIndex].note = "虚构速改"
        expected.accounts[bankIndex].includesInAssets = false
        try require(try persistence.loadOrSeed() == expected, "quick editor preserves all repayment and history objects")

        try require(store.saveAssetGroup(name: "虚构资产分组") == nil, "create a synthetic asset group")
        let group = store.assetGroups.first!
        expected.assetGroups = [group]
        try require(store.assignAssetGroup(accountID: bank.id, groupID: group.id) == nil, "assign the new bank to the group")
        expected.accounts[bankIndex].assetGroupID = group.id
        try require(try persistence.loadOrSeed() == expected, "group changes touch only group data and the chosen account")
        try require(store.deleteAssetGroup(group.id) == nil, "remove only the new group")
        expected.assetGroups = nil
        expected.accounts[bankIndex].assetGroupID = nil
        try require(try persistence.loadOrSeed() == expected, "group deletion leaves the rest of the ledger byte model intact")
        try require(store.reorderAssetAccounts([credit.id, hkd.id]) == nil, "reorder only the credit card and HKD wallet")
        expected.accounts[2].sortOrder = 3
        expected.accounts[3].sortOrder = 2
        try require(try persistence.loadOrSeed() == expected, "reorder preserves storage order and only changes the selected sort fields")

        try require(store.updateCreditOpeningRecord(credit.id, debtText: "120") == nil, "change the fictional card's original debt")
        expected.accounts[3].openingBalanceMinor = -12_000
        try require(try persistence.loadOrSeed() == expected && store.balanceMinor(for: credit.id) == -11_830 &&
                    store.balanceMinor(for: hkd.id) == 800, "credit opening edit retains the exact posted cross-currency repayment")
        let stable = try Data(contentsOf: file)
        try require(store.deleteAccountSafely(credit.id) != nil && (try Data(contentsOf: file)) == stable,
                    "the card with a linked repayment cannot be deleted")
        let reopened = LedgerStore(fileURL: file, preferences: preferences)
        try require(reopened.balanceMinor(for: hkd.id) == 800 && reopened.balanceMinor(for: credit.id) == -11_830 &&
                    reopened.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded,
                    "reopen retains both native balances and the derived view of historical reimbursement")
        try require(reopened.deleteAccountSafely(bank.id) == nil, "delete only the unlinked fictional USD account")
        expected.accounts.removeLast()
        try require(try persistence.loadOrSeed() == expected, "account removal leaves the prior document and foreign repayment intact")
        try require(store.saveAccountProfile(credit.id, name: "虚构陈旧更新", note: "", includesInAssets: true,
                                             selectableForRecords: true)?.contains("其他会话") == true &&
                    (try persistence.loadOrSeed()) == expected, "stale account edit preserves the document written by the newer session")
        print("PASS: \(checks) targeted account write-scope checks")
    }
}
