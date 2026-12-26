import Foundation

public enum SharedSplitError: LocalizedError, Equatable, Sendable {
    case negativeTotal
    case noParticipants
    case duplicateParticipants
    case invalidWeight
    case negativeExactAmount
    case exactAmountMismatch(expected: Int64, actual: Int64)
    case overflow

    public var errorDescription: String? {
        switch self {
        case .negativeTotal:
            return "分摊总金额不能为负数。"
        case .noParticipants:
            return "请至少选择 1 位分摊成员。"
        case .duplicateParticipants:
            return "分摊成员列表中存在重复成员。"
        case .invalidWeight:
            return "按份数分摊时，每位成员的权重必须大于 0。"
        case .negativeExactAmount:
            return "精确分摊金额不能为负数。"
        case .exactAmountMismatch(let expected, let actual):
            return "精确分摊合计（\(Money.display(actual))）必须等于总金额（\(Money.display(expected))）。"
        case .overflow:
            return "分摊金额计算超出安全整数范围。"
        }
    }
}

public enum SharedLedgerSplitEngine {
    /// 全整数分（Int64）确定性 AA 分摊引擎，严禁 Double/Float。
    /// 使用 UInt64.multipliedFullWidth + dividingFullWidth 实现溢出安全最大余数法，
    /// 并按 (remainder DESC, actorID ASC) 确定性分配尾差，保证 sum(allocated) == totalMinor。
    public static func allocate(
        totalMinor: Int64,
        mode: SharedSplitMode,
        activeMemberIDs: [String]
    ) -> Result<[SharedSplitAllocation], SharedSplitError> {
        guard totalMinor >= 0 else { return .failure(.negativeTotal) }

        switch mode {
        case .equalAll:
            let unique = Array(Set(activeMemberIDs)).sorted()
            guard !unique.isEmpty else { return .failure(.noParticipants) }
            let weighted = unique.map { SharedMemberShare(actorID: $0, weight: 1) }
            return allocateWeighted(totalMinor: totalMinor, shares: weighted)

        case .equalSelected(let actorIDs):
            let unique = Array(Set(actorIDs)).sorted()
            guard !unique.isEmpty else { return .failure(.noParticipants) }
            let weighted = unique.map { SharedMemberShare(actorID: $0, weight: 1) }
            return allocateWeighted(totalMinor: totalMinor, shares: weighted)

        case .weighted(let shares):
            guard !shares.isEmpty else { return .failure(.noParticipants) }
            guard Set(shares.map(\.actorID)).count == shares.count else {
                return .failure(.duplicateParticipants)
            }
            guard shares.allSatisfy({ $0.weight > 0 }) else {
                return .failure(.invalidWeight)
            }
            return allocateWeighted(totalMinor: totalMinor, shares: shares)

        case .exactAmounts(let items):
            guard !items.isEmpty else { return .failure(.noParticipants) }
            guard Set(items.map(\.actorID)).count == items.count else {
                return .failure(.duplicateParticipants)
            }
            guard items.allSatisfy({ $0.amountMinor >= 0 }) else {
                return .failure(.negativeExactAmount)
            }
            guard let actualSum = Money.safeSum(items.map(\.amountMinor)) else {
                return .failure(.overflow)
            }
            guard actualSum == totalMinor else {
                return .failure(.exactAmountMismatch(expected: totalMinor, actual: actualSum))
            }
            let sorted = items.sorted { $0.actorID < $1.actorID }
            return .success(sorted.map { SharedSplitAllocation(actorID: $0.actorID, amountMinor: $0.amountMinor) })
        }
    }

