import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 2 R03/R11 退款、核销与分类净额")
struct Wave2R03R11AggregationTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("Aggregation-\(UUID())")
    private var url: URL { root.appendingPathComponent("ledger.json") }
    private var day: Date { Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 12))! }
    private var next: Date { Calendar.current.date(byAdding: .month, value: 1, to: day)! }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }
    private func ok(_ error: String?, at location: SourceLocation = #_sourceLocation) throws {
        try #require(error == nil, Comment(rawValue: error ?? ""), sourceLocation: location)
    }

    private func fixture() throws -> LedgerStore {
        let book = LedgerBook(name: "合成账本")
        let category = LedgerCategory(bookID: book.id, name: "服饰", kind: .expense)
        let accounts = ["现金", "银行卡", "收款", "美元", "港币"].enumerated().map { index, name in
            let code = ["CNY", "CNY", "CNY", "USD", "HKD"][index]
            var account = LedgerAccount(name: name, openingBalanceMinor: 0, bookID: book.id,
                currencyCode: code, openingBalanceDate: .distantPast, sortOrder: index)
            account.openingCurrencyCode = code
            if index >= 3 { account.assetValuationRate = index == 3 ? "7" : "0.875" }
            return account
        }
        return try LedgerStartup.openLocalStore(at: url) {
            LedgerDocument(books: [book], accounts: accounts, categories: [category], tags: [], entries: [])
        }
    }

    private func buy(_ s: LedgerStore, split: Bool = true, pending: Bool = false,
                     gross: Int64 = 270, discount: Int64 = 50, account: Int = 0) throws -> LedgerEntry {
        let draft = s.makeDraft(kind: .expense)
        draft.date = day
        draft.selectCategory(s.categories[0])
        draft.isReimbursable = pending
        let before = Set(s.entries.map(\.id))
        if split {
            let lines = [EntrySplitDraft(accountID: s.accounts[0].id, amountText: Money.inputString(gross),
                                         discountText: Money.inputString(discount)),
                         EntrySplitDraft(accountID: s.accounts[1].id, amountText: "12.30")]
            try ok(draft.applySplitPayment(lines, total: gross + 1230))
        } else {
            s.selectRecordAccount(s.accounts[account].id, draft: draft)
            draft.amountText = Money.inputString(gross)
            draft.discountText = Money.inputString(discount)
            if discount > 0 { draft.discountAccountID = draft.accountID }
        }
        try ok(s.save(draft))
        return try #require(s.entries.first { !before.contains($0.id) && $0.accountID == s.accounts[account].id })
    }

    private func row(_ s: LedgerStore, _ id: UUID) throws -> LedgerEntry {
        try #require(s.entries.first { $0.id == id })
    }

    @discardableResult
    private func refund(_ s: LedgerStore, _ id: UUID, _ amount: String, at date: Date,
                        code: String = "CNY", to index: Int = 2) throws -> LedgerEntry {
        let before = Set(s.entries.map(\.id))
        try ok(s.recordRefund(confirming: row(s, id), amountText: amount, currencyCode: code,
                              accountID: s.accounts[index].id, date: date, note: "退款"))
        return try #require(s.entries.first { $0.kind == .refund && !before.contains($0.id) })
    }

    private func claim(_ s: LedgerStore, _ ids: Set<UUID>, _ text: String, keep: Bool) throws -> LedgerEntry {
        let before = Set(s.entries.map(\.id))
        let selection = try #require(s.captureReimbursementSelection(expenseIDs: ids, completed: false))
        try ok(s.registerReimbursement(confirming: selection, amountText: text, accountID: s.accounts[2].id,
            date: day.addingTimeInterval(Double(before.count * 60)), note: "", remainderPolicy: keep ? .keepPending : .closeRemainder))
        return try #require(s.entries.first { $0.isReimbursementReceipt && !before.contains($0.id) })
    }

    private func snapshot(_ s: LedgerStore, _ date: Date, scope: LedgerSearchFilter = .init(),
                          calendar: Calendar = .current) throws -> LedgerStatisticsSnapshot {
        let period = try #require(calendar.dateInterval(of: .month, for: date))
        let doc = s.searchDocument
        let snap = try #require(LedgerStatisticsEngine.snapshot(document: doc, scope: scope, period: period,
                                                               groupsParents: false, calendar: calendar))
        #expect(snap.expenseCategories.reduce(0) { $0 + $1.amount } == snap.expense)
        #expect(snap.incomeCategories.reduce(0) { $0 + $1.amount } == snap.income)
        for category in snap.expenseCategories + snap.incomeCategories {
            let leaves = category.entries(in: doc, sort: .largest)
            #expect(Set(leaves.map(\.id)) == category.entryIDs)
            #expect(category.contributions.count == leaves.count)
            #expect(category.contributions.values.reduce(0) { $0 + $1.amount } == category.amount)
            let cards = LedgerSplitGroup.projections(matching: leaves, in: doc.entries, category: category)
            let standalone = leaves.filter { !$0.isSplitGroupMember }.compactMap { category.contributions[.init($0)]?.amount }
            #expect(cards.values.reduce(0) { $0 + $1.net } + standalone.reduce(0, +) == category.amount)
        }
        return snap
    }

    private func restoredCopy(_ s: LedgerStore) throws -> LedgerStore {
        let backup = root.appendingPathComponent("backup.json")
        let destination = root.appendingPathComponent("restored")
        try ok(s.exportBackup(to: backup))
        let prepared = try LedgerBackupRestore.prepare(backup)
        #expect(prepared.preview.backupSchemaVersion == 3)
        try LedgerBackupRestore.restoreCopy(prepared, to: destination)
        let copy = try LedgerStartup.openLocalStore(at: destination.appendingPathComponent("ledger.json"))
        #expect(copy.entries == s.entries)
        for account in s.accounts {
            #expect(copy.balanceMinor(for: account.id) == s.balanceMinor(for: account.id))
        }
        return copy
    }

    private func export(_ s: LedgerStore) throws -> String {
        let destination = root.appendingPathComponent("\(UUID()).xlsx")
        try ok(s.exportExcel(to: destination))
        let xml = try LedgerZipArchive.readEntry(named: "xl/worksheets/sheet1.xml", from: Data(contentsOf: destination), maxBytes: 500_000)
        let sheet = String(decoding: xml, as: UTF8.self)
        #expect(sheet.components(separatedBy: "<row ").count == s.entries.count + 2)
        #expect(sheet.contains("autoFilter ref=\"A1:Y\(s.entries.count + 1)\""))
        for entry in s.entries { #expect(sheet.contains(entry.id.uuidString)) }
        return sheet
    }

    @Test(arguments: [Int64(0), 50])
    func discountsMultipleRefundsAndOneReversal(_ discount: Int64) throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try buy(s, gross: 220 + discount, discount: discount)
        let b = try #require(s.entries.first { $0.splitLineIndex == 1 })
        let first = try refund(s, a.id, "1", at: day)
        try refund(s, b.id, "2", at: day)
        let preview = s.refundImpact(for: a, amountText: "1.50", currencyCode: "CNY", accountID: s.accounts[2].id, date: next)
        #expect(preview?.contains("¥0.30") == true)
        let last = try refund(s, a.id, "1.50", at: next)
        let current = try snapshot(s, day)
        let later = try snapshot(s, next)
        #expect(current.expense == 1030 && current.refund == 450 && current.refundIncome == 0)
        #expect(later.refundIncome == 30 && later.income == 30 && later.expense == 0)
        #expect(later.incomeCategories.first?.entryIDs == [last.id])
        let cat = try #require(current.expenseCategories.first)
        let zero = try #require(cat.contributions[.init(a)])
        #expect(zero.original == 220 + discount && zero.discount == discount && zero.refunded == 250)
        let label = zero.display(title: "服饰", income: false, context: ["现金"])
        #expect(label.amount == "¥0.00" && label.accessibilityLabel == "服饰，现金")
        #expect(label.accessibilityValue == "¥0.00，" + (discount == 0 ? "原 ¥2.20" : "原 ¥2.70 · 优惠 ¥0.50") + " · 已退 ¥2.50")
        let value = try #require(cat.contributions[.init(b)]).display(title: "服饰", income: false)
        #expect(value.amount == "-¥10.30" && value.accessibilityValue == "-¥10.30，原 ¥12.30 · 已退 ¥2.00")
        #expect(s.budgetSpentMinor(for: day) == 1030 && s.receiptSummary(for: day).expenseMinor == 1030)
        #expect(s.receiptSummary(for: next).incomeMinor == 30)
        #expect(s.balanceMinor(for: s.accounts[0].id) == -220 && s.balanceMinor(for: s.accounts[2].id) == 450)
        let scope = LedgerSearchFilter(accountIDs: [s.accounts[1].id], kinds: [.expense])
        let filtered = try snapshot(s, day, scope: scope)
        let hits = LedgerSearchEngine.filter(s.searchDocument, using: scope, asOf: day)
        let card = try #require(LedgerSplitGroup.projections(matching: hits, in: s.entries).values.first)
        #expect(card.members == [b] && card.accountCount == 2 && card.net == filtered.expense && card.net == 1030)
        #expect(s.splitSummary(for: a)?.net == 1030 && s.splitSummary(for: a)?.refundIncome == 30)
        let rows = LedgerSearchEngine.resultRows(s.searchDocument, using: .init(), asOf: next)
        let summary = try #require(LedgerSearchEngine.summary(rows: rows, document: s.searchDocument))
        #expect(summary.expense == 1030 && summary.income == 30 && summary.refundIncome == 30)
        s.pendingDeleteID = first.id
        s.deletePendingEntry()
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(try row(reopened, a.id).amountMinor == 220 + discount)
        #expect(try snapshot(reopened, day).expense == 1100)
        #expect(try snapshot(reopened, next).income == 0)
        #expect(reopened.balanceMinor(for: s.accounts[2].id) == 350 && reopened.refundedMinor(for: b.id) == 200)
        #expect(try export(reopened).contains(try #require(a.splitGroupID).uuidString))
    }

    @Test(arguments: [true, false])
    func partialReceiptsRepriceAndUndo(_ split: Bool) throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try buy(s, split: split, pending: true, gross: 1050)
        let first = try claim(s, [a.id], "2", keep: true)
        let second = try claim(s, [a.id], "3", keep: true)
        try refund(s, a.id, "1.50", at: day)
        #expect(s.remainingReimbursementMinor(for: a.id) == 350)
        let draft = s.makeDraft(kind: .expense, editing: a.id)
        if split {
            var lines = draft.splitLines
            lines[0].amountText = "1.70"
            try ok(draft.applySplitPayment(lines, total: 1400))
        } else { draft.amountText = "1.70" }
        let bytes = try Data(contentsOf: url)
        let preview = try #require(s.expenseEditPreview(draft))
        #expect(preview.text.contains("¥0.30") && preview.text.contains("¥2.00") && preview.text.contains("¥3.00"))
        #expect(s.save(draft) != nil)
        if split {
            var staleLines = draft.splitLines
            staleLines[0].amountText = "1.60"
            try ok(draft.applySplitPayment(staleLines, total: 1390))
            #expect(s.save(draft, confirming: preview) != nil)
            staleLines[0].amountText = "1.70"
            try ok(draft.applySplitPayment(staleLines, total: 1400))
        } else {
            draft.amountText = "1.60"
            #expect(s.save(draft, confirming: preview) != nil)
            draft.amountText = "1.70"
        }
        #expect(try Data(contentsOf: url) == bytes)
        try ok(s.save(draft, confirming: preview))
        let reopened = try LedgerStartup.openLocalStore(at: url)
        let snap = try snapshot(reopened, day)
        #expect(snap.reimbursementIncome == 500 && snap.reimbursed == 0 && snap.refundIncome == 30)
        #expect(snap.expense == 0 && snap.income == 530 && snap.pending == (split ? 1230 : 0))
        #expect(reopened.balanceMinor(for: s.accounts[0].id) == -120 && reopened.balanceMinor(for: s.accounts[2].id) == 650)
        let receipt = reopened.receiptSummary(for: day)
        #expect(receipt.incomeMinor == 530 && receipt.recordCount == 3 && receipt.expenseMinor == 0)
        #expect(reopened.entries.filter(\.isReimbursementAdjustment).map(\.amountMinor).sorted() == [200, 300])
        #expect(reopened.remainingReimbursementMinor(for: a.id) == 0)
        try ok(reopened.cancelReplicaReimbursement(expenseIDs: [a.id]))
        #expect(reopened.entries.contains { $0.id == first.id } && !reopened.entries.contains { $0.id == second.id })
        #expect(try snapshot(reopened, day).income == 230)
        try ok(reopened.cancelReplicaRefunds(expenseID: a.id))
        #expect(try snapshot(reopened, day).income == 80)
        try ok(reopened.cancelReplicaReimbursement(expenseIDs: [a.id]))
        #expect(reopened.remainingReimbursementMinor(for: a.id) == 120 && reopened.budgetSpentMinor(for: day) == 0)
    }

    @Test(arguments: [BatchReimbursementAllocationPolicy(), .init(mode: .proportional)])
    func exhaustedBatchSourceAndCashEdits(_ policy: BatchReimbursementAllocationPolicy) throws {
        defer { cleanup() }
        let s = try fixture()
        try ok(s.updateBatchReimbursementAllocationPolicy(policy))
        let a = try buy(s, pending: true, gross: 1050)
        let b = try #require(s.entries.first { $0.splitLineIndex == 1 })
        let c = try buy(s, split: false, pending: true, gross: 200, discount: 0)
        let ids: Set<UUID> = [a.id, b.id, c.id]
        let first = try claim(s, [a.id], "3", keep: true)
        let batch = try claim(s, ids, "17", keep: false)
        #expect(s.entries.filter(\.isReimbursementAdjustment).map(\.amountMinor) == [430])
        #expect(s.budgetSpentMinor(for: day) == 430 && s.receiptSummary(for: day).expenseMinor == 430)
        let draft = s.makeDraft(kind: .expense, editing: a.id)
        var lines = draft.splitLines
        lines[0].amountText = "2.50"
        try ok(draft.applySplitPayment(lines, total: 1480))
        let preview = try #require(s.expenseEditPreview(draft))
        #expect(preview.text.contains("自付 ¥4.30") && preview.text.contains("收入 ¥2.70") && preview.text.contains("收入 ¥1.00"))
        try ok(s.save(draft, confirming: preview))
        #expect(try row(s, batch.id).reimbursementAllocations == batch.reimbursementAllocations)
        #expect(s.entries.filter(\.isReimbursementAdjustment).map(\.amountMinor).sorted() == [100, 270])
        try refund(s, a.id, "2.30", at: day)
        let snap = try snapshot(s, day)
        #expect(snap.refundIncome == 30 && snap.income == 600 && snap.expense == 0)
        #expect(snap.pending == 0 && snap.reimbursed == 1430 && snap.reimbursementIncome == 2000)
        #expect(s.receiptSummary(for: day).recordCount == 3)
        #expect(s.entries.contains { $0.id == first.id })
        try ok(s.updateBatchReimbursementAllocationPolicy(.init(mode: policy.mode == .fifo ? .proportional : .fifo)))
        for (cash, change) in [(1300, -130), (1430, 0), (1500, 70)] {
            let original = try row(s, batch.id)
            let selection = try #require(s.captureReimbursementSelection(expenseIDs: ids, completed: true))
            let text = Money.inputString(Int64(cash))
            let preview = try #require(s.previewReimbursementAllocations(selection: selection, amountText: text, editing: original))
            #expect(preview.allSatisfy { $0.policy == policy })
            #expect(preview.first { $0.source.id == a.id }?.eligibleMinor == 0)
            #expect(preview.reduce(0) { $0 + $1.receivedMinor } == cash)
            #expect(preview.reduce(0) { $0 + $1.overageMinor - $1.selfPaidMinor } == change)
            try ok(s.updateReplicaReimbursementReceipt(receiptID: batch.id, amountText: text, accountID: batch.accountID,
                date: batch.date, note: "", expectedSelection: selection))
            let result = try snapshot(s, day)
            #expect(result.income == 330 + max(change, 0) && result.expense == max(0, -change))
            #expect(result.reimbursementIncome == cash + 300 && result.reimbursed == 1430)
            #expect(s.balanceMinor(for: s.accounts[2].id) == cash + 530)
            #expect(s.budgetSpentMinor(for: day) == result.expense)
            #expect(s.receiptSummary(for: day).balanceMinor == Decimal(cash - 1100))
            #expect(s.entries.filter { $0.reimbursementAdjustmentReceiptID == batch.id }.count == (change == 0 ? 0 : 1))
        }
        let copy = try LedgerStartup.openLocalStore(at: url)
        #expect(try row(copy, batch.id).reimbursementAllocationSnapshot?.history.count == 3)
        #expect(try snapshot(copy, day).income == 400)
        let restored = try restoredCopy(copy)
        #expect(try snapshot(restored, day).income == 400)
        let exported = try export(restored)
        #expect(exported.contains("<v>15.00</v>") && exported.contains("<v>0.70</v>"))
        try ok(copy.cancelReplicaReimbursement(expenseIDs: ids))
        #expect(try snapshot(copy, day).pending == 1430)
        #expect(copy.entries.contains { $0.id == first.id })
    }

    @Test func mixedCardAndReceiptSources() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try buy(s)
        let b = try #require(s.entries.first { $0.splitLineIndex == 1 })
        try ok(s.setPendingReimbursement(true, confirming: a, expectedRemainingMinor: 220))
        try refund(s, a.id, "0.20", at: day)
        try refund(s, b.id, "2", at: day)
        _ = try claim(s, [a.id], "1.20", keep: true)
        let snap = try snapshot(s, day)
        #expect(snap.expense == 1030 && snap.pending == 80 && snap.reimbursed == 120 && snap.income == 0)
        #expect(s.receiptSummary(for: day).lines.first?.sourceIDs == [b.id])
        #expect(s.splitSummary(for: a)?.net == 1230 && s.splitSummary(for: a)?.expense == 1030)
        let cat = try #require(snap.expenseCategories.first)
        let card = try #require(LedgerSplitGroup.projections(matching: s.entries, in: s.entries, category: cat).values.first)
        #expect(card.members == [b] && card.net == 1030)
        let summary = try #require(LedgerSearchEngine.summary(s.entries, document: s.searchDocument))
        #expect(summary.expense == 1030 && summary.pendingReimbursement == 80 && summary.reimbursementIncome == 120)
    }

    @Test func crossCurrencyOverRefundAndReversal() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try buy(s, gross: 1050)
        let ordinary = try buy(s, split: false, gross: 1050)
        for id in [a.id, ordinary.id] {
            let source = try row(s, id)
            let preview = s.refundImpact(for: source, amountText: "2", currencyCode: "USD", accountID: s.accounts[4].id, date: next)
            #expect(preview?.contains("¥4.00") == true)
            let fx = try refund(s, id, "2", at: next, code: "USD", to: 4)
            #expect(fx.importedRefundFX?.sourceAmountMinor == 200 && fx.thirdCurrencyRefundPosting?.roundedAccountMinor == 1600)
        }
        try ok(s.setCustomRate("0.9", for: "HKD"))
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.balanceMinor(for: s.accounts[4].id) == 3200)
        #expect(try snapshot(reopened, next).refundIncome == 800)
        #expect(reopened.receiptSummary(for: next).incomeMinor == 800 && reopened.budgetSpentMinor(for: day) == 1230)
        try ok(reopened.cancelReplicaRefunds(expenseID: a.id))
        #expect(try snapshot(reopened, day).expense == 2230)
        #expect(try snapshot(reopened, next).refundIncome == 400)
        #expect(reopened.balanceMinor(for: s.accounts[4].id) == 1600)
    }

    @Test func foreignDiscountRoundsPaidOnce() throws {
        defer { cleanup() }
        let s = try fixture()
        var doc = s.searchDocument
        let row = LedgerEntry(date: day, kind: .expense, amountMinor: 15, accountID: s.accounts[3].id,
            category: "服饰", note: "", bookID: s.activeBookID, categoryID: s.categories[0].id, currencyCode: "USD",
            exchangeRate: "7.25", originalAmountMinor: 2, discountMinor: 7)
        var foreign = row
        foreign.originalDiscountMinor = 1
        doc.entries = [foreign]
        let interval = try #require(Calendar.current.dateInterval(of: .month, for: day))
        let snap = try #require(LedgerStatisticsEngine.snapshot(document: doc, scope: .init(), period: interval, groupsParents: false))
        #expect(snap.expense == 7 && snap.expenseCategories.first?.amount == 7)
        #expect(LedgerSearchEngine.summary(doc.entries, document: doc)?.expense == 7)
        var fx = LedgerEntry(date: next, kind: .refund, amountMinor: 15, sourceExpenseID: row.id,
                             category: "退款", note: "", bookID: s.activeBookID)
        fx.currencyCode = "USD"; fx.exchangeRate = "7.25"; fx.originalAmountMinor = 2
        doc.entries.append(fx)
        #expect(LedgerRefundIncome.preciseAppliedBaseMinor(for: foreign, in: doc.entries) == 7)
        #expect(LedgerRefundIncome.portion(forRefund: fx, in: doc.entries)?.amount == 7)
    }

    @Test func wechatReplicaAndIndependentRefundBatches() async throws {
        defer { cleanup() }
        let s = try fixture()
        try ok(s.setBudget(amountText: "30", cycle: .month, for: day))
        try ok(s.setBudgetCarrySettings(cycle: .month, enabled: true, startDate: day, carriesSurplus: true, carriesDeficit: true))
        let header = "交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号"
        let payment = "2026-11-15 12:00:00,服饰,店,商品,支出,¥10,现金,支付成功,A"
        let rebate = "2026-12-05 12:00:00,服饰-退款,店,商品,收入,¥2,现金,退款成功,R"
        func review(_ rows: [String], source: UUID? = nil) async -> LedgerCSVImportPreview {
            let raw = Data(([header] + rows).joined(separator: "\n").utf8)
            let p = await s.reviewImport(data: raw, fileName: "合成.csv", isWechat: true)
            guard let source else { return p }
            var options = LedgerImportReviewOptions().bound(to: p)
            options.refundSources[rows.count + 1] = source
            return await s.reviewImport(data: raw, fileName: "合成.csv", isWechat: true, options: options)
        }
        let seed = await review([payment])
        try ok(s.submitImport(seed))
        let original = try #require(s.entries.first)
        let all = await review([payment, rebate], source: original.id)
        try ok(s.submitImport(all, decision: .importAll))
        let batch = try #require(s.importHistory.first { $0.id == all.batchID })
        let copy = try #require(batch.rowMappings?.first)
        #expect(copy.isForcedReplica && copy.actualEntryID.uuid.6 >> 4 == 8)
        #expect(copy.actualEntryID == LedgerImportDigest.replicaID(bookID: batch.bookID, batchID: batch.id,
            original: original.id, index: 1, counter: 0))
        #expect(s.entries.first { $0.kind == .refund }?.sourceExpenseID == copy.actualEntryID)
        let november = try snapshot(s, day)
        #expect(november.expense == 1800 && november.refund == 200)
        #expect(november.expenseCategories.first?.entryIDs == [original.id, copy.actualEntryID])
        #expect(try snapshot(s, next).income == 0)
        #expect(s.receiptSummary(for: day).expenseMinor == 1800 && s.budgetBalance(cycle: .month, for: next).carried == 1200)
        #expect(s.balanceMinor(for: s.accounts[0].id) == -1800)
        let exported = try export(s)
        #expect(exported.components(separatedBy: copy.actualEntryID.uuidString).count == 3)
        let restored = try restoredCopy(LedgerStartup.openLocalStore(at: url))
        #expect(try snapshot(restored, day).expense == 1800)
        #expect(restored.importHistory.first { $0.id == batch.id }?.rowMappings == batch.rowMappings)
        try ok(s.deleteImportHistory(batch, deleteBills: true))
        #expect(s.entries == [original] && s.budgetBalance(cycle: .month, for: next).carried == 2000)
        let prior = try refund(s, original.id, "1", at: day, to: 0)
        let cross = await review([rebate], source: original.id)
        try ok(s.submitImport(cross))
        let reopened = try LedgerStartup.openLocalStore(at: url)
        let outside = try #require(reopened.importHistory.first { $0.id == cross.batchID })
        #expect(try snapshot(reopened, day).expense == 700)
        #expect(reopened.budgetBalance(cycle: .month, for: next).carried == 2300)
        #expect(reopened.receiptSummary(for: day).expenseMinor == 700)
        try ok(reopened.deleteImportHistory(outside, deleteBills: true))
        let after = try LedgerStartup.openLocalStore(at: url)
        #expect(Set(after.entries.map(\.id)) == [original.id, prior.id])
        #expect(after.balanceMinor(for: s.accounts[0].id) == -900 && after.budgetSpentMinor(for: day) == 900)
        #expect(try snapshot(after, day).expense == 900)
        #expect(after.budgetBalance(cycle: .month, for: next).carried == 2100)
    }

    @Test func scheduledDayAndImportedRowsAcrossSevenCards() async throws {
        defer { cleanup() }
        let s = try fixture()
        let iso = ISO8601DateFormatter()
        let start = try #require(iso.date(from: "2026-11-01T00:00:00+14:00"))
        let now = try #require(iso.date(from: "2026-12-13T09:00:00+08:00"))
        let report = try LedgerRecurringDomain.calendar(timeZoneIdentifier: "America/Los_Angeles")
        try ok(s.setBudget(amountText: "40", cycle: .month, for: day, calendar: report))
        try ok(s.setBudgetCarrySettings(cycle: .month, enabled: true, startDate: day, calendar: report,
                                        carriesSurplus: true, carriesDeficit: true))
        var plan = LedgerRecurringPlanDraft(bookID: s.activeBookID!, name: "合成订阅", accountID: s.accounts[0].id,
            categoryID: s.categories[0].id, amountMinor: 345, startAt: start, totalOccurrences: 2,
            timeZoneIdentifier: "Pacific/Kiritimati")
        plan.rule = .monthly(everyMonths: 1, monthDays: [1], includesLastDay: false)
        try ok(s.createRecurringPlan(plan, now: start))
        try ok(s.setAutomaticRecurringExecution(true, bookID: s.activeBookID!))
        #expect(s.runDueRecurringPlans(now: now.addingTimeInterval(0.99)) == 2)
        #expect(s.recurringExecutionMessage == nil && s.recurringFailures.isEmpty && !s.recurringLimitReached)
        let data = Data("""
        日期,类型,金额,一级分类,二级分类,账户1,账户2,备注,货币,标签,账单ID
        2026年11月15日 12:00:00,支出,10,服饰,,现金,,合成,CNY,,1
        2026年12月05日 12:00:00,退款,2,,,现金,,退,CNY,,1
        """.utf8)
        let preview = await s.reviewImport(data: data, fileName: "合成.csv", isWechat: false)
        try ok(s.submitImport(preview))
        let a = try buy(s)
        try refund(s, a.id, "2.50", at: next)
        let b = try #require(s.entries.first { $0.splitLineIndex == 1 })
        try ok(s.setPendingReimbursement(true, confirming: b, expectedRemainingMinor: 1230))
        _ = try claim(s, [b.id], "3", keep: true)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        let occurrences = try #require(reopened.currentRecurringPlans.first).occurrences
        #expect(occurrences.map(\.scheduledDayKey) == ["20261101", "20261201"])
        #expect(reopened.runDueRecurringPlans(now: now) == 0)
        let sheet = try export(reopened)
        for occurrence in occurrences {
            let entry = try row(reopened, occurrence.entryID)
            #expect(entry.date == occurrence.scheduledAt && occurrence.postedAt == now)
            #expect(entry.createdAt == now && entry.updatedAt == now)
            #expect(sheet.contains(iso.string(from: entry.date)))
            let civil = entry.accountingDate(in: report)
            #expect(report.component(.day, from: civil) == 1)
            #expect(reopened.receiptSummary(for: civil, calendar: report).expenseMinor == 345)
            #expect(reopened.entriesForCalendarDay(civil, calendar: report).map(\.id) == [entry.id])
        }
        let november = try snapshot(reopened, day, calendar: report)
        let december = try snapshot(reopened, next, calendar: report)
        #expect(LedgerStatisticsSection.allCases.count == 7)
        #expect(november.expense == 1145 && november.income == 0 && november.refund == 450)
        #expect(december.expense == 345 && december.income == 30 && december.refundIncome == 30)
        #expect(november.expenseCategories.first?.entryIDs.contains(occurrences[0].entryID) == true)
        #expect(december.expenseCategories.first?.entryIDs == [occurrences[1].entryID])
        #expect(november.sourceIDs["expense"]?.count == 3 && december.sourceIDs["expense"]?.count == 1)
        #expect(november.pending == 930 && november.reimbursed == 300 && november.reimbursementIncome == 300)
        #expect(december.pending == 0 && december.reimbursementIncome == 0)
        let owners = LedgerAssetOwnerOptions(isMultiBookEnabled: true)
        for (anchor, flow, balance) in [(day, november, Int64(-2495)), (next, december, -2390)] {
            let month = try #require(report.dateInterval(of: .month, for: anchor))
            let buckets = LedgerStatisticsPeriod.buckets(in: month, cycle: .month, calendar: report)
            let points = buckets.compactMap {
                LedgerStatisticsEngine.snapshot(document: reopened.searchDocument, scope: .init(), period: $0,
                                                groupsParents: false, calendar: report)
            }
            #expect(points.count == buckets.count && points.first?.expense == 345)
            #expect(points.reduce(0) { $0 + $1.expense } == flow.expense)
            #expect(points.reduce(0) { $0 + $1.income } == flow.income)
            #expect(flow.transfer == 0 && flow.fee == 0 && flow.repayments == 0 && flow.recharge == 0)
            let assets = try #require(reopened.assetDisplayTotals(options: owners, asOf: month.end,
                                                                 statisticsScope: .init(), calendar: report))
            #expect(assets.net == balance)
            #expect(reopened.budgetSpentMinor(for: anchor, calendar: report) == flow.expense)
            let receipts = buckets.map { reopened.receiptSummary(for: $0.start, calendar: report) }
            #expect(receipts.reduce(Decimal(0)) { $0 + $1.expenseMinor } == Decimal(flow.expense))
            #expect(receipts.reduce(Decimal(0)) { $0 + $1.incomeMinor } == Decimal(flow.income))
        }
        #expect(reopened.budgetBalance(cycle: .month, for: next, calendar: report).carried == 2855)
        let restored = try restoredCopy(reopened)
        try LedgerRecurringLedger.validate(restored.storedDocument)
        #expect(restored.currentRecurringPlans.first?.occurrences == occurrences)
        #expect(try snapshot(restored, day, calendar: report).expense == november.expense)
        #expect(try snapshot(restored, next, calendar: report).income == december.income)
        #expect(restored.budgetBalance(cycle: .month, for: next, calendar: report).carried == 2855)
    }

    @Test func closedOrdinaryRepriceWithForeignRefund() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try buy(s, split: false, pending: true, gross: 1050)
        _ = try claim(s, [a.id], "8", keep: false)
        #expect(try snapshot(s, day).expense == 200)
        let draft = s.makeDraft(kind: .expense, editing: a.id)
        draft.amountText = "6.50"
        let stale = try #require(s.expenseEditPreview(draft))
        #expect(stale.text.contains("自付 ¥2.00") && stale.text.contains("收入 ¥2.00"))
        let fx = try refund(s, a.id, "1", at: next, code: "USD", to: 4)
        let bytes = try Data(contentsOf: url)
        #expect(s.save(draft, confirming: stale) != nil)
        #expect(try Data(contentsOf: url) == bytes)
        let edit = s.makeDraft(kind: .expense, editing: a.id)
        edit.amountText = "6.50"
        let preview = try #require(s.expenseEditPreview(edit))
        #expect(preview.text.contains("超退收入 ¥0.00 → ¥1.00"))
        #expect(preview.text.contains("收入 ¥5.00 → 收入 ¥8.00"))
        try ok(s.save(edit, confirming: preview))
        let copy = try LedgerStartup.openLocalStore(at: url)
        let before = try snapshot(copy, day)
        #expect(before.expense == 0 && before.income == 800 && before.pending == 0)
        #expect(try snapshot(copy, next).refundIncome == 100)
        #expect(copy.balanceMinor(for: s.accounts[4].id) == 800)
        #expect(copy.balanceMinor(for: s.accounts[0].id) == -600)
        #expect(copy.balanceMinor(for: s.accounts[2].id) == 800)
        copy.pendingDeleteID = fx.id
        copy.deletePendingEntry()
        #expect(try snapshot(copy, next).income == 0)
        #expect(try snapshot(copy, day).income == 200)
        #expect(copy.balanceMinor(for: s.accounts[4].id) == 0)
        #expect(copy.remainingReimbursementMinor(for: a.id) == 0)
    }

    @Test func endOfMonthSettlementAndZeroSigns() throws {
        defer { cleanup() }
        let s = try fixture()
        let period = try #require(Calendar.current.dateInterval(of: .month, for: day))
        let close = period.end.addingTimeInterval(-1)
        let a = try buy(s, pending: true)
        let selection = try #require(s.captureReimbursementSelection(expenseIDs: Set(s.entries.map(\.id)), completed: false))
        try ok(s.registerReimbursement(confirming: selection, amountText: "14", accountID: s.accounts[2].id,
                                       date: close, note: "", remainderPolicy: .closeRemainder))
        #expect(try snapshot(s, day).expense == 50)
        #expect(try snapshot(s, next).expense == 0)
        #expect(s.receiptSummary(for: close).expenseMinor == 50 && s.budgetSpentMinor(for: day) == 50)
        let old = try row(s, a.id)
        try refund(s, a.id, "0.50", at: close)
        #expect(s.entries.allSatisfy { !$0.isReimbursementAdjustment })
        #expect(try snapshot(s, day).expense == 0)
        #expect(try row(s, a.id).amountMinor == old.amountMinor)
        let money = LedgerMoneyDisplayOptions()
        for sign in ["-", "−", "+"] {
            #expect(money.amount(0, directionRequested: sign) == "¥0.00")
            #expect(money.direction(sign, amount: sign + "¥0.00") == "¥0.00")
        }
        #expect(money.amountText(in: "净额 -¥0.00 · 待报 −¥0.00") == "净额 ¥0.00 · 待报 ¥0.00")
    }
}
