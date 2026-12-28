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

    public func localizedMessage(currencyCode: String) -> String {
        switch self {
        case .exactAmountMismatch(let expected, let actual):
            let actualStr = SharedLedgerCurrency.display(actual, code: currencyCode)
            let expectedStr = SharedLedgerCurrency.display(expected, code: currencyCode)
            return "精确分摊合计（\(actualStr)）必须等于总金额（\(expectedStr)）。"
        default:
            return errorDescription ?? ""
        }
    }
}

public enum SharedPoolRefundMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case byNetContributionDiff
    case byContributionRatio
    case equalMembers
    case exactAmounts

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .byNetContributionDiff: return "按出资多退少补"
        case .byContributionRatio: return "按出资比例"
        case .equalMembers: return "均退"
        case .exactAmounts: return "手动指定"
        }
    }
}

public enum SharedBudgetAlertLevel: String, Codable, Equatable, Sendable {
    case healthy
    case warning
    case exceeded

    public var chineseBadge: String? {
        switch self {
        case .healthy: return nil
        case .warning: return "临近预算"
        case .exceeded: return "已超支"
        }
    }
}

public struct SharedBudgetProgress: Equatable, Sendable {
    public let cycle: SharedBudgetCycle
    public let budgetMinor: Int64
    public let spentMinor: Int64
    public let remainingMinor: Int64
    public let percentUsed: Int
    public let warningThresholdPercent: Int
    public let alertLevel: SharedBudgetAlertLevel
    public let perCapitaBudgetMinor: Int64?
    public let perCapitaSpentMinor: Int64?

