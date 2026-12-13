import Foundation

enum ReplicaEntryCopyError: LocalizedError, Equatable {
    case unavailable(String)
    var errorDescription: String? {
        switch self { case .unavailable(let reason): return reason }
    }
}

/// A deliberately bounded new-draft factory. It never edits the source entry,
/// saves a ledger, samples location, or borrows the template/editing constructors.
enum ReplicaEntryCopyPolicy {
    /// Copy context is captured once by the route, never inferred from a mutable draft.
    /// Nil is the ordinary-entry path and retains its existing save contract.
    static func commitUnavailableReason(copiedSourceBookID: UUID?, activeBookID: UUID?,
                                        targetBookID: UUID?) -> String? {
        guard let copiedSourceBookID else { return nil }
        guard activeBookID == copiedSourceBookID, targetBookID == copiedSourceBookID else {
            return "复制草稿暂不能跨账本保存，请切回原账本"
        }
        return nil
    }

    static func unavailableReason(source: LedgerEntry, activeBookID: UUID?,
                                  accounts: [LedgerAccount], categories: [LedgerCategory]) -> String? {
        guard let activeBookID, source.bookID == activeBookID else {
            return "请先打开这笔账单所属的账本。"
        }
        guard [.expense, .income, .transfer].contains(source.kind) else {
            return "暂只支持复制普通支出、收入和转账账单。"
        }
        guard source.sourceExpenseID == nil, source.refundIncomeExcluded == nil else {
            return "关联退款或报销的账单暂不支持复制。"
        }
        guard !source.isReimbursable, source.reimbursementStatus == .none,
              source.reimbursementAmountMinor == 0, source.reimbursementBatchID == nil,
              source.reimbursementAllocations == nil, source.reimbursementSettled == nil,
              source.reimbursementAdjustmentReceiptID == nil else {
            return "标记报销或已有报销记录的账单暂不支持复制。"
        }
        guard source.relatedLoanAccountID == nil else {
            return "关联借贷的账单暂不支持复制。"
        }
        guard source.installmentPlanID == nil, source.installmentTermID == nil,
              source.installmentComponent == nil, source.retainedInstallmentContext == nil else {
            return "关联分期的账单暂不支持复制。"
        }
        guard source.recurringPlanID == nil, source.recurringOccurrenceID == nil else {
            return "关联周期计划的账单暂不支持复制。"
        }
        guard source.currencyCode == "CNY", source.exchangeRate == nil,
              source.originalAmountMinor == nil, source.originalFeeMinor == nil,
              source.originalDiscountMinor == nil, source.foreignTransfer == nil else {
            return "外币或保留换算信息的账单暂不支持复制。"
        }
        guard !source.isSplitGroupMember else { return "含组合付款的账单暂不支持复制。" }
        guard source.attachmentPaths.isEmpty else { return "含图片的账单暂不支持复制。" }
        guard source.location == nil else { return "含位置信息的账单暂不支持复制。" }
        // Zero-value fee/discount account choices are harmless UI references;
        // validate and preserve them rather than mistaking them for paid extras.
        guard source.feeMinor == 0, source.discountMinor == 0 else {
            return "含手续费或优惠金额的账单暂不支持复制。"
        }
        guard source.amountMinor >= 0, source.date.timeIntervalSince1970.isFinite,
              Set(source.tagIDs).count == source.tagIDs.count else {
            return "原账单的金额、时间或标签数据无效，暂不能复制。"
        }

        switch source.kind {
        case .expense, .income:
            guard source.fromAccountID == nil, source.toAccountID == nil else {
                return "普通收支含有转账账户关联，暂不能复制。"
            }
        case .transfer:
            guard source.accountID == nil,
                  source.fromAccountID != nil || source.toAccountID != nil,
                  source.fromAccountID == nil || source.fromAccountID != source.toAccountID else {
                return "转账账户数据无效，暂不能复制。"
            }
        default: return "暂只支持复制普通支出、收入和转账账单。"
        }

        let accountIDs = Set([source.accountID, source.fromAccountID, source.toAccountID,
                              source.feeAccountID, source.discountAccountID].compactMap { $0 })
        for id in accountIDs {
            let matches = accounts.filter { $0.id == id }
            guard matches.count == 1, let account = matches.first,
                  account.bookID == activeBookID || account.sharedAcrossBooks == true,
                  !account.isArchived, account.selectableForRecords != false else {
                return "原账户不存在、已归档或当前不可用于记账。"
            }
            guard !account.isHidden else { return "关联隐藏账户的账单暂不支持复制。" }
            guard account.currencyCode == "CNY" else { return "关联外币账户的账单暂不支持复制。" }
            guard account.kind != .loan, account.loanOriginEntryID == nil else {
                return "关联借贷账户的账单暂不支持复制。"
            }
        }

        if let categoryID = source.categoryID {
            let matches = categories.filter { $0.id == categoryID }
            guard matches.count == 1, let category = matches.first,
                  category.bookID == activeBookID, category.kind == source.kind,
                  !category.isArchived, category.isOrdinaryEntryCategory else {
                return "原分类已失效或不属于当前账本和记账类型。"
            }
            if let parentID = category.parentID {
                let parents = categories.filter { $0.id == parentID }
                guard parents.count == 1, let parent = parents.first,
                      parent.bookID == activeBookID, parent.kind == source.kind,
                      !parent.isArchived, parent.isOrdinaryEntryCategory else {
                    return "原分类的上级已失效，暂不能复制。"
                }
            }
            guard !source.category.isEmpty, category.name == source.category,
                  source.category == source.category.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return "分类名称与原账单不一致，暂不能准确复制。"
            }
            // EntryDraft carries a category name, not a category ID. Reject an
            // ambiguous name instead of allowing Store.save to bind another ID.
            let sameName = categories.filter {
                $0.bookID == activeBookID && $0.kind == source.kind && $0.isOrdinaryEntryCategory
                    && $0.name.localizedCaseInsensitiveCompare(source.category) == .orderedSame
            }
            guard sameName.count == 1 else { return "存在同名分类，暂不能准确复制。" }
        } else if source.kind != .transfer {
            return "缺少分类标识的普通收支账单暂不支持复制。"
        }
        return nil
    }

    @MainActor static func makeDraft(source: LedgerEntry, activeBookID: UUID?,
                                    accounts: [LedgerAccount], categories: [LedgerCategory],
                                    usesCurrentTime: Bool, now: Date) throws -> EntryDraft {
        if let reason = unavailableReason(source: source, activeBookID: activeBookID,
                                         accounts: accounts, categories: categories) {
            throw ReplicaEntryCopyError.unavailable(reason)
        }
        let date = usesCurrentTime ? now.addingTimeInterval(0.001) : source.date.addingTimeInterval(0.010)
        guard date.timeIntervalSince1970.isFinite else {
            throw ReplicaEntryCopyError.unavailable("复制时间无效，未创建草稿。")
        }

        let draft = EntryDraft(kind: source.kind, accounts: accounts, editing: nil)
        draft.amountText = Money.inputString(source.amountMinor)
        draft.accountID = source.accountID
        draft.fromAccountID = source.fromAccountID
        draft.toAccountID = source.toAccountID
        draft.feeText = Money.inputString(source.feeMinor)
        draft.feeAccountID = source.feeAccountID
        draft.discountText = Money.inputString(source.discountMinor)
        draft.discountAccountID = source.discountAccountID
        draft.category = source.category
        draft.tagIDs = Set(source.tagIDs)
        draft.note = source.note
        draft.excludeFromIncomeExpense = source.excludeFromIncomeExpense
        draft.excludeFromBudget = source.excludeFromBudget
        draft.targetBookID = source.bookID
        draft.externalRequestID = nil
        draft.externalURLBookID = nil
        // All corresponding source fields were rejected above, never silently
        // stripped from an unsupported relationship-bearing source.
        draft.sourceExpenseID = nil
        draft.isReimbursable = false
        draft.isSplitPayment = false
        draft.splitLines = []
        draft.imageSelection = nil
        draft.currencyCode = nil
        draft.exchangeRate = nil
        draft.date = date
        return draft
    }
}
