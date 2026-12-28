import ApolloCostCore
import Combine
import Foundation

enum SharedInviteResult: Equatable {
    case allowed
    case permissionDenied(String)
    case locked(feature: LedgerProFeature, freeLimit: Int?, contextHint: String? = nil)
    case comingSoon
}

@MainActor
final class SharedLedgerCoordinator: ObservableObject {
    @Published var books: [SharedLedgerBook] = []
    @Published var activeSharedBookID: UUID?
    @Published var activeState: SharedLedgerBookState?
    @Published var activeConflicts: [SharedEntryConflict] = []
    @Published var localLinks: [LocalSharedAccountLink] = []
    @Published var pendingRefundClaims: [SharedPendingRefundClaim] = []
    @Published var consumedLifetimeGroupAAIDs: Set<UUID> = []
    @Published private(set) var cachedSharedPools: [(book: SharedLedgerBook, pool: SharedPoolAccount, balanceMinor: Int64)] = []
    @Published private(set) var cachedMemberCounts: [UUID: Int] = [:]
    @Published var currentActorID: String = "local-actor"
    @Published var lastError: String?
    @Published var budgetToastMessage: String?
    @Published var invitationCodes: [UUID: String] = [:]

    private let store: SharedLedgerLocalStore
    private let isReadOnlyProvider: () -> Bool
    private let personalStoreProvider: () -> LedgerStore?

    private enum DemoID {
        static let familyBook = UUID(uuidString: "A1111111-1111-4111-8111-111111111111")!
        static let familySavingsPool = UUID(uuidString: "A1111111-1111-4111-8111-111111111112")!
        static let familyGroceryPool = UUID(uuidString: "A1111111-1111-4111-8111-111111111116")!
        static let familyEntry1 = UUID(uuidString: "A1111111-1111-4111-8111-111111111113")!
        static let familyEntry2 = UUID(uuidString: "A1111111-1111-4111-8111-111111111114")!
        static let familyEntry3 = UUID(uuidString: "A1111111-1111-4111-8111-111111111115")!
        static let familyEntry4 = UUID(uuidString: "A1111111-1111-4111-8111-111111111117")!

        static let activityBook = UUID(uuidString: "B2222222-2222-4222-8222-222222222221")!
        static let activityPool = UUID(uuidString: "B2222222-2222-4222-8222-222222222229")!
        static let activityEntry1 = UUID(uuidString: "B2222222-2222-4222-8222-222222222222")!
        static let activityEntry2 = UUID(uuidString: "B2222222-2222-4222-8222-222222222223")!
        static let activityEntry3 = UUID(uuidString: "B2222222-2222-4222-8222-222222222224")!
        static let activityEntry4 = UUID(uuidString: "B2222222-2222-4222-8222-222222222225")!
        static let activityEntry5 = UUID(uuidString: "B2222222-2222-4222-8222-222222222226")!

        static let allDemoBookIDs: Set<UUID> = [familyBook, activityBook]
    }

    init(
        ledgerDirectory: URL,
        isReadOnlyProvider: @escaping () -> Bool = { false },
        personalStoreProvider: @escaping () -> LedgerStore? = { nil }
    ) {
        self.store = SharedLedgerLocalStore(baseDirectory: ledgerDirectory)
        self.isReadOnlyProvider = isReadOnlyProvider
        self.personalStoreProvider = personalStoreProvider
        reloadFromDisk()
    }

    var isReadOnlyMode: Bool {
        isReadOnlyProvider()
    }

    var currentMember: SharedLedgerMember? {
        activeState?.members.first { $0.actorID == currentActorID }
    }

    var activeBooks: [SharedLedgerBook] {
        books.filter { !$0.isArchived }
    }

    var archivedBooks: [SharedLedgerBook] {
        books.filter { $0.isArchived }
    }

    var guestMembers: [SharedLedgerMember] {
        (activeState?.members ?? []).filter { $0.status == .active && $0.isGuest }
    }

    var activePendingRefundClaimsForCurrentActor: [SharedPendingRefundClaim] {
        pendingRefundClaims.filter { !$0.isClaimed && $0.recipientActorID == currentActorID }
    }

    var canCreateEntry: Bool {
        guard !isReadOnlyMode, let state = activeState, let member = currentMember else { return false }
        return SharedLedgerPermissionEvaluator.canCreateEntry(
            actorID: currentActorID,
            member: member,
            book: state.book
        )
    }

    /// 4B 有效核销额度：已永久核销的 AA 账本数（不含演示本与已退还草稿）。
    var consumedLifetimeGroupAACount: Int {
        consumedLifetimeGroupAAIDs.subtracting(DemoID.allDemoBookIDs).count
    }

    var unqualifiedActiveGroupAACount: Int {
        books.filter {
            $0.ownerActorID == currentActorID
                && $0.bookKind == .groupAA
                && !$0.isArchived
                && !DemoID.allDemoBookIDs.contains($0.id)
                && !consumedLifetimeGroupAAIDs.contains($0.id)
        }.count
    }

    /// 兼容旧引用
    var ownedLifetimeGroupAACount: Int {
        consumedLifetimeGroupAACount + unqualifiedActiveGroupAACount
    }

    var ownedActiveBookCount: Int {
        ownedLifetimeGroupAACount
    }

    /// 供 AssetsView 读取缓存结果（零渲染期磁盘 I/O、已过滤权限与 includesInAssets）。
    var allSharedPoolsWithBalances: [(book: SharedLedgerBook, pool: SharedPoolAccount, balanceMinor: Int64)] {
        cachedSharedPools
    }

    func memberCount(for bookID: UUID) -> Int {
        cachedMemberCounts[bookID] ?? 0
    }

    func isQualifiedBook(_ bookID: UUID) -> Bool {
        consumedLifetimeGroupAAIDs.contains(bookID)
    }

    func canDeleteDraftBook(_ book: SharedLedgerBook) -> Bool {
        guard !isReadOnlyMode,
              book.ownerActorID == currentActorID,
              book.bookKind == .groupAA,
              !book.isArchived,
              !DemoID.allDemoBookIDs.contains(book.id) else {
            return false
        }
        return !consumedLifetimeGroupAAIDs.contains(book.id)
    }

    func canArchiveOrUnarchiveBook(_ book: SharedLedgerBook) -> Bool {
        !isReadOnlyMode && !book.isDissolved && book.ownerActorID == currentActorID
    }

    private func effectiveOwnerEntitlement(
        for book: SharedLedgerBook,
        currentEntitlement: LedgerEntitlementState
    ) -> LedgerEntitlementState {
        if book.ownerActorID == currentActorID { return currentEntitlement }
        if book.ownerTierSnapshot == "pro" {
            return .subscribedPro(expiresAt: .distantFuture, source: .appStore, isInPlatformGrace: false)
        }
        return .free
    }

    private func isExcessGroupAABook(_ book: SharedLedgerBook, config: LedgerMonetizationConfig) -> Bool {
        guard book.bookKind == .groupAA, !DemoID.allDemoBookIDs.contains(book.id) else { return false }
        let freeLimit = config.validated().sharedLedgerQuota.freeCreatedSharedBooksLimit
        let ownedActive = books
            .filter {
                $0.ownerActorID == book.ownerActorID
                    && $0.bookKind == .groupAA
                    && !$0.isArchived
                    && !DemoID.allDemoBookIDs.contains($0.id)
            }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
        guard let idx = ownedActive.firstIndex(where: { $0.id == book.id }) else {
            return ownedActive.count >= freeLimit
        }
        return idx >= freeLimit
    }

    private func isUnarchiveExcessBook(_ book: SharedLedgerBook, config: LedgerMonetizationConfig) -> Bool {
        if book.bookKind == .familyShared { return true }
        guard book.bookKind == .groupAA, !DemoID.allDemoBookIDs.contains(book.id) else { return false }
        let freeLimit = config.validated().sharedLedgerQuota.freeCreatedSharedBooksLimit
        let activeOwnedCount = books.filter {
            $0.ownerActorID == book.ownerActorID
                && $0.bookKind == .groupAA
                && !$0.isArchived
                && $0.id != book.id
                && !DemoID.allDemoBookIDs.contains($0.id)
        }.count
        return activeOwnedCount >= freeLimit
    }

    func canEdit(entry: SharedLedgerEntry) -> Bool {
        guard !isReadOnlyMode, let state = activeState, let member = currentMember else { return false }
        return SharedLedgerPermissionEvaluator.canEditEntry(
            actorID: currentActorID,
            member: member,
            entry: entry,
            book: state.book,
            pools: state.pools,
            members: state.members
        )
    }

    func canDelete(entry: SharedLedgerEntry) -> Bool {
        guard !isReadOnlyMode, let state = activeState, let member = currentMember else { return false }
        return SharedLedgerPermissionEvaluator.canDeleteEntry(
            actorID: currentActorID,
            member: member,
            entry: entry,
            book: state.book,
            pools: state.pools,
            members: state.members
        )
    }

    func canView(entry: SharedLedgerEntry) -> Bool {
        guard let state = activeState, let member = currentMember else { return false }
        return SharedLedgerPermissionEvaluator.canViewEntry(
            actorID: currentActorID,
            member: member,
            entry: entry,
            book: state.book,
            pools: state.pools
        )
    }

