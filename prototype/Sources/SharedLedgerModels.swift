import Foundation

/// 共享账本独立货币表（单本单币种，支持 JPY/KRW 零小数位），不触碰主 App LedgerRateValidation.codes。
public enum SharedLedgerCurrency {
    public static let codes: [String] = ["CNY", "USD", "HKD", "GBP", "EUR", "JPY", "KRW"]

    public static func decimalDigits(for code: String) -> Int {
        switch code.uppercased() {
        case "JPY", "KRW": return 0
        default: return 2
        }
    }

    public static func symbol(_ code: String) -> String {
        switch code.uppercased() {
        case "CNY": return "¥"
        case "USD": return "$"
        case "HKD": return "HK$"
        case "GBP": return "£"
        case "EUR": return "€"
        case "JPY": return "JP¥"
        case "KRW": return "₩"
        default: return code
        }
    }

    public static func chineseName(_ code: String) -> String {
        switch code.uppercased() {
        case "CNY": return "人民币"
        case "USD": return "美元"
        case "HKD": return "港币"
        case "GBP": return "英镑"
        case "EUR": return "欧元"
        case "JPY": return "日元"
        case "KRW": return "韩元"
        default: return code
        }
    }

    public static func display(_ minor: Int64, code: String) -> String {
        let sym = symbol(code)
        let isNegative = minor < 0
        let absMinor: UInt64 = minor == Int64.min ? UInt64(Int64.max) + 1 : UInt64(abs(minor))
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.groupingSize = 3
        if decimalDigits(for: code) == 0 {
            formatter.maximumFractionDigits = 0
            formatter.minimumFractionDigits = 0
            let body = formatter.string(from: NSNumber(value: absMinor)) ?? "\(absMinor)"
            return isNegative ? "-\(sym)\(body)" : "\(sym)\(body)"
        } else {
            let major = absMinor / 100
            let frac = absMinor % 100
            formatter.maximumFractionDigits = 0
            formatter.minimumFractionDigits = 0
            let majorStr = formatter.string(from: NSNumber(value: major)) ?? "\(major)"
            let fracStr = String(format: "%02llu", frac)
            return isNegative ? "-\(sym)\(majorStr).\(fracStr)" : "\(sym)\(majorStr).\(fracStr)"
        }
    }

    public static func inputString(_ minor: Int64, code: String) -> String {
        if decimalDigits(for: code) == 0 {
            return String(minor)
        }
        return Money.inputString(minor)
    }

    public static func parseMinorUnits(_ text: String, code: String) -> Int64? {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty else { return nil }
        if decimalDigits(for: code) == 0 {
            guard !cleaned.contains(".") else { return nil }
            return Int64(cleaned)
        }
        return Money.parseMinorUnits(cleaned)
    }
}

public enum SharedMemberIdentityKind: String, Codable, CaseIterable, Sendable {
    case registered
    case guest
}

extension LedgerBookKind {
    public var defaultSharedBudgetCycle: SharedBudgetCycle {
        switch self {
        case .personal: return .monthly
        case .familyShared: return .monthly
        case .groupAA: return .event
        }
    }

    public var defaultMode: SharedBookMode {
        self == .groupAA ? .activity : .family
    }
}

public enum SharedBudgetCycle: String, Codable, CaseIterable, Identifiable, Sendable {
    case event
    case monthly
    case yearly

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .event: return "活动预算"
        case .monthly: return "月度预算"
        case .yearly: return "年度预算"
        }
    }

    public var englishTitle: String {
        switch self {
        case .event: return "Event Budget"
        case .monthly: return "Monthly Budget"
        case .yearly: return "Yearly Budget"
        }
    }
}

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

/// 家庭开放账户的「账户 × 成员」4 档权限。
public enum SharedAccountPermission: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case view
    case record
    case edit

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .none: return "未开放"
        case .view: return "仅查看"
        case .record: return "可记账"
        case .edit: return "可管理"
        }
    }
}

