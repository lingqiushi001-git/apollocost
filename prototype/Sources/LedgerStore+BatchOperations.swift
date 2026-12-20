import Foundation

extension LedgerStore {
    @_spi(RecordEditing) public func batchEditError(entryIDs: Set<UUID>) -> String? {
        guard storageUsable, let activeBookID else { return "本地数据未能安全读取，不能批量修改。" }
        guard !entryIDs.isEmpty else { return "请先选择流水。" }
        let selected = entries.filter { entryIDs.contains($0.id) && $0.bookID == activeBookID }
        guard selected.count == entryIDs.count, Set(selected.map(\.id)) == entryIDs else {
            return "所选流水中有记录不存在、编号重复或不属于当前账本。"
        }
        if let error = splitSelectionError(entryIDs) { return error }
        guard selected.allSatisfy({ $0.installmentPlanID == nil && $0.installmentTermID == nil && $0.installmentComponent == nil && !$0.isRecurringOwned }) else {
            return selected.contains(where: \.isRecurringOwned)
                ? "周期生成的账单由计划管理，暂不支持批量修改或删除。"
                : "分期本金和利息由计划统一管理，暂不支持批量修改或删除。"
        }
        let hasLinked = selected.contains { entry in
            entry.kind == .refund || entry.kind == .balanceAdjustment || entry.foreignTransfer != nil
                || entry.isReimbursementAdjustment || !entry.claimSourceIDs.isEmpty
                || entry.relatedLoanAccountID != nil
                || (entry.kind == .income && entry.sourceExpenseID != nil)
                || (entry.kind == .expense && entries.contains {
                    ($0.sourceExpenseID == entry.id && ($0.kind == .refund || $0.kind == .income)) || $0.claimSourceIDs.contains(entry.id)
                })
        }
        guard !hasLinked else { return "所选流水包含退款、报销或余额调整等关联记录，请逐笔处理。" }
        return nil
    }

    public func batchUpdateAccount(entryIDs: Set<UUID>, accountID: UUID) -> String? {
        if entries.contains(where: { entryIDs.contains($0.id) && $0.isSplitGroupMember }) {
            return "组合付款不能批量改账户或币种，请进入组合编辑。"
        }
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard let target = accounts.first(where: {
            $0.id == accountID && ($0.bookID == activeBookID || $0.sharedAcrossBooks == true) && !$0.isArchived
                && $0.selectableForRecords != false
                && (showsHiddenAccountsAndBills || !$0.isHidden)
        }) else { return "请选择当前账本中可用的账户。" }
        let selected = entries.filter { entryIDs.contains($0.id) }
        guard selected.allSatisfy({ ($0.kind == .expense || $0.kind == .income) && !$0.isSplitGroupMember }) else {
            return "批量改账户目前仅支持单账户收入或支出；转账及组合付款请逐笔处理。"
        }
        guard selected.allSatisfy({ $0.currencyCode == target.currencyCode }) else {
            return "流水与目标账户币种不同，暂不能批量修改。"
        }
        var document = storedDocument
        let now = Date()
        for index in document.entries.indices where document.entries[index].bookID == activeBookID && entryIDs.contains(document.entries[index].id) {
            let retained = Set(document.entries[index].retainedAccountPostingIDs ?? [])
            document.entries[index].accountID = accountID
            document.entries[index].retainAccountPostings(retained)
            document.entries[index].updatedAt = now
        }
        guard accountDocumentFitsAssetTotals(document) else { return "批量修改后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document);storedDocument = document
            publishActiveBookEntries()
            return nil
        }
        catch { return "批量修改失败：\(error.localizedDescription)" }
    }

