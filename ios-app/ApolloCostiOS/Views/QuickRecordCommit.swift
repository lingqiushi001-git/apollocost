import ApolloCostCore
import Foundation

@MainActor
enum QuickRecordCommit {
    /// Preview through the same decimal calculator as save without consuming the user's expression.
    static func previewMinor(_ draft: EntryDraft) -> Int64? {
        draft.previewAmountMinor()
    }

    static func selectCurrency(_ code: String, for draft: EntryDraft, rate: (String) -> String) {
        guard code != (draft.currencyCode ?? "CNY") else { return }
        draft.currencyCode = code
        draft.exchangeRate = code == "CNY" ? nil : rate(code)
    }

    static func save(_ draft: EntryDraft, in store: LedgerStore, again: Bool,
                     confirming preview: LedgerStore.ExpenseEditPreview? = nil) -> String? {
        if draft.pendingAmountOperation != nil, let error = draft.finishAmountCalculation() { return error }
        guard let minor = Money.parseMinorUnits(draft.amountText), minor > 0 || (minor == 0 && draft.allowsOrdinaryZero) else {
            if draft.allowsOrdinaryZero { return "请输入有效金额，最多输入两位小数。" }
            return "金额必须大于 0，最多输入两位小数。"
        }
        if draft.hasSameTransferAccount {
            return "转出与转入账户须不同。"
        }
        if draft.feeText.isEmpty { draft.feeText = "0" }
        if draft.discountText.isEmpty { draft.discountText = "0" }
        return again ? store.saveAndPrepareNext(draft, confirming: preview) : store.save(draft, confirming: preview)
    }
}
