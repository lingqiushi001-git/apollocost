import Foundation
@main struct CurrencyChecks {
    @MainActor static func main() throws {
        var count = 0
        func check(_ ok: Bool, _ message: String) { guard ok else { fatalError(message) }; count += 1 }
        check(LedgerCurrency.convert(200, rate: "6.68391185") == 1337, "round USD to CNY cents")
        let nativeReset = LedgerEntry(date: Date(), kind: .balanceAdjustment, amountMinor: 1000, category: "余额调整", note: "", currencyCode: "HKD")
        check(LedgerCurrency.displayEntryAmount(nativeReset) == "HK$10.00", "native adjustment must not be mislabeled base currency")
        let foreignRow = LedgerEntry(date: Date(), kind: .expense, amountMinor: 6685, category: "餐饮", note: "", currencyCode: "USD", exchangeRate: "6.68507154", originalAmountMinor: 1000)
        check(LedgerCurrency.displayEntryAmount(foreignRow) == "$10.00", "foreign row uses nominal amount instead of base valuation")
        let baseRow = LedgerEntry(date: Date(), kind: .expense, amountMinor: 6685, category: "餐饮", note: "")
        check(LedgerCurrency.displayEntryAmount(baseRow) == "¥66.85", "base-only row retains base currency")
        check(LedgerCurrency.convert(1, rate: "0.5") == 1, "round half cent")
        for rate in ["", "0", "-1", "NaN", "inf", "1e2", "1,2", "1.12345678901"] { check(LedgerCurrency.convert(200, rate: rate) == nil, "reject invalid rate: \(rate)") }
        check(LedgerCurrency.convert(10000000000, rate: "0.0000000001") == 1, "ten decimal places preserve one cent")
        check(LedgerCurrency.convert(1000000000, rate: "0.000000001") == 1, "nine decimal places preserve one cent")
        check(LedgerCurrency.convert(Int64.max, rate: "2") == nil, "reject overflow")
        check(LedgerCurrency.convert(200, rate: "1.00000000") == 200, "CNY identity")
        let usdToHKD = LedgerCurrency.crossRate(sourceBaseRate: "7.20", destinationBaseRate: "0.85")
        check(usdToHKD.flatMap { LedgerCurrency.convert(2, rate: $0) } == 17,
              "USD 0.02 converts to native HKD 0.17 before rounding to CNY")
        check(LedgerCurrency.convert(2, rate: "7.20").flatMap { base in
            LedgerCurrency.reciprocalRate("0.85").flatMap { LedgerCurrency.convert(base, rate: $0) }
        } == 16, "rounding to intermediate CNY would incorrectly produce HKD 0.16")
        check(LedgerCurrency.convert(1, rate: "0.00000001") == 0, "valid tiny rate rounds to zero")
        check(LedgerCurrency.rate(original: 200, converted: 1400) == "7", "derive rate from base input")
        check(LedgerCurrency.rate(original: 0, converted: 1400) == nil, "no division by zero")
        check(LedgerCurrency.rate(original: 300, converted: 100).flatMap { LedgerCurrency.convert(300, rate: $0) } == 100, "recurring ratio rounds to 8 places")
        check(LedgerCurrency.roundedRate("6.68391185", precision: 6) == "6.683912", "reference six-place rounding")
        check(LedgerCurrency.roundedRate("6.683912", precision: 8) == "6.68391200", "increasing precision pads without inventing digits")
        check(LedgerCurrency.roundedRate("1.234567895", precision: 8) == "1.23456790", "decimal half-up rounding at precision boundary")
        check(LedgerCurrency.roundedRate("0.0000000001", precision: 10) == "0.0000000001", "small ten-place rate retains exact digits")
        check(LedgerCurrency.roundedRate("0.0000000001", precision: 6) == nil, "precision cannot silently produce a zero rate")
        check(LedgerCurrency.roundedRate("bad", precision: 8) == nil && LedgerCurrency.roundedRate("1", precision: 11) == nil, "invalid precision and text rejected")
        check(LedgerCurrency.rate(original: 10000000000, converted: 1, precision: 10) == "0.0000000001", "reverse conversion honors ten-place precision")
        check(LedgerCurrency.rate(original: 10000000000, converted: 1, precision: 6) == nil, "unrepresentable reverse conversion rejected")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-fx-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = root.appendingPathComponent("ledger.json")
        let store = LedgerStore(fileURL: ledger)
        let before = store.totalBalanceMinor
        let draft = store.makeDraft(kind: .expense)
        draft.amountText = "2"; draft.currencyCode = "USD"; draft.exchangeRate = "6.68391185"
        check(store.save(draft) == nil, "foreign expense saves")
        let saved = store.entries.first { $0.currencyCode == "USD" }!
        check(saved.amountMinor == 1337 && saved.originalAmountMinor == 200, "base and original stored separately")
        check(store.totalBalanceMinor == before - 1337, "account uses CNY value")
        let reload = LedgerStore(fileURL: ledger)
        let loaded = reload.entries.first { $0.id == saved.id }!
        check(loaded.amountMinor == saved.amountMinor && loaded.originalAmountMinor == saved.originalAmountMinor && loaded.currencyCode == saved.currencyCode && loaded.exchangeRate == saved.exchangeRate, "all foreign metadata reloads")
        let edit = reload.makeDraft(kind: .expense, editing: saved.id)
        check(Money.parseMinorUnits(edit.amountText) == 200 && edit.currencyCode == "USD", "editing uses original amount")
        edit.note = "fictional exchange test"
        check(reload.save(edit) == nil && reload.totalBalanceMinor == before - 1337, "remark edit does not convert twice")
        edit.amountText = "3"
        check(reload.save(edit) == nil && reload.entries.first { $0.id == saved.id }!.amountMinor == 2005, "amount edit recomputes once")
        let bytes = try Data(contentsOf: ledger)
        edit.exchangeRate = "0"
        check(reload.save(edit) != nil && (try? Data(contentsOf: ledger)) == bytes, "invalid rate writes nothing")
        edit.exchangeRate = "6.68391185"; edit.discountText = "1"
        check(reload.save(edit) != nil && (try? Data(contentsOf: ledger)) == bytes, "unverified foreign discount guarded")
        edit.discountText = "0"; edit.currencyCode = "CNY"; edit.exchangeRate = nil
        check(reload.save(edit) == nil && reload.entries.first { $0.id == saved.id }!.originalAmountMinor == nil && reload.entries.first { $0.id == saved.id }!.currencyCode == "CNY", "switch to CNY clears foreign metadata")
        let income = reload.makeDraft(kind: .income)
        income.amountText = "2"; income.currencyCode = "USD"; income.exchangeRate = "6.68391185"
        check(reload.save(income) == nil && reload.totalBalanceMinor == before - 300 + 1337, "foreign income affects balance in CNY")
        let reimbursable = reload.makeDraft(kind: .expense)
        reimbursable.amountText = "2"; reimbursable.currencyCode = "USD"; reimbursable.exchangeRate = "6.68391185"; reimbursable.isReimbursable = true
        check(reload.save(reimbursable) == nil, "foreign reimbursable expense saves")
        let foreignSource = reload.entries.first { $0.currencyCode == "USD" && $0.isReimbursable }!
        let beforeReimbursement = reload.totalBalanceMinor
        let beforeSplitBytes = try Data(contentsOf: ledger)
        check(reload.applyReimbursement(expenseID: foreignSource.id, amountText: "5", date: Date(), accountID: foreignSource.accountID, remainderPolicy: .keepPending, splitsPendingRemainder: true) != nil, "foreign partial split is rejected")
        check((try? Data(contentsOf: ledger)) == beforeSplitBytes && reload.totalBalanceMinor == beforeReimbursement, "rejected foreign split changes no ledger or balance")
        let closedLedger = root.appendingPathComponent("closed-ledger.json")
        try beforeSplitBytes.write(to: closedLedger)
        let closed = LedgerStore(fileURL: closedLedger)
        check(closed.applyReimbursement(expenseID: foreignSource.id, amountText: "5", date: Date(), accountID: foreignSource.accountID, remainderPolicy: .closeRemainder, splitsPendingRemainder: true) == nil, "foreign partial close succeeds in isolated ledger")
        let closedReload = LedgerStore(fileURL: closedLedger)
        let closedSource = closedReload.entries.first { $0.id == foreignSource.id }
        let closedReceipt = closedReload.entries.first { $0.sourceExpenseID == foreignSource.id }
        check(closedSource?.originalAmountMinor == foreignSource.originalAmountMinor && closedSource?.exchangeRate == foreignSource.exchangeRate && closedSource?.reimbursementStatus == .completed, "foreign source metadata survives partial close and reload")
        check(closedReceipt?.currencyCode == "CNY" && closedReceipt?.amountMinor == 500 && closedReload.totalBalanceMinor == beforeReimbursement + 500, "partial close receipt and balance use base currency")
        let adjustment = closedReload.entries.first { $0.reimbursementAdjustmentReceiptID == closedReceipt?.id }
        check(adjustment?.kind == .expense && adjustment?.amountMinor == 837 && adjustment?.currencyCode == "CNY", "partial close difference records base-currency shortfall")
        check(closedReload.cancelReplicaReimbursement(expenseIDs: [foreignSource.id]) == nil, "cancel foreign partial close succeeds")
        let cancelled = LedgerStore(fileURL: closedLedger)
        let restoredSource = cancelled.entries.first { $0.id == foreignSource.id }
        check(restoredSource?.currencyCode == foreignSource.currencyCode && restoredSource?.originalAmountMinor == foreignSource.originalAmountMinor && restoredSource?.exchangeRate == foreignSource.exchangeRate && restoredSource?.reimbursementStatus == .pending, "cancel restores foreign source and pending status")
        check(cancelled.entries.allSatisfy { $0.sourceExpenseID != foreignSource.id && $0.reimbursementAdjustmentReceiptID != closedReceipt?.id } && cancelled.totalBalanceMinor == beforeReimbursement, "cancel removes receipt and difference and restores balance after reload")
        check(cancelled.createReplicaAccount(name: "Fictional USD receipt", note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "USD", ownerBookID: cancelled.activeBookID!, includesInAssets: true, selectableForRecords: true, valuationRate: "6.68391185") == nil, "create isolated foreign receipt account")
        let usdAccount = cancelled.accounts.first { $0.name == "Fictional USD receipt" }!
        let beforeForeignAccountClaim = try Data(contentsOf: closedLedger)
        check(cancelled.applyReimbursement(expenseID: foreignSource.id, amountText: "5", date: Date(), accountID: usdAccount.id, remainderPolicy: .closeRemainder, splitsPendingRemainder: true) != nil, "single claim rejects foreign receipt account")
        check((try? Data(contentsOf: closedLedger)) == beforeForeignAccountClaim && cancelled.balanceMinor(for: usdAccount.id) == 1000, "foreign receipt account rejection preserves ledger and native balance")
        check(cancelled.applyReplicaBatchReimbursement(expenseIDs: [foreignSource.id], accountID: usdAccount.id, date: Date(), amountText: "5") != nil && (try? Data(contentsOf: closedLedger)) == beforeForeignAccountClaim, "management entry rejects foreign source without writing")
        check(reload.applyReimbursement(expenseID: foreignSource.id, amountText: "5", date: Date(), accountID: foreignSource.accountID, remainderPolicy: .keepPending) == nil, "reimbursement accepts base amount")
        let reimbursement = reload.entries.first { $0.sourceExpenseID == foreignSource.id }!
        check(reimbursement.currencyCode == "CNY" && reimbursement.originalAmountMinor == nil && reload.totalBalanceMinor == beforeReimbursement + 500, "base reimbursement is not mislabeled USD")
        let transfer = reload.makeDraft(kind: .transfer)
        transfer.amountText = "1"; transfer.currencyCode = "USD"; transfer.exchangeRate = "6.68391185"
        check(reload.save(transfer) != nil, "unverified foreign transfer guarded")
        let precise = reload.makeDraft(kind: .income)
        precise.amountText = "1"; precise.currencyCode = "USD"; precise.exchangeRate = "0.1234567891"; precise.note = "ten-place-fictional-check"
        let balanceBeforePrecise = reload.totalBalanceMinor
        check(reload.save(precise) == nil && reload.totalBalanceMinor == balanceBeforePrecise + 12, "ten-place stored rate affects balance once")
        let preciseReload = LedgerStore(fileURL: ledger).entries.first { $0.note == "ten-place-fictional-check" }
        check(preciseReload?.exchangeRate == "0.1234567891" && preciseReload?.amountMinor == 12 && preciseReload?.originalAmountMinor == 100, "ten-place rate survives persistence without losing digits")
        print("PASS: \(count) currency conversion checks")
    }
}