    func visiblePools(in state: SharedLedgerBookState) -> [SharedPoolAccount] {
        guard let member = state.members.first(where: { $0.actorID == currentActorID }) else { return [] }
        return state.pools.filter {
            !$0.isArchived && SharedLedgerPermissionEvaluator.canViewAccount(
                actorID: currentActorID,
                member: member,
                account: $0,
                book: state.book
            )
        }
    }

    func recordablePools(in state: SharedLedgerBookState) -> [SharedPoolAccount] {
        guard !isReadOnlyMode, let member = state.members.first(where: { $0.actorID == currentActorID }) else { return [] }
        return state.pools.filter {
            !$0.isArchived && SharedLedgerPermissionEvaluator.canRecordInAccount(
                actorID: currentActorID,
                member: member,
                account: $0,
                book: state.book
            )
        }
    }

    /// 归档 AA 账本前检查未结清余额、公费池余款以及公费池透支。
    func preArchiveWarning(for bookID: UUID) -> String? {
        guard let state = try? store.loadBookState(bookID: bookID), state.book.bookKind == .groupAA else {
            return nil
        }
        let currency = state.book.baseCurrencyCode
        let poolCheck = SharedLedgerSettlementEngine.preSettlementPoolCheck(in: state)
        let unsettled = SharedLedgerSettlementEngine.simplifyDebts(
            balances: SharedLedgerSettlementEngine.memberBalances(in: state)
        )
        var parts: [String] = []
        if poolCheck.totalPositiveMinor > 0 {
            parts.append("公费池尚余 \(SharedLedgerCurrency.display(poolCheck.totalPositiveMinor, code: currency))")
        }
        if poolCheck.totalDeficitMinor > 0 {
            parts.append("公费池已透支 \(SharedLedgerCurrency.display(poolCheck.totalDeficitMinor, code: currency))")
        }
        if !unsettled.isEmpty {
            parts.append("仍有 \(unsettled.count) 笔待结清往来")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "，")
    }

    func loadDemoSharedLedgers() {
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，请切回主账本后再载入演示数据。"
            return
        }
        lastError = nil
        budgetToastMessage = nil
        do {
            try persistDemoFamilyBook()
            try persistDemoActivityBook()
            currentActorID = "alice"
            try persistIndex()
            try store.saveInvitations(invitationCodes)
            reloadFromDisk()
            selectSharedBook(DemoID.familyBook)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func selectSharedBook(_ bookID: UUID) {
        lastError = nil
        budgetToastMessage = nil
        do {
            guard let state = try store.loadBookState(bookID: bookID) else {
                lastError = "未找到该共享账本。"
                return
            }
            activeSharedBookID = bookID
            activeState = state
            activeConflicts = try store.loadConflicts(bookID: bookID)
            localLinks = try store.loadLocalAccountLinks()
            pendingRefundClaims = try store.loadPendingRefundClaims()
            reconcilePersonalMirrors(for: state)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func returnToPersonalLedger() {
        activeSharedBookID = nil
        activeState = nil
        activeConflicts = []
        budgetToastMessage = nil
    }

    func switchCurrentActor(to actorID: String) {
        currentActorID = actorID
        do {
            try persistIndex()
        } catch {
            lastError = error.localizedDescription
        }
        if let bookID = activeSharedBookID {
            selectSharedBook(bookID)
        }
        rebuildDerivedCaches()
    }

    @discardableResult
    func createSharedBook(
        name: String,
        kind: LedgerBookKind,
        currencyCode: String = "CNY",
        budgetCycle: SharedBudgetCycle,
        budgetAmountMinor: Int64?,
        warningThresholdPercent: Int = 80,
        entitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig
    ) -> LedgerFeatureAccessResult {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持新建共享账本。"
            return .allowed
        }
        let access = LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(
            kind: kind,
            existingLifetimeGroupAACount: ownedLifetimeGroupAACount,
            entitlement: entitlement,
            config: config
        )
        guard access == .allowed else { return access }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "请填写账本名称。"
            return access
        }
        if let budgetAmountMinor, budgetAmountMinor <= 0 {
            lastError = "预算金额须大于 0，或留空暂不设置。"
            return access
        }

        let safeCurrency = SharedLedgerCurrency.codes.contains(currencyCode) ? currencyCode : "CNY"
        let now = Date()
        let book = SharedLedgerBook(
            name: trimmed,
            mode: kind.defaultMode,
            bookKind: kind,
            baseCurrencyCode: safeCurrency,
            symbolName: kind == .groupAA ? "airplane" : "person.2.fill",
            budgetCycle: budgetCycle,
            monthlyBudgetMinor: budgetAmountMinor,
            budgetWarningThresholdPercent: warningThresholdPercent,
            ownerActorID: currentActorID,
            ownerTierSnapshot: entitlement.isPro ? "pro" : "free",
            createdAt: now,
            updatedAt: now
        )
        let ownerName = displayName(for: currentActorID)
        let owner = SharedLedgerMember(
            actorID: currentActorID,
            displayNameSnapshot: ownerName,
            role: .owner,
            identityKind: .registered,
            joinedAt: now
        )
        var state = SharedLedgerBookState(book: book, members: [owner])
        appendAudit(
            to: &state,
            action: .bookCreated,
            summary: "创建\(kind.chineseTitle)「\(trimmed)」",
            detail: budgetAmountMinor.map {
                "\(budgetCycle.chineseTitle) \(SharedLedgerCurrency.display($0, code: safeCurrency))"
            } ?? "暂未设置预算",
            now: now
        )
        do {
            try store.saveBookState(state)
            invitationCodes[book.id] = makeInvitationCode(for: book.id)
            try store.saveInvitations(invitationCodes)
            reloadFromDisk()
            selectSharedBook(book.id)
        } catch {
            lastError = error.localizedDescription
        }
        return access
    }

    /// 4B：删除尚未触发有效核销的 AA 草稿账本并退还免费额度。
    @discardableResult
    func deleteUnqualifiedDraftBook(bookID: UUID) -> String? {
        guard !isReadOnlyMode else { return "只读恢复副本下不能删除账本。" }
        guard let book = books.first(where: { $0.id == bookID }), canDeleteDraftBook(book) else {
            return "该账本已开始多人协作或已归档，仅支持封存归档。"
        }
        do {
            try store.deleteBookDirectory(bookID: bookID)
            invitationCodes.removeValue(forKey: bookID)
            try store.saveInvitations(invitationCodes)
            if activeSharedBookID == bookID {
                returnToPersonalLedger()
            }
            reloadFromDisk()
            return nil
        } catch {
            lastError = error.localizedDescription
            return error.localizedDescription
        }
    }

    @discardableResult
    func joinSharedBook(
        invitationCode: String,
        displayName: String,
        claimGuestActorID: String? = nil
    ) -> String? {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持加入共享账本。"
            return lastError
        }
        guard LedgerEntitlementEvaluator.evaluateSharedLedgerJoin() == .allowed else {
            lastError = "当前无法加入共享账本。"
            return lastError
        }
        let code = invitationCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else {
            lastError = "请输入邀请码。"
            return lastError
        }
        guard !name.isEmpty else {
            lastError = "请填写你在账本中的称呼。"
            return lastError
        }
        guard let bookID = invitationCodes.first(where: { $0.value.uppercased() == code })?.key
                ?? books.first(where: { makeInvitationCode(for: $0.id) == code })?.id else {
            lastError = "邀请码无效或账本尚未载入本机。"
            return lastError
        }
        do {
            guard var state = try store.loadBookState(bookID: bookID) else {
                lastError = "未找到对应共享账本。"
                return lastError
            }
            guard !state.book.isArchived, !state.book.isDissolved, !state.book.isLocalReadOnlySnapshot else {
                lastError = "该账本已封存归档，无法加入新成员。"
                return lastError
            }
            if let existing = state.members.first(where: { $0.actorID == currentActorID }) {
                if existing.status == .active {
                    selectSharedBook(bookID)
                    return nil
                }
                lastError = "你曾退出或被移出该账本，请联系管理员重新邀请恢复。"
                return lastError
            }
            let now = Date()
            if let guestID = claimGuestActorID {
                switch SharedLedgerMemberLifecycle.claimGuestMember(
                    guestActorID: guestID,
                    newActorID: currentActorID,
                    newDisplayName: name,
                    in: state,
                    now: now
                ) {
                case .success(var claimed):
                    let guestName = state.members.first { $0.actorID == guestID }?.displayNameSnapshot ?? "离线成员"
                    appendAudit(
                        to: &claimed,
                        action: .memberClaimed,
                        summary: "\(name) 认领了离线成员「\(guestName)」",
                        detail: "历史付款与分摊已无缝迁移",
                        actorNameOverride: name,
                        now: now
                    )
                    state = claimed
                case .failure(let error):
                    lastError = error.localizedDescription
                    return lastError
                }
            } else {
                state.members.append(
                    SharedLedgerMember(
                        actorID: currentActorID,
                        displayNameSnapshot: name,
                        role: .member,
                        identityKind: .registered,
                        joinedAt: now
                    )
                )
                appendAudit(
                    to: &state,
                    action: .memberLifecycle,
                    summary: "\(name) 通过邀请码加入账本",
                    actorNameOverride: name,
                    now: now
                )
                state.book.revision += 1
                state.book.updatedAt = now
            }
            try store.saveBookState(state)
            try evaluateAndPersistQuotaConsumption(state)
            invitationCodes[bookID] = invitationCodes[bookID] ?? makeInvitationCode(for: bookID)
            try store.saveInvitations(invitationCodes)
            reloadFromDisk()
            selectSharedBook(bookID)
            return nil
        } catch {
            lastError = error.localizedDescription
            return lastError
        }
    }

