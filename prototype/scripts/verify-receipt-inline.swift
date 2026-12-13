import Foundation

@main @MainActor enum ReceiptInlineChecks {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { precondition(value(), label); checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-receipt-inline-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = LedgerBook(name: "实验报销字段"), other = LedgerBook(name: "实验隔离不变")
        let a = LedgerAccount(name: "实验垫付A", openingBalanceMinor: 10000, bookID: book.id)
        let b = LedgerAccount(name: "实验入账B", openingBalanceMinor: 0, bookID: book.id)
        let category = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        let date = Date(timeIntervalSinceNow: -3600)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 1000, accountID: a.id, category: category.name, note: "实验BD原支出", bookID: book.id, categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
        let untouched = LedgerEntry(date: date, kind: .income, amountMinor: 77, category: "实验隔离", note: "实验不能改动", bookID: other.id)
        let seed = LedgerDocument(books: [book,other], accounts: [a,b], categories: [category], tags: [], entries: [expense,untouched])
        let file = root.appendingPathComponent("inline.json")
        try LedgerPersistence(fileURL: file).save(seed)
        var store = LedgerStore(fileURL: file); store.selectBook(book.id)
        check(store.applyReimbursement(expenseID: expense.id, amountText: "10", date: Date(timeIntervalSinceNow: -1800), accountID: a.id, remainderPolicy: .closeRemainder, note: "实验BD入账", splitsPendingRemainder: true) == nil, "create actual full single receipt")
        let settled = try LedgerPersistence(fileURL: file).loadOrSeed()
        let receipt = settled.entries.first { $0.isClaimIncome(for: expense.id) }!, parent = settled.entries.first { $0.id == expense.id }!
        store = LedgerStore(fileURL:file);store.selectBook(book.id)
        func update(_ amount: String, _ account: UUID?, date: Date? = nil, note: String? = nil) -> String? {
            let current = store.entries.first { $0.id == receipt.id }!
            return store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: amount, accountID: account, date: date ?? current.date, note: note ?? current.note)
        }
        func adjustment() -> LedgerEntry? { store.entries.first { $0.reimbursementAdjustmentReceiptID == receipt.id } }
        func stats() -> (income: Int64, expense: Int64) { store.incomeExpenseStatistics(from: date.addingTimeInterval(-86400), to: Date().addingTimeInterval(86400)) }
        let before = try Data(contentsOf: file)
        check(update("10",a.id) == nil && (try? Data(contentsOf:file)) == before, "no-op exact bytes")
        check(update("8",a.id) == nil, "source BD full10 to receipt8")
        check(adjustment()?.kind == .expense && adjustment()?.amountMinor == 200 && adjustment()?.accountID == a.id, "underpaid statistical expense2 on original endpoint")
        check(adjustment()?.categoryID == category.id && adjustment()?.date == parent.date.addingTimeInterval(1), "underpaid difference retains source category and date")
        check(store.entries.first { $0.id == expense.id } == parent, "settled source principal and complete identity unchanged")
        check(store.balanceMinor(for:a.id) == 9800 && store.balanceMinor(for:b.id) == 0, "underpayment cash counts once")
        check(stats().expense == 200 && stats().income == 0, "only difference counts ordinary spending")
        check(store.entries.first { $0.id == parent.id }?.reimbursementBadge(in:store.entries) == "报销入账 ¥8.00", "underpaid settled row displays actual receipt badge")
        check(store.entries.first { $0.id == parent.id }?.reimbursementBadge(in:store.entries, forSearch:true) == "已报销 ¥8.00", "source BF search uses 已报销 prefix instead of homepage receipt prefix")
        let differenceID = adjustment()!.id
        check(update("8",b.id) == nil && store.balanceMinor(for:a.id) == 9000 && store.balanceMinor(for:b.id) == 800, "receipt endpoint move matches A988 B511 relative cash")
        check(adjustment()?.accountID == a.id && adjustment()?.id == differenceID, "account move preserves original-endpoint difference identity")
        check(update("8",nil) == nil && store.entries.first { $0.id == receipt.id }?.accountID == nil, "source permits no receipt account")
        check(store.balanceMinor(for:a.id) == 9000 && store.balanceMinor(for:b.id) == 0 && stats().expense == 200, "no-account receipt has no cash credit but same statistical expense")
        check(update("12",a.id) == nil, "source BD receipt8 to12")
        check(adjustment()?.kind == .income && adjustment()?.amountMinor == 200 && adjustment()?.accountID == a.id, "overpaid income2 uses receipt endpoint")
        check(adjustment()?.id == differenceID && store.entries.filter { $0.reimbursementAdjustmentReceiptID == receipt.id }.count == 1, "difference changes sign without duplicate identity")
        check(store.balanceMinor(for:a.id) == 10200 && stats().expense == 0 && stats().income == 200, "overpayment counts cash12 and ordinary income2 separately")
        check(store.entries.first { $0.id == parent.id }?.reimbursementBadge(in:store.entries) == "报销入账 ¥12.00", "source BD overpaid settled row remains gold with actual receipt badge")
        let changedDate = receipt.date.addingTimeInterval(-120)
        check(update("12",b.id,date:changedDate,note:"实验BD修改备注") == nil, "date note and endpoint edit one same receipt")
        check(adjustment()?.date == changedDate.addingTimeInterval(1) && adjustment()?.note == "实验BD修改备注" && adjustment()?.accountID == b.id, "difference follows edited overpaid date note endpoint")
        check(store.entries.first { $0.id == receipt.id }?.createdAt == receipt.createdAt && store.entries.first { $0.id == expense.id } == parent, "receipt original identity and source untouched")
        let reopened = LedgerStore(fileURL:file); reopened.selectBook(book.id)
        check(reopened.balanceMinor(for:a.id) == 9000 && reopened.balanceMinor(for:b.id) == 1200 && reopened.entries.contains { $0.id == receipt.id && $0.note == "实验BD修改备注" }, "restart retains same receipt and endpoints")
        check(update("10",a.id,date:receipt.date,note:receipt.note) == nil && adjustment() == nil, "restore exact receipt amount removes obsolete difference")
        check(store.balanceMinor(for:a.id) == 10000 && stats().expense == 0 && stats().income == 0, "restored full settlement not ordinary income")
        let result = try LedgerPersistence(fileURL:file).loadOrSeed()
        check(result.entries.first { $0.id == untouched.id } == settled.entries.first { $0.id == untouched.id } && result.accounts == settled.accounts && result.books == settled.books && result.tags == settled.tags, "unrelated book and all accounts books tags unchanged")
        for invalid in ["0", "-1", "1.234", "not-an-amount"] {
            let bytes = try Data(contentsOf:file)
            check(update(invalid,a.id) != nil && (try? Data(contentsOf:file)) == bytes, "invalid amount leaves disk exact: " + invalid)
        }
        let bytes = try Data(contentsOf:file)
        check(update("11",UUID()) != nil && (try? Data(contentsOf:file)) == bytes, "missing account rejects without write")
        check(update(Money.inputString(Int64.max),a.id) != nil && (try? Data(contentsOf:file)) == bytes, "cash overflow rolls back receipt and generated income")
        check(update("10",a.id,date:Date(timeIntervalSince1970:Double.nan)) != nil && (try? Data(contentsOf:file)) == bytes, "nonfinite date rejected without mutation")
        for mode in ["legacy", "grouped", "foreign", "refund", "duplicate", "foreign-endpoint", "archived-endpoint", "wrong-book"] {
            var bad = settled
            let p = bad.entries.firstIndex { $0.id == parent.id }!, r = bad.entries.firstIndex { $0.id == receipt.id }!
            var account = a.id
            switch mode {
            case "legacy": bad.entries[p].reimbursementSettled = nil
            case "grouped": bad.entries[r].reimbursementBatchID = UUID();bad.entries[r].reimbursementAllocations = [parent.id.uuidString:1000]
            case "foreign": bad.entries[r].currencyCode = "USD";bad.entries[r].originalAmountMinor = 100;bad.entries[r].exchangeRate = "10"
            case "refund": bad.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,accountID:a.id,sourceExpenseID:parent.id,category:"退款",note:"实验退款",bookID:book.id))
            case "duplicate": var copy = receipt;copy.id = UUID();bad.entries.append(copy)
            case "foreign-endpoint": bad.accounts[1].currencyCode = "USD";account = b.id
            case "archived-endpoint": bad.accounts[1].isArchived = true;account = b.id
            case "wrong-book": bad.entries[r].bookID = other.id
            default: break
            }
            let path = root.appendingPathComponent(mode+".json")
            if ["grouped", "wrong-book"].contains(mode) {
                do { try LedgerPersistence(fileURL: path).save(bad); preconditionFailure(mode) }
                catch CocoaError.fileReadCorruptFile {
                    check(!FileManager.default.fileExists(atPath: path.path), "reject invalid v45 receipt: " + mode)
                }
                continue
            }
            try LedgerPersistence(fileURL: path).save(bad)
            let blocked = LedgerStore(fileURL:path); blocked.selectBook(book.id);let original = try Data(contentsOf:path)
            check(blocked.updateReplicaReimbursementReceipt(receiptID:receipt.id,amountText:"12",accountID:account,date:receipt.date,note:receipt.note) != nil && (try? Data(contentsOf:path)) == original, "unsupported linked state leaves disk exact: "+mode)
        }
        let failPath = root.appendingPathComponent("failure.json");try LedgerPersistence(fileURL:failPath).save(settled)
        let failing = LedgerStore(fileURL:failPath);failing.selectBook(book.id);let previous=failing.searchDocument
        try FileManager.default.removeItem(at:failPath);try FileManager.default.createDirectory(at:failPath,withIntermediateDirectories:false)
        check(failing.updateReplicaReimbursementReceipt(receiptID:receipt.id,amountText:"8",accountID:a.id,date:receipt.date,note:"实验保存失败") != nil && failing.searchDocument.entries == previous.entries && failing.searchDocument.categories == previous.categories, "disk failure rolls back receipt and generated difference")
        store.pendingDeleteID = receipt.id;store.deletePendingEntry()
        check(store.entries.first { $0.id == parent.id }?.reimbursementStatus == .pending && store.balanceMinor(for:a.id) == 9000, "delete edited receipt restores pending source and cash")
        print("PASS: \(checks) isolated single reimbursement receipt inline-edit checks")
    }
}