    public func confirmCurrentLedgerRevision() -> String? {
        guard storageUsable else { return "本地数据未能安全读取，请重新打开账本后再操作。" }
        do {
            try persistence.withCurrentSnapshot {}
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func batchUpdateCurrency(entryIDs: Set<UUID>, currencyCode: String, rate: String) -> String? {
        if entries.contains(where: { entryIDs.contains($0.id) && $0.isSplitGroupMember }) {
            return "组合付款不能批量改账户或币种，请进入组合编辑。"
        }
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        // The visible entries can carry derived reimbursement status. Save only the selected rows.
        var document = storedDocument
        // BX, CA, CC and CE runtime: plain cash expenses and income retain their displayed
        // numbers when changed together, with each CNY cash posting revalued once.
        let selected = entries.filter { entryIDs.contains($0.id) }
        guard ["CNY", "USD", "HKD", "GBP"].contains(currencyCode),
              books.first(where: { $0.id == activeBookID })?.currencyCode == "CNY" else {
            return "当前仅支持普通现金收支在人民币、美元、港币和英镑之间批量修改货币，其他组合请逐笔处理。"
        }
        let now = Date()
        var changed = false
        let availableTagIDs = Set(document.tags.filter {
            $0.isAvailable(in: activeBookID) && (currencyCode == "CNY" || $0.isArchived != true)
        }.map(\.id))
        var validatedImages: Set<String> = []
        for entry in selected {
            if entry.kind == .transfer {
                guard ["CNY", "USD"].contains(currencyCode),
                      LedgerAccountValuation.supportsBatchCashTransfer(entry, in: document) else {
                    return "所选转账须在本账本的人民币现金账户之间进行，手续费须由转出或转入账户支付。仅支持人民币和美元之间换币。未修改任何账单。"
                }
                if entry.currencyCode == currencyCode { continue }
                let nominal = entry.originalAmountMinor ?? entry.amountMinor
                let nominalFee = entry.originalFeeMinor ?? entry.feeMinor
                guard let amount = currencyCode == "CNY" ? nominal : LedgerCurrency.convert(nominal, rate: rate), amount > 0,
                      let fee = currencyCode == "CNY" ? nominalFee : LedgerCurrency.convert(nominalFee, rate: rate),
                      nominalFee == 0 || fee > 0,
                      let index = document.entries.firstIndex(where: { $0.id == entry.id && $0.bookID == entry.bookID }) else {
                    return "转账本金和手续费折算后须大于零且在可保存范围内。未修改任何账单。"
                }
                document.entries[index].priceSearchRepresentation = nil
                document.entries[index].currencyCode = currencyCode
                document.entries[index].amountMinor = amount
                document.entries[index].feeMinor = fee
                document.entries[index].originalAmountMinor = currencyCode == "CNY" ? nil : nominal
                document.entries[index].originalFeeMinor = currencyCode == "USD" && nominalFee > 0 ? nominalFee : nil
                document.entries[index].exchangeRate = currencyCode == "CNY" ? nil : rate
                document.entries[index].updatedAt = now
                document.schemaVersion = max(document.schemaVersion, 11)
                changed = true
                continue
            }
            let hasDiscount = entry.discountMinor > 0 || entry.originalDiscountMinor != nil
            let discountSupported = !hasDiscount ? entry.discountAccountID == nil :
                entry.kind == .expense && ["CNY", "USD"].contains(entry.currencyCode) && ["CNY", "USD"].contains(currencyCode) &&
                entry.discountAccountID == entry.accountID && (entry.originalDiscountMinor ?? entry.discountMinor) > 0 &&
                entry.discountMinor >= 0 && entry.discountMinor <= entry.amountMinor
            let supportsExpenseMetadata = entry.kind == .expense &&
                ["CNY", "USD"].contains(entry.currencyCode) && ["CNY", "USD"].contains(currencyCode)
            let tagIDs = Set(entry.tagIDs)
            let images = Set(entry.attachmentPaths)
            guard tagIDs.isEmpty || (supportsExpenseMetadata && tagIDs.count == entry.tagIDs.count &&
                tagIDs.isSubset(of: availableTagIDs)) else {
                return "所选支出的标签有重复、已归档或不属于当前账本，或该币种组合不支持保留标签。未修改任何账单。"
            }
            guard images.isEmpty || (supportsExpenseMetadata && images.count == entry.attachmentPaths.count &&
                images.count <= LedgerImageStorage.maximumAttachmentCount) else {
                return "所选支出的图片有重复、超出数量上限，或该币种组合不支持保留图片。未修改任何账单。"
            }
            guard (entry.kind == .expense || entry.kind == .income), entry.amountMinor > 0,
                  ["CNY", "USD", "HKD", "GBP"].contains(entry.currencyCode),
                  let account = document.accounts.first(where: { $0.id == entry.accountID }),
                  account.kind == .cash, account.currencyCode == "CNY", !account.isArchived, !account.isHidden,
                  account.selectableForRecords != false,
                  account.bookID == activeBookID || account.sharedAcrossBooks == true || entry.retainsPosting(to: account.id),
                  entry.fromAccountID == nil, entry.toAccountID == nil,
                  entry.feeMinor == 0, entry.feeAccountID == nil, entry.originalFeeMinor == nil,
                  discountSupported,
                  !entry.isSplitGroupMember, entry.location == nil,
                  images.isEmpty || account.bookID == activeBookID,
                  !entry.isReimbursable, entry.reimbursementStatus == .none, entry.reimbursementAmountMinor == 0,
                  entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil,
                  entry.reimbursementSettled == nil,
                  entry.sourceExpenseID == nil, entry.relatedLoanAccountID == nil,
                  !document.entries.contains(where: {
                      $0.bookID == entry.bookID && ($0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id))
                  }),
                  !entry.excludeFromIncomeExpense, !entry.excludeFromBudget,
                  categories.contains(where: { $0.id == entry.categoryID && $0.kind == entry.kind && !$0.isArchived && $0.isOrdinaryEntryCategory }) else {
                return "当前仅支持普通现金收支在人民币、美元、港币和英镑之间批量修改货币，其他组合请逐笔处理。"
            }
            for path in images.subtracting(validatedImages) {
                guard let url = imageStorage.ownedURL(path), (try? imageStorage.decoded(url)) != nil else {
                    return "所选支出的图片缺失或无法读取。未修改任何账单。"
                }
                validatedImages.insert(path)
            }
            let nominal: Int64
            let nominalDiscount: Int64
            if entry.currencyCode == "CNY" {
                guard entry.originalAmountMinor == nil, entry.originalDiscountMinor == nil, entry.exchangeRate == nil else { return "原账单的货币换算信息不完整。" }
                nominal = entry.amountMinor
                nominalDiscount = entry.discountMinor
            } else {
                guard let original = entry.originalAmountMinor, original > 0,
                      LedgerCurrency.convert(original, rate: entry.exchangeRate ?? "") == entry.amountMinor else { return "原账单的货币换算信息不完整。" }
                nominal = original
                if hasDiscount {
                    guard let originalDiscount = entry.originalDiscountMinor, entry.foreignExpensePaidMinor != nil else { return "原账单的优惠换算信息不完整。" }
                    nominalDiscount = originalDiscount
                } else {
                    guard entry.originalDiscountMinor == nil else { return "原账单的优惠换算信息不完整。" }
                    nominalDiscount = 0
                }
            }
            if entry.currencyCode == currencyCode { continue }
            let amount: Int64
            if currencyCode == "CNY" { amount = nominal }
            else {
                guard let converted = LedgerCurrency.convert(nominal, rate: rate), converted > 0 else { return "请选择有效汇率，且换算金额须在可保存范围内。" }
                amount = converted
            }
            guard let index = document.entries.firstIndex(where: { $0.id == entry.id && $0.bookID == entry.bookID }) else { return "找不到所选账单。" }
            document.entries[index].priceSearchRepresentation = nil
            document.entries[index].currencyCode = currencyCode
            document.entries[index].amountMinor = amount
            document.entries[index].originalAmountMinor = currencyCode == "CNY" ? nil : nominal
            document.entries[index].exchangeRate = currencyCode == "CNY" ? nil : rate
            if hasDiscount {
                guard let convertedDiscount = currencyCode == "CNY" ? nominalDiscount : LedgerCurrency.convert(nominalDiscount, rate: rate),
                      let net = currencyCode == "CNY" ? nominal - nominalDiscount : LedgerCurrency.convert(nominal - nominalDiscount, rate: rate),
                      convertedDiscount > 0, convertedDiscount <= amount, net >= 0 else {
                    return "优惠折算后须大于零且不超过账单金额。未修改任何账单。"
                }
                document.entries[index].discountMinor = convertedDiscount
                document.entries[index].originalDiscountMinor = currencyCode == "CNY" ? nil : nominalDiscount
                document.schemaVersion = max(document.schemaVersion, 11)
            }
            document.entries[index].updatedAt = now
            changed = true
        }
        guard changed else { return confirmCurrentLedgerRevision() }
        guard accountDocumentFitsAssetTotals(document) else { return "货币修改后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch { return "批量修改货币失败：" + error.localizedDescription }
    }

    public func splitPaymentEditPreview(_ lines: [EntrySplitDraft], total: Int64, confirming expected: LedgerEntry) -> ExpenseEditPreview? {
        guard splitPaymentEditError(confirming: expected) == nil else { return nil }
        let draft = makeDraft(kind: .expense, editing: expected.id)
        if lines == draft.splitLines, Money.parseMinorUnits(draft.amountText) == total { return nil }
        guard draft.applySplitPayment(lines, total: total) == nil else { return nil }
        return expenseEditPreview(draft)
    }

    public func switchSplitPaymentToSingleAccountPreview(_ accountID: UUID?, confirming expected: LedgerEntry) -> ExpenseEditPreview? {
        guard splitPaymentEditError(confirming: expected) == nil, let accountID else { return nil }
        let draft = makeDraft(kind: .expense, editing: expected.id)
        draft.isSplitPayment = false
        draft.splitLines = []
        draft.discountAccountID = accountID
        selectRecordAccount(accountID, draft: draft)
        return expenseEditPreview(draft)
    }

    public func updateSplitPayment(_ lines: [EntrySplitDraft], total: Int64, confirming expected: LedgerEntry, preview: ExpenseEditPreview? = nil) -> String? {
        if let error = splitPaymentEditError(confirming: expected) { return error }
        let draft = makeDraft(kind: .expense, editing: expected.id)
        if lines == draft.splitLines, Money.parseMinorUnits(draft.amountText) == total { return confirmCurrentLedgerRevision() }
        if let error = draft.applySplitPayment(lines, total: total) { return error }
        return save(draft, confirming: preview)
    }

    public func switchSplitPaymentToSingleAccount(_ accountID: UUID?, confirming expected: LedgerEntry, preview: ExpenseEditPreview? = nil) -> String? {
        if let error = splitPaymentEditError(confirming: expected) { return error }
        let draft = makeDraft(kind: .expense, editing: expected.id)
        guard let accountID else { return "请选择保留的付款账户。" }
        draft.isSplitPayment = false
        draft.splitLines = []
        draft.discountAccountID = accountID
        selectRecordAccount(accountID, draft: draft)
        return save(draft, confirming: preview)
    }

    func splitPaymentEditError(confirming expected: LedgerEntry) -> String? {
        guard storageUsable, let bookID = activeBookID, expected.bookID == bookID else {
            return "账单所在账本已变化，请重新打开该账单。"
        }
        guard expected.kind == .expense, expected.isSplitGroupMember,
              entries.filter({ $0.id == expected.id && $0.bookID == bookID }) == [expected] else {
            return "原组合付款已变化，请重新打开账单后编辑。"
        }
        return nil
    }

    public func removeTransferFee(confirming expected: LedgerEntry) -> String? {
        if expected.originalFeeMinor != nil { return setForeignTransferFee("0", confirming: expected) }
        guard expected.feeMinor > 0 else { return "转账或手续费已变化，请重新打开该账单。" }
        return updateDomesticTransferExtra(0, confirming: expected, isFee: true)
    }

    public func removeTransferDiscount(confirming expected: LedgerEntry) -> String? {
        guard expected.discountMinor > 0 else { return "转账或优惠已变化，请重新打开该账单。" }
        return updateDomesticTransferExtra(0, confirming: expected, isFee: false)
    }

    public func setDomesticTransferExtra(_ text: String, confirming expected: LedgerEntry, isFee: Bool) -> String? {
        guard let amount = Money.parseMinorUnits(text) else {
            return "请输入有效金额，最多两位小数。"
        }
        return updateDomesticTransferExtra(amount, confirming: expected, isFee: isFee)
    }

    func updateDomesticTransferExtra(_ amount: Int64, confirming expected: LedgerEntry, isFee: Bool) -> String? {
        guard storageUsable, let bookID = activeBookID, expected.bookID == bookID, expected.kind == .transfer else {
            return "账单所在账本已变化，请重新打开该账单。"
        }
        let name = isFee ? "手续费" : "优惠"
        let previousAmount = isFee ? expected.feeMinor : expected.discountMinor
        let previousAccount = isFee ? expected.feeAccountID : expected.discountAccountID
        var document = storedDocument
        let matches = document.entries.indices.filter {
            document.entries[$0].id == expected.id && document.entries[$0].bookID == bookID
        }
        guard matches.count == 1, let index = matches.first, document.entries[index] == expected else {
            return "转账或\(name)已变化，请重新打开该账单。"
        }
        guard expected.currencyCode == "CNY", expected.foreignTransfer == nil,
              expected.originalFeeMinor == nil, expected.originalDiscountMinor == nil else {
            return "此外币转账的\(name)暂不支持此操作。"
        }
        guard !expected.isRecurringOwned, expected.installmentPlanID == nil, expected.installmentTermID == nil,
              expected.installmentComponent == nil, expected.retainedInstallmentContext == nil else {
            return "这笔账单由计划管理，请通过原计划处理。"
        }
        guard isFee || amount <= expected.amountMinor else { return "优惠金额不能超过交易金额。" }
        let postingAccount: UUID?
        if amount == 0 {
            postingAccount = nil
        } else {
            let accountID = (previousAmount > 0 ? previousAccount : nil) ?? expected.fromAccountID
            guard let accountID, document.accounts.contains(where: {
                $0.id == accountID && $0.currencyCode == "CNY" &&
                    ($0.bookID == bookID || $0.sharedAcrossBooks == true || expected.retainsPosting(to: accountID))
            }) else {
                return isFee ? "请选择手续费账户。" : "请选择优惠入账账户。"
            }
            postingAccount = accountID
        }
        if amount == previousAmount && postingAccount == previousAccount {
            do {
                try persistence.withCurrentSnapshot {}
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        if isFee {
            document.entries[index].feeMinor = amount
            document.entries[index].feeAccountID = postingAccount
        } else {
            document.entries[index].discountMinor = amount
            document.entries[index].discountAccountID = postingAccount
        }
        document.entries[index].retainAccountPostings(Set(expected.retainedAccountPostingIDs ?? []))
        document.entries[index].updatedAt = Date()
        guard accountDocumentFitsAssetTotals(document) else {
            return "修改\(name)后的账户余额或资产合计超出支持范围。"
        }
        do {
            try writeLedger(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "保存\(name)失败：\(error.localizedDescription)"
        }
    }

    public func setForeignTransferFee(_ text: String, confirming expected: LedgerEntry) -> String? {
        guard storageUsable, expected.bookID == activeBookID, expected.kind == .transfer else {
            return "账单所在账本已变化，请重新打开该账单。"
        }
        guard entries.filter({ $0.id == expected.id && $0.bookID == expected.bookID }) == [expected] else {
            return "转账或手续费已变化，请重新打开该账单。"
        }
        guard let nominalFee = Money.parseMinorUnits(text) else { return "手续费金额无效。" }
        if let error = batchEditError(entryIDs: [expected.id]) { return error }
        var document = storedDocument
        guard expected.currencyCode == "USD", let rate = expected.exchangeRate,
              let sourceID = expected.fromAccountID,
              LedgerAccountValuation.supportsBatchCashTransfer(expected, in: document, requiresSelectableAccounts: false),
              let index = document.entries.firstIndex(where: { $0.id == expected.id && $0.bookID == expected.bookID }) else {
            return "转账的原币、手续费或账户信息不完整，无法修改手续费。"
        }
        guard let fee = LedgerCurrency.convert(nominalFee, rate: rate), nominalFee == 0 || fee > 0 else {
            return "手续费折算后须大于零且在可保存范围内。"
        }
        guard nominalFee != (expected.originalFeeMinor ?? 0) else { return confirmCurrentLedgerRevision() }
        document.entries[index].feeMinor = fee
        document.entries[index].feeAccountID = fee > 0 ? (expected.feeAccountID ?? sourceID) : nil
        document.entries[index].originalFeeMinor = fee > 0 ? nominalFee : nil
        document.entries[index].retainAccountPostings(Set(expected.retainedAccountPostingIDs ?? []))
        document.entries[index].updatedAt = Date()
        guard accountDocumentFitsAssetTotals(document) else { return "修改手续费后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "保存手续费失败：" + error.localizedDescription
        }
    }

    public func batchUpdateDate(entryIDs: Set<UUID>, date: Date) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard date.timeIntervalSinceReferenceDate.isFinite else { return "请选择有效的日期和时间。" }
        var document = storedDocument
        let now = Date()
        for index in document.entries.indices where document.entries[index].bookID == activeBookID && entryIDs.contains(document.entries[index].id) {
            document.entries[index].date = date
            document.entries[index].updatedAt = now
        }
        guard accountDocumentFitsAssetTotals(document) else { return "批量修改后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document);storedDocument = document
            publishActiveBookEntries()
            return nil
        }
        catch { return "批量修改失败：\(error.localizedDescription)" }
    }

    public func setRefundIncomeExcluded(refundID: UUID, excluded: Bool) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能修改。" }
        var document = storedDocument
        let matches = document.entries.indices.filter {
            document.entries[$0].id == refundID && document.entries[$0].bookID == activeBookID
        }
        guard matches.count == 1, let index = matches.first,
              LedgerRefundIncome.portion(forRefund: document.entries[index], in: document.entries,
                 includesExcluded: true) != nil else { return "该退款收入已不存在。" }
        document.entries[index].refundIncomeExcluded = excluded ? true : nil
        do {
            try writeLedger(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "修改失败：\(error.localizedDescription)"
        }
    }

    @_spi(RecordEditing) public func writeBatchFields(entryIDs: Set<UUID>, update: (inout LedgerEntry) -> Void) -> String? {
        if let error = splitSelectionError(entryIDs) { return error }
        var document = storedDocument
        let now = Date()
        for index in document.entries.indices
        where document.entries[index].bookID == activeBookID && entryIDs.contains(document.entries[index].id) {
            update(&document.entries[index])
            document.entries[index].updatedAt = now
        }
        do {
            try writeLedger(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "批量修改失败：\(error.localizedDescription)"
        }
    }

    public func batchUpdateExclusions(entryIDs: Set<UUID>, excludeIncomeExpense: Bool?, excludeBudget: Bool?) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard excludeIncomeExpense != nil || excludeBudget != nil else { return "请选择要修改的统计选项。" }
        guard entries.filter({ entryIDs.contains($0.id) }).allSatisfy({ $0.kind == .expense || $0.kind == .income }) else {
            return "批量统计设置目前仅支持收入和支出。"
        }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if let excludeIncomeExpense { entry.excludeFromIncomeExpense = excludeIncomeExpense }
            if let excludeBudget { entry.excludeFromBudget = excludeBudget }
        }
    }

    public func batchUpdateCategory(entryIDs: Set<UUID>, categoryID: UUID) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard let category = categories.first(where: {
            $0.id == categoryID && $0.bookID == activeBookID && !$0.isArchived
                && ($0.kind == .expense || $0.kind == .income)
        }) else { return "请选择当前账本中未归档的收支分类。" }
        if let parentID = category.parentID,
           !categories.contains(where: { $0.id == parentID && !$0.isArchived }) {
            return "分类的上级已归档或不存在。"
        }
        guard entries.filter({ entryIDs.contains($0.id) }).allSatisfy({ $0.kind == category.kind }) else {
            return "所选流水须全部为同一收支类型，且与目标分类类型一致。"
        }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            entry.categoryID = category.id
            entry.category = category.name
        }
    }

    public func batchUpdateTag(entryIDs: Set<UUID>, tagID: UUID, adding: Bool) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard tags.contains(where: { $0.id == tagID && $0.isAvailable(in: activeBookID) }) else { return "请选择当前账本中的标签。" }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if adding {
                if !entry.tagIDs.contains(tagID) { entry.tagIDs.append(tagID) }
            } else {
                entry.tagIDs.removeAll { $0 == tagID }
            }
        }
    }

    public func batchUpdateNotes(entryIDs: Set<UUID>, note: String) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        let normalized = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return writeBatchFields(entryIDs: entryIDs) { $0.note = normalized }
    }

    public func batchUpdateTags(entryIDs: Set<UUID>, tagIDs: Set<UUID>, adding: Bool) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard !tagIDs.isEmpty, tagIDs.allSatisfy({ id in tags.contains { $0.id == id && $0.isAvailable(in: activeBookID) && $0.isArchived != true } }) else { return "请选择当前账本中未归档的标签。" }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if adding {
                entry.tagIDs.append(contentsOf: tagIDs.subtracting(entry.tagIDs).sorted { $0.uuidString < $1.uuidString })
            } else {
                entry.tagIDs.removeAll { tagIDs.contains($0) }
            }
        }
    }

    public func batchMarkRecords(entryIDs: Set<UUID>, excludeIncomeExpense: Bool, excludeBudget: Bool, pendingReimbursement: Bool) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard entries.filter({ entryIDs.contains($0.id) }).allSatisfy({ ($0.kind == .expense || $0.kind == .income) && (!pendingReimbursement || $0.kind == .expense) }) else { return "请选择可标记的收支记录；待报销仅适用于支出。" }
        if pendingReimbursement, entries.filter({ entryIDs.contains($0.id) }).contains(where: { entry in accounts.contains { $0.id == entry.accountID && $0.currencyCode != "CNY" } }) { return "外币账户的报销流程尚未开放。" }
        guard excludeIncomeExpense || excludeBudget || pendingReimbursement else { return nil }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if excludeIncomeExpense { entry.excludeFromIncomeExpense = true }
            if excludeBudget { entry.excludeFromBudget = true }
            if pendingReimbursement {
                entry.isReimbursable = true
                entry.reimbursementStatus = .pending
                entry.reimbursementAmountMinor = 0
            }
        }
    }

    public func batchDeleteRecords(entryIDs: Set<UUID>) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        var document = storedDocument
        document.entries.removeAll { $0.bookID == activeBookID && entryIDs.contains($0.id) }
        guard accountDocumentFitsAssetTotals(document) else { return "批量删除后的账户余额或资产合计超出支持范围。" }
        do {
            guard let activeBookID else { return "请选择当前账本。" }
            try commitRecordDocument(document, bookID: activeBookID)
            return nil
        }
        catch { return "批量删除失败：\(error.localizedDescription)" }
    }
}