    private static func allocateWeighted(
        totalMinor: Int64,
        shares: [SharedMemberShare]
    ) -> Result<[SharedSplitAllocation], SharedSplitError> {
        let totalWeightU64 = shares.reduce(UInt64(0)) { partial, item in
            let w = UInt64(item.weight)
            let (next, overflow) = partial.addingReportingOverflow(w)
            return overflow ? UInt64.max : next
        }
        guard totalWeightU64 > 0, totalWeightU64 != UInt64.max else {
            return .failure(.overflow)
        }

        let totalU64 = UInt64(totalMinor)
        struct Intermediate {
            let actorID: String
            var quotient: UInt64
            let remainder: UInt64
        }

        var parts: [Intermediate] = []
        parts.reserveCapacity(shares.count)
        var quotientSum: UInt64 = 0

        for share in shares {
            let weightU64 = UInt64(share.weight)
            let product = totalU64.multipliedFullWidth(by: weightU64)
            let (q, r) = totalWeightU64.dividingFullWidth(product)
            let (nextSum, overflow) = quotientSum.addingReportingOverflow(q)
            guard !overflow else { return .failure(.overflow) }
            quotientSum = nextSum
            parts.append(Intermediate(actorID: share.actorID, quotient: q, remainder: r))
        }

        guard totalU64 >= quotientSum else { return .failure(.overflow) }
        var remaining = Int(totalU64 - quotientSum)

        let order = parts.indices.sorted { lhs, rhs in
            if parts[lhs].remainder != parts[rhs].remainder {
                return parts[lhs].remainder > parts[rhs].remainder
            }
            return parts[lhs].actorID < parts[rhs].actorID
        }

        var idx = 0
        while remaining > 0 && idx < order.count {
            parts[order[idx]].quotient += 1
            remaining -= 1
            idx += 1
        }

        let result = parts
            .sorted { $0.actorID < $1.actorID }
            .map { SharedSplitAllocation(actorID: $0.actorID, amountMinor: Int64($0.quotient)) }
        return .success(result)
    }
}

public struct SharedMemberBalance: Codable, Identifiable, Equatable, Sendable {
    public var id: String { actorID }
    public let actorID: String
    public let paidMinor: Int64
    public let owedMinor: Int64
    public let settlementSentMinor: Int64
    public let settlementReceivedMinor: Int64
    public let netMinor: Int64

    public init(
        actorID: String,
        paidMinor: Int64,
        owedMinor: Int64,
        settlementSentMinor: Int64,
        settlementReceivedMinor: Int64,
        netMinor: Int64
    ) {
        self.actorID = actorID
        self.paidMinor = paidMinor
        self.owedMinor = owedMinor
        self.settlementSentMinor = settlementSentMinor
        self.settlementReceivedMinor = settlementReceivedMinor
        self.netMinor = netMinor
    }
}

public struct SharedSettlementTransfer: Codable, Equatable, Sendable {
    public let fromActorID: String
    public let toActorID: String
    public let amountMinor: Int64

    public init(fromActorID: String, toActorID: String, amountMinor: Int64) {
        self.fromActorID = fromActorID
        self.toActorID = toActorID
        self.amountMinor = amountMinor
    }
}

public struct SharedBookFlowSummary: Codable, Equatable, Sendable {
    public let totalExpenseMinor: Int64
    public let totalIncomeMinor: Int64
    public let netFlowMinor: Int64
    public let poolBalancesMinor: [UUID: Int64]

    public init(
        totalExpenseMinor: Int64,
        totalIncomeMinor: Int64,
        netFlowMinor: Int64,
        poolBalancesMinor: [UUID: Int64]
    ) {
        self.totalExpenseMinor = totalExpenseMinor
        self.totalIncomeMinor = totalIncomeMinor
        self.netFlowMinor = netFlowMinor
        self.poolBalancesMinor = poolBalancesMinor
    }
}

public enum SharedLedgerSettlementEngine {
    /// 计算每位成员在共享账本中的净应收/应付：
    /// netMinor = paidMinor - owedMinor + settlementSentMinor - settlementReceivedMinor
    /// 共用资金池支付的支出不计入个人 paidMinor，避免虚增垫付债权。
    public static func memberBalances(in state: SharedLedgerBookState) -> [SharedMemberBalance] {
        var allActorIDs = Set(state.members.map(\.actorID))
        var paid: [String: Int64] = [:]
        var owed: [String: Int64] = [:]
        var sent: [String: Int64] = [:]
        var received: [String: Int64] = [:]

        for entry in state.entries where !entry.isDeleted {
            switch entry.kind {
            case .expense:
                if entry.sharedPoolID == nil, let payer = entry.payerActorID {
                    allActorIDs.insert(payer)
                    paid[payer, default: 0] = Money.saturatedSum([paid[payer, default: 0], entry.baseAmountMinor])
                }
                for allocation in entry.splitAllocations {
                    allActorIDs.insert(allocation.actorID)
                    owed[allocation.actorID, default: 0] = Money.saturatedSum([
                        owed[allocation.actorID, default: 0],
                        allocation.amountMinor
                    ])
                }
            case .settlement:
                if let from = entry.settlementFromActorID {
                    allActorIDs.insert(from)
                    sent[from, default: 0] = Money.saturatedSum([sent[from, default: 0], entry.baseAmountMinor])
                }
                if let to = entry.settlementToActorID {
                    allActorIDs.insert(to)
                    received[to, default: 0] = Money.saturatedSum([received[to, default: 0], entry.baseAmountMinor])
                }
            case .income, .poolTransfer:
                break
            }
        }

        return allActorIDs.sorted().map { actorID in
            let p = paid[actorID, default: 0]
            let o = owed[actorID, default: 0]
            let s = sent[actorID, default: 0]
            let r = received[actorID, default: 0]
            let net = Money.saturatedSubtract(
                Money.saturatedSum([p, s]),
                Money.saturatedSum([o, r])
            )
            return SharedMemberBalance(
                actorID: actorID,
                paidMinor: p,
                owedMinor: o,
                settlementSentMinor: s,
                settlementReceivedMinor: r,
                netMinor: net
            )
        }
    }

