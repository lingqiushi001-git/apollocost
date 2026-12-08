import ApolloCostCore
import Foundation

@MainActor
enum QuickRecordCommit {
    /// Preview through the same decimal calculator as save without consuming the user's expression.
    static func previewMinor(_ draft: EntryDraft) -> Int64? {
        guard let operation = draft.pendingAmountOperation, let first = draft.firstAmountMinor else {
            return Money.parseMinorUnits(draft.amountText.isEmpty ? "0" : draft.amountText)
        }
        guard !draft.amountText.isEmpty else { return nil }
        let preview = EntryDraft(kind: draft.kind, accounts: [])
        preview.amountText = Money.inputString(first)
        guard preview.beginAmountCalculation(operation) == nil else { return nil }
        preview.amountText = draft.amountText
        guard preview.finishAmountCalculation() == nil else { return nil }
        return Money.parseMinorUnits(preview.amountText)
    }

    static func selectCurrency(_ code: String, for draft: EntryDraft, rate: (String) -> String) {
        guard code != (draft.currencyCode ?? "CNY") else { return }
        draft.currencyCode = code
        draft.exchangeRate = code == "CNY" ? nil : rate(code)
    }

    static func save(_ draft: EntryDraft, in store: LedgerStore, again: Bool) -> String? {
        if draft.pendingAmountOperation != nil, let error = draft.finishAmountCalculation() { return error }
        guard let minor = Money.parseMinorUnits(draft.amountText), minor > 0 else {
            return "金额必须大于 0，最多输入两位小数。"
        }
        if draft.kind == .transfer, draft.fromAccountID == draft.toAccountID {
            return "转出与转入账户须不同。"
        }
        if draft.feeText.isEmpty { draft.feeText = "0" }
        if draft.discountText.isEmpty { draft.discountText = "0" }
        return again ? store.saveAndPrepareNext(draft) : store.save(draft)
    }
}