extension LedgerStore {
    public func splitMembers(of entry: LedgerEntry) -> [LedgerEntry] {
        guard let id = entry.splitGroupID else { return [] }
        return entries.filter { $0.splitGroupID == id && (showsHiddenAccountsAndBills || !referencesHiddenAccount($0)) }
            .sorted { ($0.splitLineIndex ?? 0) < ($1.splitLineIndex ?? 0) }
    }

    public func splitSummary(for entry: LedgerEntry) -> LedgerSplitGroup? {
        guard let id = entry.splitGroupID else { return nil }
        return LedgerSplitGroup.projections(matching: splitMembers(of: entry), in: entries)[id]
    }

    public func splitLineDescription(_ row: LedgerEntry) -> String {
        let status = row.reimbursementBadge(in: entries) ?? (row.isReimbursable
            ? (row.reimbursementStatus == .partial ? "部分报销" : "已结清") : "普通支出")
        return "\(accountName(row.accountID)) · 原额 \(Money.display(row.amountMinor)) · 优惠 \(Money.display(row.discountMinor)) · \(status)"
    }

    public struct ExpenseEditPreview: Equatable {
        public let text: String
        fileprivate let rows: [LedgerEntry]
        fileprivate let proposed: [LedgerEntry]
    }

    /// Bind the confirmation to both the price and the current receipt graph.
    public func expenseEditPreview(_ draft: EntryDraft) -> ExpenseEditPreview? {
        guard let original = draft.editedEntrySnapshot, original.kind == .expense, draft.kind == .expense,
              entries.contains(original) else { return nil }
        if original.isSplitGroupMember {
            return splitEditPreview(draft.splitLines)
        }
        guard !draft.isSplitPayment, let gross = draft.previewAmountMinor(),
              let discount = Money.parseMinorUnits(draft.discountText.isEmpty ? "0" : draft.discountText) else { return nil }
        var row = original
        if original.currencyCode != "CNY" {
            guard let rate = original.exchangeRate, rate == draft.exchangeRate,
                  let converted = LedgerCurrency.convert(gross, rate: rate) else { return nil }
            row.amountMinor = converted
            row.originalAmountMinor = gross
        } else {
            row.amountMinor = gross
        }
        guard discount <= row.amountMinor else { return nil }
        row.discountMinor = discount
        return editPreview([row])
    }