/// AA 公费池写/编权限策略：全员默认透明查看，写/编权限由管理员决定。
public enum SharedPoolAccessPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case adminOnly
    case membersRecordOwn
    case designatedManagers

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .adminOnly: return "仅管理员记账"
        case .membersRecordOwn: return "全员可记（改删本人）"
        case .designatedManagers: return "授权成员可管理"
        }
    }
}

/// AA 个人真实账户对外可见性 3 档：默认全隐藏。
public enum SharedAccountDisclosureLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case hidden
    case nameOnly
    case nameAndLiveBalance

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .hidden: return "隐藏"
        case .nameOnly: return "仅公开名称"
        case .nameAndLiveBalance: return "公开名称与实时余额"
        }
    }
}

/// 共享区保存的个人账户只读投影：关闭时清空名称与余额；严禁存放 personalAccountID 或私账流水。
public struct SharedPersonalAccountDisclosure: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public let ownerActorID: String
    public var level: SharedAccountDisclosureLevel
    public var disclosedAccountName: String?
    public var disclosedBalanceMinor: Int64?
    public var disclosedCurrencyCode: String?
    public var balanceUpdatedAt: Date?

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        ownerActorID: String,
        level: SharedAccountDisclosureLevel = .hidden,
        disclosedAccountName: String? = nil,
        disclosedBalanceMinor: Int64? = nil,
        disclosedCurrencyCode: String? = nil,
        balanceUpdatedAt: Date? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.ownerActorID = ownerActorID
        self.level = level
        if level == .hidden {
            self.disclosedAccountName = nil
            self.disclosedBalanceMinor = nil
            self.disclosedCurrencyCode = nil
            self.balanceUpdatedAt = nil
        } else if level == .nameOnly {
            self.disclosedAccountName = disclosedAccountName
            self.disclosedBalanceMinor = nil
            self.disclosedCurrencyCode = nil
            self.balanceUpdatedAt = nil
        } else {
            self.disclosedAccountName = disclosedAccountName
            self.disclosedBalanceMinor = disclosedBalanceMinor
            self.disclosedCurrencyCode = disclosedCurrencyCode
            self.balanceUpdatedAt = balanceUpdatedAt
        }
    }

    public mutating func apply(
        level newLevel: SharedAccountDisclosureLevel,
        accountName: String?,
        balanceMinor: Int64?,
        currencyCode: String?,
        now: Date = Date()
    ) {
        level = newLevel
        switch newLevel {
        case .hidden:
            disclosedAccountName = nil
            disclosedBalanceMinor = nil
            disclosedCurrencyCode = nil
            balanceUpdatedAt = nil
        case .nameOnly:
            disclosedAccountName = accountName
            disclosedBalanceMinor = nil
            disclosedCurrencyCode = nil
            balanceUpdatedAt = nil
        case .nameAndLiveBalance:
            disclosedAccountName = accountName
            disclosedBalanceMinor = balanceMinor
            disclosedCurrencyCode = currencyCode
            balanceUpdatedAt = now
        }
    }
}

public enum SharedAuditActionType: String, Codable, CaseIterable, Identifiable, Sendable {
    case bookCreated
    case accountCreated
    case entryCreated
    case entryEdited
    case entryDeleted
    case permissionChanged
    case memberLifecycle
    case memberClaimed
    case budgetUpdated
    case settlementRecorded
    case poolTransfer
    case poolRefund
    case conflictResolved
    case bookArchived
    case bookUnarchived
    case bookDissolved
    case accountArchived
    case accountUnarchived
    case disclosureChanged

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .bookCreated: return "创建账本"
        case .accountCreated: return "新建账户"
        case .entryCreated: return "新增流水"
        case .entryEdited: return "编辑流水"
        case .entryDeleted: return "删除流水"
        case .permissionChanged: return "权限变更"
        case .memberLifecycle: return "成员变动"
        case .memberClaimed: return "成员认领"
        case .budgetUpdated: return "预算调整"
        case .settlementRecorded: return "清账结清"
        case .poolTransfer: return "转入公费"
        case .poolRefund: return "余款退回"
        case .conflictResolved: return "冲突处理"
        case .bookArchived: return "账本归档"
        case .bookUnarchived: return "取消归档"
        case .bookDissolved: return "解散账本"
        case .accountArchived: return "账户封存"
        case .accountUnarchived: return "账户恢复"
        case .disclosureChanged: return "可见性变更"
        }
    }
}