    public var clampedFraction: Double {
        guard budgetMinor > 0 else { return 0 }
        return min(max(Double(spentMinor) / Double(budgetMinor), 0), 1)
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
    /// netMinor = paidMinor + poolContributedMinor - poolRefundedMinor - owedMinor + settlementSentMinor - settlementReceivedMinor
    /// 共用资金池直接支付的支出不计入个人 paidMinor，避免虚增垫付债权。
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
            case .poolTransfer:
                // 个人向公费池注资视为其出资贡献
                if let contributor = entry.payerActorID {
                    allActorIDs.insert(contributor)
                    paid[contributor, default: 0] = Money.saturatedSum([paid[contributor, default: 0], entry.baseAmountMinor])
                }
            case .poolRefund:
                // 公费池余款退回视为成员收回出资
                if let recipient = entry.settlementToActorID {
                    allActorIDs.insert(recipient)
                    received[recipient, default: 0] = Money.saturatedSum([received[recipient, default: 0], entry.baseAmountMinor])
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
            case .income:
                // AA 公费池收到退票/返现等收入时，冲减成员应摊（或按活跃非 viewer 成员均分），确保 ∑net == poolBalance 零和守恒
                if entry.sharedPoolID != nil {
                    if !entry.splitAllocations.isEmpty {
                        for allocation in entry.splitAllocations {
                            allActorIDs.insert(allocation.actorID)
                            owed[allocation.actorID, default: 0] = Money.saturatedSubtract(
                                owed[allocation.actorID, default: 0],
                                allocation.amountMinor
                            )
                        }
                    } else if state.book.bookKind == .groupAA {
                        let participants = state.members
                            .filter { $0.status == .active && $0.role != .viewer }
                            .map(\.actorID)
                        if case .success(let credits) = SharedLedgerSplitEngine.allocate(
                            totalMinor: entry.baseAmountMinor,
                            mode: .equalAll,
                            activeMemberIDs: participants
                        ) {
                            for credit in credits {
                                allActorIDs.insert(credit.actorID)
                                owed[credit.actorID, default: 0] = Money.saturatedSubtract(
                                    owed[credit.actorID, default: 0],
                                    credit.amountMinor
                                )
                            }
                        }
                    }
                }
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

    /// 公费池余款退回计算：支持按净注资差额、按注资比例、均退及手动指定，全整数分零误差。
    public static func planPoolRefund(
        poolID: UUID,
        mode: SharedPoolRefundMode,
        state: SharedLedgerBookState,
        customAmounts: [SharedExactAllocation] = []
    ) -> Result<[SharedSplitAllocation], SharedSplitError> {
        let summary = bookFlowSummary(in: state)
        let poolBalance = max(0, summary.poolBalancesMinor[poolID] ?? 0)
        if poolBalance == 0 {
            return .success([])
        }

        let activeIDs = state.members.filter { $0.status == .active }.map(\.actorID)

        switch mode {
        case .equalMembers:
            return SharedLedgerSplitEngine.allocate(
                totalMinor: poolBalance,
                mode: .equalAll,
                activeMemberIDs: activeIDs
            )

        case .exactAmounts:
            return SharedLedgerSplitEngine.allocate(
                totalMinor: poolBalance,
                mode: .exactAmounts(items: customAmounts),
                activeMemberIDs: activeIDs
            )

        case .byContributionRatio:
            // 先使用有符号累加，循环完成后再过滤正值，彻底消除 UUID 排序依赖。
            var contributed: [String: Int64] = [:]
            for entry in state.entries where !entry.isDeleted && entry.sharedPoolID == poolID {
                if entry.kind == .poolTransfer, let actor = entry.payerActorID {
                    contributed[actor, default: 0] = Money.saturatedSum([contributed[actor, default: 0], entry.baseAmountMinor])
                } else if entry.kind == .poolRefund, let actor = entry.settlementToActorID {
                    contributed[actor, default: 0] = Money.saturatedSubtract(contributed[actor, default: 0], entry.baseAmountMinor)
                }
            }
            let positive = contributed
                .filter { $0.value > 0 }
                .sorted { $0.key < $1.key }
                .map { SharedMemberShare(actorID: $0.key, weight: Int(min($0.value, Int64(Int.max)))) }
            if positive.isEmpty {
                return SharedLedgerSplitEngine.allocate(totalMinor: poolBalance, mode: .equalAll, activeMemberIDs: activeIDs)
            }
            return SharedLedgerSplitEngine.allocate(totalMinor: poolBalance, mode: .weighted(shares: positive), activeMemberIDs: activeIDs)

        case .byNetContributionDiff:
            // 水桶削峰法（Water-filling）：优先拉平最高净注资者至次高者，再依次拉平，确保不退给未注资者且不制造反向新债。
            var netFunded: [String: Int64] = [:]
            for entry in state.entries where !entry.isDeleted && entry.sharedPoolID == poolID {
                if entry.kind == .poolTransfer, let actor = entry.payerActorID {
                    netFunded[actor, default: 0] = Money.saturatedSum([netFunded[actor, default: 0], entry.baseAmountMinor])
                } else if entry.kind == .poolRefund, let actor = entry.settlementToActorID {
                    netFunded[actor, default: 0] = Money.saturatedSubtract(netFunded[actor, default: 0], entry.baseAmountMinor)
                }
            }
            let positive = netFunded.filter { $0.value > 0 }
            guard !positive.isEmpty else {
                return SharedLedgerSplitEngine.allocate(totalMinor: poolBalance, mode: .equalAll, activeMemberIDs: activeIDs)
            }

            // 按净注资额降序（同额按 actorID 升序）执行削峰
            var sorted = positive.map { (actorID: $0.key, remaining: $0.value) }
                .sorted {
                    if $0.remaining != $1.remaining { return $0.remaining > $1.remaining }
                    return $0.actorID < $1.actorID
                }
            var refunds: [String: Int64] = [:]
            var left = poolBalance

            var levelCount = 1
            while left > 0 && levelCount <= sorted.count {
                let currentLevel = sorted[levelCount - 1].remaining
                let nextLevel: Int64 = levelCount < sorted.count ? sorted[levelCount].remaining : 0
                let drop = currentLevel - nextLevel
                if drop > 0 {
                    let needed = Money.saturatedSum(Array(repeating: drop, count: levelCount))
                    let layer = min(left, needed)
                    let groupIDs = sorted[0..<levelCount].map(\.actorID)
                    if case .success(let allocs) = SharedLedgerSplitEngine.allocate(
                        totalMinor: layer,
                        mode: .equalSelected(actorIDs: groupIDs),
                        activeMemberIDs: groupIDs
                    ) {
                        for alloc in allocs {
                            refunds[alloc.actorID, default: 0] = Money.saturatedSum([refunds[alloc.actorID, default: 0], alloc.amountMinor])
                        }
                    }
                    left = Money.saturatedSubtract(left, layer)
                    for i in 0..<levelCount {
                        sorted[i].remaining = nextLevel
                    }
                }
                levelCount += 1
            }

            // 若余款超过所有人的历史净注资总额（例如来自退票/返现），超出部分在所有注资成员间均退
            if left > 0 {
                let groupIDs = sorted.map(\.actorID)
                if case .success(let extra) = SharedLedgerSplitEngine.allocate(
                    totalMinor: left,
                    mode: .equalSelected(actorIDs: groupIDs),
                    activeMemberIDs: groupIDs
                ) {
                    for alloc in extra {
                        refunds[alloc.actorID, default: 0] = Money.saturatedSum([refunds[alloc.actorID, default: 0], alloc.amountMinor])
                    }
                }
            }

            return .success(
                refunds
                    .sorted { $0.key < $1.key }
                    .map { SharedSplitAllocation(actorID: $0.key, amountMinor: $0.value) }
            )
        }
    }

    public struct PreSettlementPoolCheck: Equatable, Sendable {
        public let poolBalances: [(poolID: UUID, name: String, balanceMinor: Int64)]
        public let totalPositiveMinor: Int64
        public let totalDeficitMinor: Int64
        public var needsStepOne: Bool { totalPositiveMinor > 0 || totalDeficitMinor > 0 }

        public static func == (lhs: PreSettlementPoolCheck, rhs: PreSettlementPoolCheck) -> Bool {
            lhs.totalPositiveMinor == rhs.totalPositiveMinor
                && lhs.totalDeficitMinor == rhs.totalDeficitMinor
                && lhs.poolBalances.map(\.poolID) == rhs.poolBalances.map(\.poolID)
                && lhs.poolBalances.map(\.name) == rhs.poolBalances.map(\.name)
                && lhs.poolBalances.map(\.balanceMinor) == rhs.poolBalances.map(\.balanceMinor)
        }
    }

    /// 两阶段清账检查：先处理公费池余款退回或透支补足，再执行成员间最小转账路径。
    public static func preSettlementPoolCheck(in state: SharedLedgerBookState) -> PreSettlementPoolCheck {
        let summary = bookFlowSummary(in: state)
        var list: [(poolID: UUID, name: String, balanceMinor: Int64)] = []
        var pos: Int64 = 0
        var def: Int64 = 0
        for pool in state.pools where !pool.isArchived && pool.isPublicPool {
            let bal = summary.poolBalancesMinor[pool.id] ?? 0
            if bal != 0 {
                list.append((pool.id, pool.name, bal))
                if bal > 0 { pos = Money.saturatedSum([pos, bal]) }
                else { def = Money.saturatedSum([def, abs(bal)]) }
            }
        }
        return PreSettlementPoolCheck(poolBalances: list, totalPositiveMinor: pos, totalDeficitMinor: def)
    }

    /// 统计共享账本收支与共享账户余额：.poolTransfer、.poolRefund、.settlement 严格不计入支出、收入或预算。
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
            case .poolRefund:
                if let poolID = entry.sharedPoolID {
                    let current = poolBalances[poolID, default: 0]
                    poolBalances[poolID] = Money.saturatedSubtract(current, entry.baseAmountMinor)
                }
            case .settlement:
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

    /// 共享预算实时进度计算（仅计 .expense，严格排除 .poolTransfer / .poolRefund / .settlement）。
    /// 支持可选 periodInterval 对齐自定义账单日，以及 visiblePoolIDs 仅汇总可见账户流水；防 dividingFullWidth 溢出崩溃。
    public static func evaluateBudget(
        in state: SharedLedgerBookState,
        asOf referenceDate: Date = Date(),
        calendar: Calendar = .current,
        periodInterval: DateInterval? = nil,
        visiblePoolIDs: Set<UUID>? = nil
    ) -> SharedBudgetProgress? {
        guard let budgetMinor = state.book.monthlyBudgetMinor, budgetMinor > 0 else {
            return nil
        }

        let cycle = state.book.budgetCycle
        let spentMinor: Int64 = state.entries
            .filter { entry in
                guard !entry.isDeleted, entry.kind == .expense else { return false }
                if let visiblePoolIDs, let poolID = entry.sharedPoolID, !visiblePoolIDs.contains(poolID) {
                    return false
                }
                switch cycle {
                case .event:
                    return true
                case .monthly:
                    if let periodInterval {
                        return periodInterval.contains(entry.date)
                    }
                    return calendar.isDate(entry.date, equalTo: referenceDate, toGranularity: .month)
                case .yearly:
                    return calendar.isDate(entry.date, equalTo: referenceDate, toGranularity: .year)
                }
            }
            .reduce(Int64(0)) { Money.saturatedSum([$0, $1.baseAmountMinor]) }

        let remaining = Money.saturatedSubtract(budgetMinor, spentMinor)
        let product = UInt64(max(0, spentMinor)).multipliedFullWidth(by: 100)
        let percentUsed: Int
        if product.high >= UInt64(budgetMinor) {
            percentUsed = Int.max
        } else {
            let (pctU64, _) = UInt64(budgetMinor).dividingFullWidth(product)
            percentUsed = Int(min(pctU64, UInt64(Int.max)))
        }
        let threshold = min(max(state.book.budgetWarningThresholdPercent, 10), 100)

        let alert: SharedBudgetAlertLevel
        if spentMinor >= budgetMinor {
            alert = .exceeded
        } else if percentUsed >= threshold {
            alert = .warning
        } else {
            alert = .healthy
        }

        // AA 人均分母排除 .viewer 只读成员
        let participantCount = max(1, state.members.filter { $0.status == .active && $0.role != .viewer }.count)
        let showPerCapita = state.book.bookKind == .groupAA
        return SharedBudgetProgress(
            cycle: cycle,
            budgetMinor: budgetMinor,
            spentMinor: spentMinor,
            remainingMinor: remaining,
            percentUsed: percentUsed,
            warningThresholdPercent: threshold,
            alertLevel: alert,
            perCapitaBudgetMinor: showPerCapita ? (budgetMinor / Int64(participantCount)) : nil,
            perCapitaSpentMinor: showPerCapita ? (spentMinor / Int64(participantCount)) : nil
        )
    }
}

public enum SharedLedgerMirrorAction: Equatable, Sendable {
    case updatePersonal(link: LocalSharedAccountLink, amountMinor: Int64, date: Date, note: String)
    case deletePersonal(link: LocalSharedAccountLink)
    case markOrphaned(link: LocalSharedAccountLink)
}

/// 外置中介表幂等对账调和器：零侵入主账本 Schema v45。
public enum SharedLedgerMirrorReconciler {
    public static func planActions(
        sharedState: SharedLedgerBookState,
        links: [LocalSharedAccountLink],
        existingPersonalRecordIDs: Set<UUID>
    ) -> [SharedLedgerMirrorAction] {
        let entryByID = Dictionary(sharedState.entries.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var actions: [SharedLedgerMirrorAction] = []

        for link in links where link.sharedBookID == sharedState.book.id && !link.isDetached {
            guard let personalRecordID = link.personalRecordID else { continue }
            guard let entry = entryByID[link.sharedEntryID] else {
                actions.append(.deletePersonal(link: link))
                continue
            }
            if entry.isDeleted {
                actions.append(.deletePersonal(link: link))
                continue
            }
            if !existingPersonalRecordIDs.contains(personalRecordID) {
                actions.append(.markOrphaned(link: link))
                continue
            }
            if link.syncedAmountMinor != entry.amountMinor || link.syncedKind != entry.kind {
                let note = entry.note.isEmpty ? entry.categoryName : entry.note
                actions.append(.updatePersonal(link: link, amountMinor: entry.amountMinor, date: entry.date, note: note))
            }
        }
        return actions
    }
}