    public func splitPaymentImpact(_ lines: [EntrySplitDraft]) -> String? {
        splitEditPreview(lines)?.text
    }

    private func splitEditPreview(_ lines: [EntrySplitDraft]) -> ExpenseEditPreview? {
        guard EntrySplitDraft.discountAllocation(in: lines) != nil else { return nil }
        let proposed: [LedgerEntry] = lines.compactMap { line in
            guard var row = entries.first(where: { $0.id == line.id && $0.isSplitGroupMember }),
                  let gross = Money.parseMinorUnits(line.amountText),
                  let discount = Money.parseMinorUnits(line.discountText.isEmpty ? "0" : line.discountText) else { return nil }
            row.amountMinor = gross
            row.discountMinor = discount
            row.accountID = line.accountID
            return row
        }
        return editPreview(proposed)
    }

    private func editPreview(_ proposed: [LedgerEntry]) -> ExpenseEditPreview? {
        var trial = entries
        var changed = Set<UUID>()
        for row in proposed {
            guard let index = trial.firstIndex(where: { $0.id == row.id }),
                  trial[index].expensePaidMinor != row.expensePaidMinor else { continue }
            changed.insert(row.id)
            trial[index] = row
        }
        guard let text = settlementImpact(changed, trial: trial) else { return nil }
        return ExpenseEditPreview(text: text, rows: entries, proposed: proposed)
    }