/// 不可删改的操作审计日志条目（append-only）。
public struct SharedLedgerAuditEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public let actorID: String
    public let actorNameSnapshot: String
    public let action: SharedAuditActionType
    public let summary: String
    public let detail: String?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        actorID: String,
        actorNameSnapshot: String,
        action: SharedAuditActionType,
        summary: String,
        detail: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.actorID = actorID
        self.actorNameSnapshot = actorNameSnapshot
        self.action = action
        self.summary = summary
        self.detail = detail
        self.timestamp = timestamp
    }
}

public struct SharedLedgerBook: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var mode: SharedBookMode
    public var bookKind: LedgerBookKind
    public var baseCurrencyCode: String
    public var symbolName: String
    public var colorHex: String
    /// 预算方式默认随账本类型，v3.0 起允许管理员随时调整周期与金额。
    public var budgetCycle: SharedBudgetCycle
    public var monthlyBudgetMinor: Int64?
    public var budgetWarningThresholdPercent: Int
    public var isArchived: Bool
    public var isDissolved: Bool
    public var isLocalReadOnlySnapshot: Bool
    public var allowCrossMemberEdit: Bool
    public var ownerActorID: String
    /// 账本所有者权益快照（"pro" / "free"），供非 Owner 管理员端做扩容门禁参考。
    public var ownerTierSnapshot: String?
    public var revision: Int64
    public var createdAt: Date
    public var updatedAt: Date

    /// 语义化别名，与 monthlyBudgetMinor 保持同一份存储值兼容旧版 JSON。
    public var budgetAmountMinor: Int64? {
        get { monthlyBudgetMinor }
        set { monthlyBudgetMinor = newValue }
    }

    public init(
        id: UUID = UUID(),
        name: String,
        mode: SharedBookMode = .family,
        bookKind: LedgerBookKind? = nil,
        baseCurrencyCode: String = "CNY",
        symbolName: String = "person.2.fill",
        colorHex: String = "#158073",
        budgetCycle: SharedBudgetCycle? = nil,
        monthlyBudgetMinor: Int64? = nil,
        budgetWarningThresholdPercent: Int = 80,
        isArchived: Bool = false,
        isDissolved: Bool = false,
        isLocalReadOnlySnapshot: Bool = false,
        allowCrossMemberEdit: Bool = false,
        ownerActorID: String,
        ownerTierSnapshot: String? = nil,
        revision: Int64 = 1,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        let resolvedKind = bookKind ?? (mode == .activity ? .groupAA : .familyShared)
        let resolvedMode: SharedBookMode = resolvedKind == .groupAA ? .activity : .family
        self.id = id
        self.name = name
        self.mode = resolvedMode
        self.bookKind = resolvedKind
        self.baseCurrencyCode = baseCurrencyCode
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.budgetCycle = budgetCycle ?? resolvedKind.defaultSharedBudgetCycle
        self.monthlyBudgetMinor = monthlyBudgetMinor
        self.budgetWarningThresholdPercent = min(max(budgetWarningThresholdPercent, 10), 100)
        self.isArchived = isArchived
        self.isDissolved = isDissolved
        self.isLocalReadOnlySnapshot = isLocalReadOnlySnapshot
        self.allowCrossMemberEdit = allowCrossMemberEdit
        self.ownerActorID = ownerActorID
        self.ownerTierSnapshot = ownerTierSnapshot
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, mode, bookKind, baseCurrencyCode, symbolName, colorHex
        case budgetCycle, monthlyBudgetMinor, budgetWarningThresholdPercent
        case isArchived, isDissolved, isLocalReadOnlySnapshot, allowCrossMemberEdit
        case ownerActorID, ownerTierSnapshot, revision, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let mode = try c.decodeIfPresent(SharedBookMode.self, forKey: .mode) ?? .family
        let bookKind = try c.decodeIfPresent(LedgerBookKind.self, forKey: .bookKind)
            ?? (mode == .activity ? .groupAA : .familyShared)
        let baseCurrencyCode = try c.decodeIfPresent(String.self, forKey: .baseCurrencyCode) ?? "CNY"
        let symbolName = try c.decodeIfPresent(String.self, forKey: .symbolName) ?? "person.2.fill"
        let colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#158073"
        let budgetCycle = try c.decodeIfPresent(SharedBudgetCycle.self, forKey: .budgetCycle)
            ?? bookKind.defaultSharedBudgetCycle
        let monthlyBudgetMinor = try c.decodeIfPresent(Int64.self, forKey: .monthlyBudgetMinor)
        let warning = try c.decodeIfPresent(Int.self, forKey: .budgetWarningThresholdPercent) ?? 80
        let isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        let isDissolved = try c.decodeIfPresent(Bool.self, forKey: .isDissolved) ?? false
        let isReadOnly = try c.decodeIfPresent(Bool.self, forKey: .isLocalReadOnlySnapshot) ?? false
        let allowCross = try c.decodeIfPresent(Bool.self, forKey: .allowCrossMemberEdit) ?? false
        let ownerActorID = try c.decode(String.self, forKey: .ownerActorID)
        let ownerTierSnapshot = try c.decodeIfPresent(String.self, forKey: .ownerTierSnapshot)
        let revision = try c.decodeIfPresent(Int64.self, forKey: .revision) ?? 1
        let createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        let updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt

        self.init(
            id: id,
            name: name,
            mode: mode,
            bookKind: bookKind,
            baseCurrencyCode: baseCurrencyCode,
            symbolName: symbolName,
            colorHex: colorHex,
            budgetCycle: budgetCycle,
            monthlyBudgetMinor: monthlyBudgetMinor,
            budgetWarningThresholdPercent: warning,
            isArchived: isArchived,
            isDissolved: isDissolved,
            isLocalReadOnlySnapshot: isReadOnly,
            allowCrossMemberEdit: allowCross,
            ownerActorID: ownerActorID,
            ownerTierSnapshot: ownerTierSnapshot,
            revision: revision,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

public struct SharedLedgerMember: Codable, Identifiable, Equatable, Sendable {
    public var id: String { actorID }
    public let actorID: String
    public var displayNameSnapshot: String
    public var avatarTokenSnapshot: String?
    public var role: SharedBookRole
    public var status: SharedMemberStatus
    public var identityKind: SharedMemberIdentityKind
    public var claimedByActorID: String?
    public var joinedAt: Date
    public var leftAt: Date?

    public var isGuest: Bool {
        identityKind == .guest && claimedByActorID == nil
    }

    public var displayNameWithStatus: String {
        switch status {
        case .active:
            return displayNameSnapshot
        case .left:
            return "\(displayNameSnapshot)（已退出）"
        case .removed:
            return "\(displayNameSnapshot)（已移出）"
        }
    }

    public init(
        actorID: String,
        displayNameSnapshot: String,
        avatarTokenSnapshot: String? = nil,
        role: SharedBookRole,
        status: SharedMemberStatus = .active,
        identityKind: SharedMemberIdentityKind = .registered,
        claimedByActorID: String? = nil,
        joinedAt: Date = Date(),
        leftAt: Date? = nil
    ) {
        self.actorID = actorID
        self.displayNameSnapshot = displayNameSnapshot
        self.avatarTokenSnapshot = avatarTokenSnapshot
        self.role = role
        self.status = status
        self.identityKind = identityKind
        self.claimedByActorID = claimedByActorID
        self.joinedAt = joinedAt
        self.leftAt = leftAt
    }

    private enum CodingKeys: String, CodingKey {
        case actorID, displayNameSnapshot, avatarTokenSnapshot, role, status
        case identityKind, claimedByActorID, joinedAt, leftAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        actorID = try c.decode(String.self, forKey: .actorID)
        displayNameSnapshot = try c.decode(String.self, forKey: .displayNameSnapshot)
        avatarTokenSnapshot = try c.decodeIfPresent(String.self, forKey: .avatarTokenSnapshot)
        role = try c.decode(SharedBookRole.self, forKey: .role)
        status = try c.decodeIfPresent(SharedMemberStatus.self, forKey: .status) ?? .active
        identityKind = try c.decodeIfPresent(SharedMemberIdentityKind.self, forKey: .identityKind) ?? .registered
        claimedByActorID = try c.decodeIfPresent(String.self, forKey: .claimedByActorID)
        joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt) ?? Date()
        leftAt = try c.decodeIfPresent(Date.self, forKey: .leftAt)
    }
}

/// 共享账本专属账户（家庭共用账户或 AA 公费池），严格单归属对应共享账本。
/// v3.0 底层统一原语：以 defaultMemberPermission + memberPermissions 收敛权限判定。
public struct SharedPoolAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public var name: String
    public var currencyCode: String
    public var openingBalanceMinor: Int64
    public var isArchived: Bool
    /// 归档时若设为 false，取消归档后不自动改回，需手动恢复。
    public var includesInAssets: Bool
    /// true 表示 AA 公费池；false 表示家庭共用账户。
    public var isPublicPool: Bool
    /// 成员未在 memberPermissions 中单独覆盖时的默认权限（v3.0 默认 .record：全员可见可记改删本人）。
    public var defaultMemberPermission: SharedAccountPermission
    /// 按成员覆盖的显式权限映射。
    public var memberPermissions: [String: SharedAccountPermission]
    public var poolPolicy: SharedPoolAccessPolicy
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        name: String,
        currencyCode: String = "CNY",
        openingBalanceMinor: Int64 = 0,
        isArchived: Bool = false,
        includesInAssets: Bool = true,
        isPublicPool: Bool = true,
        defaultMemberPermission: SharedAccountPermission? = nil,
        memberPermissions: [String: SharedAccountPermission] = [:],
        poolPolicy: SharedPoolAccessPolicy = .membersRecordOwn,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.name = name
        self.currencyCode = currencyCode
        self.openingBalanceMinor = openingBalanceMinor
        self.isArchived = isArchived
        self.includesInAssets = includesInAssets
        self.isPublicPool = isPublicPool
        if let explicitDefault = defaultMemberPermission {
            self.defaultMemberPermission = explicitDefault
        } else {
            switch poolPolicy {
            case .adminOnly, .designatedManagers:
                self.defaultMemberPermission = .view
            case .membersRecordOwn:
                self.defaultMemberPermission = .record
            }
        }
        self.memberPermissions = memberPermissions
        self.poolPolicy = poolPolicy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, bookID, name, currencyCode, openingBalanceMinor
        case isArchived, includesInAssets, isPublicPool
        case defaultMemberPermission, memberPermissions, poolPolicy, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        bookID = try c.decode(UUID.self, forKey: .bookID)
        name = try c.decode(String.self, forKey: .name)
        currencyCode = try c.decodeIfPresent(String.self, forKey: .currencyCode) ?? "CNY"
        openingBalanceMinor = try c.decodeIfPresent(Int64.self, forKey: .openingBalanceMinor) ?? 0
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        includesInAssets = try c.decodeIfPresent(Bool.self, forKey: .includesInAssets) ?? true
        isPublicPool = try c.decodeIfPresent(Bool.self, forKey: .isPublicPool) ?? true
        let decodedPolicy = try c.decodeIfPresent(SharedPoolAccessPolicy.self, forKey: .poolPolicy) ?? .membersRecordOwn
        poolPolicy = decodedPolicy
        memberPermissions = try c.decodeIfPresent([String: SharedAccountPermission].self, forKey: .memberPermissions) ?? [:]
        if let explicitDefault = try c.decodeIfPresent(SharedAccountPermission.self, forKey: .defaultMemberPermission) {
            defaultMemberPermission = explicitDefault
        } else {
            switch decodedPolicy {
            case .adminOnly, .designatedManagers:
                defaultMemberPermission = .view
            case .membersRecordOwn:
                defaultMemberPermission = .record
            }
        }
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }
}

