import Foundation

public enum SharedMemberLifecycleError: LocalizedError, Equatable, Sendable {
    case permissionDenied(String)
    case memberNotFound
    case memberAlreadyInactive
    case cannotRemoveOwner
    case unsettledBalanceBlocked(amountMinor: Int64)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied(let message):
            return message
        case .memberNotFound:
            return "未找到目标成员。"
        case .memberAlreadyInactive:
            return "该成员已退出或已被移出。"
        case .cannotRemoveOwner:
            return "账本所有者不能被直接移出，请先转让所有权或解散账本。"
        case .unsettledBalanceBlocked(let amountMinor):
            let absMinor = amountMinor == Int64.min ? Int64.max : abs(amountMinor)
            let formatted = Money.display(absMinor)
            return "该成员尚有 \(formatted) 未结清，请先登记结清后再移出。"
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
              !book.isLocalReadOnlySnapshot,
              member.actorID == actorID,
              member.status == .active,
              member.role != .viewer else {
            return false
        }
        return true
    }

    /// 阶段一 D3 严格「谁记谁改」：owner / admin / member 均仅可编辑本人创建的未删除流水。
    public static func canEditEntry(
        actorID: String,
        member: SharedLedgerMember,
        entry: SharedLedgerEntry,
        book: SharedLedgerBook
    ) -> Bool {
        guard canCreateEntry(actorID: actorID, member: member, book: book),
              entry.bookID == book.id,
              !entry.isDeleted,
              entry.createdByActorID == actorID else {
            return false
        }
        return true
    }

    /// 阶段一 D3 严格「谁记谁改」：删除权限与编辑权限保持一致。
    public static func canDeleteEntry(
        actorID: String,
        member: SharedLedgerMember,
        entry: SharedLedgerEntry,
        book: SharedLedgerBook
    ) -> Bool {
        canEditEntry(actorID: actorID, member: member, entry: entry, book: book)
    }

    public static func canManageBookSettings(
        member: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        guard !book.isArchived,
              !book.isLocalReadOnlySnapshot,
              member.status == .active else {
            return false
        }
        return member.role == .owner || member.role == .admin
    }

    public static func canManageMembers(
        actor: SharedLedgerMember,
        target: SharedLedgerMember,
        book: SharedLedgerBook
    ) -> Bool {
        guard !book.isArchived,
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
        guard !book.isLocalReadOnlySnapshot,
              member.status == .active else {
            return false
        }
        return member.role == .owner
    }
}

public enum SharedLedgerMemberLifecycle {
    /// 成员主动退出或被移出：禁止物理删除，冻结 displayNameSnapshot 与 leftAt 作为墓碑快照。
    public static func removeOrLeaveMember(
        actorID: String,
        targetActorID: String,
        in state: SharedLedgerBookState,
        isSelfLeave: Bool,
        forceWithUnsettledBalance: Bool = false,
        now: Date = Date()
    ) -> Result<SharedLedgerBookState, SharedMemberLifecycleError> {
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

        if state.book.mode == .activity {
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
        updated.book.revision += 1
        updated.book.updatedAt = now
        return .success(updated)
    }
}