    func settlementImpact(_ changed: Set<UUID>, trial input: [LedgerEntry]) -> String? {
        guard !changed.isEmpty else { return nil }
        var trial = input, available = categories
        var changes = [String]()
        for old in entries where changed.contains(old.id) {
            guard let row = trial.first(where: { $0.id == old.id }) else { return nil }
            let before = LedgerRefundIncome.portions(for: old, in: entries).reduce(Decimal(0)) { $0 + Decimal($1.amount) }
            let after = LedgerRefundIncome.portions(for: row, in: trial).reduce(Decimal(0)) { $0 + Decimal($1.amount) }
            let name = accountName(row.accountID)
            if before != after {
                let money = LedgerMoneyDisplayOptions()
                changes.append(name + " 超退收入 " + money.aggregateAmount(before) + " → " + money.aggregateAmount(after))
            }
            if row.isReimbursable {
                Self.refreshReimbursement(for: row.id, in: &trial, touchUpdatedAt: false)
                guard let updated = trial.first(where: { $0.id == row.id }) else { return nil }
                func principal(_ source: LedgerEntry, in rows: [LedgerEntry]) -> String {
                    let pending = LedgerReimbursementDisplayOptions.remaining(source, entries: rows)
                    return "已核销 " + Money.display(source.reimbursementAmountMinor) + " · 待报 " + Money.display(pending)
                }
                changes.append(name + " " + principal(old, in: entries) + " → " + principal(updated, in: trial))
            }
        }
        guard Self.refreshReplicaReimbursementAdjustments(for: changed, entries: &trial, categories: &available) else { return nil }
        func impact(_ rows: [LedgerEntry], _ id: UUID) -> String {
            guard let row = rows.first(where: { $0.reimbursementAdjustmentReceiptID == id }) else { return "无差额" }
            return (row.kind == .income ? "收入 " : "自付 ") + Money.display(row.amountMinor)
        }
        for receipt in entries where !receipt.claimSourceIDs.isDisjoint(with: changed) {
            let before = impact(entries, receipt.id), after = impact(trial, receipt.id)
            if before != after {
                changes.append("报销实收 " + Money.display(receipt.amountMinor) + " · 差额 " + before + " → " + after)
            }
        }
        return changes.isEmpty ? nil : changes.joined(separator: "\n")
    }

