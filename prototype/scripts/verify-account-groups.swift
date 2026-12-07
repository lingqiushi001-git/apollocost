import Foundation

final class IsolatedRegressionPreferences: LedgerPreferenceStorage {
    var values: [String: Any] = [:]
    var lastErrorMessage: String? { nil }
    func object(forKey key: String) -> Any? { values[key] }
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        for key in removing { values.removeValue(forKey: key) }
        for (key, value) in updates { values[key] = value }
        return true
    }
}

@main @MainActor enum AccountGroupChecks {
    static func main() throws {
        let testPrefs = IsolatedRegressionPreferences()
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { guard value() else { fatalError(label) }; checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-account-groups-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("fiction.json")
        let book = LedgerBook(name: "虚构分组账本", createdAt: Date(timeIntervalSince1970: 1700000000)), other = LedgerBook(name: "虚构另一账本", createdAt: Date(timeIntervalSince1970: 1700000000))
        let a = LedgerAccount(name: "虚构账户甲", openingBalanceMinor: 10000, bookID: book.id, sortOrder: 2)
        let b = LedgerAccount(name: "虚构账户乙", openingBalanceMinor: 20000, bookID: book.id, kind: .bank, sortOrder: 9)
        let foreign = LedgerAccount(name: "隔离账户", openingBalanceMinor: 30000, bookID: other.id)
        let date = Date(timeIntervalSince1970: 1700000000)
        let entry = LedgerEntry(date: date, kind: .expense, amountMinor: 500, accountID: a.id, category: "虚构", note: "独立分组检验", bookID: book.id, createdAt: date, updatedAt: date)
        let seed = LedgerDocument(books: [book,other], accounts: [a,b,foreign], categories: [], tags: [], entries: [entry])
        try LedgerPersistence(fileURL: path).save(seed)
        let store = LedgerStore(fileURL: path, preferences: testPrefs); store.selectBook(book.id)
        check(store.assetGroups.isEmpty && store.accounts.allSatisfy { $0.assetGroupID == nil && $0.includesInAssets == nil && $0.selectableForRecords == nil }, "legacy remains nil")
        let bytes = try Data(contentsOf: path)
        let archivePath = root.appendingPathComponent("archive.json")
        try LedgerPersistence(fileURL: archivePath).save(seed)
        let archive = LedgerStore(fileURL: archivePath, preferences: testPrefs); archive.selectBook(book.id)
        archive.setAccountArchived(a.id, archived: true)
        check(archive.totalBalanceMinor == 29500 && archive.totalAssetsMinor == 29500 && archive.totalLiabilitiesMinor == 0, "only archive retains included assets")
        check(!archive.visibleAccounts.contains { $0.id == a.id } && !archive.selectableAccounts().contains { $0.id == a.id }, "archive removes account from visible and selectable accounts")
        check(archive.assetTotals(asOf: date.addingTimeInterval(1)).net == 29500 && archive.entries == seed.entries, "archive retains historical assets and exact entries")
        let archivedReload = LedgerStore(fileURL: archivePath, preferences: testPrefs); archivedReload.selectBook(book.id)
        check(archivedReload.accounts.first { $0.id == a.id }?.isArchived == true && archivedReload.totalBalanceMinor == 29500, "only archive retained after reload")
        archive.setAccountArchived(a.id, archived: true, excludeFromAssets: true)
        check(archive.totalBalanceMinor == 20000 && archive.balanceMinor(for: a.id) == 9500 && archive.entries == seed.entries, "archive and exclude changes only asset inclusion")
        archive.setAccountArchived(a.id, archived: false)
        check(archive.accounts.first { $0.id == a.id }?.includesInAssets == false && archive.totalBalanceMinor == 20000, "unarchive preserves explicit asset exclusion")
        check(archive.saveAccountProfile(a.id, name: a.name, note: "", includesInAssets: true, selectableForRecords: true) == nil && archive.totalBalanceMinor == 29500, "restoring inclusion recovers assets without financial writes")
        check(store.saveAssetGroup(name: " ") != nil && store.saveAssetGroup(name: "资金账户") != nil && (try? Data(contentsOf: path)) == bytes, "invalid names no writes")
        check(store.saveAssetGroup(name: "旅行资金") == nil && store.assetGroups.count == 1, "create empty group")
        let group = store.assetGroups[0]
        check(store.saveAssetGroup(name: " 旅行资金 ") != nil, "duplicate rejected")
        check(store.saveAssetGroup(id: UUID(), name: "未知") != nil, "unknown edit rejected")
        check(store.assignAssetGroup(accountID: a.id, groupID: group.id) == nil && store.accounts.first { $0.id == a.id }?.assetGroupID == group.id, "assignment succeeds")
        check(store.assignAssetGroup(accountID: foreign.id, groupID: group.id) != nil && store.assignAssetGroup(accountID: a.id, groupID: UUID()) != nil, "foreign and missing rejected")
        check(store.saveAssetGroup(id: group.id, name: "出行资金") == nil && store.assetGroups[0].id == group.id && store.assetGroups[0].name == "出行资金", "rename stable identity")
        check(store.reorderAssetAccounts([b.id,a.id]) == nil && store.accounts.first { $0.id == b.id }?.sortOrder == 2 && store.accounts.first { $0.id == a.id }?.sortOrder == 9, "reorder keeps global slots")
        check(store.reorderAssetAccounts([a.id,a.id]) != nil && store.reorderAssetAccounts([foreign.id]) != nil, "invalid reorder rejected")
        let reload = LedgerStore(fileURL: path, preferences: testPrefs); reload.selectBook(book.id)
        check(reload.assetGroups == store.assetGroups && reload.accounts == store.accounts, "group and assignment reload")
        check(store.balanceMinor(for: a.id) == 9500 && store.totalBalanceMinor == 29500, "organizing does not change balances")
        check(store.deleteAssetGroup(group.id) == nil && store.assetGroups.isEmpty && store.accounts.allSatisfy { $0.assetGroupID == nil }, "delete preserves accounts returning default")
        let after = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(after.entries == seed.entries && after.books == seed.books && after.accounts.first { $0.id == foreign.id } == foreign, "records books and unrelated account exact")
        var actualA = after.accounts.first { $0.id == a.id }!, actualB = after.accounts.first { $0.id == b.id }!
        actualA.sortOrder = a.sortOrder; actualB.sortOrder = b.sortOrder
        check(actualA == a && actualB == b && after.assetGroups == nil, "only intended order metadata changed")
        check(store.saveAccountProfile(a.id, name: "虚构改名甲", note: "独立备注", includesInAssets: false, selectableForRecords: false) == nil, "profile saves")
        check(store.totalBalanceMinor == 20000 && store.balanceMinor(for: a.id) == 9500, "excluded assets keep exact account balance")
        check(!store.selectableAccounts().contains { $0.id == a.id } && store.selectableAccounts(for: a.id).contains { $0.id == a.id }, "selection excludes new but preserves selected history")
        check(store.makeDraft(kind: .expense).accountID != a.id, "new draft excludes disabled account")
        let historical = store.makeDraft(kind: .expense, editing: entry.id)
        check(historical.accountID == a.id && store.save(historical) == nil, "historical record remains editable")
        let invalid = store.makeDraft(kind: .income);invalid.accountID = a.id;invalid.amountText = "1"
        check(store.save(invalid) != nil, "stale draft cannot bypass disabled account")
        check(store.saveAccountProfile(a.id, name: b.name, note: "", includesInAssets: true, selectableForRecords: true) != nil, "profile duplicate blocked")
        check(store.saveAccountProfile(foreign.id, name: "越界", note: "", includesInAssets: true, selectableForRecords: true) != nil, "profile foreign blocked")
        check(store.saveAccountProfile(a.id, name: a.name, note: "", includesInAssets: true, selectableForRecords: true) == nil && store.totalBalanceMinor == 29500, "profile clear returns defaults")
        let ledgerRows = store.accountLedgerRows(a.id)
        check(ledgerRows.count == 1 && ledgerRows[0].change == -500 && ledgerRows[0].balance == store.balanceMinor(for: a.id), "running balance uses account engine")
        let loadedProfile = LedgerStore(fileURL: path, preferences: testPrefs);loadedProfile.selectBook(book.id)
        check(loadedProfile.accounts.first { $0.id == a.id }?.note == nil && loadedProfile.accounts.first { $0.id == a.id }?.selectableForRecords == nil, "profile defaults reload as nil")
        var edge = seed
        edge.accounts = [LedgerAccount(id: a.id, name: a.name, openingBalanceMinor: -Int64.max, bookID: book.id)]
        edge.entries = [LedgerEntry(date: date, kind: .balanceAdjustment, amountMinor: Int64.max, accountID: a.id, category: "余额调整", note: "独立边界", bookID: book.id, createdAt: date, updatedAt: date)]
        let edgePath = root.appendingPathComponent("edge.json");try LedgerPersistence(fileURL: edgePath).save(edge)
        let edgeStore = LedgerStore(fileURL: edgePath, preferences: testPrefs);edgeStore.selectBook(book.id)
        check(edgeStore.accountLedgerRows(a.id).first?.balance == Int64.max && edgeStore.accountLedgerRows(a.id).first?.change == nil, "extreme reset preserves true balance and marks delta unavailable")
        let exactRows = [LedgerStore.AccountLedgerRow(entry: entry, balance: 0, change: Int64.max), LedgerStore.AccountLedgerRow(entry: entry, balance: 0, change: 1)]
        check(store.accountFlowTotal(exactRows, incoming: true) == nil, "gross monthly flow overflow does not wrap")
        check(store.accountFlowTotal([LedgerStore.AccountLedgerRow(entry: entry, balance: 0, change: Int64.min)], incoming: false) == nil, "minimum signed outflow avoids negation trap")
        check(LedgerAccountType.all.count == 80 && Set(LedgerAccountType.all.map(\.id)).count == 80, "runtime-confirmed account types exclude two group headings")
        check(LedgerAccountType.groups.map { group in LedgerAccountType.all.filter { $0.group == group }.count } == [35,15,18,8,2,2], "all six reference groups preserve corrected runtime counts")
        check(LedgerAccountType.find("应收账户")?.kind == .loan && LedgerAccountType.find("应付账户")?.usesDebtBalance == true && LedgerAccountType.legacy(.loan).title == "应收账户", "removed heading choices remain resolvable for old documents")
        let priorEntries = store.entries
        let invalidBytes = try Data(contentsOf: path)
        check(store.createReplicaAccount(name: "虚构外币", note: "", typeID: "现金钱包", balanceText: "1", currencyCode: "USD", ownerBookID: nil, includesInAssets: true, selectableForRecords: true) != nil && (try? Data(contentsOf: path)) == invalidBytes, "unsupported currency never creates unconverted balance")
        check(store.createReplicaAccount(name: "虚构类型", note: "", typeID: "不存在", balanceText: "0", currencyCode: "CNY", ownerBookID: nil, includesInAssets: true, selectableForRecords: true) != nil, "unknown account type rejected")
        check(store.createReplicaAccount(name: "虚构重复", note: "", typeID: "现金钱包", balanceText: "1.234", currencyCode: "CNY", ownerBookID: nil, includesInAssets: true, selectableForRecords: true) != nil, "invalid precision does not write")
        let extremeBytes = try Data(contentsOf: path)
        check(store.createReplicaAccount(name: "虚构溢出保护", note: "", typeID: "现金钱包", balanceText: Money.inputString(Int64.max), currencyCode: "CNY", ownerBookID: nil, includesInAssets: true, selectableForRecords: true) != nil && (try? Data(contentsOf: path)) == extremeBytes, "new global balance cannot overflow any book asset sum")
        check(store.createReplicaAccount(name: "虚构全局钱包", note: "独立备注", typeID: "支付宝", balanceText: "-12.34", currencyCode: "CNY", ownerBookID: nil, includesInAssets: true, selectableForRecords: false) == nil, "create signed global account atomically")
        let global = store.accounts.first { $0.name == "虚构全局钱包" }!
        check(global.openingBalanceMinor == -1234 && global.typeIdentifier == "支付宝" && global.kind == .wallet && global.note == "独立备注" && global.visibleInAllBooks == true && global.sharedAcrossBooks == true, "create preserves selected type and scope metadata")
        check(store.totalBalanceMinor == 28266 && !store.selectableAccounts().contains { $0.id == global.id } && store.entries == priorEntries, "global account contributes once and creation makes no transaction")
        let reloaded = LedgerStore(fileURL: path, preferences: testPrefs);reloaded.selectBook(other.id)
        check(reloaded.accounts.contains { $0.id == global.id } && reloaded.totalBalanceMinor == 28766, "global account appears and counts in another book")
        check(store.createReplicaAccount(name: "虚构另一账本充值", note: "", typeID: "公交卡", balanceText: "20", currencyCode: "CNY", ownerBookID: other.id, includesInAssets: false, selectableForRecords: true) == nil && !store.accounts.contains { $0.name == "虚构另一账本充值" }, "specific owner does not leak to active book")
        let another = LedgerStore(fileURL: path, preferences: testPrefs);another.selectBook(other.id)
        check(another.accounts.contains { $0.name == "虚构另一账本充值" && $0.kind == .prepaid && $0.includesInAssets == false }, "local account scope and flags survive restart")
        check(store.deleteAccountSafely(a.id) != nil && store.entries == priorEntries, "referenced account deletion preserves ledger")
        check(store.deleteAccountSafely(global.id) == nil && !store.accounts.contains { $0.id == global.id } && store.totalBalanceMinor == 29500, "empty account deletion restores totals without rewriting history")
        let signed = EntryDraft(kind: .transfer, accounts: []);signed.allowsSignedAmount = true
        check(signed.replicaOperationKey(.subtract, alternate: .divide) == nil && signed.amountText == "-", "balance keypad accepts leading minus")
        signed.appendAmountKey("1");signed.appendAmountKey(".");signed.appendAmountKey("2")
        check(signed.amountText == "-1.2", "signed keypad retains digits and decimal")
        check(signed.beginAmountCalculation(.subtract) == nil, "signed operand begins calculation")
        signed.setAmountText("2.3")
        check(signed.finishAmountCalculation() == nil && Money.parseSignedMinorUnits(signed.amountText) == -350, "balance subtraction supports negative result")
        let ordinary = EntryDraft(kind: .transfer, accounts: []);ordinary.setAmountText("1");_ = ordinary.beginAmountCalculation(.subtract);ordinary.setAmountText("2")
        check(ordinary.finishAmountCalculation() != nil, "ordinary record calculator still rejects negative amount")
        let countedPath = root.appendingPathComponent("counted.json");try LedgerPersistence(fileURL: countedPath).save(seed)
        let counted = LedgerStore(fileURL: countedPath, preferences: testPrefs);counted.selectBook(book.id)
        check(counted.recordBalanceAdjustment(accountID: a.id, targetBalanceText: "100", note: "", countsAsIncomeExpense: true) == nil && counted.balanceMinor(for: a.id) == 10000, "counted positive adjustment reaches target balance")
        let adjustmentIncome = counted.entries.first { $0.kind == .income && $0.category == "余额调整" }
        check(adjustmentIncome?.amountMinor == 500 && adjustmentIncome?.categoryID != nil, "positive difference creates actual categorized income")
        check(counted.recordBalanceAdjustment(accountID: a.id, targetBalanceText: "80", note: "", countsAsIncomeExpense: true) == nil && counted.balanceMinor(for: a.id) == 8000, "counted negative adjustment reaches target balance")
        check(counted.entries.contains { $0.kind == .expense && $0.category == "余额调整" && $0.amountMinor == 2000 && $0.categoryID != nil }, "negative difference creates actual categorized expense")
        let incomeExpenseCount = counted.entries.filter { $0.kind == .income || $0.kind == .expense }.count
        check(counted.recordBalanceAdjustment(accountID: a.id, targetBalanceText: "70", note: "") == nil && counted.balanceMinor(for: a.id) == 7000 && counted.entries.filter { $0.kind == .income || $0.kind == .expense }.count == incomeExpenseCount, "default adjustment keeps income expense unchanged")
        let noChangeCount = counted.entries.count
        check(counted.recordBalanceAdjustment(accountID: a.id, targetBalanceText: "70", note: "", countsAsIncomeExpense: true) == nil && counted.entries.count == noChangeCount, "zero counted difference adds no fictitious income")
        let edgeBefore = edgeStore.entries
        check(edgeStore.recordBalanceAdjustment(accountID: a.id, targetBalanceText: Money.inputString(-Int64.max), note: "", countsAsIncomeExpense: true) != nil && edgeStore.entries == edgeBefore, "counted difference overflow never wraps or writes")
        let editPath = root.appendingPathComponent("editor.json");try LedgerPersistence(fileURL: editPath).save(seed)
        let editor = LedgerStore(fileURL: editPath, preferences: testPrefs);editor.selectBook(book.id)
        check(editor.saveReplicaAccountProfile(a.id, name: a.name, note: "", typeID: "现金钱包", balanceText: "95", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil && editor.entries.count == 1 && editor.accounts.first { $0.id == a.id }?.typeIdentifier == nil, "no-op editor preserves legacy metadata and adds no balance event")
        check(editor.saveReplicaAccountProfile(a.id, name: "虚构编辑账户", note: "虚构资料", typeID: "储蓄卡", balanceText: "100", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: false, selectableForRecords: false) == nil, "whole editor saves atomically")
        let edited = editor.accounts.first { $0.id == a.id }!
        check(edited.kind == .bank && edited.typeIdentifier == "储蓄卡" && edited.note == "虚构资料" && edited.includesInAssets == false && edited.selectableForRecords == false && editor.balanceMinor(for: a.id) == 10000, "type note flags and balance match submitted draft")
        check(editor.entries.contains(entry) && editor.entries.contains { $0.kind == .balanceAdjustment && $0.accountID == a.id && $0.amountMinor == 10000 }, "balance edit appends reset event and preserves original bill")
        let editorBytes = try Data(contentsOf: editPath)
        check(editor.saveReplicaAccountProfile(a.id, name: "无效归属", note: "", typeID: "储蓄卡", balanceText: "100", currencyCode: "CNY", ownerBookID: other.id, includesInAssets: true, selectableForRecords: true) != nil && (try? Data(contentsOf: editPath)) == editorBytes, "scope narrowing cannot hide referenced account from original bills")
        check(editor.saveReplicaAccountProfile(a.id, name: "虚构编辑账户", note: "虚构资料", typeID: "储蓄卡", balanceText: "100", currencyCode: "CNY", ownerBookID: nil, includesInAssets: false, selectableForRecords: false) == nil && editor.entries.count == 2, "global visibility edit does not rewrite historical bills")
        let readEditor = LedgerStore(fileURL: editPath, preferences: testPrefs);readEditor.selectBook(other.id)
        check(readEditor.accounts.first { $0.id == a.id }?.visibleInAllBooks == true && readEditor.balanceMinor(for: a.id) == 10000, "edited global scope and correct balance reload in another book")
        var sharedSeed = seed;sharedSeed.accounts[0].sharedAcrossBooks = true
        sharedSeed.entries.append(LedgerEntry(date: date, kind: .income, amountMinor: 100, accountID: a.id, category: "虚构跨本", note: "", bookID: other.id, createdAt: date, updatedAt: date))
        let sharedPath = root.appendingPathComponent("legacy-shared.json");try LedgerPersistence(fileURL: sharedPath).save(sharedSeed)
        let sharedEditor = LedgerStore(fileURL: sharedPath, preferences: testPrefs);sharedEditor.selectBook(book.id)
        check(sharedEditor.saveReplicaAccountProfile(a.id, name: a.name, note: "备注", typeID: "现金钱包", balanceText: "96", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil && sharedEditor.accounts.first { $0.id == a.id }?.sharedAcrossBooks == true, "note edit preserves historical sharing without narrowing scope")
        let cardPath = root.appendingPathComponent("credit-card.json");try LedgerPersistence(fileURL: cardPath).save(seed)
        let cardStore = LedgerStore(fileURL: cardPath, preferences: testPrefs);cardStore.selectBook(book.id)
        check(cardStore.createReplicaAccount(name: "虚构信用卡", note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, bankName: "中国银行", creditLimitText: "1000", billingDay: 12, dueDay: 30, billingIncludesSameDay: true) == nil, "create bank credit card with observed debt input semantics")
        let card = cardStore.accounts.first { $0.name == "虚构信用卡" }!
        check(card.openingBalanceMinor == -12345 && card.bankName == "中国银行" && card.creditLimitMinor == 100000 && card.billingDay == 12 && card.dueDay == 30 && card.billingIncludesSameDay == true, "debt, bank and credit configuration stored without treating debt as asset")
        check(cardStore.estimatedCreditAvailableMinor(for: card.id) == 87655, "stored credit settings feed existing available credit logic")
        let cardReload = LedgerStore(fileURL: cardPath, preferences: testPrefs);cardReload.selectBook(book.id)
        let bankEncoder = JSONEncoder();bankEncoder.outputFormatting = [.sortedKeys];bankEncoder.dateEncodingStrategy = .iso8601
        check((try? bankEncoder.encode(cardReload.accounts.first { $0.id == card.id })) == (try? bankEncoder.encode(Optional(card))), "bank credit metadata survives complete serialized encode decode")
        let cardBytes = try Data(contentsOf: cardPath)
        check(cardStore.createReplicaAccount(name: "虚构错误银行", note: "", typeID: "储蓄卡", balanceText: "0", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, bankName: "不存在的银行") != nil && (try? Data(contentsOf: cardPath)) == cardBytes, "unknown bank fails without writing")
        check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, bankName: "中国银行", creditLimitText: "1000", billingDay: 0) != nil, "invalid statement day rejected")
        check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, bankName: "中国银行", creditLimitText: "1000", billingDay: 12, dueDay: 20, dueAfterDays: 10) != nil, "fixed and relative due rules cannot conflict")
        check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, bankName: "中国银行", creditLimitText: "1000", billingDay: 12, dueAfterDays: 20) == nil && cardStore.accounts.first { $0.id == card.id }?.dueDay == nil && cardStore.accounts.first { $0.id == card.id }?.dueAfterDays == 20 && cardStore.entries.count == 1, "relative due rule saves and unchanged debt adds no balance event")
        let dayBoundaryBytes = try Data(contentsOf: cardPath)
        check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, dueAfterDays: 32) != nil && (try? Data(contentsOf: cardPath)) == dayBoundaryBytes, "relative day above shipped 31-day maximum rejected without writes")
        check(cardStore.createReplicaAccount(name: "虚构超界日期", note: "", typeID: "信用卡", balanceText: "0", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, dueAfterDays: 365) != nil && (try? Data(contentsOf: cardPath)) == dayBoundaryBytes, "creation cannot retain previously assumed 365-day maximum")
        check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, billingDay: 31, dueAfterDays: 31, repaymentReminderMinuteOfDay: 1439) == nil && cardStore.entries.count == 1, "month-end day, relative maximum and 23:59 save without accounting event")
        let timeReload = LedgerStore(fileURL: cardPath, preferences: testPrefs);timeReload.selectBook(book.id)
        check(timeReload.accounts.first { $0.id == card.id }?.repaymentReminderMinuteOfDay == 1439 && timeReload.accounts.first { $0.id == card.id }?.billingDay == 31 && timeReload.accounts.first { $0.id == card.id }?.dueAfterDays == 31, "credit day boundary and time configuration reload")
        let timeBytes = try Data(contentsOf: cardPath)
        for invalidTime in [-1, 1440] { check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, repaymentReminderMinuteOfDay: invalidTime) != nil && (try? Data(contentsOf: cardPath)) == timeBytes, "out-of-day reminder time rejected atomically") }
        check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, repaymentReminderMinuteOfDay: 0) == nil && cardStore.accounts.first { $0.id == card.id }?.repaymentReminderMinuteOfDay == 0, "midnight remains distinct from missing/default reminder time")
        check(cardStore.saveReplicaAccountProfile(card.id, name: card.name, note: "", typeID: "信用卡", balanceText: "123.45", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, repaymentReminderMinuteOfDay: 480) == nil && cardStore.accounts.first { $0.id == card.id }?.repaymentReminderMinuteOfDay == nil, "default 08:00 keeps optional legacy representation")

        let repaymentPath = root.appendingPathComponent("repayment.json")
        try Data(contentsOf: cardPath).write(to: repaymentPath)
        let repayment = LedgerStore(fileURL: repaymentPath, preferences: testPrefs);repayment.selectBook(book.id)
        let repaymentBytes = try Data(contentsOf: repaymentPath)
        let repaymentDraft = repayment.makeRepaymentDraft(accountID: card.id)
        check(repaymentDraft.kind == .transfer && repaymentDraft.fromAccountID == nil && repaymentDraft.toAccountID == card.id && repaymentDraft.amountText.isEmpty, "repayment starts blank with only credit destination selected")
        check(repaymentDraft.feeAccountID == nil && repaymentDraft.discountAccountID == nil && (try? Data(contentsOf: repaymentPath)) == repaymentBytes, "opening or canceling repayment cannot write")
        check(repayment.repaymentAmountMinor(for: card.id) == 12345 && repayment.repaymentAmountMinor(for: a.id) == nil, "all repayment is current credit debt only")
        check(repayment.makeRepaymentDraft(accountID: UUID()).toAccountID == nil, "missing credit is never silently replaced")
        repaymentDraft.amountText = "25"
        repaymentDraft.toAccountID = nil
        check(repayment.save(repaymentDraft) != nil && (try? Data(contentsOf: repaymentPath)) == repaymentBytes, "transfer without either endpoint fails without writes")
        repaymentDraft.toAccountID = card.id
        repaymentDraft.fromAccountID = a.id
        let repaymentNet = repayment.totalBalanceMinor
        check(repayment.save(repaymentDraft) == nil, "repayment uses normal validated transfer save")
        check(repayment.balanceMinor(for: a.id) == 7000 && repayment.balanceMinor(for: card.id) == -9845 && repayment.totalBalanceMinor == repaymentNet, "repayment moves both balances and preserves net assets")
        check(repayment.entries.filter { $0.kind == .income || $0.kind == .expense } == seed.entries && repayment.entries.filter { $0.kind == .transfer }.count == 1, "principal does not create false income or expense")
        check(repayment.repaymentAmountMinor(for: card.id) == 9845 && repayment.estimatedCreditAvailableMinor(for: card.id) == nil, "remaining debt updates independently of unset limit")
        let repayReload = LedgerStore(fileURL: repaymentPath, preferences: testPrefs);repayReload.selectBook(book.id)
        check(repayReload.balanceMinor(for: card.id) == -9845 && (try? bankEncoder.encode(repayReload.entries)) == (try? bankEncoder.encode(repayment.entries)), "repayment balances and persisted fields survive reload")
        let full = repayment.makeRepaymentDraft(accountID: card.id);full.fromAccountID = b.id;full.amountText = Money.inputString(repayment.repaymentAmountMinor(for: card.id)!)
        check(repayment.save(full) == nil && repayment.balanceMinor(for: card.id) == 0 && repayment.repaymentAmountMinor(for: card.id) == 0, "all repayment settles debt with no residual minor unit")
        let excess = repayment.makeRepaymentDraft(accountID: card.id);excess.fromAccountID = b.id;excess.amountText = "1"
        check(repayment.save(excess) == nil && repayment.balanceMinor(for: card.id) == 100 && repayment.repaymentAmountMinor(for: card.id) == 0, "credit overpayment is a positive balance and cannot become negative repayment")
        let repayExact = try LedgerPersistence(fileURL: repaymentPath).loadOrSeed()
        check(repayExact.books == seed.books && repayExact.accounts.first { $0.id == foreign.id } == foreign && repayExact.entries.contains(entry), "repayment preserves unrelated book account and original expense")

        var billingCalendar = Calendar(identifier: .gregorian);billingCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let billingPolicy = CreditBillingCalendar(calendar: billingCalendar)
        func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date { billingCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))! }
        var datedCard = card;datedCard.billingDay = 11;datedCard.dueDay = 21;datedCard.dueAfterDays = nil;datedCard.billingIncludesSameDay = nil
        let nov13 = localDate(2026, 11, 13, 12)
        check(billingPolicy.dueDescription(account: datedCard, asOf: nov13) == "8天后还款", "observed reference November13 fixed21 gives eight calendar days")
        check(billingPolicy.nextDueDate(account: datedCard, asOf: localDate(2026, 11, 21, 23)) == localDate(2026, 11, 21), "due date remains today throughout due day")
        check(billingPolicy.nextDueDate(account: datedCard, asOf: localDate(2026, 11, 22)) == localDate(2026, 12, 21), "past fixed due date rolls into following month")
        check(billingPolicy.statementMonth(containing: nov13, account: datedCard) == localDate(2026, 12, 1), "observed November13 belongs to December statement")
        let decemberCycle = billingPolicy.interval(statementMonth: localDate(2026, 12, 1), account: datedCard)!
        check(decemberCycle.start == localDate(2026, 11, 11) && decemberCycle.end == localDate(2026, 12, 11), "observed December statement spans November11 through December10")
        check(billingPolicy.statementMonth(containing: localDate(2026, 11, 11), account: datedCard) == localDate(2026, 12, 1), "excluded same-day boundary belongs to next statement")
        datedCard.billingIncludesSameDay = true
        check(billingPolicy.statementMonth(containing: localDate(2026, 11, 11, 23), account: datedCard) == localDate(2026, 11, 1) && billingPolicy.statementMonth(containing: localDate(2026, 11, 12), account: datedCard) == localDate(2026, 12, 1), "same-day switch includes complete billing day only")
        datedCard.billingDay = 31;datedCard.dueDay = 31;datedCard.billingIncludesSameDay = nil
        check(billingPolicy.nextDueDate(account: datedCard, asOf: localDate(2028, 2, 1)) == localDate(2028, 2, 29), "leap February clamps month-end due day")
        check(billingPolicy.nextDueDate(account: datedCard, asOf: localDate(2027, 2, 1)) == localDate(2027, 2, 28), "nonleap February clamps month-end due day")
        let marchCycle = billingPolicy.interval(statementMonth: localDate(2027, 3, 1), account: datedCard)!
        check(marchCycle.start == localDate(2027, 2, 28) && marchCycle.end == localDate(2027, 3, 31), "month-end periods avoid skipped February and DST hour drift")
        datedCard.dueDay = nil;datedCard.dueAfterDays = 31
        check(billingPolicy.nextDueDate(account: datedCard, asOf: localDate(2027, 3, 1)) == localDate(2027, 3, 3), "relative31 uses calendar days after clamped January31")
        datedCard.billingDay = nil
        check(billingPolicy.interval(statementMonth: nov13, account: datedCard) == nil && billingPolicy.nextDueDate(account: datedCard, asOf: nov13) == nil, "incomplete relative configuration does not invent dates")
        datedCard.dueDay = 0
        check(billingPolicy.nextDueDate(account: datedCard, asOf: nov13) == nil, "invalid imported day cannot produce a misleading countdown")

        var billingCard = card;billingCard.openingBalanceMinor = 0;billingCard.openingBalanceDate = localDate(2026, 10, 1);billingCard.billingDay = 11;billingCard.dueDay = 21;billingCard.dueAfterDays = nil;billingCard.billingIncludesSameDay = nil
        let billedCharge = LedgerEntry(date: localDate(2026, 11, 10, 12), kind: .expense, amountMinor: 10000, accountID: billingCard.id, category: "虚构消费", note: "已出账", bookID: book.id, createdAt: date, updatedAt: date)
        let unbilledCharge = LedgerEntry(date: localDate(2026, 11, 12, 12), kind: .expense, amountMinor: 2000, accountID: billingCard.id, category: "虚构消费", note: "未出账", bookID: book.id, createdAt: date, updatedAt: date)
        var paid = LedgerEntry(date: localDate(2026, 11, 13, 9), kind: .transfer, amountMinor: 2500, accountID: nil, category: "账户互转", note: "虚构部分还款", bookID: book.id, createdAt: date, updatedAt: date);paid.fromAccountID = a.id;paid.toAccountID = billingCard.id
        let billingPath = root.appendingPathComponent("billing.json")
        let billingSeed = LedgerDocument(books: [book,other], accounts: [a,b,foreign,billingCard], categories: [], tags: [], entries: [billedCharge,unbilledCharge,paid])
        try LedgerPersistence(fileURL: billingPath).save(billingSeed)
        let billingStore = LedgerStore(fileURL: billingPath, preferences: testPrefs);billingStore.selectBook(book.id)
        check(billingStore.creditStatementOutstandingMinor(for: billingCard.id, asOf: nov13, calendar: billingCalendar) == 7500 && billingStore.balanceMinor(for: billingCard.id) == -9500, "current statement excludes new charges and subtracts subsequent repayment")
        check(billingStore.creditStatementOutstandingMinor(for: billingCard.id, asOf: localDate(2026, 11, 10, 23), calendar: billingCalendar) == 0, "charges before upcoming bill do not populate previous closed statement")
        check(billingStore.creditStatementOutstandingMinor(for: a.id, asOf: nov13, calendar: billingCalendar) == nil, "cash has no fabricated credit statement")
        let billReadBytes = try Data(contentsOf: billingPath)
        _ = billingStore.creditStatementOutstandingMinor(for: billingCard.id, asOf: nov13, calendar: billingCalendar)
        check((try? Data(contentsOf: billingPath)) == billReadBytes, "statement calculation is read-only")
        let currentDraft = billingStore.makeRepaymentDraft(accountID: billingCard.id, initialAmountMinor: billingStore.creditStatementOutstandingMinor(for: billingCard.id, asOf: nov13, calendar: billingCalendar))
        check(currentDraft.amountText == "75" && currentDraft.toAccountID == billingCard.id && currentDraft.fromAccountID == nil, "current statement repayment pre-fills outstanding75 rather than total95")
        check(billingStore.makeRepaymentDraft(accountID: billingCard.id).amountText.isEmpty, "regular header repayment keeps empty amount")
        check(billingStore.creditUnbilledChargesMinor(for: billingCard.id, asOf: nov13, calendar: billingCalendar) == 2000, "unbilled charges exclude repayment of previous statement")
        let overpaidBillPath = root.appendingPathComponent("overpaid-bill.json")
        var overpaidBillSeed = billingSeed;overpaidBillSeed.entries[2].amountMinor = 13000
        try LedgerPersistence(fileURL: overpaidBillPath).save(overpaidBillSeed)
        let overpaidBill = LedgerStore(fileURL: overpaidBillPath, preferences: testPrefs);overpaidBill.selectBook(book.id)
        check(overpaidBill.balanceMinor(for: billingCard.id) == 1000 && overpaidBill.creditStatementOutstandingMinor(for: billingCard.id, asOf: nov13, calendar: billingCalendar) == 0, "overpayment makes positive credit balance and settles closed statement")
        check(overpaidBill.creditUnbilledChargesMinor(for: billingCard.id, asOf: nov13, calendar: billingCalendar) == 2000, "unbilled subtotal remains twenty despite credit positive balance")
        check(overpaidBill.makeRepaymentDraft(accountID: billingCard.id, initialAmountMinor: 2000).amountText == "20" && overpaidBill.repaymentAmountMinor(for: billingCard.id) == 0, "unbilled repayment and all-debt repayment remain distinct")
        var availableSeed = overpaidBillSeed
        availableSeed.accounts[availableSeed.accounts.firstIndex { $0.id == billingCard.id }!].creditLimitMinor = 10000
        let availablePath = root.appendingPathComponent("available.json");try LedgerPersistence(fileURL: availablePath).save(availableSeed)
        let availableStore = LedgerStore(fileURL: availablePath, preferences: testPrefs);availableStore.selectBook(book.id)
        check(availableStore.estimatedCreditAvailableMinor(for: billingCard.id) == 11000, "source-confirmed overpayment adds to available credit instead of capping at limit")
        availableSeed.entries = billingSeed.entries;availableSeed.accounts[availableSeed.accounts.firstIndex { $0.id == billingCard.id }!].creditLimitMinor = 8000
        let overLimitPath = root.appendingPathComponent("over-limit.json");try LedgerPersistence(fileURL: overLimitPath).save(availableSeed)
        let overLimitStore = LedgerStore(fileURL: overLimitPath, preferences: testPrefs);overLimitStore.selectBook(book.id)
        check(overLimitStore.estimatedCreditAvailableMinor(for: billingCard.id) == -1500, "static source arithmetic preserves negative available credit when debt exceeds limit")



        check(billingStore.updateCreditOpeningRecord(billingCard.id, debtText: "5") == nil && billingStore.balanceMinor(for: billingCard.id) == -10000 && billingStore.entries == billingSeed.entries, "editing initial debt updates opening amount without fictitious income or reset record")
        check(billingStore.updateCreditOpeningRecord(billingCard.id, date: localDate(2026, 10, 2)) == nil && billingStore.entries == billingSeed.entries, "editing opening date preserves transactions exactly")
        let initialEditBytes = try Data(contentsOf: billingPath)
        check(billingStore.updateCreditOpeningRecord(billingCard.id, date: localDate(2026, 11, 11)) != nil && (try? Data(contentsOf: billingPath)) == initialEditBytes, "moving opening after existing transaction cannot silently hide history")
        check(billingStore.updateCreditOpeningRecord(foreign.id, debtText: "1") != nil && billingStore.updateCreditOpeningRecord(a.id, debtText: "1") != nil && (try? Data(contentsOf: billingPath)) == initialEditBytes, "foreign and cash cannot enter credit opening editor")
        check(billingStore.updateCreditOpeningRecord(billingCard.id, debtText: "1.234") != nil && (try? Data(contentsOf: billingPath)) == initialEditBytes, "invalid opening precision fails atomically")
        check(billingStore.updateCreditOpeningRecord(billingCard.id, deleting: true) == nil && billingStore.accounts.first { $0.id == billingCard.id }?.openingBalanceMinor == 0 && billingStore.accounts.first { $0.id == billingCard.id }?.openingRecordDeleted == true, "observed opening deletion clears initial debt and hides creation record")
        check(billingStore.balanceMinor(for: billingCard.id) == -9500 && billingStore.entries == billingSeed.entries, "deleting opening keeps subsequent charges and repayments")
        let openingReload = LedgerStore(fileURL: billingPath, preferences: testPrefs);openingReload.selectBook(book.id)
        check(openingReload.accounts.first { $0.id == billingCard.id }?.openingRecordDeleted == true && openingReload.balanceMinor(for: billingCard.id) == -9500, "removed opening record survives restart")
        let deletedOpeningBytes = try Data(contentsOf: billingPath)
        check(billingStore.updateCreditOpeningRecord(billingCard.id, debtText: "1") != nil && (try? Data(contentsOf: billingPath)) == deletedOpeningBytes, "deleted opening cannot be edited through stale detail")
        let billingFinal = try LedgerPersistence(fileURL: billingPath).loadOrSeed()
        func identityData<T: Encodable & Identifiable>(_ values: [T]) -> Data? where T.ID == UUID { try? bankEncoder.encode(values.sorted { $0.id.uuidString < $1.id.uuidString }) }
        check(identityData(billingFinal.books) == identityData(billingSeed.books) && identityData(billingFinal.entries) == identityData(billingSeed.entries) && identityData(billingFinal.accounts.filter { $0.id != billingCard.id }) == identityData(billingSeed.accounts.filter { $0.id != billingCard.id }), "opening modifications preserve every persisted unrelated field by identity")

        let zeroHistoryPath = root.appendingPathComponent("zero-credit-history.json");try LedgerPersistence(fileURL: zeroHistoryPath).save(seed)
        let zeroHistory = LedgerStore(fileURL: zeroHistoryPath, preferences: testPrefs);zeroHistory.selectBook(book.id)
        check(zeroHistory.createReplicaAccount(name: "虚构零欠款补记", note: "", typeID: "信用卡", balanceText: "0", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, bankName: "工商银行", creditLimitText: "100", billingDay: 11, dueDay: 21) == nil, "create zero-debt credit for backdated charge")
        let zeroCredit = zeroHistory.accounts.first { $0.name == "虚构零欠款补记" }!
        let zeroHistoryDraft = zeroHistory.makeDraft(kind: .expense, defaultAccountID: zeroCredit.id);zeroHistoryDraft.amountText = "10";zeroHistoryDraft.date = localDate(2026,11,10,12)
        check(zeroHistory.save(zeroHistoryDraft) == nil && zeroHistory.balanceMinor(for: zeroCredit.id) == -1000, "zero-debt creation does not suppress a charge before account creation")
        check(zeroHistory.creditStatementOutstandingMinor(for: zeroCredit.id, asOf: nov13, calendar: billingCalendar) == 1000 && zeroCredit.openingBalanceDate == .distantPast, "backdated source-equivalent charge appears in closed statement without synthetic zero creation row")

        let payablePath = root.appendingPathComponent("payable.json");try LedgerPersistence(fileURL: payablePath).save(seed)
        let payableStore = LedgerStore(fileURL: payablePath, preferences: testPrefs);payableStore.selectBook(book.id)
        let payableBefore = try Data(contentsOf: payablePath)
        check(payableStore.createReplicaAccount(name: "虚构分组标题", note: "", typeID: "应付账户", balanceText: "1", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) != nil && (try? Data(contentsOf: payablePath)) == payableBefore, "group heading is not a new selectable account type")
        check(payableStore.createReplicaAccount(name: "虚构其他应付", note: "", typeID: "其他应付", balanceText: "12.34", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil, "create positive payable input")
        let payable = payableStore.accounts.first { $0.name == "虚构其他应付" }!
        check(payable.openingBalanceMinor == -1234 && payable.kind == .loan && payableStore.totalLiabilitiesMinor == 1234 && payableStore.totalBalanceMinor == 28266, "payable input creates liability instead of fictitious asset")
        check(payableStore.createReplicaAccount(name: "虚构其他应收", note: "", typeID: "其他应收", balanceText: "12.34", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil && payableStore.accounts.first { $0.name == "虚构其他应收" }?.openingBalanceMinor == 1234 && payableStore.totalBalanceMinor == 29500, "matching receivable input increases assets with opposite sign")
        let payableReload = LedgerStore(fileURL: payablePath, preferences: testPrefs);payableReload.selectBook(book.id)
        check(payableReload.accounts.first { $0.id == payable.id }?.openingBalanceMinor == -1234 && payableReload.entries == seed.entries, "payable sign survives reload without inventing income or expense")
        check(payableStore.saveReplicaAccountProfile(payable.id, name: payable.name, note: "", typeID: "其他应付", balanceText: "12.34", currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil && payableStore.entries == seed.entries && payableStore.balanceMinor(for: payable.id) == -1234, "no-op payable editing preserves debt without reset transaction")

        let current = store.accounts
        let categoriesBeforeFailure = store.categories, entriesBeforeFailure = store.entries
        try FileManager.default.removeItem(at: path);try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        check(store.saveAssetGroup(name: "失败草稿") != nil && store.assetGroups.isEmpty && store.accounts == current, "save failure never published")
        check(store.recordBalanceAdjustment(accountID: a.id, targetBalanceText: "100", note: "", countsAsIncomeExpense: true) != nil && store.categories == categoriesBeforeFailure && store.entries == entriesBeforeFailure, "counted adjustment save failure restores categories and entries together")
        print("PASS: \(checks) isolated account group checks")
    }
}
