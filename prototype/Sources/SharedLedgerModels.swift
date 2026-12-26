import Foundation

public enum SharedBookMode: String, Codable, CaseIterable, Sendable {
    case family
    case activity
}

public enum SharedBookRole: String, Codable, CaseIterable, Sendable {
    case owner
    case admin
    case member
    case viewer
}

public enum SharedMemberStatus: String, Codable, CaseIterable, Sendable {
    case active
    case left
    case removed
}

public struct SharedLedgerBook: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var mode: SharedBookMode
    public var baseCurrencyCode: String
    public var symbolName: String
    public var colorHex: String
    public var monthlyBudgetMinor: Int64?
    public var isArchived: Bool
    public var isLocalReadOnlySnapshot: Bool
    public var allowCrossMemberEdit: Bool
    public var ownerActorID: String
    public var revision: Int64
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        mode: SharedBookMode = .family,
        baseCurrencyCode: String = "CNY",
        symbolName: String = "person.2.fill",
        colorHex: String = "#158073",
        monthlyBudgetMinor: Int64? = nil,
        isArchived: Bool = false,
        isLocalReadOnlySnapshot: Bool = false,
        allowCrossMemberEdit: Bool = false,
        ownerActorID: String,
        revision: Int64 = 1,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.baseCurrencyCode = baseCurrencyCode
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.monthlyBudgetMinor = monthlyBudgetMinor
        self.isArchived = isArchived
        self.isLocalReadOnlySnapshot = isLocalReadOnlySnapshot
        self.allowCrossMemberEdit = allowCrossMemberEdit
        self.ownerActorID = ownerActorID
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct SharedLedgerMember: Codable, Identifiable, Equatable, Sendable {
    public var id: String { actorID }
    public let actorID: String
    public var displayNameSnapshot: String
    public var avatarTokenSnapshot: String?
    public var role: SharedBookRole
    public var status: SharedMemberStatus
    public var joinedAt: Date
    public var leftAt: Date?

    public var displayNameWithStatus: String {
        status == .active ? displayNameSnapshot : "\(displayNameSnapshot)（已退出）"
    }

    public init(
        actorID: String,
        displayNameSnapshot: String,
        avatarTokenSnapshot: String? = nil,
        role: SharedBookRole,
        status: SharedMemberStatus = .active,
        joinedAt: Date = Date(),
        leftAt: Date? = nil
    ) {
        self.actorID = actorID
        self.displayNameSnapshot = displayNameSnapshot
        self.avatarTokenSnapshot = avatarTokenSnapshot
        self.role = role
        self.status = status
        self.joinedAt = joinedAt
        self.leftAt = leftAt
    }
}

public struct SharedPoolAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public var name: String
    public var currencyCode: String
    public var openingBalanceMinor: Int64
    public var isArchived: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        name: String,
        currencyCode: String = "CNY",
        openingBalanceMinor: Int64 = 0,
        isArchived: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.currencyCode = currencyCode
        self.openingBalanceMinor = openingBalanceMinor
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum SharedEntryKind: String, Codable, CaseIterable, Sendable {
    case expense
    case income
    case poolTransfer
    case settlement
}

public struct SharedMemberShare: Codable, Equatable, Sendable {
    public let actorID: String
    public let weight: Int

    public init(actorID: String, weight: Int) {
        self.actorID = actorID
        self.weight = weight
    }
}

public struct SharedExactAllocation: Codable, Equatable, Sendable {
    public let actorID: String
    public let amountMinor: Int64

    public init(actorID: String, amountMinor: Int64) {
        self.actorID = actorID
        self.amountMinor = amountMinor
    }
}

public struct SharedSplitAllocation: Codable, Equatable, Sendable {
    public let actorID: String
    public let amountMinor: Int64

    public init(actorID: String, amountMinor: Int64) {
        self.actorID = actorID
        self.amountMinor = amountMinor
    }
}

public enum SharedSplitMode: Codable, Equatable, Sendable {
    case equalAll
    case equalSelected(actorIDs: [String])
    case weighted(shares: [SharedMemberShare])
    case exactAmounts(items: [SharedExactAllocation])
}