    func splitSelectionError(_ ids: Set<UUID>) -> String? {
        let groups = Set(entries.filter { ids.contains($0.id) }.compactMap(\.splitGroupID))
        if entries.contains(where: { $0.splitGroupID.map(groups.contains) == true && !ids.contains($0.id) }) {
            return "组合付款请整组选择后再修改共享字段、迁移或删除。"
        }
        return nil
    }

    public func deleteSplitPayment(confirming expected: LedgerEntry, entireGroup: Bool) -> String? {
        if let error = splitPaymentEditError(confirming: expected) { return error }
        let rows = splitMembers(of: expected)
        guard let bookID = activeBookID, rows.count == entries.filter({ $0.splitGroupID == expected.splitGroupID }).count else {
            return "请先显示组合付款的全部账户。"
        }
        let ids = entireGroup ? Set(rows.map(\.id)) : [expected.id]
        var document = storedDocument
        guard !document.entries.contains(where: { $0.sourceExpenseID.map(ids.contains) == true || !$0.claimSourceIDs.isDisjoint(with: ids) }) else {
            return "请先撤销关联退款或报销凭证，再删除组合付款。"
        }
        document.entries.removeAll { ids.contains($0.id) }
        let survivors = rows.filter { !ids.contains($0.id) }
        for (position, row) in survivors.enumerated() {
            guard let index = document.entries.firstIndex(where: { $0.id == row.id }) else { return "组合付款已变化。" }
            document.entries[index].attachmentPaths = position == 0 ? rows[0].attachmentPaths : []
            document.entries[index].splitGroupID = survivors.count > 1 ? expected.splitGroupID : nil
            document.entries[index].splitLineIndex = survivors.count > 1 ? position : nil
            document.entries[index].updatedAt = Date()
        }
        guard accountDocumentFitsAssetTotals(document) else { return "删除后账户金额超出范围。" }
        do { try commitRecordDocument(document, bookID: bookID); return nil }
        catch { return "删除失败：" + error.localizedDescription }
    }
}