public enum SharedEntryKind: String, Codable, CaseIterable, Sendable {
    case expense
    case income
    case poolTransfer   // 个人私卡 -> 家庭账户/公费池 注资（不计支出与预算）
    case poolRefund     // 公费池余款退回成员（不计支出/收入与预算）
    case settlement     // AA 清账结算转账（不计支出/收入与预算）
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

    // 审计与作者所有权
    public let createdByActorID: String
    public var lastModifiedByActorID: String
    public var revision: Int64
    public var fieldModifiedAt: [String: Date]
    public var isDeleted: Bool

    // 付款人与显式共用资金池（零个人私有 accountID）
    public var payerActorID: String?
    public var sharedPoolID: UUID?
    public var settlementFromActorID: String?
    public var settlementToActorID: String?
    /// 引用 SharedPersonalAccountDisclosure.id（仅 AA 记账人主动公开名称/实时余额时存在）
    public var disclosureID: UUID?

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
        disclosureID: UUID? = nil,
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
        self.disclosureID = disclosureID
        self.splitMode = splitMode
        self.splitAllocations = splitAllocations
        let timestamp = createdAt ?? date
        self.createdAt = timestamp
        self.updatedAt = updatedAt ?? timestamp
    }

    /// 脱敏付款来源文案：默认仅显示「由 XX 付款」或共享账户名；AA 公开时按记账人授权级别渲染只读名/余额。
    public func payerDisplayLabel(
        members: [SharedLedgerMember],
        pools: [SharedPoolAccount],
        disclosures: [SharedPersonalAccountDisclosure] = []
    ) -> String {
        if kind == .poolTransfer {
            let actorName = payerActorID
                .flatMap { id in members.first(where: { $0.actorID == id })?.displayNameWithStatus }
                ?? "成员"
            let poolName = sharedPoolID
                .flatMap { id in pools.first(where: { $0.id == id })?.name }
                ?? "共享账户"
            return "\(actorName) 转入「\(poolName)」"
        }
        if kind == .poolRefund {
            let toName = settlementToActorID
                .flatMap { id in members.first(where: { $0.actorID == id })?.displayNameWithStatus }
                ?? "成员"
            let poolName = sharedPoolID
                .flatMap { id in pools.first(where: { $0.id == id })?.name }
                ?? "公费池"
            return "「\(poolName)」退还 \(toName)"
        }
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
            // v3.0 决定 3A：个人私账永远彻底脱敏，绝不向外披露账户名或实时余额。
            return "由 \(member.displayNameWithStatus) 付款"
        }
        return "未知付款人"
    }
}

