import Foundation

public enum SharedMemberLifecycleError: LocalizedError, Equatable, Sendable {
    case permissionDenied(String)
    case memberNotFound
    case memberAlreadyInactive
    case memberAlreadyActive
    case cannotRemoveOwner
    case unsettledBalanceBlocked(amountMinor: Int64)
    case invalidGuestClaim(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied(let message):
            return message
        case .memberNotFound:
            return "未找到目标成员。"
        case .memberAlreadyInactive:
            return "该成员已退出或已被移出。"
        case .memberAlreadyActive:
            return "该成员已在账本中。"
        case .cannotRemoveOwner:
            return "账本所有者不能被直接移出，可选择封存归档或解散账本。"
        case .unsettledBalanceBlocked(let amountMinor):
            let absMinor = amountMinor == Int64.min ? Int64.max : abs(amountMinor)
            let formatted = Money.display(absMinor)
            return "该成员尚有 \(formatted) 未结清，请先登记结清后再移出。"
        case .invalidGuestClaim(let message):
            return message
        }
    }

    public func localizedMessage(currencyCode: String) -> String {
        switch self {
        case .unsettledBalanceBlocked(let amountMinor):
            let absMinor = amountMinor == Int64.min ? Int64.max : abs(amountMinor)
            let formatted = SharedLedgerCurrency.display(absMinor, code: currencyCode)
            return "该成员尚有 \(formatted) 未结清，请先登记结清后再移出。"
        default:
            return errorDescription ?? ""
        }
    }
}

public enum SharedLedgerPermissionEvaluator {
    public static func canView(member: SharedLedgerMember) -> Bool {
        member.status == .active || member.status == .left || member.status == .removed
    }

    public static func canCreateEntry(
        actorID: String,
        member: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        guard !book.isArchived,
              !book.isDissolved,
              !book.isLocalReadOnlySnapshot,
              member.actorID == actorID,
              member.status == .active,
              member.role != .viewer else {
            return false
        }
        return true
    }

    /// v3.0 统一账户权限评估原语：
    /// - owner / admin 恒为 .edit
    /// - viewer 恒钳制为最多 .view（绝不高于 .member 的默认权）
    /// - 其余活跃成员按 memberPermissions[actorID] ?? defaultMemberPermission 计算
    public static func effectiveAccountPermission(
        actorID: String,
        member: SharedLedgerMember,
        account: SharedPoolAccount,
        book: SharedLedgerBook
    ) -> SharedAccountPermission {
        guard member.actorID == actorID, member.status == .active else {
            return .none
        }
        if member.role == .owner || member.role == .admin {
            return .edit
        }
        let basePerm = account.memberPermissions[actorID] ?? account.defaultMemberPermission
        if member.role == .viewer {
            return basePerm == .none ? .none : .view
        }
        return basePerm
    }

    public static func canViewAccount(
        actorID: String,
        member: SharedLedgerMember,
        account: SharedPoolAccount,
        book: SharedLedgerBook
    ) -> Bool {
        if book.bookKind == .groupAA && account.isPublicPool {
            return canView(member: member)
        }
        return effectiveAccountPermission(actorID: actorID, member: member, account: account, book: book) != .none
    }

    /// 统一流水可见性入口（首页 / 统计 / 搜索共用）。
    public static func canViewEntry(
        actorID: String,
        member: SharedLedgerMember,
        entry: SharedLedgerEntry,
        book: SharedLedgerBook,
        pools: [SharedPoolAccount]
    ) -> Bool {
        guard canView(member: member), entry.bookID == book.id, !entry.isDeleted else {
            return false
        }
        if book.bookKind == .familyShared,
           let poolID = entry.sharedPoolID,
           let pool = pools.first(where: { $0.id == poolID }) {
            return canViewAccount(actorID: actorID, member: member, account: pool, book: book)
        }
        return true
    }

    public static func canRecordInAccount(
        actorID: String,
        member: SharedLedgerMember,
        account: SharedPoolAccount,
        book: SharedLedgerBook
    ) -> Bool {
        guard !account.isArchived, canCreateEntry(actorID: actorID, member: member, book: book) else {
            return false
        }
        let perm = effectiveAccountPermission(actorID: actorID, member: member, account: account, book: book)
        return perm == .record || perm == .edit
    }