    /// 双向最大债权/债务贪心匹配，确定性输出最多 N-1 笔转账。
    public static func simplifyDebts(balances: [SharedMemberBalance]) -> [SharedSettlementTransfer] {
        var creditors: [(actorID: String, amount: Int64)] = balances
            .filter { $0.netMinor > 0 }
            .map { ($0.actorID, $0.netMinor) }
        var debtors: [(actorID: String, amount: Int64)] = balances
            .filter { $0.netMinor < 0 }
            .map { ($0.actorID, $0.netMinor == Int64.min ? Int64.max : -$0.netMinor) }

        var transfers: [SharedSettlementTransfer] = []

        while !creditors.isEmpty && !debtors.isEmpty {
            creditors.sort {
                if $0.amount != $1.amount { return $0.amount > $1.amount }
                return $0.actorID < $1.actorID
            }
            debtors.sort {
                if $0.amount != $1.amount { return $0.amount > $1.amount }
                return $0.actorID < $1.actorID
            }

            let matched = min(creditors[0].amount, debtors[0].amount)
            transfers.append(SharedSettlementTransfer(
                fromActorID: debtors[0].actorID,
                toActorID: creditors[0].actorID,
                amountMinor: matched
            ))

            creditors[0].amount -= matched
            debtors[0].amount -= matched

            if creditors[0].amount == 0 { creditors.removeFirst() }
            if debtors[0].amount == 0 { debtors.removeFirst() }
        }

        return transfers
    }

    /// 统计共享账本收支与共用资金池余额：.settlement 严格不计入支出、收入或预算。
    public static func bookFlowSummary(in state: SharedLedgerBookState) -> SharedBookFlowSummary {
        var totalExpense: Int64 = 0
        var totalIncome: Int64 = 0
        var poolBalances: [UUID: Int64] = [:]

        for pool in state.pools {
            poolBalances[pool.id] = pool.openingBalanceMinor
        }

        for entry in state.entries where !entry.isDeleted {
            switch entry.kind {
            case .expense:
                totalExpense = Money.saturatedSum([totalExpense, entry.baseAmountMinor])
                if let poolID = entry.sharedPoolID {
                    let current = poolBalances[poolID, default: 0]
                    poolBalances[poolID] = Money.saturatedSubtract(current, entry.baseAmountMinor)
                }
            case .income:
                totalIncome = Money.saturatedSum([totalIncome, entry.baseAmountMinor])
                if let poolID = entry.sharedPoolID {
                    let current = poolBalances[poolID, default: 0]
                    poolBalances[poolID] = Money.saturatedSum([current, entry.baseAmountMinor])
                }
            case .poolTransfer:
                if let poolID = entry.sharedPoolID {
                    let current = poolBalances[poolID, default: 0]
                    poolBalances[poolID] = Money.saturatedSum([current, entry.baseAmountMinor])
                }
            case .settlement:
                // 结清记录绝不计入支出、收入或预算消耗
                break
            }
        }

        return SharedBookFlowSummary(
            totalExpenseMinor: totalExpense,
            totalIncomeMinor: totalIncome,
            netFlowMinor: Money.saturatedSubtract(totalIncome, totalExpense),
            poolBalancesMinor: poolBalances
        )
    }
}
