import Foundation

extension LedgerStore {
    public var currentBookTemplates: [LedgerRecordTemplate] { savedRecordTemplates.filter { $0.bookID == activeBookID }.sorted { $0.createdAt > $1.createdAt } }

    func normalizedTemplateName(_ rawName: String) -> String? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 60 ? name : nil
    }

    func templateCategory(for entry: LedgerEntry, in bookID: UUID) -> LedgerCategory? {
        entry.categoryID.flatMap { availableCategory($0, kind: entry.kind, bookID: bookID, in: categories) }
    }

    // Templates are snapshots for ordinary CNY records. Reject legacy snapshots
    // whose account, category, tag, or linked-record meaning cannot be restored.
    public func templateSnapshotIsRestorable(_ entry: LedgerEntry, lines: [LedgerSplitLine] = [], in bookID: UUID, requireVisibleAccounts: Bool) -> Bool {
        guard !entry.isSplitGroupMember, entry.splitLineIndex == nil, entry.bookID == bookID, !entry.isRecurringOwned,
              entry.installmentPlanID == nil, entry.installmentTermID == nil, entry.installmentComponent == nil,
              entry.retainedInstallmentContext == nil,
              [.expense, .income, .transfer].contains(entry.kind),
              entry.currencyCode == "CNY",
              entry.exchangeRate == nil || entry.exchangeRate.flatMap({ Decimal(string: $0) }) == Decimal(1),
              entry.originalAmountMinor == nil, entry.originalFeeMinor == nil, entry.originalDiscountMinor == nil,
              entry.foreignTransfer == nil, entry.sourceExpenseID == nil, entry.relatedLoanAccountID == nil,
              entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil,
              entry.reimbursementSettled == nil, entry.reimbursementAdjustmentReceiptID == nil,
              entry.refundIncomeExcluded == nil, !entry.isReimbursementAdjustment,
              entry.claimSourceIDs.isEmpty, entry.reimbursementAmountMinor == 0,
              entry.isReimbursable ? entry.reimbursementStatus == .pending : entry.reimbursementStatus == .none,
              entry.attachmentPaths.isEmpty, entry.location == nil,
              Set(entry.tagIDs).count == entry.tagIDs.count,
              entry.tagIDs.allSatisfy({ id in tags.contains { $0.id == id && $0.isAvailable(in: bookID) && $0.isArchived != true } }) else { return false }

        if entry.kind == .expense || entry.kind == .income {
            guard templateCategory(for: entry, in: bookID) != nil else { return false }
        } else if entry.categoryID != nil {
            guard templateCategory(for: entry, in: bookID) != nil else { return false }
        }

        let currentSelectable = Set(selectableAccounts().map(\.id))
        func accountIsUsable(_ id: UUID?, mayKeepExisting: Bool = false) -> Bool {
            guard let id else { return true }
            guard let account = accounts.first(where: { $0.id == id }),
                  account.bookID == bookID || account.sharedAcrossBooks == true,
                  account.currencyCode == "CNY", !account.isArchived else { return false }
            return !requireVisibleAccounts || currentSelectable.contains(id) || mayKeepExisting
        }

        switch entry.kind {
        case .expense, .income:
            guard entry.fromAccountID == nil, entry.toAccountID == nil,
                  entry.feeMinor == 0, entry.feeAccountID == nil,
                  (entry.kind == .expense || entry.discountMinor == 0),
                  lines.isEmpty ? accountIsUsable(entry.accountID) : entry.accountID == lines.first?.accountID else { return false }
        case .transfer:
            guard entry.accountID == nil, lines.isEmpty, !entry.isReimbursable,
                  entry.fromAccountID != nil || entry.toAccountID != nil,
                  accountIsUsable(entry.fromAccountID), accountIsUsable(entry.toAccountID) else { return false }
        default:
            return false
        }
        guard accountIsUsable(entry.feeAccountID), accountIsUsable(entry.discountAccountID) else { return false }
        if entry.feeMinor > 0 && entry.kind != .transfer { return false }
        if entry.feeMinor > 0 && entry.feeAccountID == nil { return false }
        if entry.feeMinor == 0 && entry.feeAccountID != nil { return false }
        if entry.discountMinor > 0 && ![.expense, .transfer].contains(entry.kind) { return false }
        if entry.discountMinor > 0 && entry.discountAccountID == nil { return false }
        if entry.discountMinor == 0 && entry.discountAccountID != nil { return false }
        if entry.discountMinor > entry.amountMinor || entry.feeMinor < 0 || entry.discountMinor < 0 || entry.amountMinor < 0 { return false }
        if entry.kind != .expense && !lines.isEmpty { return false }
        if !lines.isEmpty {
            guard lines.count >= 2,
                  Set(lines.map(\.id)).count == lines.count,
                  Set(lines.compactMap(\.accountID)).count == lines.count,
                  lines.allSatisfy({ line in
                      accountIsUsable(line.accountID) && line.category == entry.category && line.categoryID == entry.categoryID && line.amountMinor > 0
                  }) else { return false }
            let sum = lines.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
            guard sum == Decimal(entry.amountMinor), entry.discountMinor == 0 || lines.contains(where: {
                $0.accountID == entry.discountAccountID && $0.amountMinor >= entry.discountMinor
            }) else { return false }
        }
        return true
    }

    func readRecordTemplates() throws -> [LedgerRecordTemplate] {
        try LedgerBackupTemplateCodec.loadIfPresent(from: templateURL)
    }

    func verifyRecordTemplateSnapshot() throws {
        // Both collections use the same on-disk date precision for comparison.
        guard try LedgerBackupTemplateCodec.encodeWithoutLimit(readRecordTemplates()) ==
                LedgerBackupTemplateCodec.encodeWithoutLimit(savedRecordTemplates) else {
            throw LedgerPersistence.PersistenceError.changedCompanionFile("模板")
        }
    }

    func persistRecordTemplates(_ updated: [LedgerRecordTemplate]) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法保存模板。" }
        do {
            let bytes = try LedgerBackupTemplateCodec.encodeWithoutLimit(updated)
            guard bytes.count <= LedgerBackupTemplateCodec.maximumBytes else {
                return "模板内容过多，请减少备注内容或整理模板后再保存。"
            }
            try persistence.withCurrentSnapshot(exclusive: true) {
                try verifyRecordTemplateSnapshot()
                try bytes.write(to: templateURL, options: .atomic)
            }
            savedRecordTemplates = updated
            templateMessage = nil
            return nil
        } catch { return "保存模板失败：\(error.localizedDescription)" }
    }

    public func saveRecordTemplate(entryID: UUID, name rawName: String) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法保存模板。" }
        guard let name = normalizedTemplateName(rawName) else { return rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请输入模板名称。" : "模板名称不能超过60个字。" }
        guard let bookID = activeBookID, let source = entries.first(where: { $0.id == entryID && $0.bookID == bookID }) else { return "找不到当前账本的原始账单。" }
        guard source.isSplitGroupMember || source.isReimbursable == false || source.reimbursementAmountMinor == 0,
              source.isSplitGroupMember || !(source.kind == .expense && entries.contains(where: { $0.sourceExpenseID == source.id || $0.claimSourceIDs.contains(source.id) })) else { return "此账单含模板暂不支持的关联信息。" }
        let members = splitMembers(of: source)
        var snapshot = source
        let lines = members.map { LedgerSplitLine(accountID: $0.accountID, categoryID: $0.categoryID, category: $0.category, amountMinor: $0.amountMinor) }
        if source.isSplitGroupMember {
            guard members.count >= 2, members.count == entries.filter({ $0.splitGroupID == source.splitGroupID }).count else { return "请先显示组合付款的全部账户。" }
            snapshot.splitGroupID = nil; snapshot.splitLineIndex = nil
            snapshot.accountID = members.first?.accountID
            snapshot.amountMinor = members.reduce(0) { $0 + $1.amountMinor }
            let discounted = members.first { $0.discountMinor > 0 }
            snapshot.discountMinor = discounted?.discountMinor ?? 0
            snapshot.discountAccountID = discounted?.accountID
            snapshot.reimbursementSettled = nil; snapshot.reimbursementBatchID = nil
        }
        // Receipt images and location are intentionally not carried into a new
        // template; all financial and identity references must remain restorable.
        snapshot.attachmentPaths = []; snapshot.location = nil
        snapshot.priceSearchRepresentation = nil
        snapshot.reimbursementAmountMinor = 0
        snapshot.reimbursementStatus = snapshot.isReimbursable ? .pending : .none
        guard templateSnapshotIsRestorable(snapshot, lines: lines, in: bookID, requireVisibleAccounts: false) else { return "此账单含模板暂不支持的关联信息或不可恢复引用。" }
        guard !currentBookTemplates.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "当前账本已有同名模板。" }
        let updated = savedRecordTemplates + [LedgerRecordTemplate(bookID: bookID, name: name, source: snapshot, splitLines: lines)]
        return persistRecordTemplates(updated)
    }

    public func saveRecordTemplate(draft: EntryDraft, name rawName: String, editingID: UUID? = nil) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法保存模板。" }
        guard let bookID = activeBookID else { return "请先选择账本。" }
        if let origin = draft.templateDraftOrigin, origin.bookID != bookID {
            return LedgerTemplateDraftOrigin.bookMismatchMessage
        }
        guard let name = normalizedTemplateName(rawName) else { return rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请输入模板名称。" : "模板名称不能超过60个字。" }
        guard draft.editingEntryID == nil, draft.targetBookID == nil,
              draft.pendingAmountOperation == nil,
              [.expense, .income, .transfer].contains(draft.kind),
              draft.currencyCode == nil || draft.currencyCode == "CNY",
              draft.exchangeRate == nil || Decimal(string: draft.exchangeRate ?? "") == Decimal(1),
              draft.sourceExpenseID == nil, draft.imageSelection?.isEmpty != false else { return "模板仅支持人民币普通收支或转账，请先移除不支持的关联或附件。" }

        let existing: LedgerRecordTemplate?
        if let editingID {
            guard let found = savedRecordTemplates.first(where: { $0.id == editingID }), found.bookID == bookID else { return "找不到当前账本中的模板。" }
            guard draft.templateDraftOrigin?.originalTemplate == found else {
                return "模板已在其他窗口更改，请关闭草稿并重新打开模板。"
            }
            guard templateSnapshotIsRestorable(found.entry, lines: found.splitLines, in: bookID, requireVisibleAccounts: false) else { return "此模板含无法安全保留的旧字段或账户引用，请勿覆盖。" }
            existing = found
        } else {
            guard draft.templateDraftOrigin?.originalTemplate == nil else { return "请重新打开此模板进行编辑。" }
            existing = nil
        }
        guard !savedRecordTemplates.contains(where: { $0.bookID == bookID && $0.id != editingID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "当前账本已有同名模板。" }

        guard let amount = Money.parseMinorUnits(draft.amountText), amount >= 0,
              let fee = Money.parseMinorUnits(draft.feeText), fee >= 0,
              let discount = Money.parseMinorUnits(draft.discountText), discount >= 0,
              discount <= amount,
              (draft.kind == .transfer || fee == 0),
              ([.expense, .transfer].contains(draft.kind) || discount == 0),
              (draft.kind == .expense || !draft.isSplitPayment),
              (!draft.isReimbursable || draft.kind == .expense) else { return "金额、手续费或优惠设置不符合普通模板规则。" }

        let previous = existing?.entry
        func accountIsAvailable(_ id: UUID?, previousID: UUID? = nil) -> Bool {
            guard let id else { return true }
            guard let account = accounts.first(where: { $0.id == id }), account.bookID == bookID || account.sharedAcrossBooks == true,
                  account.currencyCode == "CNY", !account.isArchived else { return false }
            return selectableAccounts().contains(where: { $0.id == id }) || id == previousID
        }
        if draft.kind == .expense || draft.kind == .income {
            if draft.isSplitPayment {
                guard draft.splitLines.count >= 2,
                      Set(draft.splitLines.map(\.id)).count == draft.splitLines.count,
                      draft.splitLines.allSatisfy({ line in
                          line.accountID != nil && accountIsAvailable(line.accountID, previousID: existing?.splitLines.first(where: { $0.id == line.id })?.accountID) &&
                              Money.parseMinorUnits(line.amountText).map { $0 > 0 } == true &&
                              Money.parseMinorUnits(line.discountText.isEmpty ? "0" : line.discountText).map { $0 >= 0 } == true
                      }),
                      Set(draft.splitLines.compactMap(\.accountID)).count == draft.splitLines.count else { return "组合付款账户或金额无效。" }
                var total: Int64 = 0
                for line in draft.splitLines {
                    guard let value = Money.parseMinorUnits(line.amountText) else { return "组合付款金额无效。" }
                    let (next, overflow) = total.addingReportingOverflow(value)
                    guard !overflow else { return "组合付款金额超出可用范围。" }
                    total = next
                }
                guard total == amount else { return "组合付款分配合计必须等于总金额。" }
            } else {
                guard accountIsAvailable(draft.accountID, previousID: previous?.accountID) else { return "请选择当前账本中可用的人民币账户。" }
            }
        } else {
            if draft.hasSameTransferAccount { return "转出与转入账户须不同。" }
            guard draft.fromAccountID != nil || draft.toAccountID != nil,
                  accountIsAvailable(draft.fromAccountID, previousID: previous?.fromAccountID),
                  accountIsAvailable(draft.toAccountID, previousID: previous?.toAccountID) else { return "转账至少需要一个当前账本可用的人民币账户。" }
        }
        guard accountIsAvailable(draft.feeAccountID, previousID: previous?.feeAccountID),
              accountIsAvailable(draft.discountAccountID, previousID: previous?.discountAccountID) else { return "手续费或优惠账户不可用。" }
        if fee > 0 && draft.feeAccountID == nil { return "请选择手续费扣款账户。" }
        if discount > 0 && draft.discountAccountID == nil { return "请选择优惠归属账户。" }
        guard draft.tagIDs.allSatisfy({ id in tags.contains { $0.id == id && $0.isAvailable(in: bookID) && $0.isArchived != true } }) else { return "所选标签已失效，不能保存模板。" }

        let categoryName = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !categoryName.isEmpty else { return "请选择有效分类。" }
        let category: LedgerCategory?
        if let selectedID = draft.selectedCategoryID {
            guard let selected = availableCategory(selectedID, kind: draft.kind, bookID: bookID, in: categories) else {
                return "所选分类已不可用，请重新选择分类。"
            }
            category = selected
        } else if let previous, previous.category == categoryName,
           let preserved = templateCategory(for: previous, in: bookID), preserved.kind == draft.kind {
            category = preserved
        } else {
            let candidates = categories.filter { $0.bookID == bookID && $0.kind == draft.kind && $0.isOrdinaryEntryCategory && !$0.isArchived && $0.name == categoryName }
            if draft.kind == .transfer && candidates.isEmpty { category = nil }
            else if candidates.count == 1 { category = candidates[0] }
            else { return "分类不存在或名称不唯一，请先选择当前账本中的有效分类。" }
        }
        if discount > amount { return "优惠不能超过交易金额。" }
        if draft.isSplitPayment {
            guard let allocation = EntrySplitDraft.discountAllocation(in: draft.splitLines),
                  allocation.amount == discount,
                  discount == 0 || allocation.accountID == draft.discountAccountID else { return "组合付款优惠归属与金额不一致。" }
        }

        let savedCategoryName = category?.name ?? categoryName
        var snapshot = previous ?? LedgerEntry(
            id: UUID(), date: draft.date, kind: draft.kind, amountMinor: amount,
            category: savedCategoryName, note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
            bookID: bookID, categoryID: category?.id
        )
        snapshot.date = draft.date
        snapshot.kind = draft.kind
        snapshot.amountMinor = amount
        snapshot.accountID = draft.isSplitPayment ? draft.splitLines.first?.accountID : (draft.kind == .transfer ? nil : draft.accountID)
        snapshot.fromAccountID = draft.kind == .transfer ? draft.fromAccountID : nil
        snapshot.toAccountID = draft.kind == .transfer ? draft.toAccountID : nil
        snapshot.feeMinor = draft.kind == .transfer ? fee : 0
        snapshot.feeAccountID = fee > 0 ? draft.feeAccountID : nil
        snapshot.sourceExpenseID = nil
        snapshot.category = savedCategoryName
        snapshot.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        snapshot.bookID = bookID
        snapshot.categoryID = category?.id
        snapshot.tagIDs = draft.tagIDs.sorted { $0.uuidString < $1.uuidString }
        snapshot.currencyCode = "CNY"; snapshot.exchangeRate = nil
        snapshot.originalAmountMinor = nil; snapshot.originalFeeMinor = nil; snapshot.originalDiscountMinor = nil
        snapshot.discountMinor = [.expense, .transfer].contains(draft.kind) ? discount : 0
        snapshot.discountAccountID = discount > 0 ? draft.discountAccountID : nil
        snapshot.excludeFromIncomeExpense = draft.excludeFromIncomeExpense
        snapshot.excludeFromBudget = draft.excludeFromBudget
        snapshot.isReimbursable = draft.kind == .expense && draft.isReimbursable
        snapshot.reimbursementStatus = snapshot.isReimbursable ? .pending : .none
        snapshot.reimbursementAmountMinor = 0
        snapshot.relatedLoanAccountID = nil; snapshot.reimbursementBatchID = nil
        snapshot.reimbursementAllocations = nil; snapshot.reimbursementSettled = nil
        snapshot.reimbursementAdjustmentReceiptID = nil; snapshot.refundIncomeExcluded = nil; snapshot.foreignTransfer = nil
        let lines: [LedgerSplitLine] = draft.isSplitPayment ? draft.splitLines.compactMap { line in
            guard let accountID = line.accountID, let lineAmount = Money.parseMinorUnits(line.amountText) else { return nil }
            return LedgerSplitLine(id: line.id, accountID: accountID, categoryID: category?.id, category: savedCategoryName, amountMinor: lineAmount)
        } : []
        snapshot.attachmentPaths = []; snapshot.location = nil
        snapshot.priceSearchRepresentation = nil
        snapshot.createdAt = previous?.createdAt ?? Date(); snapshot.updatedAt = Date()

        var updated = savedRecordTemplates
        let template: LedgerRecordTemplate
        if let existing {
            template = LedgerRecordTemplate(id: existing.id, bookID: existing.bookID, name: name, createdAt: existing.createdAt, entry: snapshot, splitLines: lines)
            guard let index = updated.firstIndex(where: { $0.id == existing.id }) else { return "找不到当前账本中的模板。" }
            updated[index] = template
        } else {
            template = LedgerRecordTemplate(id: UUID(), bookID: bookID, name: name, createdAt: Date(), entry: snapshot, splitLines: lines)
            updated.append(template)
        }
        guard templateSnapshotIsRestorable(snapshot, lines: lines, in: bookID, requireVisibleAccounts: false) else { return "模板包含无法恢复的账户或分类引用。" }
        return persistRecordTemplates(updated)
    }

    public func deleteRecordTemplate(_ id: UUID, expected: LedgerRecordTemplate? = nil) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法删除模板。" }
        guard let bookID = activeBookID,
              let template = savedRecordTemplates.first(where: { $0.id == id && $0.bookID == bookID })
        else { return "找不到当前账本中的模板。" }
        if let expected, expected != template {
            return "模板已在其他窗口更改，请查看修改后的模板再决定是否删除。"
        }
        return persistRecordTemplates(savedRecordTemplates.filter { $0.id != id })
    }

    public func makeDraftForNewRecordTemplate() -> EntryDraft? {
        guard let bookID = activeBookID else { return nil }
        let draft = makeDraft(kind: .expense)
        draft.templateDraftOrigin = LedgerTemplateDraftOrigin(bookID: bookID, originalTemplate: nil)
        return draft
    }

    public func makeDraftForTemplateEditing(_ templateID: UUID) -> EntryDraft? {
        guard let bookID = activeBookID,
              let template = savedRecordTemplates.first(where: { $0.id == templateID && $0.bookID == bookID }),
              templateSnapshotIsRestorable(template.entry, lines: template.splitLines, in: bookID, requireVisibleAccounts: false) else { return nil }
        let draft = EntryDraft(templateEntry: template.entry, accounts: accounts, lines: template.splitLines)
        if let category = templateCategory(for: template.entry, in: bookID) { draft.selectCategory(category) }
        draft.templateDraftOrigin = LedgerTemplateDraftOrigin(bookID: bookID, originalTemplate: template)
        return draft.editingEntryID == nil ? draft : nil
    }

    public func makeDraftFromTemplate(_ templateID: UUID) -> EntryDraft? {
        guard let bookID = activeBookID,
              let template = currentBookTemplates.first(where: { $0.id == templateID }),
              templateSnapshotIsRestorable(template.entry, lines: template.splitLines, in: bookID, requireVisibleAccounts: true) else { return nil }
        let source = template.entry
        let draft = makeDraft(kind: source.kind)
        let available = Set(selectableAccounts().map(\.id))
        // Any unavailable non-nil reference invalidates the template. It must
        // not be silently converted into an external side or another account.
        let references = [source.accountID, source.fromAccountID, source.toAccountID, source.feeAccountID, source.discountAccountID] + template.splitLines.map(\.accountID)
        guard references.compactMap({ $0 }).allSatisfy(available.contains) else { return nil }
        func usable(_ id: UUID?) -> UUID? { id.flatMap { available.contains($0) ? $0 : nil } }
        draft.amountText = Money.inputString(source.amountMinor)
        draft.currencyCode = nil; draft.exchangeRate = nil
        draft.feeText = Money.inputString(source.feeMinor); draft.discountText = Money.inputString(source.discountMinor)
        draft.accountID = usable(source.accountID); draft.fromAccountID = usable(source.fromAccountID); draft.toAccountID = usable(source.toAccountID)
        draft.feeAccountID = usable(source.feeAccountID); draft.discountAccountID = usable(source.discountAccountID)
        if source.categoryID != nil {
            guard let category = templateCategory(for: source, in: bookID) else { return nil }
            draft.selectCategory(category)
        } else if source.kind == .transfer { draft.category = source.category }
        else { return nil }
        draft.note = source.note; draft.tagIDs = Set(source.tagIDs)
        draft.excludeFromIncomeExpense = source.excludeFromIncomeExpense; draft.excludeFromBudget = source.excludeFromBudget
        draft.isReimbursable = source.isReimbursable
        draft.isSplitPayment = source.kind == .expense && !template.splitLines.isEmpty
        draft.splitLines = EntrySplitDraft.editingLines(source, lines: template.splitLines).map { EntrySplitDraft(accountID: usable($0.accountID), amountText: $0.amountText, discountText: $0.discountText) }
        return draft
    }
}