    @discardableResult
    func saveEntry(
        kind: SharedEntryKind,
        amountMinor: Int64,
        date: Date,
        categoryID: UUID?,
        categoryName: String,
        note: String,
        payerActorID: String?,
        sharedPoolID: UUID?,
        personalAccountID: UUID?,
        splitMode: SharedSplitMode?,
        existingID: UUID? = nil
    ) -> String? {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持修改共享流水。"
            return lastError
        }
        guard var state = activeState else {
            lastError = "请先打开共享账本。"
            return lastError
        }
        guard let member = currentMember else {
            lastError = "当前身份不在该共享账本中。"
            return lastError
        }
        guard amountMinor > 0 else {
            lastError = "金额须大于 0。"
            return lastError
        }
        guard kind != .settlement && kind != .poolRefund else {
            lastError = "结清与余款退回记录不支持直接编辑，如需调整请撤销后重记。"
            return lastError
        }

        // 若指定了共享账户/公费池，强校验其存在且当前成员有记账权限
        if let poolID = sharedPoolID {
            guard let pool = state.pools.first(where: { $0.id == poolID }) else {
                lastError = "所选共享账户不存在或已失效。"
                return lastError
            }
            guard SharedLedgerPermissionEvaluator.canRecordInAccount(
                actorID: currentActorID,
                member: member,
                account: pool,
                book: state.book
            ) else {
                lastError = "你在「\(pool.name)」无记账权限。"
                return lastError
            }
        }

        // 1C：实名成员坚持「支付人 = 记账人」；仅离线 Guest 成员允许代记（且不绑定私账）。
        let resolvedPayerActorID: String?
        let isProxyForGuest: Bool
        if sharedPoolID != nil && kind != .poolTransfer {
            resolvedPayerActorID = nil
            isProxyForGuest = false
        } else if let requested = payerActorID,
                  let target = state.members.first(where: { $0.actorID == requested }),
                  target.isGuest {
            resolvedPayerActorID = requested
            isProxyForGuest = true
        } else {
            resolvedPayerActorID = currentActorID
            isProxyForGuest = false
        }

        let effectivePersonalAccountID: UUID? = isProxyForGuest ? nil : personalAccountID

        let prevBudget = SharedLedgerSettlementEngine.evaluateBudget(in: state, asOf: date)

        var allocations: [SharedSplitAllocation] = []
        if (kind == .expense || (kind == .income && sharedPoolID != nil && state.book.bookKind == .groupAA)),
           let splitMode {
            let activeIDs = state.members.filter { $0.status == .active && $0.role != .viewer }.map(\.actorID)
            switch SharedLedgerSplitEngine.allocate(totalMinor: amountMinor, mode: splitMode, activeMemberIDs: activeIDs) {
            case .success(let items):
                allocations = items
            case .failure(let error):
                lastError = error.localizedMessage(currencyCode: state.book.baseCurrencyCode)
                return lastError
            }
        }

        let currency = state.book.baseCurrencyCode
        let now = Date()
        let savedEntryID: UUID

        if let existingID, let index = state.entries.firstIndex(where: { $0.id == existingID }) {
            let original = state.entries[index]
            guard original.kind != .settlement && original.kind != .poolRefund else {
                lastError = "结清与余款退回记录不支持直接编辑，如需调整请撤销后重记。"
                return lastError
            }
            guard SharedLedgerPermissionEvaluator.canEditEntry(
                actorID: currentActorID,
                member: member,
                entry: original,
                book: state.book,
                pools: state.pools,
                members: state.members
            ) else {
                lastError = "无权修改这笔流水。"
                return lastError
            }
            var updated = original
            updated.kind = kind
            updated.amountMinor = amountMinor
            updated.currencyCode = currency
            updated.baseAmountMinor = amountMinor
            updated.date = date
            updated.categoryID = categoryID
            updated.categoryName = categoryName
            updated.note = note
            updated.payerActorID = resolvedPayerActorID
            updated.sharedPoolID = sharedPoolID
            // 3A：永远清空 disclosureID，根除粘滞泄露。
            updated.disclosureID = nil
            updated.splitMode = splitMode
            updated.splitAllocations = allocations
            updated.lastModifiedByActorID = currentActorID
            updated.revision += 1
            updated.updatedAt = now
            updated.fieldModifiedAt["amountMinor"] = now
            updated.fieldModifiedAt["note"] = now
            updated.fieldModifiedAt["categoryName"] = now
            state.entries[index] = updated
            savedEntryID = existingID

            let diff = "\(SharedLedgerCurrency.display(original.amountMinor, code: currency)) → \(SharedLedgerCurrency.display(amountMinor, code: currency)) · \(note.isEmpty ? categoryName : note)"
            appendAudit(to: &state, action: .entryEdited, summary: "修改「\(original.note.isEmpty ? original.categoryName : original.note)」", detail: diff, now: now)
        } else {
            guard SharedLedgerPermissionEvaluator.canCreateEntry(
                actorID: currentActorID,
                member: member,
                book: state.book
            ) else {
                lastError = "当前角色不能新增流水。"
                return lastError
            }
            let entry = SharedLedgerEntry(
                bookID: state.book.id,
                kind: kind,
                amountMinor: amountMinor,
                currencyCode: currency,
                baseAmountMinor: amountMinor,
                date: date,
                categoryID: categoryID,
                categoryName: categoryName,
                note: note,
                createdByActorID: currentActorID,
                fieldModifiedAt: ["amountMinor": now, "note": now, "categoryName": now],
                payerActorID: resolvedPayerActorID,
                sharedPoolID: sharedPoolID,
                disclosureID: nil,
                splitMode: splitMode,
                splitAllocations: allocations,
                createdAt: now,
                updatedAt: now
            )
            state.entries.append(entry)
            savedEntryID = entry.id

            let auditAction: SharedAuditActionType = kind == .poolTransfer ? .poolTransfer : .entryCreated
            let title = note.isEmpty ? categoryName : note
            let amtText = SharedLedgerCurrency.display(amountMinor, code: currency)
            appendAudit(
                to: &state,
                action: auditAction,
                summary: kind == .poolTransfer ? "转入共享账户 \(amtText)" : "新增「\(title)」\(amtText)",
                detail: isProxyForGuest ? "\(categoryName) · 代离线成员记账" : categoryName,
                now: now
            )
        }

        state.book.revision += 1
        state.book.updatedAt = now
        let result = persistActiveState(state)
        guard result == nil else { return result }

        // 先落盘 state.json 成功后，再执行个人主账本镜像同步与中介表维护（修复 P2-03）
        syncPersonalMirror(
            book: state.book,
            entryID: savedEntryID,
            kind: kind,
            amountMinor: amountMinor,
            date: date,
            note: note.isEmpty ? categoryName : note,
            personalAccountID: effectivePersonalAccountID
        )