    /// 兼容旧签名（无账户上下文时按严格单作者校验）。
    public static func canEditEntry(
        actorID: String,
        member: SharedLedgerMember,
        entry: SharedLedgerEntry,
        book: SharedLedgerBook
    ) -> Bool {
        canEditEntry(actorID: actorID, member: member, entry: entry, book: book, pools: [], members: [])
    }

    /// v3.0 权限核心：
    /// - 结清（.settlement）与余款退回（.poolRefund）严禁编辑金额或改型，仅允许撤销软删。
    /// - 挂靠共享账户/公费池的流水，无论作者与否都必须先校验 !pool.isArchived 与有效权限（彻底封堵降权与归档绕过）。
    /// - 个人私账流水仅记账人本人可改（离线托管成员代记记录认领前可由创建者/管理员改删）。
    public static func canEditEntry(
        actorID: String,
        member: SharedLedgerMember,
        entry: SharedLedgerEntry,
        book: SharedLedgerBook,
        pools: [SharedPoolAccount],
        members: [SharedLedgerMember] = []
    ) -> Bool {
        guard canCreateEntry(actorID: actorID, member: member, book: book),
              entry.bookID == book.id,
              !entry.isDeleted else {
            return false
        }
        if entry.kind == .settlement || entry.kind == .poolRefund {
            return false
        }
        if let poolID = entry.sharedPoolID {
            guard let pool = pools.first(where: { $0.id == poolID }), !pool.isArchived else {
                return false
            }
            let perm = effectiveAccountPermission(actorID: actorID, member: member, account: pool, book: book)
            if entry.createdByActorID == actorID {
                return perm == .record || perm == .edit
            }
            return perm == .edit
        }
        // 个人私账流水
        if entry.createdByActorID == actorID {
            return true
        }
        // 若是未认领的离线托管成员代记，允许管理员维护
        if let payerID = entry.payerActorID,
           let payer = members.first(where: { $0.actorID == payerID }),
           payer.isGuest,
           (member.role == .owner || member.role == .admin) {
            return true
        }
        return false
    }

    public static func canDeleteEntry(
        actorID: String,
        member: SharedLedgerMember,
        entry: SharedLedgerEntry,
        book: SharedLedgerBook
    ) -> Bool {
        canDeleteEntry(actorID: actorID, member: member, entry: entry, book: book, pools: [], members: [])
    }

    public static func canDeleteEntry(
        actorID: String,
        member: SharedLedgerMember,
        entry: SharedLedgerEntry,
        book: SharedLedgerBook,
        pools: [SharedPoolAccount],
        members: [SharedLedgerMember] = []
    ) -> Bool {
        guard canCreateEntry(actorID: actorID, member: member, book: book),
              entry.bookID == book.id,
              !entry.isDeleted else {
            return false
        }
        if entry.kind == .settlement || entry.kind == .poolRefund {
            return entry.createdByActorID == actorID || member.role == .owner || member.role == .admin
        }
        return canEditEntry(actorID: actorID, member: member, entry: entry, book: book, pools: pools, members: members)
    }

    /// 登记结清仅限相关收/付款双方或账本所有者/管理员。
    public static func canRecordSettlement(
        actorID: String,
        member: SharedLedgerMember,
        fromActorID: String,
        toActorID: String,
        book: SharedLedgerBook
    ) -> Bool {
        guard canCreateEntry(actorID: actorID, member: member, book: book),
              fromActorID != toActorID else {
            return false
        }
        return actorID == fromActorID
            || actorID == toActorID
            || member.role == .owner
            || member.role == .admin
    }

    public static func canManageBookSettings(
        member: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        guard !book.isArchived,
              !book.isDissolved,
              !book.isLocalReadOnlySnapshot,
              member.status == .active else {
            return false
        }
        return member.role == .owner || member.role == .admin
    }

    public static func canEditBudgetAmount(
        member: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        canManageBookSettings(member: member, book: book)
    }