/// 共享同步区核心流水：严禁包含任何个人私有 LedgerAccount ID、卡名或余额字段。
public struct SharedLedgerEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public var kind: SharedEntryKind
    public var amountMinor: Int64
    public var currencyCode: String
    public var exchangeRateToBookBase: String?
    public var baseAmountMinor: Int64
    public var date: Date
    public var categoryID: UUID?
    public var categoryName: String
    public var note: String

    // 审计与单作者所有权（阶段一严格 createdByActorID 本人可改删）
    public let createdByActorID: String
    public var lastModifiedByActorID: String
    public var revision: Int64
    public var fieldModifiedAt: [String: Date]
    public var isDeleted: Bool

    // 付款人与显式共用资金池（极致隐私：无个人私有 accountID）
    public var payerActorID: String?
    public var sharedPoolID: UUID?
    public var settlementFromActorID: String?
    public var settlementToActorID: String?

    // AA 分摊快照（独立于单人 R06 splitGroupID）
    public var splitMode: SharedSplitMode?
    public var splitAllocations: [SharedSplitAllocation]

    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        kind: SharedEntryKind,
        amountMinor: Int64,
        currencyCode: String = "CNY",
        exchangeRateToBookBase: String? = nil,
        baseAmountMinor: Int64? = nil,
        date: Date = Date(),
        categoryID: UUID? = nil,
        categoryName: String = "日常",
        note: String = "",
        createdByActorID: String,
        lastModifiedByActorID: String? = nil,
        revision: Int64 = 1,
        fieldModifiedAt: [String: Date] = [:],
        isDeleted: Bool = false,
        payerActorID: String? = nil,
        sharedPoolID: UUID? = nil,
        settlementFromActorID: String? = nil,
        settlementToActorID: String? = nil,
        splitMode: SharedSplitMode? = nil,
        splitAllocations: [SharedSplitAllocation] = [],
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.kind = kind
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.exchangeRateToBookBase = exchangeRateToBookBase
        self.baseAmountMinor = baseAmountMinor ?? amountMinor
        self.date = date
        self.categoryID = categoryID
        self.categoryName = categoryName
        self.note = note
        self.createdByActorID = createdByActorID
        self.lastModifiedByActorID = lastModifiedByActorID ?? createdByActorID
        self.revision = revision
        self.fieldModifiedAt = fieldModifiedAt
        self.isDeleted = isDeleted
        self.payerActorID = payerActorID
        self.sharedPoolID = sharedPoolID
        self.settlementFromActorID = settlementFromActorID
        self.settlementToActorID = settlementToActorID
        self.splitMode = splitMode
        self.splitAllocations = splitAllocations
        let timestamp = createdAt ?? date
        self.createdAt = timestamp
        self.updatedAt = updatedAt ?? timestamp
    }

    /// 脱敏付款来源文案：共用资金池显示池名；个人付款仅显示「由 XX 付款」，绝不暴露卡名或账户 ID。
    public func payerDisplayLabel(
        members: [SharedLedgerMember],
        pools: [SharedPoolAccount]
    ) -> String {
        if let poolID = sharedPoolID, let pool = pools.first(where: { $0.id == poolID }) {
            return pool.name
        }
        if kind == .settlement {
            let fromName = settlementFromActorID
                .flatMap { id in members.first(where: { $0.actorID == id })?.displayNameWithStatus }
                ?? "未知成员"
            let toName = settlementToActorID
                .flatMap { id in members.first(where: { $0.actorID == id })?.displayNameWithStatus }
                ?? "未知成员"
            return "\(fromName) 向 \(toName) 结清"
        }
        if let payerID = payerActorID,
           let member = members.first(where: { $0.actorID == payerID }) {
            return "由 \(member.displayNameWithStatus) 付款"
        }
        return "未知付款人"
    }
}

/// 仅本机私有存储：绝不上云、绝不对其他成员可见。
public struct LocalSharedAccountLink: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID { sharedEntryID }
    public let sharedBookID: UUID
    public let sharedEntryID: UUID
    public let personalAccountID: UUID
    public let updatedAt: Date

    public init(
        sharedBookID: UUID,
        sharedEntryID: UUID,
        personalAccountID: UUID,
        updatedAt: Date = Date()
    ) {
        self.sharedBookID = sharedBookID
        self.sharedEntryID = sharedEntryID
        self.personalAccountID = personalAccountID
        self.updatedAt = updatedAt
    }
}

