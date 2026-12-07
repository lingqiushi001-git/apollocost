import Foundation
import AppKit

@main @MainActor enum LoanChecks {
    static func main() throws {
        if CommandLine.arguments.dropFirst().contains("--write-scope") {
            try verifyWriteScope()
            return
        }
        if CommandLine.arguments.dropFirst().contains("--shared-contract") {
            try verifySharedContract()
            return
        }
        if CommandLine.arguments.dropFirst().contains("--period-boundary") {
            try verifyPeriodBoundary()
            return
        }
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { guard value() else { fatalError(label) };checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-loans-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let date = Date(timeIntervalSince1970: 1794564000)
        let book = LedgerBook(name: "虚构借贷", createdAt: date), other = LedgerBook(name: "虚构隔离", createdAt: date)
        let a = LedgerAccount(name: "虚构现金甲", openingBalanceMinor: 10000, bookID: book.id)
        let b = LedgerAccount(name: "虚构现金乙", openingBalanceMinor: 20000, bookID: book.id)
        let foreign = LedgerAccount(name: "虚构另一账本", openingBalanceMinor: 50000, bookID: other.id)
        var disabled = LedgerAccount(name: "虚构禁选", openingBalanceMinor: 0, bookID: book.id);disabled.selectableForRecords = false
        let category = LedgerCategory(bookID: book.id, name: "账户互转", kind: .transfer)
        let unrelated = LedgerEntry(date: date, kind: .income, amountMinor: 100, accountID: foreign.id, category: "虚构收入", note: "原有隔离记录", bookID: other.id, createdAt: date, updatedAt: date)
        let seed = LedgerDocument(books: [book,other], accounts: [a,b,foreign,disabled], categories: [category], tags: [], entries: [unrelated])
        let path = root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL: path).save(seed)
        let store = LedgerStore(fileURL: path);store.selectBook(book.id)
        func create(_ name: String, _ type: String, _ amount: String, _ funding: UUID? = nil, owner: UUID? = book.id, due: Date? = nil, images: [LedgerImageSelection]? = nil) -> String? {
            store.saveReplicaLoanAccount(name: name, note: "独立虚构借贷", typeID: type, amountText: amount, fundingAccountID: funding, date: date, dueDate: due, currencyCode: "CNY", ownerBookID: owner, includesInAssets: true, selectableForRecords: true, images: images)
        }
        check(create("虚构借入", "借入", "100", a.id, due: date.addingTimeInterval(86400)) == nil, "create funded borrowing")
        let borrowing = store.accounts.first { $0.name == "虚构借入" }!
        check(store.balanceMinor(for: a.id) == 20000 && store.balanceMinor(for: borrowing.id) == -10000 && store.totalBalanceMinor == 30000, "borrowing adds cash and equal liability, net unchanged")
        check(borrowing.openingBalanceMinor == 0 && borrowing.loanOriginEntryID != nil && borrowing.loanDueDate == date.addingTimeInterval(86400), "principal is one transfer, not opening debt plus duplicate transfer")
        let origin = store.entries.first { $0.id == borrowing.loanOriginEntryID }!
        check(origin.fromAccountID == borrowing.id && origin.toAccountID == a.id && origin.amountMinor == 10000 && origin.kind == .transfer, "borrowing has correct double-entry direction")
        check(store.entries.allSatisfy { $0.kind == .transfer } && store.categories == [category], "borrowing invents no income or expense category")
        check(create("虚构借出", "借出", "50", b.id) == nil, "create funded lending")
        let lending = store.accounts.first { $0.name == "虚构借出" }!
        check(store.balanceMinor(for: b.id) == 15000 && store.balanceMinor(for: lending.id) == 5000 && store.totalBalanceMinor == 30000, "lending exchanges cash for equal receivable")
        check(create("虚构外部借入", "借入", "25") == nil && store.totalBalanceMinor == 27500, "untracked receipt preserves only liability")
        check(create("虚构外部借出", "借出", "25") == nil && store.totalBalanceMinor == 30000, "untracked payment preserves only receivable")
        check(create("虚构空应付", "其他应付", "") == nil && store.balanceMinor(for: store.accounts.first { $0.name == "虚构空应付" }!.id) == 0, "empty generic payable is allowed without nonzero financial effect")
        let beforeInvalid = try Data(contentsOf: path)
        for (type, amount) in [("借入","0"),("借入","-1"),("借入","1.234"),("现金钱包","1")] {
            check(create("虚构无效", type, amount) != nil && (try? Data(contentsOf: path)) == beforeInvalid, "invalid principal/type rejected atomically")
        }
        for funding in [UUID(),foreign.id,lending.id,disabled.id] {
            check(create("虚构无效账户", "借入", "1", funding) != nil && (try? Data(contentsOf: path)) == beforeInvalid, "unknown foreign loan or disabled funding rejected")
        }
        check(create("虚构借入", "借入", "1") != nil && create("虚构无效期限", "借入", "1", due: date.addingTimeInterval(-86400)) != nil && (try? Data(contentsOf: path)) == beforeInvalid, "duplicate and earlier due date fail without writes")
        check(store.saveReplicaLoanAccount(name: "虚构外币", note: "", typeID: "借入", amountText: "1", fundingAccountID: nil, date: date, dueDate: nil, currencyCode: "USD", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) != nil && (try? Data(contentsOf: path)) == beforeInvalid, "unsupported FX never creates unconverted debt")
        let repayment = store.makeDraft(kind: .transfer);repayment.fromAccountID = a.id;repayment.toAccountID = borrowing.id;repayment.amountText = "10";repayment.date = date.addingTimeInterval(3600)
        check(store.save(repayment) == nil && store.balanceMinor(for: borrowing.id) == -9000 && store.totalBalanceMinor == 30000, "partial repayment reduces cash and debt equally")
        let savedCount = store.entries.count
        check(store.saveReplicaLoanAccount(id: borrowing.id, name: borrowing.name, note: "独立虚构借贷", typeID: "借入", amountText: "120", fundingAccountID: a.id, date: date, dueDate: borrowing.loanDueDate, currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil, "edit original principal")
        check(store.balanceMinor(for: a.id) == 21000 && store.balanceMinor(for: borrowing.id) == -11000 && store.totalBalanceMinor == 30000 && store.entries.count == savedCount, "principal edit adjusts receipt while preserving later repayment")
        check(store.entries.first { $0.id == origin.id }?.createdAt == origin.createdAt && store.accounts.first { $0.id == borrowing.id }?.loanOriginEntryID == origin.id, "principal edit preserves original identity")
        check(store.saveReplicaLoanAccount(id: borrowing.id, name: borrowing.name, note: "独立虚构借贷", typeID: "借入", amountText: "120", fundingAccountID: b.id, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil && store.balanceMinor(for: a.id) == 9000 && store.balanceMinor(for: b.id) == 27000 && store.totalBalanceMinor == 30000, "changing receipt account moves only original receipt")
        let noOp = try Data(contentsOf: path)
        check(store.saveReplicaLoanAccount(id: borrowing.id, name: borrowing.name, note: "独立虚构借贷", typeID: "借入", amountText: "120", fundingAccountID: b.id, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil && (try? Data(contentsOf: path)) == noOp, "no-op loan save preserves exact bytes and timestamps")
        check(create("虚构其他本借入", "借入", "30", foreign.id, owner: other.id) == nil && !store.accounts.contains { $0.name == "虚构其他本借入" }, "specific owner does not leak account into active book")
        let reload = LedgerStore(fileURL: path);reload.selectBook(other.id)
        check(reload.balanceMinor(for: foreign.id) == 53100 && reload.totalBalanceMinor == 50100 && reload.entries.contains(unrelated), "other-book borrowing preserves old income and net assets")
        let afterOther = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(afterOther.books == seed.books && afterOther.entries.contains(unrelated), "book objects and unrelated entry remain exact")
        let missingImageBefore = try Data(contentsOf: path)
        check(create("虚构图片失败", "借入", "1", images: [.file(root.appendingPathComponent("missing.png"))]) != nil && (try? Data(contentsOf: path)) == missingImageBefore, "image failure cannot commit account without principal or vice versa")
        let representation = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<8 { for x in 0..<8 { let i = y * representation.bytesPerRow + x * 4;representation.bitmapData![i] = 255;representation.bitmapData![i+1] = 128;representation.bitmapData![i+2] = 0;representation.bitmapData![i+3] = 255 } }
        let imageURL = root.appendingPathComponent("fiction.png");try representation.representation(using: .png, properties: [:])!.write(to: imageURL)
        check(create("虚构带图片", "借入", "1", images: [.file(imageURL)]) == nil, "loan image uses owned attachment pipeline")
        let imageAccount = store.accounts.first { $0.name == "虚构带图片" }!
        let imageEntry = store.entries.first { $0.id == imageAccount.loanOriginEntryID }!
        check(imageEntry.attachmentPaths.count == 1 && imageEntry.attachmentPaths[0].hasPrefix("attachments/") && store.imageStorage.ownedURL(imageEntry.attachmentPaths[0]).map { FileManager.default.fileExists(atPath: $0.path) } == true, "loan image belongs to principal record and is persisted safely")
        var extreme = seed;extreme.accounts = [LedgerAccount(name: "虚构上界", openingBalanceMinor: Int64.max, bookID: book.id)];extreme.entries = []
        let extremeURL = root.appendingPathComponent("overflow.json");try LedgerPersistence(fileURL: extremeURL).save(extreme)
        let extremeStore = LedgerStore(fileURL: extremeURL);extremeStore.selectBook(book.id)
        let extremeBefore = try Data(contentsOf: extremeURL)
        check(extremeStore.saveReplicaLoanAccount(name: "虚构溢出", note: "", typeID: "借入", amountText: "1", fundingAccountID: extreme.accounts[0].id, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) != nil && (try? Data(contentsOf: extremeURL)) == extremeBefore, "funding balance overflow rejects before unsafe integer arithmetic")
        let failureURL = root.appendingPathComponent("failure.json");try LedgerPersistence(fileURL: failureURL).save(seed)
        let failure = LedgerStore(fileURL: failureURL);failure.selectBook(book.id)
        let oldAccounts = failure.accounts, oldEntries = failure.entries, oldCategories = failure.categories
        let attachedBefore = Set((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("attachments").path)) ?? [])
        try FileManager.default.removeItem(at: failureURL);try FileManager.default.createDirectory(at: failureURL, withIntermediateDirectories: false)
        check(failure.saveReplicaLoanAccount(name: "虚构写入失败", note: "", typeID: "借入", amountText: "1", fundingAccountID: a.id, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true, images: [.file(imageURL)]) != nil && failure.accounts == oldAccounts && failure.entries == oldEntries && failure.categories == oldCategories, "ledger write failure publishes no partial loan state")
        let attachedAfter = Set((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("attachments").path)) ?? [])
        check(attachedBefore == attachedAfter, "write failure rolls back newly imported loan image")
        let payURL = root.appendingPathComponent("payments.json");try LedgerPersistence(fileURL: payURL).save(seed)
        let pay = LedgerStore(fileURL: payURL);pay.selectBook(book.id)
        check(pay.saveReplicaLoanAccount(name: "还款虚构借入", note: "本金", typeID: "借入", amountText: "5", fundingAccountID: a.id, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil, "repayment fixture borrowing created")
        let debt = pay.accounts.first { $0.name == "还款虚构借入" }!, payDate = date.addingTimeInterval(3600)
        let payBefore = try Data(contentsOf: payURL)
        check(pay.saveReplicaLoanPayment(accountID: debt.id, principalText: "", interestText: "1", fundingAccountID: a.id, date: payDate, note: "") != nil && (try? Data(contentsOf: payURL)) == payBefore, "empty principal cannot save interest alone")
        check(pay.saveReplicaLoanPayment(accountID: debt.id, principalText: "5", interestText: "1", fundingAccountID: foreign.id, date: payDate, note: "") != nil && (try? Data(contentsOf: payURL)) == payBefore, "foreign account repayment rejected without writes")
        check(pay.saveReplicaLoanPayment(accountID: debt.id, principalText: "5", interestText: "1", fundingAccountID: a.id, date: payDate, note: "还款独立验证", images: [.file(imageURL)]) == nil, "principal repayment and separate interest save atomically")
        check(pay.balanceMinor(for: debt.id) == 0 && pay.balanceMinor(for: a.id) == 9900 && pay.totalBalanceMinor == 29900, "five principal reversed debt and one interest reduced net assets only once")
        let pi = pay.entries.first { $0.relatedLoanAccountID == debt.id }!, pp = pay.entries.first { $0.note == "还款独立验证" && $0.kind == .transfer }!
        check(pi.kind == .expense && pi.category == "利息支出" && pi.amountMinor == 100 && pi.accountID == a.id && pi.date == pp.date.addingTimeInterval(-1), "interest is separate expense one second before principal")
        let interestBytes = try Data(contentsOf: payURL)
        let convertedInterest = pay.makeDraft(kind: .expense, editing: pi.id);convertedInterest.changeRecordKind(to: .income)
        check(pay.save(convertedInterest) != nil && (try? Data(contentsOf: payURL)) == interestBytes, "linked interest cannot turn into opposite income or expense")
        check(pp.attachmentPaths.count == 1 && pi.attachmentPaths.isEmpty, "repayment attachment belongs only to principal")
        let loanRows = pay.accountLedgerRows(debt.id)
        check(loanRows.count == 3 && loanRows.first { $0.id == pi.id }?.balance == -500 && loanRows.first { $0.id == pi.id }?.change == 0, "interest appears in loan history without changing principal balance")
        check(pay.accountFlowTotal(loanRows, incoming: true) == 500 && pay.accountFlowTotal(loanRows, incoming: false) == 500, "principal flow totals omit interest from debt movements")
        let loanReload = LedgerStore(fileURL: payURL);loanReload.selectBook(book.id)
        check(loanReload.entries.first { $0.id == pi.id }?.relatedLoanAccountID == debt.id && loanReload.accountLedgerRows(debt.id).count == 3 && loanReload.balanceMinor(for: a.id) == 9900, "restart retains linked interest and accounting")
        check(pay.incomeExpenseStatistics(from: date, to: payDate.addingTimeInterval(1)).expense == 100, "only interest contributes to ordinary expense")
        pay.pendingDeleteID = pp.id;pay.deletePendingEntry()
        check(pay.entries.contains { $0.id == pi.id } && pay.balanceMinor(for: debt.id) == -500 && pay.balanceMinor(for: a.id) == 10400, "deleting repayment leaves independent interest intact")
        check(pay.deleteAccountSafely(debt.id) != nil, "remaining principal and interest protect loan account delete")
        check(pay.saveReplicaLoanAccount(name: "收款虚构借出", note: "本金", typeID: "借出", amountText: "5", fundingAccountID: b.id, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true) == nil, "collection fixture lending created")
        let receivable = pay.accounts.first { $0.name == "收款虚构借出" }!
        check(pay.saveReplicaLoanPayment(accountID: receivable.id, principalText: "5", interestText: "1", fundingAccountID: b.id, date: payDate, note: "收款独立验证") == nil, "principal collection and interest income saved")
        check(pay.balanceMinor(for: receivable.id) == 0 && pay.balanceMinor(for: b.id) == 20100 && pay.entries.first { $0.relatedLoanAccountID == receivable.id }?.kind == .income, "collection reverses receivable and credits separate interest")
        check(pay.incomeExpenseStatistics(from: date, to: payDate.addingTimeInterval(1)).income == 100, "interest income separated from returned principal")
        let paymentFailureURL = root.appendingPathComponent("payment-failure.json");try LedgerPersistence(fileURL: paymentFailureURL).save(try LedgerPersistence(fileURL: payURL).loadOrSeed())
        let paymentFailure = LedgerStore(fileURL: paymentFailureURL);paymentFailure.selectBook(book.id)
        let oldPayEntries = paymentFailure.entries, oldPayCategories = paymentFailure.categories
        try FileManager.default.removeItem(at: paymentFailureURL);try FileManager.default.createDirectory(at: paymentFailureURL, withIntermediateDirectories: false)
        check(paymentFailure.saveReplicaLoanPayment(accountID: debt.id, principalText: "1", interestText: "1", fundingAccountID: a.id, date: payDate, note: "写入失败") != nil && paymentFailure.entries == oldPayEntries && paymentFailure.categories == oldPayCategories, "failed payment publishes neither principal nor interest nor category")
        print("PASS: \(checks) isolated loan checks")
    }

    private static func verifyWriteScope() throws {
        var checks = 0
        func check(_ valid: Bool, _ label: String) {
            guard valid else { fatalError(label) }
            checks += 1
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-loan-scope-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let date = Date(timeIntervalSince1970: 1794564000)
        let repayment = date.addingTimeInterval(3600)
        let book = LedgerBook(name: "虚构借贷甲", createdAt: date)
        let foreignBook = LedgerBook(name: "虚构借贷乙", createdAt: date)
        let cash = LedgerAccount(name: "虚构现金甲", openingBalanceMinor: 10_000, bookID: book.id)
        let foreignCash = LedgerAccount(name: "虚构现金乙", openingBalanceMinor: 50_000, bookID: foreignBook.id)
        let transfer = LedgerCategory(bookID: book.id, name: "账户互转", kind: .transfer)
        let oldExpense = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: cash.id,
            category: "虚构旧支出", note: "历史原值", bookID: book.id, isReimbursable: true, reimbursementStatus: .pending,
            createdAt: date, updatedAt: date)
        var oldRefund = LedgerEntry(date: repayment, kind: .refund, amountMinor: 100, accountID: cash.id,
            category: "虚构旧退款", note: "", bookID: book.id, createdAt: date, updatedAt: date)
        oldRefund.sourceExpenseID = oldExpense.id
        let other = LedgerEntry(date: date, kind: .income, amountMinor: 50, accountID: foreignCash.id,
            category: "虚构外账收入", note: "", bookID: foreignBook.id, createdAt: date, updatedAt: date)
        let seed = LedgerDocument(books: [book, foreignBook], accounts: [cash, foreignCash],
            categories: [transfer], tags: [], entries: [oldExpense, other, oldRefund])
        let target = root.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: target)
        try persistence.save(seed)
        let store = LedgerStore(fileURL: target)
        store.selectBook(book.id)
        check(store.entries.first { $0.id == oldExpense.id }?.reimbursementStatus == .refunded,
            "fixture presents a computed refunded status while disk holds pending")
        func contract(_ store: LedgerStore, id: UUID? = nil, amount: String = "6", note: String = "虚构本金") -> String? {
            store.saveReplicaLoanAccount(id: id, name: "虚构应付合同", note: note, typeID: "借入",
                amountText: amount, fundingAccountID: cash.id, date: date, dueDate: nil,
                currencyCode: "CNY", ownerBookID: book.id, includesInAssets: true, selectableForRecords: true)
        }
        check(contract(store) == nil, "create loan principal")
        let created = try persistence.loadOrSeed()
        check(Array(created.entries.prefix(seed.entries.count)) == seed.entries,
            "loan creation must preserve historical record fields and order")
        check(created.categories == seed.categories && created.books == seed.books, "loan creation keeps existing books and categories")
        let debt = store.accounts.first { $0.name == "虚构应付合同" }!
        let principal = created.entries.last!
        check(principal.id == debt.loanOriginEntryID && principal.amountMinor == 600 && created.entries.count == seed.entries.count + 1,
            "creation appends one original principal and links its identity")

        var mixed = created
        mixed.entries[mixed.entries.count - 1].note = "虚构原本金明细备注"
        var sameID = other
        sameID.id = principal.id
        mixed.entries.insert(sameID, at: 1)
        try persistence.save(mixed)
        let reopened = LedgerStore(fileURL: target)
        reopened.selectBook(book.id)
        let sameSave = try Data(contentsOf: target)
        check(contract(reopened, id: debt.id) == nil && (try? Data(contentsOf: target)) == sameSave,
            "no-op edit preserves exact bytes with a same-ID other-book record")
        check(contract(reopened, id: debt.id, amount: "7") == nil, "edit principal in current book")
        let edited = try persistence.loadOrSeed()
        check(Array(edited.entries.dropLast()) == Array(mixed.entries.dropLast()) &&
              edited.entries.last?.id == principal.id && edited.entries.last?.bookID == book.id &&
              edited.entries.last?.createdAt == principal.createdAt && edited.entries.last?.amountMinor == 700 &&
              edited.entries.last?.note == mixed.entries.last?.note,
            "editing updates only original principal at its original position")
        check(edited.entries.first { $0.id == principal.id && $0.bookID == foreignBook.id } == sameID,
            "same-ID ledger entry in another book remains byte-for-byte equivalent")

        check(reopened.saveReplicaLoanPayment(accountID: debt.id, principalText: "2", interestText: "0.25",
            fundingAccountID: cash.id, date: repayment, note: "虚构收还款范围") == nil, "save principal and interest together")
        let paid = try persistence.loadOrSeed()
        check(Array(paid.entries.prefix(edited.entries.count)) == edited.entries &&
              paid.entries.count == edited.entries.count + 2 && paid.accounts == edited.accounts,
            "repayment appends two rows without reordering or rewriting historical fields")
        let savedPrincipal = paid.entries[edited.entries.count]
        let interest = paid.entries.last!
        check(savedPrincipal.kind == .transfer && savedPrincipal.fromAccountID == cash.id &&
              savedPrincipal.toAccountID == debt.id && savedPrincipal.amountMinor == 200 &&
              interest.kind == .expense && interest.accountID == cash.id &&
              interest.relatedLoanAccountID == debt.id && interest.amountMinor == 25 &&
              [savedPrincipal.bookID, interest.bookID].allSatisfy { $0 == book.id },
            "principal and interest belong to the proper endpoints and book")
        let reload = LedgerStore(fileURL: target)
        reload.selectBook(book.id)
        check(reload.balanceMinor(for: debt.id) == -500 && reload.balanceMinor(for: cash.id) == 10_475 &&
              reload.entries.first { $0.id == oldExpense.id }?.reimbursementStatus == .refunded,
            "reload preserves debt, cash and derived refund display")
        reload.selectBook(foreignBook.id)
        check(reload.balanceMinor(for: foreignCash.id) == 50_100 && reload.entries.contains(sameID),
            "other-book same-ID row and opening balance survive reload")

        var ambiguous = paid
        var sameBookDuplicate = sameID
        sameBookDuplicate.bookID = book.id
        sameBookDuplicate.accountID = cash.id
        ambiguous.entries.insert(sameBookDuplicate, at: 1)
        try persistence.save(ambiguous)
        let duplicateStore = LedgerStore(fileURL: target)
        duplicateStore.selectBook(book.id)
        let ambiguousBytes = try Data(contentsOf: target)
        check(contract(duplicateStore, id: debt.id, amount: "8") != nil &&
              (try? Data(contentsOf: target)) == ambiguousBytes,
            "same-book duplicate principal identity rejects the edit before writing")

        try persistence.save(paid)
        let noteStore = LedgerStore(fileURL: target)
        noteStore.selectBook(book.id)
        check(contract(noteStore, id: debt.id, amount: "7", note: "") == nil, "explicitly clear loan note")
        let cleared = try persistence.loadOrSeed()
        check(cleared.accounts.first { $0.id == debt.id }?.note == nil &&
              cleared.entries.first { $0.id == principal.id && $0.bookID == book.id }?.note == "" &&
              cleared.entries.first { $0.id == principal.id && $0.bookID == foreignBook.id } == sameID,
            "clearing the contract note updates its original entry and not the same-ID entry in another book")
        print("PASS: \(checks) targeted loan write-scope checks")
    }

    private static func verifySharedContract() throws {
        var checks = 0
        func check(_ valid: Bool, _ label: String) {
            guard valid else { fatalError(label) }
            checks += 1
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-shared-loan-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: path)
        let date = Date(timeIntervalSince1970: 1_794_564_000)
        let early = date.addingTimeInterval(-86_400)
        let book = LedgerBook(name: "虚构原合同甲", createdAt: early)
        let other = LedgerBook(name: "虚构还款乙", createdAt: early, sortOrder: 1)
        let originalCash = LedgerAccount(name: "虚构甲资金", openingBalanceMinor: 10_000, bookID: book.id)
        let nextCash = LedgerAccount(name: "虚构乙资金", openingBalanceMinor: 20_000, bookID: other.id)
        let transfer = LedgerCategory(bookID: book.id, name: "账户互转", kind: .transfer)
        var loan = LedgerAccount(name: "虚构共享合同", openingBalanceMinor: 0, bookID: book.id, kind: .loan)
        loan.typeIdentifier = "借入"
        loan.sharedAcrossBooks = true
        loan.visibleInAllBooks = true
        let origin = LedgerEntry(date: date, kind: .transfer, amountMinor: 600, fromAccountID: loan.id, toAccountID: originalCash.id,
            category: transfer.name, note: "虚构甲本金", bookID: book.id, categoryID: transfer.id, createdAt: date, updatedAt: date)
        loan.loanOriginEntryID = origin.id
        let sameID = LedgerEntry(id: origin.id, date: early, kind: .income, amountMinor: 50, accountID: nextCash.id,
            category: "虚构乙收入", note: "虚构乙同号", bookID: other.id, createdAt: early, updatedAt: early)
        let seed = LedgerDocument(books: [book, other], accounts: [originalCash, nextCash, loan], categories: [transfer],
            tags: [], entries: [sameID, origin])
        try persistence.save(seed)
        let store = LedgerStore(fileURL: path)
        store.selectBook(other.id)
        check(store.accounts.contains { $0.id == loan.id } && !store.accounts.contains { $0.id == originalCash.id },
            "shared contract is available from another book and original funding is private")
        let before = try Data(contentsOf: path)
        let beforeOriginError = store.saveReplicaLoanPayment(accountID: loan.id, principalText: "1", interestText: "0.25",
            fundingAccountID: nextCash.id, date: early, note: "虚构过早还款")
        check(beforeOriginError == "收还款时间不能早于借款时间。" && (try? Data(contentsOf: path)) == before,
            "shared repayment must use linked origin date instead of an unrelated same-ID row in the active book")
        check(store.replicaLoanOrigin(for: loan) == origin,
            "contract lookup in other book returns exact linked row rather than same-ID income")
        check(store.selectableAccounts(in: book.id).filter { $0.kind != .loan }.map(\.id) == [originalCash.id] &&
              store.selectableAccounts(in: other.id).filter { $0.kind != .loan }.map(\.id) == [nextCash.id] &&
              store.balanceMinor(for: originalCash.id, in: book.id) == 10_600 && store.activeBookID == other.id,
            "contract and repayment funding scopes and original cash balance resolve without switching books")
        func saveContract(amount: String, funding: UUID) -> String? {
            store.saveReplicaLoanAccount(id: loan.id, name: loan.name, note: "", typeID: "借入", amountText: amount,
                fundingAccountID: funding, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: nil,
                includesInAssets: true, selectableForRecords: true)
        }
        check(saveContract(amount: "6", funding: originalCash.id) == nil && (try? Data(contentsOf: path)) == before,
            "no-op edit in other book preserves shared account's original owner and ledger bytes")
        check(saveContract(amount: "7", funding: nextCash.id) != nil && (try? Data(contentsOf: path)) == before,
            "another book's private cash is ineligible for the original contract")
        check(saveContract(amount: "7", funding: originalCash.id) == nil && store.activeBookID == other.id,
            "edit shared contract from other book without switching current book")
        let edited = try persistence.loadOrSeed()
        check(edited.accounts == seed.accounts && edited.entries.first == sameID &&
              edited.entries.last?.id == origin.id && edited.entries.last?.amountMinor == 700 &&
              edited.entries.last?.bookID == book.id && edited.entries.last?.note == origin.note,
            "edited principal stays in its original book and account scope stays exact")
        let wrongFunding = store.saveReplicaLoanPayment(accountID: loan.id, principalText: "2", interestText: "0.25",
            fundingAccountID: originalCash.id, date: date, note: "虚构非本账付款")
        let afterWrongFunding = try persistence.loadOrSeed()
        check(wrongFunding != nil && afterWrongFunding == edited,
            "repayment from other book rejects the original book's private cash")
        check(store.saveReplicaLoanPayment(accountID: loan.id, principalText: "2", interestText: "0.25",
            fundingAccountID: nextCash.id, date: date.addingTimeInterval(1_800), note: "虚构乙账本息") == nil,
            "post valid repayment and interest to active other book")
        let paid = try persistence.loadOrSeed()
        check(Array(paid.entries.prefix(2)) == edited.entries && paid.entries.count == 4 &&
              paid.entries.suffix(2).allSatisfy { $0.bookID == other.id } &&
              paid.entries[2].amountMinor == 200 && paid.entries[3].amountMinor == 25 && paid.accounts == seed.accounts,
            "valid transaction appends exactly one principal and one interest under the correct book")
        let reload = LedgerStore(fileURL: path)
        reload.selectBook(other.id)
        check(reload.balanceMinor(for: nextCash.id) == 19_825 && reload.balanceMinor(for: loan.id) == -500,
            "repayment scope and shared debt survive reopening other book")
        reload.selectBook(book.id)
        check(reload.balanceMinor(for: originalCash.id) == 10_700 && reload.balanceMinor(for: loan.id) == -500,
            "reopening original book preserves cash and whole-contract debt")

        var ambiguous = paid
        var duplicate = origin
        duplicate.bookID = other.id
        ambiguous.entries.append(duplicate)
        try persistence.save(ambiguous)
        let ambiguousStore = LedgerStore(fileURL: path)
        ambiguousStore.selectBook(other.id)
        let ambiguousBytes = try Data(contentsOf: path)
        let error = ambiguousStore.saveReplicaLoanPayment(accountID: loan.id, principalText: "1", interestText: "",
            fundingAccountID: nextCash.id, date: date, note: "")
        check(ambiguousStore.replicaLoanOrigin(for: loan) == nil && error == "找不到唯一的借款起始记录。" &&
              (try? Data(contentsOf: path)) == ambiguousBytes,
            "ambiguous link never posts principal or interest")

        var legacy = paid
        var legacyLoan = LedgerAccount(name: "虚构旧应付", openingBalanceMinor: -100, bookID: other.id, kind: .loan)
        legacyLoan.typeIdentifier = "其他应付"
        legacy.accounts.append(legacyLoan)
        try persistence.save(legacy)
        let legacyStore = LedgerStore(fileURL: path)
        legacyStore.selectBook(other.id)
        check(legacyStore.saveReplicaLoanPayment(accountID: legacyLoan.id, principalText: "1", interestText: "",
                  fundingAccountID: nextCash.id, date: date, note: "") == nil &&
              legacyStore.balanceMinor(for: legacyLoan.id) == 0,
            "legacy payable without a linked origin remains usable")
        print("PASS: \(checks) targeted shared contract checks")
    }

    private static func verifyPeriodBoundary() throws {
        var checks = 0
        func check(_ value: Bool, _ label: String) {
            guard value else { fatalError(label) }
            checks += 1
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-loan-boundary-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let calendar = Calendar.current
        let boundary = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let previousPeriod = calendar.date(byAdding: .month, value: -1, to: boundary)!
        let nextDay = calendar.date(byAdding: .day, value: 1, to: boundary)!
        let book = LedgerBook(name: "虚构本息边界", createdAt: previousPeriod)
        let cash = LedgerAccount(name: "虚构现金", openingBalanceMinor: 10_000, bookID: book.id)
        var payable = LedgerAccount(name: "虚构应付", openingBalanceMinor: -500, bookID: book.id, kind: .loan)
        payable.typeIdentifier = "其他应付"
        var receivable = LedgerAccount(name: "虚构应收", openingBalanceMinor: 400, bookID: book.id, kind: .loan)
        receivable.typeIdentifier = "其他应收"
        let seed = LedgerDocument(books: [book], accounts: [cash, payable, receivable], categories: [], tags: [], entries: [])
        let path = directory.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: path)
        try persistence.save(seed)
        let store = LedgerStore(fileURL: path)
        store.selectBook(book.id)
        check(store.saveReplicaLoanPayment(accountID: payable.id, principalText: "2", interestText: "0.25",
            fundingAccountID: cash.id, date: boundary, note: "虚构零点还款") == nil, "repayment saved at midnight")
        check(store.saveReplicaLoanPayment(accountID: receivable.id, principalText: "1", interestText: "0.10",
            fundingAccountID: cash.id, date: boundary, note: "虚构零点收款") == nil, "collection saved at midnight")
        let posted = try persistence.loadOrSeed()
        let expenses = posted.entries.filter { $0.kind == .expense }
        let revenues = posted.entries.filter { $0.kind == .income }
        check(expenses.count == 1 && revenues.count == 1 &&
              expenses[0].date == boundary && revenues[0].date == boundary,
            "both interest entries must stay on the chosen accounting date")
        check(posted.entries.count == 4 && posted.entries.allSatisfy { $0.date == boundary && $0.bookID == book.id },
            "principal and interest post to the same day and book")
        let previous = store.incomeExpenseStatistics(from: previousPeriod, to: boundary)
        let current = store.incomeExpenseStatistics(from: boundary, to: nextDay)
        check(previous.income == 0 && previous.expense == 0 &&
              current.income == 10 && current.expense == 25,
            "midnight net income and expense are attributed only to the new month")
        check(store.balanceMinor(for: cash.id, asOf: boundary) == 10_000 &&
              store.balanceMinor(for: cash.id, asOf: nextDay) == 9_885,
            "previous cutoff excludes both legs and the new day includes both")
        check(store.balanceMinor(for: payable.id) == -300 && store.balanceMinor(for: receivable.id) == 300,
            "interest leaves contract balances dependent on principal alone")
        func principalPrecedesInterest(_ store: LedgerStore, account: LedgerAccount) -> Bool {
            let rows = store.accountLedgerRows(account.id)
            return rows.count == 2 && rows[0].entry.kind == .transfer &&
                rows[1].entry.relatedLoanAccountID == account.id && rows[1].change == 0
        }
        check(principalPrecedesInterest(store, account: payable) && principalPrecedesInterest(store, account: receivable),
            "account history keeps the same principal and interest order at midnight")
        let search = LedgerSearchEngine.filter(store.searchDocument, using: LedgerSearchFilter(query: "虚构零点还款"), asOf: boundary)
        check(search.map(\.kind) == [.transfer, .expense], "the two midnight entries have deterministic search order")
        let reopened = LedgerStore(fileURL: path)
        reopened.selectBook(book.id)
        check(principalPrecedesInterest(reopened, account: payable) && principalPrecedesInterest(reopened, account: receivable) &&
              reopened.balanceMinor(for: cash.id, asOf: boundary) == 10_000,
            "reopened ledger keeps date and row order after timestamp serialization")
        let afternoon = boundary.addingTimeInterval(12 * 3_600)
        check(reopened.saveReplicaLoanPayment(accountID: payable.id, principalText: "1", interestText: "0.05",
            fundingAccountID: cash.id, date: afternoon, note: "虚构普通时段") == nil, "ordinary payment saved")
        let final = try persistence.loadOrSeed()
        let daytime = final.entries.filter { $0.note == "虚构普通时段" }
        check(daytime.first { $0.kind == .transfer }?.date == afternoon &&
              daytime.first { $0.kind == .expense }?.date == afternoon.addingTimeInterval(-1) &&
              Array(final.entries.prefix(4)) == posted.entries,
            "ordinary payment keeps prior chronological spacing and never touches earlier rows")
        print("PASS: \(checks) targeted loan period boundary checks")
    }
}