extension LedgerStore {
    /// Resolve identities before replacing any rows. A draft ID only identifies a
    /// previous member of this particular group, never an arbitrary ledger row.
    func prepareSplitRows(_ draft: EntryDraft, base: LedgerEntry, existing: LedgerEntry?,
                          accounts: [LedgerAccount], entries: [LedgerEntry], result: inout [LedgerEntry]) -> String? {
        let old = draft.splitSnapshot
        guard base.kind == .expense, base.currencyCode == "CNY", base.originalAmountMinor == nil,
              base.retainedInstallmentContext == nil, !base.isReimbursementAdjustment, base.relatedLoanAccountID == nil,
              base.externalRequestID == nil, base.sourceExpenseID == nil else { return "组合付款仅支持人民币普通支出。" }
        var lines = draft.splitLines
        if !draft.isSplitPayment {
            let survivor = old.first { $0.accountID == base.accountID } ?? existing
            guard let survivor, base.discountMinor == 0 || base.discountAccountID == base.accountID else {
                return "请确认保留的账户和优惠去向。"
            }
            lines = [.init(id: survivor.id, accountID: base.accountID, amountText: draft.amountText, discountText: draft.discountText)]
        }
        guard lines.count >= (old.isEmpty ? 2 : 1), Set(lines.map(\.id)).count == lines.count,
              Set(lines.compactMap(\.accountID)).count == lines.count else { return "组合付款请为每行选择不同的账户。" }
        let groupID = lines.count > 1 ? (existing?.splitGroupID ?? UUID()) : nil
        var total: Int64 = 0
        let originalIndex = lines.firstIndex { $0.accountID == existing?.accountID } ?? 0
        let lineIDs = Set(lines.map(\.id))
        for (index, line) in lines.enumerated() {
            let previous = old.isEmpty ? (index == originalIndex ? existing : nil) :
                old.first { $0.id == line.id } ?? old.first { !lineIDs.contains($0.id) && $0.accountID == line.accountID }
            guard let account = accounts.first(where: { $0.id == line.accountID && $0.currencyCode == "CNY" }),
                  previous?.accountID == account.id || (!account.isArchived && account.selectableForRecords != false),
                  let amount = Money.parseMinorUnits(line.amountText), amount > 0,
                  let discount = Money.parseMinorUnits(line.discountText.isEmpty ? "0" : line.discountText),
                  discount >= 0, discount <= amount else { return "请核对组合付款账户、金额和优惠。" }
            let sum = total.addingReportingOverflow(amount)
            guard !sum.overflow else { return "组合付款合计超出范围。" }
            total = sum.partialValue
            var row = base
            row.id = previous?.id ?? UUID()
            row.importSourceKey = previous?.importSourceKey
            row.createdAt = previous?.createdAt ?? base.updatedAt
            row.splitGroupID = groupID
            row.splitLineIndex = groupID == nil ? nil : index
            row.accountID = account.id
            row.amountMinor = amount
            row.discountMinor = discount
            row.discountAccountID = discount > 0 ? account.id : nil
            row.attachmentPaths = []
            row.priceSearchRepresentation = nil
            row.retainAccountPostings(Set(previous?.retainedAccountPostingIDs ?? []))
            row.reimbursementBatchID = previous?.reimbursementBatchID
            row.reimbursementSettled = previous?.reimbursementSettled
            if let previous, previous.id != existing?.id {
                row.isReimbursable = previous.isReimbursable
            }
            row.reimbursementStatus = row.isReimbursable ? .pending : .none
            if row.isReimbursable, let previous, previous.isReimbursable {
                row.reimbursementStatus = previous.reimbursementStatus
            }
            row.reimbursementAmountMinor = row.isReimbursable ? previous?.reimbursementAmountMinor ?? 0 : 0
            result.append(row)
        }
        guard total == base.amountMinor else { return "各账户分摊合计必须等于支出总金额。" }
        for source in old.isEmpty ? [existing].compactMap({ $0 }) : old {
            let linked = entries.filter { $0.sourceExpenseID == source.id || $0.isClaimIncome(for: source.id) }
            guard !linked.isEmpty else { continue }
            guard let kept = result.first(where: { $0.id == source.id }) else { return "被移除的子单已关联退款或报销，请先撤销凭证。" }
            guard kept.isReimbursable || !linked.contains(where: \.isReimbursementReceipt) else { return "已有报销凭证，不能取消待报销。" }
            guard linked.allSatisfy({ $0.date >= base.date || ($0.kind == .refund && base.date == source.date) }) else {
                return "组合付款日期不能晚于关联退款或报销时间。"
            }
            if linked.contains(where: \.isReimbursementReceipt) {
                let oldSecond = Int64(source.date.timeIntervalSince1970.rounded(.down))
                let newSecond = Int64(base.date.timeIntervalSince1970.rounded(.down))
                guard newSecond == oldSecond else {
                    return "已关联报销凭证的组合付款暂不支持修改日期，请先撤销报销凭证。"
                }
            }
        }
        return nil
    }

