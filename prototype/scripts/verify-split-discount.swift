import Foundation

@main struct SplitDiscountChecks {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ApolloCostSplitCoupon-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let previous = UserDefaults.standard.object(forKey: "ApolloCost.activeBookID")
        defer { if let previous { UserDefaults.standard.set(previous, forKey: "ApolloCost.activeBookID") } else { UserDefaults.standard.removeObject(forKey: "ApolloCost.activeBookID") } }
        var checks = 0
        func check(_ value: Bool, _ label: String) { guard value else { fputs("FAIL: \(label)\n", stderr); exit(1) }; checks += 1 }
        var doc = LedgerDocument.starter(); doc.entries = []
        let book = doc.books[0].id
        doc.accounts = [LedgerAccount(name: "实验优惠A", openingBalanceMinor: 99800, bookID: book), LedgerAccount(name: "实验优惠B", openingBalanceMinor: 50300, bookID: book, sortOrder: 1)]
        let a = doc.accounts[0].id, b = doc.accounts[1].id
        let file = root.appendingPathComponent("coupon.json")
        try LedgerPersistence(fileURL: file).save(doc)
        let store = LedgerStore(fileURL: file)
        let draft = store.makeDraft(kind: .expense); draft.category = "餐饮"; draft.note = "实验组合优惠DN"
        let lines = [EntrySplitDraft(accountID: a, amountText: "2", discountText: "1"), EntrySplitDraft(accountID: b, amountText: "1")]
        check(draft.applySplitPayment(lines, total: 300) == nil, "observed nominal3/discount1 selection applies")
        check(draft.amountText == "3" && draft.discountText == "1" && draft.discountAccountID == a && draft.accountID == a && draft.splitLines == lines, "selection keeps nominal amounts and coupon attribution")
        check(store.save(draft) == nil, "observed coupon split saves")
        let entry = store.entries[0], ids = entry.splitLines.map(\.id)
        check(entry.amountMinor == 300 && entry.discountMinor == 100 && entry.discountAccountID == a && entry.expensePaidMinor == 200, "gross3 discount1 net2 persisted in existing fields")
        check(entry.splitLines.map(\.amountMinor) == [200,100] && ids == lines.map(\.id), "line gross and IDs stable")
        check(store.balanceMinor(for: a) == 99700 && store.balanceMinor(for: b) == 50200, "actual DN A997 B502 posting")
        let day = Calendar.current.dateInterval(of: .day, for: draft.date)!
        check(store.incomeExpenseStatistics(from: day.start, to: day.end).expense == 200, "expense statistics use net2")
        check(store.budgetSpentMinor(for: draft.date) == 200, "budget uses net2")
        check(store.receiptSummary(for: draft.date).expenseMinor == 200, "receipt uses net2")
        let persisted = try Data(contentsOf: file)
        let json = try JSONSerialization.jsonObject(with: persisted) as! [String: Any]
        let row = (json["entries"] as! [[String: Any]])[0]
        check((row["splitLines"] as! [[String: Any]]).allSatisfy { $0["discountText"] == nil && $0["discountMinor"] == nil }, "no new persisted line fields or schema")
        check(json["schemaVersion"] as? Int == doc.schemaVersion, "old schema retained")
        let reloaded = LedgerStore(fileURL: file)
        let edit = reloaded.makeDraft(kind: .expense, editing: entry.id)
        check(edit.splitLines.map(\.discountText) == ["1","0"] && edit.splitLines.map(\.id) == ids, "reload reconstructs inline coupon draft and original IDs")
        check(edit.applySplitPayment(edit.splitLines, total: 300) == nil && reloaded.save(edit) == nil, "reconstructed coupon draft saves again")
        check(reloaded.balanceMinor(for: a) == 99700 && reloaded.balanceMinor(for: b) == 50200, "repeat edit does not double post discount")
        let beforeInvalid = try Data(contentsOf: file)
        for mode in 0..<9 {
            let invalid = reloaded.makeDraft(kind: .expense, editing: entry.id)
            let oldLines = invalid.splitLines, oldAmount = invalid.amountText, oldDiscount = invalid.discountText
            var changed = oldLines; var total: Int64 = 300
            switch mode {
            case 0: changed[0].discountText = "2.01"
            case 1: changed[0].discountText = "-1"
            case 2: changed[0].discountText = "1.001"
            case 3: changed[0].discountText = "1e2"
            case 4: changed[1].discountText = "0.01"
            case 5: changed[1].accountID = a
            case 6: changed[1].accountID = nil
            case 7: total = 301
            default: changed[0].amountText = Money.inputString(Int64.max); changed[0].discountText = "0"; changed[1].amountText = "1"; total = Int64.max
            }
            check(invalid.applySplitPayment(changed, total: total) != nil, "invalid allocation rejected \(mode)")
            check(invalid.splitLines == oldLines && invalid.amountText == oldAmount && invalid.discountText == oldDiscount && (try? Data(contentsOf: file)) == beforeInvalid, "rejection is atomic \(mode)")
        }
        let mismatch = reloaded.makeDraft(kind: .expense, editing: entry.id); mismatch.discountText = "0.5"
        check(reloaded.save(mismatch) != nil && (try? Data(contentsOf: file)) == beforeInvalid, "inconsistent parent coupon cannot be saved")
        let cleared = reloaded.makeDraft(kind: .expense, editing: entry.id)
        var noCoupon = cleared.splitLines; noCoupon[0].discountText = ""
        check(cleared.applySplitPayment(noCoupon, total: 300) == nil && reloaded.save(cleared) == nil, "blank coupon removes it")
        check(reloaded.balanceMinor(for: a) == 99600 && reloaded.balanceMinor(for: b) == 50200 && reloaded.entries[0].discountMinor == 0, "removal debits original A gross2")
        let restored = reloaded.makeDraft(kind: .expense, editing: entry.id)
        check(restored.applySplitPayment(lines, total: 300) == nil && reloaded.save(restored) == nil, "coupon can be restored")
        check(reloaded.saveRecordTemplate(entryID: entry.id, name: "实验优惠模板") == nil, "coupon split template saves")
        let template = reloaded.savedRecordTemplates.first!
        let first = reloaded.makeDraftFromTemplate(template.id)!, second = reloaded.makeDraftFromTemplate(template.id)!
        check(first.splitLines.map(\.discountText) == ["1","0"] && first.discountAccountID == a, "template retains coupon affiliation")
        check(Set(first.splitLines.map(\.id)).isDisjoint(with: Set(second.splitLines.map(\.id))) && Set(first.splitLines.map(\.id)).isDisjoint(with: Set(ids)), "templates create fresh line IDs")
        let beforeFailure = try Data(contentsOf: file), beforeRows = reloaded.entries
        try FileManager.default.removeItem(at: file); try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let failure = reloaded.makeDraft(kind: .expense, editing: entry.id); failure.note = "实验失败写入"
        check(reloaded.save(failure) != nil && reloaded.entries == beforeRows, "write failure restores in-memory coupon record")
        try FileManager.default.removeItem(at: file); try beforeFailure.write(to: file)
        reloaded.pendingDeleteID = entry.id; reloaded.deletePendingEntry()
        check(reloaded.entries.isEmpty && reloaded.balanceMinor(for: a) == 99800 && reloaded.balanceMinor(for: b) == 50300, "only-parent cleanup reverses both allocation and coupon")
        print("PASS: \(checks) isolated split-discount checks")
    }
}
