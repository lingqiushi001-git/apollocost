import Foundation

extension LedgerEntry {
    /// The source expense may have refunds or reimbursements. Never reuse the linked postings themselves.
    fileprivate var isOrdinaryDuplicateSource: Bool {
        [.expense, .income, .transfer].contains(kind)
            && !isInstallmentOwned && retainedInstallmentContext == nil && !isRecurringOwned
            && sourceExpenseID == nil && !isReimbursementReceipt && !isReimbursementAdjustment
            && reimbursementAllocations == nil && (kind == .expense || reimbursementBatchID == nil)
            && relatedLoanAccountID == nil && !isSplitGroupMember && splitLineIndex == nil
            && importedRefundFX == nil && crossCurrencyRefund == nil && thirdCurrencyRefundPosting == nil
    }
}

public enum LedgerAutoMapper {
    public struct Suggestion: Equatable, Sendable {
        public let category: LedgerCategory?
        public let account: LedgerAccount?
        public let matchedKeyword: String?
    }

    /// Callers supply current-book choices and recent visible history, newest first.
    public static func suggest(text: String, kind: EntryKind, currencyCode: String,
                               rules: [LedgerLocalPreferenceSnapshot.MerchantMappingRule],
                               historyEntries: [LedgerEntry], categories: [LedgerCategory],
                               accounts: [LedgerAccount]) -> Suggestion {
        let empty = Suggestion(category: nil, account: nil, matchedKeyword: nil)
        guard !text.isEmpty, kind == .expense || kind == .income else { return empty }
        func available(_ category: LedgerCategory) -> Bool {
            guard category.kind == kind, !category.isArchived, category.isOrdinaryEntryCategory else { return false }
            guard let parent = category.parentID else { return true }
            return categories.contains { $0.id == parent && $0.bookID == category.bookID &&
                $0.kind == kind && !$0.isArchived && $0.isOrdinaryEntryCategory }
        }
        func selectable(_ account: LedgerAccount) -> Bool {
            account.currencyCode == currencyCode && !account.isArchived && account.selectableForRecords != false
        }
        var best: (rule: LedgerLocalPreferenceSnapshot.MerchantMappingRule, keyword: String)?
        for rule in rules where rule.kind == kind.rawValue {
            let keyword = rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            if keyword.count > (best?.keyword.count ?? 0), text.range(of: keyword, options: .caseInsensitive) != nil {
                best = (rule, keyword)
            }
        }
        if let best {
            let categoryName = best.rule.categoryName?.trimmingCharacters(in: .whitespaces)
            let accountName = best.rule.accountName?.trimmingCharacters(in: .whitespaces)
            let matchingCategories = categories.filter { available($0) && $0.name == categoryName }
            let matchingAccounts = accounts.filter { selectable($0) && $0.name == accountName }
            // Ambiguous names (e.g. two children named "其他") must be reviewed manually.
            return Suggestion(category: matchingCategories.count == 1 ? matchingCategories.first : nil,
                              account: matchingAccounts.count == 1 ? matchingAccounts.first : nil,
                              matchedKeyword: best.keyword)
        }
        for entry in historyEntries where entry.kind == kind && entry.isOrdinaryDuplicateSource {
            let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard note.count >= 2, text.range(of: note, options: .caseInsensitive) != nil else { continue }
            let category = categories.first { $0.id == entry.categoryID && available($0) }
            let account = accounts.first { $0.id == entry.accountID && $0.kind != .loan && selectable($0) }
            if category != nil || account != nil {
                return Suggestion(category: category, account: account, matchedKeyword: nil)
            }
        }
        return empty
    }
}

extension LedgerStore {
    public func canDuplicate(_ entry: LedgerEntry) -> Bool {
        guard storageUsable, let book = activeBook, !book.isArchived, entry.bookID == book.id,
              entry.isOrdinaryDuplicateSource else { return false }
        // Loan principal and repayment are transfers. Only the interest posting has relatedLoanAccountID.
        let ids = entry.referencedAccountIDs
        return !storedDocument.accounts.contains { $0.kind == .loan && ids.contains($0.id) }
    }

    public func makeDuplicateDraft(from entry: LedgerEntry, usesCurrentTime: Bool, now: Date = Date())
        -> (draft: EntryDraft?, unavailableReason: String?) {
        guard storageUsable, let book = activeBook, !book.isArchived, entry.bookID == book.id else {
            return (nil, "请切换至账单所属的可写账本。")
        }
        guard canDuplicate(entry) else {
            return (nil, "仅普通支出、收入和转账可以再记一笔，借贷、关联凭证和计划账单不支持复制。")
        }
        guard entries.contains(entry) else { return (nil, "原账单已变更或删除，请重新打开。") }

        let ids = Set(selectableAccounts().map(\.id))
        func usable(_ id: UUID?) -> UUID? { id.flatMap { ids.contains($0) ? $0 : nil } }
        let draft = EntryDraft(kind: entry.kind, accounts: [])
        draft.amountText = Money.inputString(entry.originalAmountMinor ?? entry.amountMinor)
        draft.currencyCode = entry.currencyCode
        if entry.currencyCode != "CNY" {
            draft.exchangeRate = entry.exchangeRate ?? cachedCurrencyRate(entry.currencyCode)
        }
        if entry.kind == .transfer {
            draft.fromAccountID = usable(entry.fromAccountID)
            draft.toAccountID = usable(entry.toAccountID)
            if let leg = entry.foreignTransfer {
                draft.transferSourceRate = leg.sourceRate
                draft.transferDestinationRate = leg.hasSourceSnapshot ? nil : leg.destinationRate
            }
        } else {
            draft.accountID = usable(entry.accountID)
        }
        draft.feeText = Money.inputString(entry.originalFeeMinor ?? entry.feeMinor)
        draft.discountText = Money.inputString(entry.originalDiscountMinor ?? entry.discountMinor)
        draft.feeAccountID = usable(entry.feeAccountID)
        draft.discountAccountID = usable(entry.discountAccountID)
        if let category = templateCategory(for: entry, in: book.id) { draft.selectCategory(category) }
        draft.tagIDs = Set(tags.filter { $0.isAvailable(in: book.id) && $0.isArchived != true }.map(\.id))
            .intersection(entry.tagIDs)
        draft.date = usesCurrentTime ? now : entry.accountingDate
        draft.note = entry.note
        draft.excludeFromIncomeExpense = entry.excludeFromIncomeExpense
        draft.excludeFromBudget = entry.excludeFromBudget
        draft.isReimbursable = entry.kind == .expense && entry.isReimbursable
        return (draft, nil)
    }
}