public struct SharedLedgerBookState: Codable, Equatable, Sendable {
    public var book: SharedLedgerBook
    public var members: [SharedLedgerMember]
    public var pools: [SharedPoolAccount]
    public var entries: [SharedLedgerEntry]

    public init(
        book: SharedLedgerBook,
        members: [SharedLedgerMember] = [],
        pools: [SharedPoolAccount] = [],
        entries: [SharedLedgerEntry] = []
    ) {
        self.book = book
        self.members = members
        self.pools = pools
        self.entries = entries
    }
}

public enum SharedConflictReason: String, Codable, CaseIterable, Sendable {
    case sameFieldAmountOrSplit
    case editVsDelete
    case unauthorizedLateWrite
    case poolReferenceInvalid
}

public struct SharedEntryConflict: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public let entryID: UUID
    public let reason: SharedConflictReason
    public let baseSnapshot: SharedLedgerEntry?
    public let localVersion: SharedLedgerEntry
    public let remoteVersion: SharedLedgerEntry
    public let detectedAt: Date

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        entryID: UUID,
        reason: SharedConflictReason,
        baseSnapshot: SharedLedgerEntry? = nil,
        localVersion: SharedLedgerEntry,
        remoteVersion: SharedLedgerEntry,
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.entryID = entryID
        self.reason = reason
        self.baseSnapshot = baseSnapshot
        self.localVersion = localVersion
        self.remoteVersion = remoteVersion
        self.detectedAt = detectedAt
    }
}

public enum SharedConflictResolution: String, Codable, CaseIterable, Sendable {
    case keepLocal
    case acceptRemote
    case keepBothAsCopy
}

public struct SharedLedgerDelta: Codable, Equatable, Sendable {
    public let book: SharedLedgerBook?
    public let members: [SharedLedgerMember]
    public let pools: [SharedPoolAccount]
    public let entries: [SharedLedgerEntry]
    public let nextCursor: String?

    public init(
        book: SharedLedgerBook? = nil,
        members: [SharedLedgerMember] = [],
        pools: [SharedPoolAccount] = [],
        entries: [SharedLedgerEntry] = [],
        nextCursor: String? = nil
    ) {
        self.book = book
        self.members = members
        self.pools = pools
        self.entries = entries
        self.nextCursor = nextCursor
    }
}

public struct SharedLedgerPushResult: Codable, Equatable, Sendable {
    public let acceptedEntryIDs: [UUID]
    public let rejectedEntryIDs: [UUID]
    public let serverRevisions: [UUID: Int64]
    public let conflicts: [SharedEntryConflict]

    public init(
        acceptedEntryIDs: [UUID] = [],
        rejectedEntryIDs: [UUID] = [],
        serverRevisions: [UUID: Int64] = [:],
        conflicts: [SharedEntryConflict] = []
    ) {
        self.acceptedEntryIDs = acceptedEntryIDs
        self.rejectedEntryIDs = rejectedEntryIDs
        self.serverRevisions = serverRevisions
        self.conflicts = conflicts
    }
}

/// 传输无关同步协议：S1 使用合成内存/本地模拟实现，S2 接入 CloudKit CKShare。
public protocol SharedLedgerTransport: Sendable {
    func createShareInvitation(for bookID: UUID) async throws -> String
    func joinShare(invitationToken: String, memberName: String) async throws -> SharedLedgerBook
    func fetchDelta(bookID: UUID, cursor: String?) async throws -> SharedLedgerDelta
    func pushLocalChanges(
        bookID: UUID,
        entries: [SharedLedgerEntry],
        expectedRevisions: [UUID: Int64]
    ) async throws -> SharedLedgerPushResult
    func updateMemberRole(bookID: UUID, actorID: String, role: SharedBookRole) async throws
    func removeMember(bookID: UUID, actorID: String) async throws
}