/// 仅本机私有存储：绝不上云、绝不对其他成员可见。
/// v3.0 升级为外置状态化镜像中介表，零侵入 ledger.json Schema v45。
public struct LocalSharedAccountLink: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID { sharedEntryID }
    public let sharedBookID: UUID
    public let sharedEntryID: UUID
    public let personalAccountID: UUID
    public var personalBookID: UUID?
    public var personalRecordID: UUID?
    public var syncedAmountMinor: Int64?
    public var syncedKind: SharedEntryKind?
    public var isDetached: Bool
    public let updatedAt: Date

    public init(
        sharedBookID: UUID,
        sharedEntryID: UUID,
        personalAccountID: UUID,
        personalBookID: UUID? = nil,
        personalRecordID: UUID? = nil,
        syncedAmountMinor: Int64? = nil,
        syncedKind: SharedEntryKind? = nil,
        isDetached: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.sharedBookID = sharedBookID
        self.sharedEntryID = sharedEntryID
        self.personalAccountID = personalAccountID
        self.personalBookID = personalBookID
        self.personalRecordID = personalRecordID
        self.syncedAmountMinor = syncedAmountMinor
        self.syncedKind = syncedKind
        self.isDetached = isDetached
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case sharedBookID, sharedEntryID, personalAccountID
        case personalBookID, personalRecordID, syncedAmountMinor, syncedKind, isDetached, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sharedBookID = try c.decode(UUID.self, forKey: .sharedBookID)
        sharedEntryID = try c.decode(UUID.self, forKey: .sharedEntryID)
        personalAccountID = try c.decode(UUID.self, forKey: .personalAccountID)
        personalBookID = try c.decodeIfPresent(UUID.self, forKey: .personalBookID)
        personalRecordID = try c.decodeIfPresent(UUID.self, forKey: .personalRecordID)
        syncedAmountMinor = try c.decodeIfPresent(Int64.self, forKey: .syncedAmountMinor)
        syncedKind = try c.decodeIfPresent(SharedEntryKind.self, forKey: .syncedKind)
        isDetached = try c.decodeIfPresent(Bool.self, forKey: .isDetached) ?? false
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

/// 他人执行公费池退余款时，接收方设备本机生成的待认领回执，绝不跨设备静默篡改他人私账。
public struct SharedPendingRefundClaim: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bookID: UUID
    public let refundEntryID: UUID
    public let poolName: String
    public let recipientActorID: String
    public let amountMinor: Int64
    public let currencyCode: String
    public let createdAt: Date
    public var isClaimed: Bool
    public var claimedPersonalAccountID: UUID?
    public var claimedPersonalRecordID: UUID?

    public init(
        id: UUID = UUID(),
        bookID: UUID,
        refundEntryID: UUID,
        poolName: String,
        recipientActorID: String,
        amountMinor: Int64,
        currencyCode: String = "CNY",
        createdAt: Date = Date(),
        isClaimed: Bool = false,
        claimedPersonalAccountID: UUID? = nil,
        claimedPersonalRecordID: UUID? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.refundEntryID = refundEntryID
        self.poolName = poolName
        self.recipientActorID = recipientActorID
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.createdAt = createdAt
        self.isClaimed = isClaimed
        self.claimedPersonalAccountID = claimedPersonalAccountID
        self.claimedPersonalRecordID = claimedPersonalRecordID
    }
}