    public static func canArchiveOrUnarchiveBook(
        member: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        guard !book.isDissolved,
              !book.isLocalReadOnlySnapshot,
              member.status == .active else {
            return false
        }
        return member.role == .owner
    }

    public static func canArchiveOrUnarchiveAccount(
        member: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        canManageBookSettings(member: member, book: book)
    }

    public static func canManageMembers(
        actor: SharedLedgerMember,
        target: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        guard !book.isArchived,
              !book.isDissolved,
              !book.isLocalReadOnlySnapshot,
              actor.status == .active,
              target.status == .active,
              actor.actorID != target.actorID else {
            return false
        }
        switch actor.role {
        case .owner:
            return true
        case .admin:
            return target.role == .member || target.role == .viewer
        case .member, .viewer:
            return false
        }
    }

    public static func canChangeModeOrDissolve(
        member: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        guard !book.isDissolved,
              !book.isLocalReadOnlySnapshot,
              member.status == .active else {
            return false
        }
        return member.role == .owner
    }
}

public enum SharedLedgerMemberLifecycle {
    /// 成员主动退出或被移出：禁止物理删除，冻结 displayNameSnapshot 与 leftAt 作为墓碑快照，并清理残留权限与披露记录。
    public static func removeOrLeaveMember(
        actorID: String,
        targetActorID: String,
        in state: SharedLedgerBookState,
        isSelfLeave: Bool,
        forceWithUnsettledBalance: Bool = false,
        now: Date = Date()
    ) -> Result<SharedLedgerBookState, SharedMemberLifecycleError> {
        guard !state.book.isArchived, !state.book.isDissolved, !state.book.isLocalReadOnlySnapshot else {
            return .failure(.permissionDenied("账本已归档或为只读封存状态，无法变动成员。"))
        }
        guard let actor = state.members.first(where: { $0.actorID == actorID }) else {
            return .failure(.permissionDenied("操作者不在该共享账本中。"))
        }
        guard let targetIndex = state.members.firstIndex(where: { $0.actorID == targetActorID }) else {
            return .failure(.memberNotFound)
        }
        let target = state.members[targetIndex]
        guard target.status == .active else {
            return .failure(.memberAlreadyInactive)
        }
        if target.role == .owner {
            return .failure(.cannotRemoveOwner)
        }

        if isSelfLeave {
            guard actorID == targetActorID else {
                return .failure(.permissionDenied("仅允许本人执行主动退出操作。"))
            }
        } else {
            guard SharedLedgerPermissionEvaluator.canManageMembers(
                actor: actor,
                target: target,
                book: state.book
            ) else {
                return .failure(.permissionDenied("当前角色无权移出该成员。"))
            }
        }

        if state.book.bookKind == .groupAA || state.book.mode == .activity {
            let balances = SharedLedgerSettlementEngine.memberBalances(in: state)
            let net = balances.first(where: { $0.actorID == targetActorID })?.netMinor ?? 0
            if net != 0 && !forceWithUnsettledBalance {
                return .failure(.unsettledBalanceBlocked(amountMinor: net))
            }
        }

        var updated = state
        var frozen = target
        frozen.status = isSelfLeave ? .left : .removed
        frozen.leftAt = now
        updated.members[targetIndex] = frozen
        // 原子清理残留的披露投影与账户显式权限映射
        updated.personalDisclosures.removeAll { $0.ownerActorID == targetActorID }
        for idx in updated.pools.indices {
            updated.pools[idx].memberPermissions.removeValue(forKey: targetActorID)
        }
        updated.book.revision += 1
        updated.book.updatedAt = now
        return .success(updated)
    }

