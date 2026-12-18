import Foundation

/// A display projection. Only the supplied, already filtered leaves contribute money.
public struct LedgerSplitGroup: Identifiable {
    public let id: UUID
    public let members: [LedgerEntry]
    public let accountCount: Int
    public let paid: Int64
    public let net: Int64
    public let expense: Int64
    public let refunded: Int64
    public var refundIncome: Int64 { max(0, refunded - (paid - net)) }
    public var summary: String {
        "净额 \(Money.display(net)) · 实付 \(Money.display(paid)) · 已退 \(Money.display(refunded))" +
        (net == expense ? "" : " · 计入支出 " + Money.display(expense)) +
        (refundIncome > 0 ? " · 超退收入 " + Money.display(refundIncome) : "")
    }
    public var hitLabel: String { "组合付款 · 命中 \(members.count)/\(accountCount) 户" }

    /// Deterministic timezone-independent persisted refund date check.
    /// Allows same-day clock differences up to 24h while blocking prior-day refunds regardless of device TimeZone.
    public static func isValidPersistedRefundDate(refundDate: Date, sourceDate: Date) -> Bool {
        Int64(floor(refundDate.timeIntervalSince1970)) > Int64(floor(sourceDate.timeIntervalSince1970)) - 86_400
    }

    static func validate(_ entries: [LedgerEntry]) throws {
        func invalid(_ message: String) -> DecodingError {
            .dataCorrupted(.init(codingPath: [], debugDescription: "组合付款" + message))
        }
        var groups: [UUID: [LedgerEntry]] = [:]
        for row in entries {
            guard row.isSplitGroupMember == (row.splitLineIndex != nil) else { throw invalid("缺少组号或行号") }
            if let id = row.splitGroupID { groups[id, default: []].append(row) }
        }
        guard !groups.isEmpty else { return }
        let ids = Set(groups.keys)
        let byID = Dictionary(grouping: entries, by: \.id)
        for rows in groups.values {
            guard let first = rows.first, rows.count >= 2,
                  Set(rows.compactMap(\.splitLineIndex)) == Set(rows.indices),
                  Set(rows.compactMap(\.accountID)).count == rows.count,
                  rows.filter({ $0.discountMinor > 0 }).count <= 1 else { throw invalid("户数、行号或优惠不合法") }
            var total: Int64 = 0
            for row in rows {
                let sum = total.addingReportingOverflow(row.amountMinor)
                guard !sum.overflow, byID[row.id]?.count == 1, row.kind == .expense, row.amountMinor > 0,
                      row.currencyCode == "CNY", row.originalAmountMinor == nil, row.originalDiscountMinor == nil,
                      !row.isInstallmentOwned, row.retainedInstallmentContext == nil, !row.isRecurringOwned,
                      row.fromAccountID == nil, row.toAccountID == nil, row.relatedLoanAccountID == nil,
                      row.sourceExpenseID == nil, !row.isReimbursementAdjustment, row.reimbursementAllocations == nil,
                      row.feeMinor == 0, row.feeAccountID == nil, row.foreignTransfer == nil,
                      row.discountMinor >= 0, row.discountMinor <= row.amountMinor,
                      row.discountAccountID == (row.discountMinor == 0 ? nil : row.accountID),
                      row.splitLineIndex == 0 || row.attachmentPaths.isEmpty else { throw invalid("子单、附件或优惠归属无效") }
                total = sum.partialValue
                guard row.bookID == first.bookID, row.date == first.date, row.categoryID == first.categoryID,
                      row.category == first.category, row.note == first.note, Set(row.tagIDs) == Set(first.tagIDs),
                      row.excludeFromBudget == first.excludeFromBudget, row.location == first.location,
                      row.excludeFromIncomeExpense == first.excludeFromIncomeExpense else { throw invalid("共享字段不一致") }
            }
        }
        for row in entries {
            let sources = row.claimSourceIDs.union(row.sourceExpenseID.map { [$0] } ?? [])
            guard !ids.contains(row.id), ids.isDisjoint(with: sources),
                  row.reimbursementAdjustmentReceiptID.map(ids.contains) != true,
                  row.reimbursementBatchID.map(ids.contains) != true else { throw invalid("组号不能用作流水或报销编号") }
            for id in sources {
                guard let member = byID[id]?.first, member.isSplitGroupMember else { continue }
                guard row.bookID == member.bookID, row.kind == .refund || row.isReimbursementReceipt,
                      row.kind == .refund ? isValidPersistedRefundDate(refundDate: row.date, sourceDate: member.date) : row.date >= member.date
                else { throw invalid("关联凭证账本或日期无效") }
            }
        }
    }
}
