import ApolloCostCore
import Foundation

/// A row keeps the identity of the persisted transaction, even when several rows describe it.
struct TransactionRow: Identifiable {
    enum Side: String {
        case record
        case fee = "transfer-fee"
        case discount = "transfer-discount"
        case excess = "refund-excess"
        var title: String {
            switch self {
            case .record: ""
            case .fee: "转账手续费"
            case .discount: "转账优惠"
            case .excess: "退款收入"
            }
        }
    }

    let entry: LedgerEntry
    var side: Side = .record
    var excess: Int64 = 0
    var id: String { "\(entry.bookID?.uuidString ?? "")/\(entry.id)/\(side.rawValue)" }
    var accountID: UUID? {
        switch side {
        case .fee: entry.feeAccountID ?? entry.fromAccountID
        case .discount: entry.discountAccountID
        case .record, .excess: entry.accountID
        }
    }
    func contribution(in category: LedgerStatisticsCategory?) -> LedgerCategoryContribution? {
        category?.contributions[LedgerSearchEntryIdentity(entry)]
    }

    var displayAmount: String {
        switch side {
        case .fee: LedgerCurrency.displayEntryFee(entry)
        case .discount: LedgerCurrency.displayEntryDiscount(entry)
        case .excess: Money.display(excess)
        case .record: LedgerCurrency.displayEntryAmount(entry)
        }
    }

    static func transferComponents(_ entry: LedgerEntry) -> [Self] {
        guard entry.kind == .transfer else { return [] }
        var rows = [Self]()
        if entry.feeMinor > 0 { rows.append(Self(entry: entry, side: .fee)) }
        if entry.discountMinor > 0 { rows.append(Self(entry: entry, side: .discount)) }
        return rows
    }

    struct ReceiptVisibility {
        let showsRefunds: Bool
        let reimbursements: LedgerReimbursementDisplayOptions

        @MainActor init(store: LedgerStore) {
            showsRefunds = store.showsRefundReceipts
            reimbursements = LedgerReimbursementDisplayOptions(showsReceipts: store.showsReimbursementReceipts)
        }

        func shows(_ entry: LedgerEntry, in entries: [LedgerEntry]) -> Bool {
            if entry.kind == .refund, !showsRefunds,
               LedgerRefundIncome.sourceExpense(for: entry, in: entries) != nil { return false }
            return reimbursements.showsOrdinaryEntry(entry, in: entries)
        }
    }

    @MainActor
    static func overview(in period: DateInterval, store: LedgerStore) -> [Self] {
        let visibility = ReceiptVisibility(store: store)
        let allEntries = store.entries
        return store.overviewEntries.filter { $0.accountingDate >= period.start && $0.accountingDate < period.end }.flatMap { entry in
            var rows = visibility.shows(entry, in: allEntries) ? [Self(entry: entry)] : []
            rows.append(contentsOf: transferComponents(entry))
            if entry.kind == .refund, let amount = LedgerRefundIncome.portion(forRefund: entry, in: allEntries, includesExcluded: true)?.amount {
                rows.append(Self(entry: entry, side: .excess, excess: amount))
            }
            return rows
        }
    }
}