    /// 允许所有者/管理员将误移出或已退出的成员恢复为活跃状态，续接历史账目。
    public static func rejoinMember(
        actorID: String,
        targetActorID: String,
        in state: SharedLedgerBookState,
        now: Date = Date()
    ) -> Result<SharedLedgerBookState, SharedMemberLifecycleError> {
        guard let actor = state.members.first(where: { $0.actorID == actorID }),
              SharedLedgerPermissionEvaluator.canManageBookSettings(member: actor, book: state.book) else {
            return .failure(.permissionDenied("仅所有者或管理员可恢复成员。"))
        }
        guard let targetIndex = state.members.firstIndex(where: { $0.actorID == targetActorID }) else {
            return .failure(.memberNotFound)
        }
        guard state.members[targetIndex].status != .active else {
            return .failure(.memberAlreadyActive)
        }
        var updated = state
        updated.members[targetIndex].status = .active
        updated.members[targetIndex].leftAt = nil
        updated.book.revision += 1
        updated.book.updatedAt = now
        return .success(updated)
    }

    /// 同伴装 App 入本后认领离线托管成员（Guest），无缝迁移其全部历史付款、结清与分摊记录。
    public static func claimGuestMember(
        guestActorID: String,
        newActorID: String,
        newDisplayName: String,
        in state: SharedLedgerBookState,
        now: Date = Date()
    ) -> Result<SharedLedgerBookState, SharedMemberLifecycleError> {
        guard !state.book.isArchived, !state.book.isDissolved, !state.book.isLocalReadOnlySnapshot else {
            return .failure(.permissionDenied("账本已封存，无法认领成员。"))
        }
        guard let guestIndex = state.members.firstIndex(where: { $0.actorID == guestActorID }) else {
            return .failure(.memberNotFound)
        }
        guard state.members[guestIndex].isGuest else {
            return .failure(.invalidGuestClaim("目标成员不是可认领的离线成员。"))
        }
        if state.members.contains(where: { $0.actorID == newActorID && $0.actorID != guestActorID }) {
            return .failure(.invalidGuestClaim("当前身份已在该账本中。"))
        }

        var updated = state
        let guestName = updated.members[guestIndex].displayNameSnapshot
        let resolvedName = newDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? guestName : newDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)

        // 将原有 Guest 记录标记为已认领归档，新增/迁移到真实 actorID
        updated.members[guestIndex].claimedByActorID = newActorID
        updated.members[guestIndex].status = .left
        updated.members[guestIndex].leftAt = now
        let realMember = SharedLedgerMember(
            actorID: newActorID,
            displayNameSnapshot: resolvedName,
            role: updated.members[guestIndex].role == .owner ? .member : updated.members[guestIndex].role,
            status: .active,
            identityKind: .registered,
            joinedAt: now
        )
        updated.members.append(realMember)

        for idx in updated.entries.indices {
            if updated.entries[idx].payerActorID == guestActorID {
                updated.entries[idx].payerActorID = newActorID
            }
            if updated.entries[idx].settlementFromActorID == guestActorID {
                updated.entries[idx].settlementFromActorID = newActorID
            }
            if updated.entries[idx].settlementToActorID == guestActorID {
                updated.entries[idx].settlementToActorID = newActorID
            }
            if !updated.entries[idx].splitAllocations.isEmpty {
                updated.entries[idx].splitAllocations = updated.entries[idx].splitAllocations.map { alloc in
                    alloc.actorID == guestActorID
                        ? SharedSplitAllocation(actorID: newActorID, amountMinor: alloc.amountMinor)
                        : alloc
                }
            }
        }

        updated.book.revision += 1
        updated.book.updatedAt = now
        return .success(updated)
    }

    /// 所有者解散账本：保留只读历史快照，彻底封存不再允许写入（兼容 CloudKit Zone 不可过户）。
    public static func dissolveBook(
        actorID: String,
        in state: SharedLedgerBookState,
        now: Date = Date()
    ) -> Result<SharedLedgerBookState, SharedMemberLifecycleError> {
        guard let actor = state.members.first(where: { $0.actorID == actorID }),
              SharedLedgerPermissionEvaluator.canChangeModeOrDissolve(member: actor, book: state.book) else {
            return .failure(.permissionDenied("仅账本所有者可解散账本。"))
        }
        var updated = state
        updated.book.isDissolved = true
        updated.book.isArchived = true
        updated.book.isLocalReadOnlySnapshot = true
        updated.book.revision += 1
        updated.book.updatedAt = now
        return .success(updated)
    }
}