public struct SharedLedgerBookState: Codable, Equatable, Sendable {
    public var book: SharedLedgerBook
    public var members: [SharedLedgerMember]
    public var pools: [SharedPoolAccount]
    public var entries: [SharedLedgerEntry]
    public var personalDisclosures: [SharedPersonalAccountDisclosure]
    public var auditLog: [SharedLedgerAuditEvent]

    public init(
        book: SharedLedgerBook,
        members: [SharedLedgerMember] = [],
        pools: [SharedPoolAccount] = [],
        entries: [SharedLedgerEntry] = [],
        personalDisclosures: [SharedPersonalAccountDisclosure] = [],
        auditLog: [SharedLedgerAuditEvent] = []
    ) {
        self.book = book
        self.members = members
        self.pools = pools
        self.entries = entries
        self.personalDisclosures = personalDisclosures
        self.auditLog = auditLog
    }

    private enum CodingKeys: String, CodingKey {
        case book, members, pools, entries, personalDisclosures, auditLog
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        book = try c.decode(SharedLedgerBook.self, forKey: .book)
        members = try c.decodeIfPresent([SharedLedgerMember].self, forKey: .members) ?? []
        pools = try c.decodeIfPresent([SharedPoolAccount].self, forKey: .pools) ?? []
        entries = try c.decodeIfPresent([SharedLedgerEntry].self, forKey: .entries) ?? []
        personalDisclosures = try c.decodeIfPresent([SharedPersonalAccountDisclosure].self, forKey: .personalDisclosures) ?? []
        auditLog = try c.decodeIfPresent([SharedLedgerAuditEvent].self, forKey: .auditLog) ?? []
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
    public let auditLog: [SharedLedgerAuditEvent]
    public let nextCursor: String?

    public init(
        book: SharedLedgerBook? = nil,
        members: [SharedLedgerMember] = [],
        pools: [SharedPoolAccount] = [],
        entries: [SharedLedgerEntry] = [],
        auditLog: [SharedLedgerAuditEvent] = [],
        nextCursor: String? = nil
    ) {
        self.book = book
        self.members = members
        self.pools = pools
        self.entries = entries
        self.auditLog = auditLog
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

/// 传输无关同步协议：S1/S3 使用本地模拟，S2 接入 CloudKit CKShare。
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