        // 跨预算预警线非阻塞轻提示
        if kind == .expense,
           let afterBudget = SharedLedgerSettlementEngine.evaluateBudget(in: state, asOf: date) {
            let prevLevel = prevBudget?.alertLevel ?? .healthy
            if afterBudget.alertLevel == .exceeded && prevLevel != .exceeded {
                budgetToastMessage = "\(afterBudget.cycle.chineseTitle)已超支 \(SharedLedgerCurrency.display(abs(afterBudget.remainingMinor), code: currency))"
            } else if afterBudget.alertLevel == .warning && prevLevel == .healthy {
                budgetToastMessage = "\(afterBudget.cycle.chineseTitle)已用 \(afterBudget.percentUsed)%，接近预算上限"
            }
        }
        return nil
    }

    @discardableResult
    func deleteEntry(_ entryID: UUID) -> String? {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持删除共享流水。"
            return lastError
        }
        guard var state = activeState,
              let member = currentMember,
              let index = state.entries.firstIndex(where: { $0.id == entryID }) else {
            lastError = "未找到该流水。"
            return lastError
        }
        let entry = state.entries[index]
        guard SharedLedgerPermissionEvaluator.canDeleteEntry(
            actorID: currentActorID,
            member: member,
            entry: entry,
            book: state.book,
            pools: state.pools,
            members: state.members
        ) else {
            lastError = "无权删除这笔流水。"
            return lastError
        }
        let now = Date()
        var deleted = entry
        deleted.isDeleted = true
        deleted.lastModifiedByActorID = currentActorID
        deleted.revision += 1
        deleted.updatedAt = now
        state.entries[index] = deleted
        appendAudit(
            to: &state,
            action: .entryDeleted,
            summary: "删除「\(entry.note.isEmpty ? entry.categoryName : entry.note)」",
            detail: "原金额 \(SharedLedgerCurrency.display(entry.amountMinor, code: state.book.baseCurrencyCode))",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now

        // 严格顺序：先原子保存 state.json，成功后再清理个人镜像与 local-links.json（修复 P2-03）
        let persistError = persistActiveState(state)
        guard persistError == nil else { return persistError }

        deletePersonalMirrorIfPresent(sharedEntryID: entryID)
        return nil
    }

    @discardableResult
    func recordSettlement(
        from fromActorID: String,
        to toActorID: String,
        amountMinor: Int64,
        personalAccountID: UUID?
    ) -> String? {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持登记结清。"
            return lastError
        }
        guard var state = activeState, let member = currentMember else {
            lastError = "请先打开共享账本。"
            return lastError
        }
        guard SharedLedgerPermissionEvaluator.canRecordSettlement(
            actorID: currentActorID,
            member: member,
            fromActorID: fromActorID,
            toActorID: toActorID,
            book: state.book
        ) else {
            lastError = "仅付款方、收款方或管理员可登记结清。"
            return lastError
        }
        guard amountMinor > 0, fromActorID != toActorID else {
            lastError = "结清参数无效。"
            return lastError
        }
        let currency = state.book.baseCurrencyCode
        let now = Date()
        let entry = SharedLedgerEntry(
            bookID: state.book.id,
            kind: .settlement,
            amountMinor: amountMinor,
            currencyCode: currency,
            baseAmountMinor: amountMinor,
            date: now,
            categoryName: "清账结算",
            note: "AA 结清",
            createdByActorID: currentActorID,
            payerActorID: fromActorID,
            settlementFromActorID: fromActorID,
            settlementToActorID: toActorID,
            createdAt: now,
            updatedAt: now
        )
        state.entries.append(entry)
        appendAudit(
            to: &state,
            action: .settlementRecorded,
            summary: "\(memberName(fromActorID)) 向 \(memberName(toActorID)) 结清 \(SharedLedgerCurrency.display(amountMinor, code: currency))",
            detail: "不计入支出与预算",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now
        let err = persistActiveState(state)
        guard err == nil else { return err }

        if let personalAccountID, (currentActorID == fromActorID || currentActorID == toActorID) {
            syncPersonalMirror(
                book: state.book,
                entryID: entry.id,
                kind: currentActorID == fromActorID ? .poolTransfer : .poolRefund,
                amountMinor: amountMinor,
                date: now,
                note: "AA 结清 · \(state.book.name)",
                personalAccountID: personalAccountID
            )
        }
        return nil
    }

    @discardableResult
    func executePoolRefund(
        poolID: UUID,
        allocations: [SharedSplitAllocation],
        mode: SharedPoolRefundMode
    ) -> String? {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持退余款。"
            return lastError
        }
        guard var state = activeState, let member = currentMember else {
            lastError = "请先打开共享账本。"
            return lastError
        }
        guard SharedLedgerPermissionEvaluator.canManageBookSettings(member: member, book: state.book) else {
            lastError = "仅所有者或管理员可执行公费池退余款。"
            return lastError
        }
        let currency = state.book.baseCurrencyCode
        let poolName = state.pools.first { $0.id == poolID }?.name ?? "公费池"
        let now = Date()
        var totalRefunded: Int64 = 0
        var newClaims: [SharedPendingRefundClaim] = []

        for item in allocations where item.amountMinor > 0 {
            let entry = SharedLedgerEntry(
                bookID: state.book.id,
                kind: .poolRefund,
                amountMinor: item.amountMinor,
                currencyCode: currency,
                baseAmountMinor: item.amountMinor,
                date: now,
                categoryName: "余款退回",
                note: "\(poolName) 退回剩余公费",
                createdByActorID: currentActorID,
                sharedPoolID: poolID,
                settlementToActorID: item.actorID,
                createdAt: now,
                updatedAt: now
            )
            state.entries.append(entry)
            totalRefunded = Money.saturatedSum([totalRefunded, item.amountMinor])
            // 3A：绝不跨设备静默篡改他人私账，改为生成接收方待认领回执
            newClaims.append(
                SharedPendingRefundClaim(
                    bookID: state.book.id,
                    refundEntryID: entry.id,
                    poolName: poolName,
                    recipientActorID: item.actorID,
                    amountMinor: item.amountMinor,
                    currencyCode: currency,
                    createdAt: now
                )
            )
        }
        guard totalRefunded > 0 else {
            lastError = "当前公费池无可用退回余额。"
            return lastError
        }
        appendAudit(
            to: &state,
            action: .poolRefund,
            summary: "「\(poolName)」退回余款 \(SharedLedgerCurrency.display(totalRefunded, code: currency))",
            detail: "退回方式：\(mode.chineseTitle)",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now
        let err = persistActiveState(state)
        guard err == nil else { return err }

        do {
            var claims = try store.loadPendingRefundClaims()
            claims.append(contentsOf: newClaims)
            try store.savePendingRefundClaims(claims)
            pendingRefundClaims = claims
        } catch {
            lastError = error.localizedDescription
        }
        return nil
    }

    /// 3A：本人主动认领公费池退回款，写入本人选择的个人账户（不计日常收入）。
    @discardableResult
    func claimRefundReceipt(_ claimID: UUID, intoPersonalAccountID accountID: UUID) -> String? {
        guard !isReadOnlyMode else { return "只读恢复副本下不能入账。" }
        guard let idx = pendingRefundClaims.firstIndex(where: { $0.id == claimID && !$0.isClaimed }) else {
            return "未找到待认领退回款。"
        }
        let claim = pendingRefundClaims[idx]
        guard let book = books.first(where: { $0.id == claim.bookID }) else {
            return "关联账本不存在。"
        }
        guard let recordID = writePersonalMirrorRecord(
            bookName: book.name,
            kind: .income,
            amountMinor: claim.amountMinor,
            currencyCode: claim.currencyCode,
            date: claim.createdAt,
            note: "退回公费 · \(claim.poolName)",
            personalAccountID: accountID,
            excludeFromStatsAndBudget: true
        ) else {
            return "未能写入个人账户（请确认账户为同币种且支持两位小数，或选择「仅标记已收款」）。"
        }
        var updatedClaims = pendingRefundClaims
        updatedClaims[idx].isClaimed = true
        updatedClaims[idx].claimedPersonalAccountID = accountID
        updatedClaims[idx].claimedPersonalRecordID = recordID
        do {
            try store.savePendingRefundClaims(updatedClaims)
            pendingRefundClaims = updatedClaims
            return nil
        } catch {
            lastError = error.localizedDescription
            return error.localizedDescription
        }
    }

    @discardableResult
    func dismissRefundReceiptWithoutMirror(_ claimID: UUID) -> String? {
        guard !isReadOnlyMode else { return "只读恢复副本下不能操作。" }
        guard let idx = pendingRefundClaims.firstIndex(where: { $0.id == claimID && !$0.isClaimed }) else {
            return "未找到待认领退回款。"
        }
        var updatedClaims = pendingRefundClaims
        updatedClaims[idx].isClaimed = true
        updatedClaims[idx].claimedPersonalAccountID = nil
        updatedClaims[idx].claimedPersonalRecordID = nil
        do {
            try store.savePendingRefundClaims(updatedClaims)
            pendingRefundClaims = updatedClaims
            return nil
        } catch {
            lastError = error.localizedDescription
            return error.localizedDescription
        }
    }

    @discardableResult
    func updateBudget(cycle: SharedBudgetCycle, amountMinor: Int64?, warningThresholdPercent: Int) -> String? {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持修改预算。"
            return lastError
        }
        guard var state = activeState, let member = currentMember else {
            lastError = "请先打开共享账本。"
            return lastError
        }
        guard SharedLedgerPermissionEvaluator.canEditBudgetAmount(member: member, book: state.book) else {
            lastError = "仅所有者或管理员可调整预算。"
            return lastError
        }
        if let amountMinor, amountMinor <= 0 {
            lastError = "预算金额须大于 0，或留空清除预算。"
            return lastError
        }
        let currency = state.book.baseCurrencyCode
        let oldText = state.book.monthlyBudgetMinor.map { SharedLedgerCurrency.display($0, code: currency) } ?? "未设置"
        let newText = amountMinor.map { SharedLedgerCurrency.display($0, code: currency) } ?? "未设置"
        let safeThreshold = min(max(warningThresholdPercent, 10), 100)
        state.book.budgetCycle = cycle
        state.book.monthlyBudgetMinor = amountMinor
        state.book.budgetWarningThresholdPercent = safeThreshold
        let now = Date()
        appendAudit(
            to: &state,
            action: .budgetUpdated,
            summary: "调整\(cycle.chineseTitle)设置",
            detail: "\(oldText) → \(newText)（预警线 \(safeThreshold)%）",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now
        return persistActiveState(state)
    }

    func updateBudgetAmount(_ amountMinor: Int64?, warningThresholdPercent: Int) -> String? {
        let cycle = activeState?.book.budgetCycle ?? .monthly
        return updateBudget(cycle: cycle, amountMinor: amountMinor, warningThresholdPercent: warningThresholdPercent)
    }

    @discardableResult
    func setBookArchived(
        _ archived: Bool,
        bookID: UUID,
        ownerEntitlement: LedgerEntitlementState = .free,
        config: LedgerMonetizationConfig = .defaultConfig
    ) -> SharedInviteResult {
        lastError = nil
        guard !isReadOnlyMode else {
            let msg = "当前正在查看只读恢复副本，暂不支持归档操作。"
            lastError = msg
            return .permissionDenied(msg)
        }
        do {
            guard var state = try store.loadBookState(bookID: bookID) else {
                let msg = "未找到该账本。"
                lastError = msg
                return .permissionDenied(msg)
            }
            if state.book.isDissolved {
                let msg = "该账本已永久解散，仅支持只读查阅。"
                lastError = msg
                return .permissionDenied(msg)
            }
            guard let member = state.members.first(where: { $0.actorID == currentActorID }),
                  SharedLedgerPermissionEvaluator.canArchiveOrUnarchiveBook(member: member, book: state.book) else {
                let msg = "仅账本所有者可执行归档或取消归档。"
                lastError = msg
                return .permissionDenied(msg)
            }
            if !archived {
                let access = LedgerEntitlementEvaluator.evaluateSharedLedgerAction(
                    .unarchiveExcessBook,
                    bookKind: state.book.bookKind,
                    isExcessBook: isUnarchiveExcessBook(state.book, config: config),
                    ownerEntitlement: effectiveOwnerEntitlement(for: state.book, currentEntitlement: ownerEntitlement),
                    config: config
                )
                switch access {
                case .allowed:
                    break
                case .locked(let feature, let limit):
                    let hint = state.book.bookKind == .familyShared
                        ? "恢复已归档的家庭共享账本需付费 Pro 会员"
                        : "免费版仅支持同时活跃 \(limit ?? 1) 本 AA 账本，恢复超额账本需 Pro"
                    return .locked(feature: feature, freeLimit: limit, contextHint: hint)
                case .comingSoon:
                    return .comingSoon
                }
            }
            let now = Date()
            state.book.isArchived = archived
            state.book.revision += 1
            state.book.updatedAt = now
            appendAudit(
                to: &state,
                action: archived ? .bookArchived : .bookUnarchived,
                summary: archived ? "封存归档「\(state.book.name)」" : "取消归档「\(state.book.name)」",
                detail: archived ? "只读封存，历史记录与余额完整保留" : "恢复为活跃可读写账本",
                now: now
            )
            try store.saveBookState(state)
            try evaluateAndPersistQuotaConsumption(state)
            if activeSharedBookID == bookID {
                activeState = state
            }
            reloadBooksOnly()
            return .allowed
        } catch {
            lastError = error.localizedDescription
            return .permissionDenied(error.localizedDescription)
        }
    }

    @discardableResult
    func dissolveBook(bookID: UUID) -> String? {
        lastError = nil
        guard !isReadOnlyMode else { return "只读恢复副本下不能解散账本。" }
        do {
            guard let state = try store.loadBookState(bookID: bookID) else { return "未找到该账本。" }
            switch SharedLedgerMemberLifecycle.dissolveBook(actorID: currentActorID, in: state) {
            case .success(var dissolved):
                appendAudit(to: &dissolved, action: .bookDissolved, summary: "所有者解散了账本「\(state.book.name)」", detail: "已转为只读封存历史快照")
                try store.saveBookState(dissolved)
                if activeSharedBookID == bookID { activeState = dissolved }
                reloadBooksOnly()
                return nil
            case .failure(let error):
                lastError = error.localizedDescription
                return lastError
            }
        } catch {
            lastError = error.localizedDescription
            return lastError
        }
    }

    @discardableResult
    func setAccountArchived(_ poolID: UUID, archived: Bool) -> String? {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "当前正在查看只读恢复副本，暂不支持修改账户。"
            return lastError
        }
        guard var state = activeState, let member = currentMember,
              let index = state.pools.firstIndex(where: { $0.id == poolID }) else {
            lastError = "未找到对应账户。"
            return lastError
        }
        guard SharedLedgerPermissionEvaluator.canArchiveOrUnarchiveAccount(member: member, book: state.book) else {
            lastError = "仅所有者或管理员可封存或恢复账户。"
            return lastError
        }
        let now = Date()
        let oldName = state.pools[index].name
        state.pools[index].isArchived = archived
        state.pools[index].updatedAt = now
        appendAudit(
            to: &state,
            action: archived ? .accountArchived : .accountUnarchived,
            summary: archived ? "封存账户「\(oldName)」" : "恢复账户「\(oldName)」",
            detail: archived ? "历史流水与余额完整保留" : "已恢复至活跃列表",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now
        return persistActiveState(state)
    }

    @discardableResult
    func addGuestMember(
        name: String,
        ownerEntitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig
    ) -> SharedInviteResult {
        lastError = nil
        guard !isReadOnlyMode else {
            let msg = "只读恢复副本下不能添加成员。"
            lastError = msg
            return .permissionDenied(msg)
        }
        guard var state = activeState, let actor = currentMember else {
            let msg = "请先打开共享账本。"
            lastError = msg
            return .permissionDenied(msg)
        }
        guard SharedLedgerPermissionEvaluator.canManageBookSettings(member: actor, book: state.book) else {
            let msg = "仅所有者或管理员可添加协同成员。"
            lastError = msg
            return .permissionDenied(msg)
        }
        let ownerEnt = effectiveOwnerEntitlement(for: state.book, currentEntitlement: ownerEntitlement)
        let actionAccess = LedgerEntitlementEvaluator.evaluateSharedLedgerAction(
            .inviteMember,
            bookKind: state.book.bookKind,
            isExcessBook: isExcessGroupAABook(state.book, config: config),
            ownerEntitlement: ownerEnt,
            config: config
        )
        switch actionAccess {
        case .allowed:
            break
        case .locked(let feature, let limit):
            let hint = state.book.bookKind == .familyShared
                ? "家庭共享扩容需付费 Pro 会员"
                : "Pro 到期后超额 AA 账本暂冻结新增成员"
            return .locked(feature: feature, freeLimit: limit, contextHint: hint)
        case .comingSoon:
            return .comingSoon
        }
        let activeCount = state.members.filter { $0.status == .active }.count
        let quotaAccess = LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(
            currentActiveMemberCount: activeCount,
            ownerEntitlement: ownerEnt,
            config: config
        )
        switch quotaAccess {
        case .allowed:
            break
        case .locked(let feature, let limit):
            return .locked(
                feature: feature,
                freeLimit: limit,
                contextHint: "当前版本单本共享账本最多支持 \(limit ?? 6) 位活跃成员"
            )
        case .comingSoon:
            return .comingSoon
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let msg = "请填写成员称呼。"
            lastError = msg
            return .permissionDenied(msg)
        }
        let actorID = "guest-" + UUID().uuidString.lowercased()
        let now = Date()
        state.members.append(
            SharedLedgerMember(
                actorID: actorID,
                displayNameSnapshot: trimmed,
                role: .member,
                status: .active,
                identityKind: .guest,
                joinedAt: now
            )
        )
        appendAudit(
            to: &state,
            action: .memberLifecycle,
            summary: "添加协同成员「\(trimmed)」",
            detail: "免装 App，支持代记与后续认领",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now
        if let err = persistActiveState(state) {
            return .permissionDenied(err)
        }
        return .allowed
    }

    @discardableResult
    func reinviteMember(targetActorID: String) -> String? {
        lastError = nil
        guard !isReadOnlyMode, let state = activeState else { return "当前无法恢复成员。" }
        switch SharedLedgerMemberLifecycle.rejoinMember(actorID: currentActorID, targetActorID: targetActorID, in: state) {
        case .success(var updated):
            appendAudit(to: &updated, action: .memberLifecycle, summary: "恢复成员「\(memberName(targetActorID))」", detail: "续接原有历史账目")
            return persistActiveState(updated)
        case .failure(let error):
            lastError = error.localizedDescription
            return lastError
        }
    }

    @discardableResult
    func inviteMember(
        name: String,
        role: SharedBookRole,
        ownerEntitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig
    ) -> SharedInviteResult {
        lastError = nil
        guard !isReadOnlyMode else {
            lastError = "只读恢复副本下不能邀请成员。"
            return .permissionDenied(lastError!)
        }
        guard var state = activeState, let actor = currentMember else {
            let msg = "请先打开共享账本。"
            lastError = msg
            return .permissionDenied(msg)
        }
        guard SharedLedgerPermissionEvaluator.canManageBookSettings(member: actor, book: state.book) else {
            let msg = "仅所有者或管理员可邀请成员。"
            lastError = msg
            return .permissionDenied(msg)
        }
        // P0-09：使用账本所有者的权益快照而非邀请者本人权益，并接入 Pro 到期真值表
        let effectiveOwnerEnt = effectiveOwnerEntitlement(for: state.book, currentEntitlement: ownerEntitlement)
        let actionAccess = LedgerEntitlementEvaluator.evaluateSharedLedgerAction(
            .inviteMember,
            bookKind: state.book.bookKind,
            isExcessBook: isExcessGroupAABook(state.book, config: config),
            ownerEntitlement: effectiveOwnerEnt,
            config: config
        )
        switch actionAccess {
        case .allowed:
            break
        case .locked(let feature, let limit):
            let hint = state.book.bookKind == .familyShared
                ? "家庭共享扩容需付费 Pro 会员"
                : "Pro 到期后超额 AA 账本暂冻结新增成员"
            return .locked(feature: feature, freeLimit: limit, contextHint: hint)
        case .comingSoon:
            return .comingSoon
        }
        let activeCount = state.members.filter { $0.status == .active }.count
        let access = LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(
            currentActiveMemberCount: activeCount,
            ownerEntitlement: effectiveOwnerEnt,
            config: config
        )
        switch access {
        case .locked(let feature, let limit):
            return .locked(
                feature: feature,
                freeLimit: limit,
                contextHint: "当前版本单本共享账本最多支持 \(limit ?? 6) 位活跃成员"
            )
        case .comingSoon:
            return .comingSoon
        case .allowed:
            break
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let msg = "请填写成员称呼。"
            lastError = msg
            return .permissionDenied(msg)
        }
        let actorID = "member-" + UUID().uuidString.lowercased()
        let now = Date()
        state.members.append(
            SharedLedgerMember(
                actorID: actorID,
                displayNameSnapshot: trimmed,
                role: role == .owner ? .member : role,
                identityKind: .registered,
                joinedAt: now
            )
        )
        appendAudit(
            to: &state,
            action: .memberLifecycle,
            summary: "邀请「\(trimmed)」加入账本",
            detail: "角色：\(role == .viewer ? "只读成员" : role == .admin ? "管理员" : "普通成员")",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now
        _ = persistActiveState(state)
        return .allowed
    }

    @discardableResult
    func removeOrLeaveMember(
        targetActorID: String,
        isSelfLeave: Bool,
        forceWithUnsettledBalance: Bool
    ) -> String? {
        lastError = nil
        guard !isReadOnlyMode, let state = activeState else {
            lastError = "当前无法变动成员。"
            return lastError
        }
        let targetName = memberName(targetActorID)
        switch SharedLedgerMemberLifecycle.removeOrLeaveMember(
            actorID: currentActorID,
            targetActorID: targetActorID,
            in: state,
            isSelfLeave: isSelfLeave,
            forceWithUnsettledBalance: forceWithUnsettledBalance
        ) {
        case .success(var updated):
            appendAudit(
                to: &updated,
                action: .memberLifecycle,
                summary: isSelfLeave ? "\(targetName) 主动退出账本" : "移出成员「\(targetName)」",
                detail: forceWithUnsettledBalance ? "已确认保留未结清记录" : "保留历史署名记录"
            )
            let error = persistActiveState(updated)
            if isSelfLeave, targetActorID == currentActorID, error == nil {
                returnToPersonalLedger()
                reloadFromDisk()
            }
            return error
        case .failure(let error):
            lastError = error.localizedMessage(currencyCode: state.book.baseCurrencyCode)
            return lastError
        }
    }

    @discardableResult
    func addSharedPool(
        name: String,
        openingBalanceMinor: Int64,
        ownerEntitlement: LedgerEntitlementState,
        config: LedgerMonetizationConfig
    ) -> SharedInviteResult {
        lastError = nil
        guard !isReadOnlyMode else {
            let msg = "只读恢复副本下不能新建账户。"
            lastError = msg
            return .permissionDenied(msg)
        }
        guard var state = activeState, let member = currentMember else {
            let msg = "请先打开共享账本。"
            lastError = msg
            return .permissionDenied(msg)
        }
        guard SharedLedgerPermissionEvaluator.canManageBookSettings(member: member, book: state.book) else {
            let msg = "仅所有者或管理员可管理共享账户。"
            lastError = msg
            return .permissionDenied(msg)
        }
        let access = LedgerEntitlementEvaluator.evaluateSharedLedgerAction(
            .addPool,
            bookKind: state.book.bookKind,
            isExcessBook: isExcessGroupAABook(state.book, config: config),
            ownerEntitlement: effectiveOwnerEntitlement(for: state.book, currentEntitlement: ownerEntitlement),
            config: config
        )
        switch access {
        case .allowed:
            break
        case .locked(let feature, let limit):
            let hint = state.book.bookKind == .familyShared
                ? "家庭共享新增账户需付费 Pro 会员"
                : "Pro 到期后超额 AA 账本暂冻结新增公费池"
            return .locked(feature: feature, freeLimit: limit, contextHint: hint)
        case .comingSoon:
            return .comingSoon
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let msg = "请填写账户名称。"
            lastError = msg
            return .permissionDenied(msg)
        }
        let isPublic = state.book.bookKind == .groupAA
        // P0-01：AA 公费池强制期初余额为 0，初始资金通过「转入公费」记录出资人
        let safeOpening: Int64 = isPublic ? 0 : openingBalanceMinor
        guard safeOpening >= 0 else {
            let msg = "期初余额不能为负数。"
            lastError = msg
            return .permissionDenied(msg)
        }
        let currency = state.book.baseCurrencyCode
        let now = Date()
        state.pools.append(
            SharedPoolAccount(
                bookID: state.book.id,
                name: trimmed,
                currencyCode: currency,
                openingBalanceMinor: safeOpening,
                isPublicPool: isPublic,
                defaultMemberPermission: .record,
                poolPolicy: .membersRecordOwn,
                createdAt: now,
                updatedAt: now
            )
        )
        appendAudit(
            to: &state,
            action: .accountCreated,
            summary: isPublic ? "新建公费池「\(trimmed)」" : "新建家庭共用账户「\(trimmed)」",
            detail: isPublic ? "期初 0（通过「转入公费」记录出资人）" : "期初余额 \(SharedLedgerCurrency.display(safeOpening, code: currency))",
            now: now
        )
        state.book.revision += 1
        state.book.updatedAt = now
        if let err = persistActiveState(state) {
            return .permissionDenied(err)
        }
        return .allowed
    }

    @discardableResult
    func resolveConflict(_ conflict: SharedEntryConflict, resolution: SharedConflictResolution) -> String? {
        lastError = nil
        guard !isReadOnlyMode, var state = activeState, let member = currentMember else {
            lastError = "当前无法处理冲突。"
            return lastError
        }
        guard SharedLedgerPermissionEvaluator.canCreateEntry(actorID: currentActorID, member: member, book: state.book) else {
            lastError = "当前角色或账本状态无权处理冲突。"
            return lastError
        }
        state.entries = SharedLedgerSyncMergeEngine.resolveConflict(
            conflict,
            resolution: resolution,
            in: state.entries
        )
        let resolvedEntry = state.entries.first { $0.id == conflict.entryID }
        appendAudit(to: &state, action: .conflictResolved, summary: "处理离线编辑冲突")
        state.book.revision += 1
        state.book.updatedAt = Date()
        do {
            try store.saveBookState(state)
            // P0-05：原子推进 sync-cursor baseSnapshots，彻底杜绝冲突死循环
            var cursor = try store.loadSyncCursor(bookID: state.book.id)
            if let resolvedEntry {
                cursor.baseSnapshots[conflict.entryID.uuidString] = resolvedEntry
            }
            try store.saveSyncCursor(cursor, bookID: state.book.id)
            let remaining = try store.loadConflicts(bookID: state.book.id).filter { $0.id != conflict.id }
            try store.saveConflicts(remaining, bookID: state.book.id)
            activeState = state
            activeConflicts = remaining
            reloadBooksOnly()
            return nil
        } catch {
            lastError = error.localizedDescription
            return lastError
        }
    }

    func invitationCode(for bookID: UUID) -> String {
        invitationCodes[bookID] ?? makeInvitationCode(for: bookID)
    }

    func claimableGuests(forInvitationCode rawCode: String) -> [SharedLedgerMember] {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty,
              let bookID = invitationCodes.first(where: { $0.value.uppercased() == code })?.key
                ?? books.first(where: { makeInvitationCode(for: $0.id) == code })?.id,
              let state = try? store.loadBookState(bookID: bookID) else {
            return []
        }
        return state.members.filter { $0.status == .active && $0.isGuest }
    }

    func memberName(_ actorID: String?) -> String {
        guard let actorID else { return "未知成员" }
        return activeState?.members.first { $0.actorID == actorID }?.displayNameWithStatus ?? actorID
    }

    func personalAccountID(for entryID: UUID) -> UUID? {
        localLinks.first { $0.sharedEntryID == entryID }?.personalAccountID
    }

    // MARK: - 个人主账本双边镜像桥接（零侵入 Schema v45）

    private func syncPersonalMirror(
        book: SharedLedgerBook,
        entryID: UUID,
        kind: SharedEntryKind,
        amountMinor: Int64,
        date: Date,
        note: String,
        personalAccountID: UUID?
    ) {
        let existingLink = localLinks.first { $0.sharedEntryID == entryID }
        guard let personalAccountID else {
            if let existingLink, existingLink.personalRecordID != nil {
                deletePersonalMirrorIfPresent(sharedEntryID: entryID)
            } else {
                try? store.removeLocalAccountLink(sharedEntryID: entryID)
                localLinks = (try? store.loadLocalAccountLinks()) ?? localLinks
            }
            return
        }

        let isExpenseLike = (kind == .expense || kind == .poolTransfer)
        let excludeFromStats = (kind == .poolTransfer || kind == .poolRefund || kind == .settlement)
        let personalRecordID = writePersonalMirrorRecord(
            bookName: book.name,
            kind: isExpenseLike ? .expense : .income,
            amountMinor: amountMinor,
            currencyCode: book.baseCurrencyCode,
            date: date,
            note: "[\(book.name)] \(note)",
            personalAccountID: personalAccountID,
            existingRecordID: existingLink?.personalRecordID,
            excludeFromStatsAndBudget: excludeFromStats
        )
        let link = LocalSharedAccountLink(
            sharedBookID: book.id,
            sharedEntryID: entryID,
            personalAccountID: personalAccountID,
            personalBookID: personalStoreProvider()?.activeBookID,
            personalRecordID: personalRecordID,
            syncedAmountMinor: amountMinor,
            syncedKind: kind,
            isDetached: false,
            updatedAt: Date()
        )
        do {
            try store.setLocalAccountLink(link)
            localLinks = try store.loadLocalAccountLinks()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func writePersonalMirrorRecord(
        bookName: String,
        kind: EntryKind,
        amountMinor: Int64,
        currencyCode: String,
        date: Date,
        note: String,
        personalAccountID: UUID,
        existingRecordID: UUID? = nil,
        excludeFromStatsAndBudget: Bool
    ) -> UUID? {
        guard let personalStore = personalStoreProvider(),
              personalStore.storageUsable else { return existingRecordID }
        guard let account = personalStore.accounts.first(where: { $0.id == personalAccountID }) else {
            return existingRecordID
        }
        // 同币种且 2 位小数守卫：严禁将 JPY/KRW 零小数金额按分错写入个人 2 位小数账户
        guard account.currencyCode.uppercased() == currencyCode.uppercased(),
              SharedLedgerCurrency.decimalDigits(for: currencyCode) == 2 else {
            return existingRecordID
        }
        let existingID = existingRecordID.flatMap { id in
            personalStore.entries.contains { $0.id == id } ? id : nil
        }
        let draft = personalStore.makeDraft(kind: kind, editing: existingID, defaultAccountID: account.id)
        draft.accountID = account.id
        draft.amountText = Money.inputString(amountMinor)
        draft.date = date
        draft.note = note
        draft.excludeFromIncomeExpense = excludeFromStatsAndBudget
        draft.excludeFromBudget = excludeFromStatsAndBudget
        let beforeIDs = Set(personalStore.entries.map(\.id))
        guard personalStore.save(draft) == nil else { return existingID }
        if let existingID { return existingID }
        return personalStore.entries.first { !beforeIDs.contains($0.id) }?.id
    }

    private func reconcilePersonalMirrors(for state: SharedLedgerBookState) {
        guard !isReadOnlyMode,
              let personalStore = personalStoreProvider(),
              personalStore.storageUsable else { return }
        let existingIDs = Set(personalStore.entries.map(\.id))
        let actions = SharedLedgerMirrorReconciler.planActions(
            sharedState: state,
            links: localLinks,
            existingPersonalRecordIDs: existingIDs
        )
        guard !actions.isEmpty else { return }
        for action in actions {
            switch action {
            case .markOrphaned(let link):
                let detached = LocalSharedAccountLink(
                    sharedBookID: link.sharedBookID,
                    sharedEntryID: link.sharedEntryID,
                    personalAccountID: link.personalAccountID,
                    personalBookID: link.personalBookID,
                    personalRecordID: link.personalRecordID,
                    syncedAmountMinor: link.syncedAmountMinor,
                    syncedKind: link.syncedKind,
                    isDetached: true,
                    updatedAt: Date()
                )
                try? store.setLocalAccountLink(detached)
            case .deletePersonal(let link):
                deletePersonalMirrorIfPresent(sharedEntryID: link.sharedEntryID)
            case .updatePersonal(let link, let amountMinor, let date, let note):
                guard let kind = link.syncedKind else { continue }
                let isExpenseLike = (kind == .expense || kind == .poolTransfer)
                let excludeFromStats = (kind == .poolTransfer || kind == .poolRefund || kind == .settlement)
                let recordID = writePersonalMirrorRecord(
                    bookName: state.book.name,
                    kind: isExpenseLike ? .expense : .income,
                    amountMinor: amountMinor,
                    currencyCode: state.book.baseCurrencyCode,
                    date: date,
                    note: "[\(state.book.name)] \(note)",
                    personalAccountID: link.personalAccountID,
                    existingRecordID: link.personalRecordID,
                    excludeFromStatsAndBudget: excludeFromStats
                )
                let refreshed = LocalSharedAccountLink(
                    sharedBookID: link.sharedBookID,
                    sharedEntryID: link.sharedEntryID,
                    personalAccountID: link.personalAccountID,
                    personalBookID: link.personalBookID,
                    personalRecordID: recordID,
                    syncedAmountMinor: amountMinor,
                    syncedKind: kind,
                    isDetached: false,
                    updatedAt: Date()
                )
                try? store.setLocalAccountLink(refreshed)
            }
        }
        localLinks = (try? store.loadLocalAccountLinks()) ?? localLinks
    }

    private func deletePersonalMirrorIfPresent(sharedEntryID: UUID) {
        if let link = localLinks.first(where: { $0.sharedEntryID == sharedEntryID }),
           !link.isDetached,
           let recordID = link.personalRecordID,
           let personalStore = personalStoreProvider(),
           personalStore.entries.contains(where: { $0.id == recordID }) {
            personalStore.pendingDeleteID = recordID
            personalStore.deletePendingEntry()
        }
        do {
            try store.removeLocalAccountLink(sharedEntryID: sharedEntryID)
            localLinks = try store.loadLocalAccountLinks()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - 内部持久化与缓存

    private func evaluateAndPersistQuotaConsumption(_ state: SharedLedgerBookState) throws {
        guard state.book.bookKind == .groupAA,
              state.book.ownerActorID == currentActorID,
              !DemoID.allDemoBookIDs.contains(state.book.id) else {
            return
        }
        let regCount = state.members.filter { !$0.isGuest && $0.status == .active }.count
        let entryCount = state.entries.filter { !$0.isDeleted }.count
        let hasSettle = state.entries.contains { !$0.isDeleted && $0.kind == .settlement }
        if LedgerEntitlementEvaluator.isQualifiedAAUsage(
            registeredMemberCount: regCount,
            nonDeletedEntryCount: entryCount,
            hasSettlement: hasSettle,
            isArchived: state.book.isArchived
        ) {
            try store.recordConsumedGroupAA(state.book.id)
            consumedLifetimeGroupAAIDs.insert(state.book.id)
        }
    }

    private func appendAudit(
        to state: inout SharedLedgerBookState,
        action: SharedAuditActionType,
        summary: String,
        detail: String? = nil,
        actorNameOverride: String? = nil,
        now: Date = Date()
    ) {
        let name = actorNameOverride
            ?? state.members.first { $0.actorID == currentActorID }?.displayNameSnapshot
            ?? displayName(for: currentActorID)
        state.auditLog.append(
            SharedLedgerAuditEvent(
                bookID: state.book.id,
                actorID: currentActorID,
                actorNameSnapshot: name,
                action: action,
                summary: summary,
                detail: detail,
                timestamp: now
            )
        )
    }

    private func reloadFromDisk() {
        do {
            let index = try store.loadIndex(defaultActorID: currentActorID)
            currentActorID = index.currentLocalActorID
            consumedLifetimeGroupAAIDs = index.consumedLifetimeGroupAAIDs
            books = try store.listBooks().sorted { $0.updatedAt > $1.updatedAt }
            localLinks = try store.loadLocalAccountLinks()
            pendingRefundClaims = try store.loadPendingRefundClaims()
            invitationCodes = try store.loadInvitations()
            for book in books where invitationCodes[book.id] == nil {
                invitationCodes[book.id] = makeInvitationCode(for: book.id)
            }
            if let bookID = activeSharedBookID {
                activeState = try store.loadBookState(bookID: bookID)
                activeConflicts = try store.loadConflicts(bookID: bookID)
            }
            rebuildDerivedCaches()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func reloadBooksOnly() {
        books = (try? store.listBooks().sorted { $0.updatedAt > $1.updatedAt }) ?? books
        localLinks = (try? store.loadLocalAccountLinks()) ?? localLinks
        pendingRefundClaims = (try? store.loadPendingRefundClaims()) ?? pendingRefundClaims
        rebuildDerivedCaches()
    }

    private func rebuildDerivedCaches() {
        var pools: [(book: SharedLedgerBook, pool: SharedPoolAccount, balanceMinor: Int64)] = []
        var counts: [UUID: Int] = [:]
        for book in books {
            guard let state = try? store.loadBookState(bookID: book.id) else { continue }
            counts[book.id] = state.members.filter { $0.status == .active }.count
            guard !book.isArchived,
                  let member = state.members.first(where: { $0.actorID == currentActorID }) else { continue }
            let summary = SharedLedgerSettlementEngine.bookFlowSummary(in: state)
            for pool in state.pools where !pool.isArchived && pool.includesInAssets {
                if SharedLedgerPermissionEvaluator.canViewAccount(
                    actorID: currentActorID,
                    member: member,
                    account: pool,
                    book: book
                ) {
                    pools.append((book: book, pool: pool, balanceMinor: summary.poolBalancesMinor[pool.id] ?? pool.openingBalanceMinor))
                }
            }
        }
        cachedSharedPools = pools
        cachedMemberCounts = counts
    }

    private func persistActiveState(_ state: SharedLedgerBookState) -> String? {
        do {
            try store.saveBookState(state)
            try evaluateAndPersistQuotaConsumption(state)
            activeState = state
            activeSharedBookID = state.book.id
            reloadBooksOnly()
            return nil
        } catch {
            lastError = error.localizedDescription
            return lastError
        }
    }

    private func persistIndex() throws {
        var index = try store.loadIndex(defaultActorID: currentActorID)
        index.currentLocalActorID = currentActorID
        index.consumedLifetimeGroupAAIDs = consumedLifetimeGroupAAIDs
        try store.saveIndex(index)
    }

    private func persistDemoFamilyBook() throws {
        let now = Date()
        let calendar = Calendar.current
        let book = SharedLedgerBook(
            id: DemoID.familyBook,
            name: "家庭日常",
            mode: .family,
            bookKind: .familyShared,
            baseCurrencyCode: "CNY",
            budgetCycle: .monthly,
            monthlyBudgetMinor: 800_000,
            budgetWarningThresholdPercent: 80,
            ownerActorID: "alice",
            ownerTierSnapshot: "pro",
            createdAt: now,
            updatedAt: now
        )
        let members = [
            SharedLedgerMember(actorID: "alice", displayNameSnapshot: "Alice", role: .owner, joinedAt: now),
            SharedLedgerMember(actorID: "bob", displayNameSnapshot: "Bob", role: .member, joinedAt: now)
        ]
        // 2A：家庭共享账户全员可见、成员可记改删本人
        let savingsPool = SharedPoolAccount(
            id: DemoID.familySavingsPool,
            bookID: book.id,
            name: "家庭共同储蓄",
            openingBalanceMinor: 1_000_000,
            isPublicPool: false,
            defaultMemberPermission: .record,
            createdAt: now,
            updatedAt: now
        )
        let groceryPool = SharedPoolAccount(
            id: DemoID.familyGroceryPool,
            bookID: book.id,
            name: "家庭买菜卡",
            openingBalanceMinor: 300_000,
            isPublicPool: false,
            defaultMemberPermission: .record,
            createdAt: now,
            updatedAt: now
        )
        let entries = [
            SharedLedgerEntry(
                id: DemoID.familyEntry1,
                bookID: book.id,
                kind: .expense,
                amountMinor: 128_000,
                date: calendar.date(byAdding: .day, value: -3, to: now) ?? now,
                categoryName: "餐饮",
                note: "周末超市采购",
                createdByActorID: "alice",
                payerActorID: "alice",
                sharedPoolID: groceryPool.id
            ),
            SharedLedgerEntry(
                id: DemoID.familyEntry2,
                bookID: book.id,
                kind: .expense,
                amountMinor: 320_000,
                date: calendar.date(byAdding: .day, value: -2, to: now) ?? now,
                categoryName: "住房",
                note: "物业与水电燃气",
                createdByActorID: "bob",
                sharedPoolID: savingsPool.id
            ),
            SharedLedgerEntry(
                id: DemoID.familyEntry3,
                bookID: book.id,
                kind: .expense,
                amountMinor: 240_000,
                date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
                categoryName: "购物",
                note: "空气净化器换新",
                createdByActorID: "alice",
                payerActorID: "alice"
            ),
            SharedLedgerEntry(
                id: DemoID.familyEntry4,
                bookID: book.id,
                kind: .poolTransfer,
                amountMinor: 100_000,
                date: now,
                categoryName: "存钱进家用卡",
                note: "月度生活费",
                createdByActorID: "alice",
                payerActorID: "alice",
                sharedPoolID: savingsPool.id
            )
        ]
        let auditLog = [
            SharedLedgerAuditEvent(
                bookID: book.id,
                actorID: "alice",
                actorNameSnapshot: "Alice",
                action: .bookCreated,
                summary: "创建家庭共享「家庭日常」",
                detail: "月度预算 ¥8,000.00（预警线 80%）",
                timestamp: calendar.date(byAdding: .day, value: -4, to: now) ?? now
            ),
            SharedLedgerAuditEvent(
                bookID: book.id,
                actorID: "bob",
                actorNameSnapshot: "Bob",
                action: .entryCreated,
                summary: "新增「物业与水电燃气」¥3,200.00",
                detail: "住房 · 家庭共同储蓄",
                timestamp: calendar.date(byAdding: .day, value: -2, to: now) ?? now
            ),
            SharedLedgerAuditEvent(
                bookID: book.id,
                actorID: "alice",
                actorNameSnapshot: "Alice",
                action: .poolTransfer,
                summary: "向「家庭共同储蓄」转入 ¥1,000.00",
                detail: "不计入消费支出",
                timestamp: now
            )
        ]
        try store.saveBookState(
            SharedLedgerBookState(book: book, members: members, pools: [savingsPool, groceryPool], entries: entries, auditLog: auditLog)
        )
        invitationCodes[book.id] = "FAMILY01"
    }

    private func persistDemoActivityBook() throws {
        let now = Date()
        let calendar = Calendar.current
        let book = SharedLedgerBook(
            id: DemoID.activityBook,
            name: "冲绳出游 AA",
            mode: .activity,
            bookKind: .groupAA,
            baseCurrencyCode: "CNY",
            symbolName: "airplane",
            budgetCycle: .event,
            monthlyBudgetMinor: 300_000,
            budgetWarningThresholdPercent: 80,
            ownerActorID: "alice",
            ownerTierSnapshot: "free",
            createdAt: now,
            updatedAt: now
        )
        let members = [
            SharedLedgerMember(actorID: "alice", displayNameSnapshot: "Alice", role: .owner, identityKind: .registered, joinedAt: now),
            SharedLedgerMember(actorID: "bob", displayNameSnapshot: "小明", role: .member, identityKind: .registered, joinedAt: now),
            SharedLedgerMember(actorID: "guest-carol", displayNameSnapshot: "小红", role: .member, identityKind: .guest, joinedAt: now)
        ]
        let publicPool = SharedPoolAccount(
            id: DemoID.activityPool,
            bookID: book.id,
            name: "冲绳公费池",
            openingBalanceMinor: 0,
            isPublicPool: true,
            defaultMemberPermission: .record,
            poolPolicy: .membersRecordOwn,
            createdAt: now,
            updatedAt: now
        )
        let travelers = ["alice", "bob"]
        func equalSplit(_ total: Int64, ids: [String]) -> [SharedSplitAllocation] {
            (try? SharedLedgerSplitEngine.allocate(
                totalMinor: total,
                mode: .equalSelected(actorIDs: ids),
                activeMemberIDs: ids
            ).get()) ?? []
        }
        let entries = [
            SharedLedgerEntry(
                id: DemoID.activityEntry5,
                bookID: book.id,
                kind: .poolTransfer,
                amountMinor: 100_000,
                date: calendar.date(byAdding: .day, value: -4, to: now) ?? now,
                categoryName: "转入公费",
                note: "每人先凑 500 公费",
                createdByActorID: "alice",
                payerActorID: "alice",
                sharedPoolID: publicPool.id
            ),
            SharedLedgerEntry(
                id: DemoID.activityEntry1,
                bookID: book.id,
                kind: .expense,
                amountMinor: 180_000,
                date: calendar.date(byAdding: .day, value: -3, to: now) ?? now,
                categoryName: "住宿",
                note: "海边民宿两晚",
                createdByActorID: "alice",
                payerActorID: "alice",
                splitMode: .equalSelected(actorIDs: travelers),
                splitAllocations: equalSplit(180_000, ids: travelers)
            ),
            SharedLedgerEntry(
                id: DemoID.activityEntry2,
                bookID: book.id,
                kind: .expense,
                amountMinor: 36_000,
                date: calendar.date(byAdding: .day, value: -2, to: now) ?? now,
                categoryName: "餐饮",
                note: "居酒屋晚餐",
                createdByActorID: "bob",
                payerActorID: "bob",
                splitMode: .equalSelected(actorIDs: travelers),
                splitAllocations: equalSplit(36_000, ids: travelers)
            ),
            SharedLedgerEntry(
                id: DemoID.activityEntry3,
                bookID: book.id,
                kind: .expense,
                amountMinor: 24_000,
                date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
                categoryName: "娱乐",
                note: "水族馆门票",
                createdByActorID: "alice",
                sharedPoolID: publicPool.id,
                splitMode: .equalAll,
                splitAllocations: equalSplit(24_000, ids: ["alice", "bob", "guest-carol"])
            ),
            SharedLedgerEntry(
                id: DemoID.activityEntry4,
                bookID: book.id,
                kind: .expense,
                amountMinor: 8_800,
                date: now,
                categoryName: "交通",
                note: "机场接送",
                createdByActorID: "bob",
                payerActorID: "bob",
                splitMode: .equalSelected(actorIDs: travelers),
                splitAllocations: equalSplit(8_800, ids: travelers)
            )
        ]
        let auditLog = [
            SharedLedgerAuditEvent(
                bookID: book.id,
                actorID: "alice",
                actorNameSnapshot: "Alice",
                action: .poolTransfer,
                summary: "向「冲绳公费池」转入 ¥1,000.00",
                detail: "不计入支出与预算",
                timestamp: calendar.date(byAdding: .day, value: -4, to: now) ?? now
            ),
            SharedLedgerAuditEvent(
                bookID: book.id,
                actorID: "bob",
                actorNameSnapshot: "小明",
                action: .entryCreated,
                summary: "新增「居酒屋晚餐」¥360.00",
                detail: "餐饮 · Alice 与小明均摊",
                timestamp: calendar.date(byAdding: .day, value: -2, to: now) ?? now
            )
        ]
        try store.saveBookState(
            SharedLedgerBookState(
                book: book,
                members: members,
                pools: [publicPool],
                entries: entries,
                personalDisclosures: [],
                auditLog: auditLog
            )
        )
        invitationCodes[book.id] = "OKINAWA1"
    }

    private func makeInvitationCode(for bookID: UUID) -> String {
        String(bookID.uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).uppercased()
    }

    private func displayName(for actorID: String) -> String {
        switch actorID {
        case "alice": return "Alice"
        case "bob": return "Bob"
        case "guest-carol": return "小红"
        default: return "我"
        }
    }
}