    func moveSplitGroups(_ selected: [LedgerEntry], to target: UUID, categoryID: UUID? = nil) -> String? {
        let document = storedDocument
        guard let book = activeBookID, activeBook?.currencyCode == "CNY",
              document.books.contains(where: { $0.id == target && !$0.isArchived && $0.currencyCode == "CNY" }) else {
            return "请选用未归档的人民币账本。"
        }
        let groups = Set(selected.compactMap(\.splitGroupID))
        let members = document.entries.filter { $0.splitGroupID.map(groups.contains) == true }
        guard showsHiddenAccountsAndBills || !members.contains(where: referencesHiddenAccount) else {
            return "请先显示组合付款的全部账户，再整组迁移。"
        }
        let ids = Set(members.map(\.id))
        let related = document.entries.filter { $0.sourceExpenseID.map(ids.contains) == true || !$0.claimSourceIDs.isDisjoint(with: ids) }
        let receiptIDs = Set(related.filter(\.isReimbursementReceipt).map(\.id))
        for row in related {
            let sources = members.filter { row.claimSourceIDs.contains($0.id) }
            guard row.kind == .refund || (row.isReimbursementReceipt && sources.count == row.claimSourceIDs.count &&
                  Set(sources.compactMap(\.splitGroupID)).count == 1 &&
                  Set(row.reimbursementAllocationSnapshot?.priorReceiptIDs ?? []).isSubset(of: receiptIDs)) else {
                return "存在跨组报销或凭证引用不闭合，请先撤销关联报销。"
            }
        }
        let differences = document.entries.filter { $0.reimbursementAdjustmentReceiptID.map(receiptIDs.contains) == true }
        let moving = members + related + differences
        let movingIDs = Set(moving.map(\.id))
        guard movingIDs.count == moving.count, selected.allSatisfy({ movingIDs.contains($0.id) }),
              moving.allSatisfy({ $0.bookID == book }),
              !document.entries.contains(where: { !movingIDs.contains($0.id) &&
                  ($0.sourceExpenseID.map(movingIDs.contains) == true || !$0.claimSourceIDs.isDisjoint(with: movingIDs) ||
                   $0.reimbursementAdjustmentReceiptID.map(movingIDs.contains) == true) }) else {
            return "组合付款与所选账单的引用不闭合，请单独迁移完整组合。"
        }
        // Reprice in isolation so a stale, missing or extra difference cannot
        // silently cross books with the receipt. Never persist this trial run.
        var repriced = moving
        var categories = document.categories.filter { $0.bookID == book }
        guard Self.refreshReplicaReimbursementAdjustments(for: ids, entries: &repriced, categories: &categories) else {
            return "无法核对组合付款的报销差额。"
        }
        for receipt in related where receipt.isReimbursementReceipt {
            let expected = repriced.first { $0.reimbursementAdjustmentReceiptID == receipt.id }
            let differencesForReceipt = differences.filter { $0.reimbursementAdjustmentReceiptID == receipt.id }
            guard receipt.reimbursementAllocationSnapshot?.matches(receipt) == true,
                  differencesForReceipt.count <= 1,
                  differencesForReceipt.first?.amountMinor == expected?.amountMinor,
                  differencesForReceipt.first?.kind == expected?.kind,
                  differencesForReceipt.first?.accountID == expected?.accountID,
                  receipt.claimSourceIDs.allSatisfy({ id in members.contains { $0.id == id && $0.isReimbursable } }) else {
                return "报销凭证与子单或差额引用不闭合。"
            }
            if let batch = receipt.reimbursementBatchID {
                let batchSources = Set(document.entries.filter { $0.kind == .expense && $0.reimbursementBatchID == batch }.map(\.id))
                guard batchSources == receipt.claimSourceIDs else { return "报销批次存在跨组或缺失来源。" }
            }
        }
        for member in members where member.reimbursementAmountMinor > 0 || member.reimbursementBatchID != nil {
            guard related.contains(where: { $0.isClaimIncome(for: member.id) }) else { return "子单缺少关联报销凭证。" }
        }
        guard moving.flatMap(\.referencedAccountIDs).allSatisfy({ id in
            document.accounts.contains { $0.id == id && !$0.isArchived && ($0.sharedAcrossBooks == true || $0.bookID == target) }
        }) else { return "组合付款或关联凭证使用的私有账户在目标账本不可用，请先检查账户共享范围。" }
        return commitBookMove(moving, selected: members, from: book, to: target, categoryID: categoryID)
    }
}
