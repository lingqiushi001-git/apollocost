import CryptoKit
import Foundation
import Testing
@testable import ApolloCostCore

@Suite("Shared Ledger Stage S1 核心契约与离线演练")
struct SharedLedgerCoreTests {
    private static let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeBook(
        id: UUID = UUID(),
        mode: SharedBookMode = .activity,
        isArchived: Bool = false,
        isLocalReadOnlySnapshot: Bool = false,
        ownerActorID: String = "alice"
    ) -> SharedLedgerBook {
        SharedLedgerBook(
            id: id,
            name: mode == .family ? "家庭日常" : "冲绳出游",
            mode: mode,
            baseCurrencyCode: "CNY",
            isArchived: isArchived,
            isLocalReadOnlySnapshot: isLocalReadOnlySnapshot,
            allowCrossMemberEdit: false,
            ownerActorID: ownerActorID,
            revision: 1,
            createdAt: Self.fixedDate,
            updatedAt: Self.fixedDate
        )
    }

    private func makeMember(
        _ actorID: String,
        name: String,
        role: SharedBookRole,
        status: SharedMemberStatus = .active
    ) -> SharedLedgerMember {
        SharedLedgerMember(
            actorID: actorID,
            displayNameSnapshot: name,
            role: role,
            status: status,
            joinedAt: Self.fixedDate,
            leftAt: status == .active ? nil : Self.fixedDate.addingTimeInterval(3600)
        )
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("apollocost-shared-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - M · 模型与隐私隔离（9 项）

    @Test("M1 SharedLedgerEntry JSON 严禁出现个人私有 accountID 或余额字段")
    func entryJSONExcludesPrivateAccountFields() throws {
        let book = makeBook()
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 12_800,
            categoryName: "餐饮",
            note: "海鲜晚餐",
            createdByActorID: "alice",
            payerActorID: "alice"
        )
        let data = try JSONEncoder().encode(entry)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("accountID"))
        #expect(!json.contains("personalAccountID"))
        #expect(!json.contains("openingBalanceMinor"))
        #expect(!json.contains("bankName"))
        #expect(!json.contains("creditLimitMinor"))
    }

    @Test("M2 payerDisplayLabel 个人付款极致隐私脱敏")
    func payerDisplayLabelPrivacy() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 5000,
            createdByActorID: "alice",
            payerActorID: "alice"
        )
        #expect(entry.payerDisplayLabel(members: [alice], pools: []) == "由 Alice 付款")
    }

    @Test("M3 payerDisplayLabel 命中显式共用资金池时显示池名")
    func payerDisplayLabelPool() {
        let book = makeBook()
        let pool = SharedPoolAccount(bookID: book.id, name: "家庭共同小荷包", openingBalanceMinor: 100_000)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 5000,
            createdByActorID: "alice",
            sharedPoolID: pool.id
        )
        #expect(entry.payerDisplayLabel(members: [alice], pools: [pool]) == "家庭共同小荷包")
    }

    @Test("M4 payerDisplayLabel 结清流水显示双方脱敏转账文案")
    func payerDisplayLabelSettlement() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .settlement,
            amountMinor: 3000,
            createdByActorID: "bob",
            settlementFromActorID: "bob",
            settlementToActorID: "alice"
        )
        #expect(entry.payerDisplayLabel(members: [alice, bob], pools: []) == "Bob 向 Alice 结清")
    }

    @Test("M5 payerDisplayLabel 未知付款人优雅兜底")
    func payerDisplayLabelUnknown() {
        let book = makeBook()
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 100,
            createdByActorID: "ghost",
            payerActorID: "ghost"
        )
        #expect(entry.payerDisplayLabel(members: [], pools: []) == "未知付款人")
    }

    @Test("M6 已退出与已移出成员区分墓碑状态文案")
    func inactiveMemberDisplayName() {
        let active = makeMember("alice", name: "Alice", role: .owner, status: .active)
        let left = makeMember("bob", name: "Bob", role: .member, status: .left)
        let removed = makeMember("carol", name: "Carol", role: .member, status: .removed)
        #expect(active.displayNameWithStatus == "Alice")
        #expect(left.displayNameWithStatus == "Bob（已退出）")
        #expect(removed.displayNameWithStatus == "Carol（已移出）")
    }

    @Test("M7 SharedLedgerLocalStore 完整读写往返且绝对不触碰 ledger.json")
    func localStoreRoundTripDoesNotTouchLedgerJSON() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let ledgerURL = dir.appendingPathComponent("ledger.json")
        let sentinel = Data("{\"schemaVersion\":45,\"sentinel\":true}".utf8)
        try sentinel.write(to: ledgerURL)
        let hashBefore = SHA256.hash(data: try Data(contentsOf: ledgerURL))

        let localStore = SharedLedgerLocalStore(baseDirectory: dir)
        let book = makeBook(mode: .family)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let pool = SharedPoolAccount(bookID: book.id, name: "生活费池", openingBalanceMinor: 50_000, createdAt: Self.fixedDate, updatedAt: Self.fixedDate)
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 8_800,
            date: Self.fixedDate,
            categoryName: "日用",
            note: "纸巾",
            createdByActorID: "alice",
            payerActorID: "alice"
        )
        let state = SharedLedgerBookState(book: book, members: [alice], pools: [pool], entries: [entry])
        try localStore.saveBookState(state)

        let loaded = try localStore.loadBookState(bookID: book.id)
        #expect(loaded == state)
        #expect(try localStore.listBooks().map(\.id) == [book.id])

        let hashAfter = SHA256.hash(data: try Data(contentsOf: ledgerURL))
        #expect(hashBefore == hashAfter)
    }

    @Test("M8 LocalSharedAccountLink 仅存入 local-links.json 且不污染 state.json")
    func localLinksIsolatedFromStateJSON() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let localStore = SharedLedgerLocalStore(baseDirectory: dir)
        let book = makeBook()
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 10_000,
            date: Self.fixedDate,
            createdByActorID: "alice",
            payerActorID: "alice"
        )
        try localStore.saveBookState(SharedLedgerBookState(book: book, entries: [entry]))

        let personalAccountID = UUID()
        let link = LocalSharedAccountLink(
            sharedBookID: book.id,
            sharedEntryID: entry.id,
            personalAccountID: personalAccountID,
            updatedAt: Self.fixedDate
        )
        try localStore.setLocalAccountLink(link)

        let stateURL = localStore.rootDirectory
            .appendingPathComponent(book.id.uuidString)
            .appendingPathComponent("state.json")
        let stateJSON = String(decoding: try Data(contentsOf: stateURL), as: UTF8.self)
        #expect(!stateJSON.contains(personalAccountID.uuidString))

        #expect(try localStore.loadLocalAccountLinks() == [link])
        try localStore.removeLocalAccountLink(sharedEntryID: entry.id)
        #expect(try localStore.loadLocalAccountLinks().isEmpty)
    }

    @Test("M9 sync-cursor 与 conflicts 独立文件持久化往返")
    func cursorAndConflictsRoundTrip() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let localStore = SharedLedgerLocalStore(baseDirectory: dir)
        let book = makeBook()
        let e1 = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1000, date: Self.fixedDate, createdByActorID: "alice")
        let e2 = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 2000, date: Self.fixedDate, createdByActorID: "alice")
        let conflict = SharedEntryConflict(
            bookID: book.id,
            entryID: e1.id,
            reason: .sameFieldAmountOrSplit,
            localVersion: e1,
            remoteVersion: e2,
            detectedAt: Self.fixedDate
        )
        let cursor = SharedLedgerSyncCursor(
            cursor: "ck-token-001",
            baseSnapshots: [e1.id.uuidString: e1],
            pendingUploadEntryIDs: [e1.id]
        )

        try localStore.saveSyncCursor(cursor, bookID: book.id)
        try localStore.saveConflicts([conflict], bookID: book.id)
        #expect(try localStore.loadSyncCursor(bookID: book.id) == cursor)
        #expect(try localStore.loadConflicts(bookID: book.id) == [conflict])
    }

    // MARK: - P · 权限矩阵与阶段一「谁记谁改」（9 项）

    @Test("P1 四角色创建流水权限：owner/admin/member 允许，viewer 拒绝")
    func createEntryRoleMatrix() {
        let book = makeBook()
        #expect(SharedLedgerPermissionEvaluator.canCreateEntry(actorID: "o", member: makeMember("o", name: "O", role: .owner), book: book))
        #expect(SharedLedgerPermissionEvaluator.canCreateEntry(actorID: "a", member: makeMember("a", name: "A", role: .admin), book: book))
        #expect(SharedLedgerPermissionEvaluator.canCreateEntry(actorID: "m", member: makeMember("m", name: "M", role: .member), book: book))
        #expect(!SharedLedgerPermissionEvaluator.canCreateEntry(actorID: "v", member: makeMember("v", name: "V", role: .viewer), book: book))
    }

    @Test("P2 阶段一谁记谁改：owner 与 admin 均不可编辑或删除他人创建的流水")
    func stageOneStrictAuthorOwnership() {
        let book = makeBook(mode: .family)
        let owner = makeMember("alice", name: "Alice", role: .owner)
        let admin = makeMember("bob", name: "Bob", role: .admin)
        let member = makeMember("carol", name: "Carol", role: .member)
        let carolEntry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 500, createdByActorID: "carol")

        #expect(SharedLedgerPermissionEvaluator.canEditEntry(actorID: "carol", member: member, entry: carolEntry, book: book))
        #expect(SharedLedgerPermissionEvaluator.canDeleteEntry(actorID: "carol", member: member, entry: carolEntry, book: book))

        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "alice", member: owner, entry: carolEntry, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canDeleteEntry(actorID: "alice", member: owner, entry: carolEntry, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "bob", member: admin, entry: carolEntry, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canDeleteEntry(actorID: "bob", member: admin, entry: carolEntry, book: book))
    }

    @Test("P3 归档或本机只读快照禁止一切写操作")
    func archivedAndReadOnlySnapshotBlockWrites() {
        let archived = makeBook(isArchived: true)
        let readOnly = makeBook(isLocalReadOnlySnapshot: true)
        let owner = makeMember("alice", name: "Alice", role: .owner)
        let eArchived = SharedLedgerEntry(bookID: archived.id, kind: .expense, amountMinor: 100, createdByActorID: "alice")
        let eReadOnly = SharedLedgerEntry(bookID: readOnly.id, kind: .expense, amountMinor: 100, createdByActorID: "alice")

        #expect(!SharedLedgerPermissionEvaluator.canCreateEntry(actorID: "alice", member: owner, book: archived))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "alice", member: owner, entry: eArchived, book: archived))
        #expect(!SharedLedgerPermissionEvaluator.canManageBookSettings(member: owner, book: archived))

        #expect(!SharedLedgerPermissionEvaluator.canCreateEntry(actorID: "alice", member: owner, book: readOnly))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "alice", member: owner, entry: eReadOnly, book: readOnly))
        #expect(!SharedLedgerPermissionEvaluator.canChangeModeOrDissolve(member: owner, book: readOnly))
    }

    @Test("P4 已删除流水不可再次编辑或删除")
    func deletedEntryCannotBeEdited() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let deleted = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 100, createdByActorID: "alice", isDeleted: true)
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "alice", member: alice, entry: deleted, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canDeleteEntry(actorID: "alice", member: alice, entry: deleted, book: book))
    }

    @Test("P5 管理成员与模式/解散权限矩阵")
    func manageBookAndMembersMatrix() {
        let book = makeBook()
        let owner = makeMember("o", name: "O", role: .owner)
        let admin1 = makeMember("a1", name: "A1", role: .admin)
        let admin2 = makeMember("a2", name: "A2", role: .admin)
        let member = makeMember("m", name: "M", role: .member)
        let viewer = makeMember("v", name: "V", role: .viewer)

        #expect(SharedLedgerPermissionEvaluator.canManageBookSettings(member: owner, book: book))
        #expect(SharedLedgerPermissionEvaluator.canManageBookSettings(member: admin1, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canManageBookSettings(member: member, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canManageBookSettings(member: viewer, book: book))

        #expect(SharedLedgerPermissionEvaluator.canManageMembers(actor: owner, target: admin1, book: book))
        #expect(SharedLedgerPermissionEvaluator.canManageMembers(actor: admin1, target: member, book: book))
        #expect(SharedLedgerPermissionEvaluator.canManageMembers(actor: admin1, target: viewer, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canManageMembers(actor: admin1, target: admin2, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canManageMembers(actor: admin1, target: owner, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canManageMembers(actor: member, target: viewer, book: book))

        #expect(SharedLedgerPermissionEvaluator.canChangeModeOrDissolve(member: owner, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canChangeModeOrDissolve(member: admin1, book: book))
    }

    @Test("P6 成员查看权限覆盖活跃与墓碑快照")
    func viewPermissionIncludesTombstones() {
        #expect(SharedLedgerPermissionEvaluator.canView(member: makeMember("a", name: "A", role: .member, status: .active)))
        #expect(SharedLedgerPermissionEvaluator.canView(member: makeMember("b", name: "B", role: .member, status: .left)))
        #expect(SharedLedgerPermissionEvaluator.canView(member: makeMember("c", name: "C", role: .member, status: .removed)))
    }

    @Test("P7 移出成员保留墓碑快照与历史署名不物理删除")
    func removeMemberPreservesTombstone() {
        let book = makeBook(mode: .family)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let entry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 2000, createdByActorID: "bob", payerActorID: "bob")
        let state = SharedLedgerBookState(book: book, members: [alice, bob], entries: [entry])

        let result = SharedLedgerMemberLifecycle.removeOrLeaveMember(
            actorID: "alice",
            targetActorID: "bob",
            in: state,
            isSelfLeave: false,
            now: Self.fixedDate.addingTimeInterval(600)
        )
        guard case .success(let updated) = result else {
            Issue.record("Expected removal to succeed")
            return
        }
        #expect(updated.members.count == 2)
        let removedBob = updated.members.first { $0.actorID == "bob" }
        #expect(removedBob?.status == .removed)
        #expect(removedBob?.displayNameWithStatus == "Bob（已移出）")
        #expect(updated.entries.first?.payerDisplayLabel(members: updated.members, pools: []) == "由 Bob（已移出） 付款")
    }

    @Test("P8 activity 模式存在未结清余额时默认阻断移出，强制确认可放行")
    func unsettledBalanceBlocksRemovalUnlessForced() {
        let book = makeBook(mode: .activity)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let dinner = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 10_000,
            createdByActorID: "alice",
            payerActorID: "alice",
            splitMode: .equalAll,
            splitAllocations: [
                SharedSplitAllocation(actorID: "alice", amountMinor: 5_000),
                SharedSplitAllocation(actorID: "bob", amountMinor: 5_000)
            ]
        )
        let state = SharedLedgerBookState(book: book, members: [alice, bob], entries: [dinner])

        let blocked = SharedLedgerMemberLifecycle.removeOrLeaveMember(
            actorID: "alice",
            targetActorID: "bob",
            in: state,
            isSelfLeave: false,
            forceWithUnsettledBalance: false
        )
        #expect(blocked == .failure(.unsettledBalanceBlocked(amountMinor: -5_000)))

        let forced = SharedLedgerMemberLifecycle.removeOrLeaveMember(
            actorID: "alice",
            targetActorID: "bob",
            in: state,
            isSelfLeave: false,
            forceWithUnsettledBalance: true
        )
        guard case .success(let updated) = forced else {
            Issue.record("Expected forced removal to succeed")
            return
        }
        #expect(updated.members.first { $0.actorID == "bob" }?.status == .removed)
    }

    @Test("P9 被移出成员本机账本可一键切换为只读历史快照")
    func markBookAsLocalReadOnlySnapshot() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let localStore = SharedLedgerLocalStore(baseDirectory: dir)
        let book = makeBook()
        let bob = makeMember("bob", name: "Bob", role: .member)
        try localStore.saveBookState(SharedLedgerBookState(book: book, members: [bob]))
        try localStore.markBookAsLocalReadOnlySnapshot(bookID: book.id, now: Self.fixedDate)

        let loaded = try localStore.loadBookState(bookID: book.id)!
        #expect(loaded.book.isLocalReadOnlySnapshot == true)
        #expect(!SharedLedgerPermissionEvaluator.canCreateEntry(actorID: "bob", member: bob, book: loaded.book))
    }

    // MARK: - A · AA 分摊精度与最小转账路径（10 项）

    @Test("A1 全员均摊 100.00 / 3 整数最大余数法零误差")
    func equalAllSplitHundredByThree() {
        let res = SharedLedgerSplitEngine.allocate(
            totalMinor: 10_000,
            mode: .equalAll,
            activeMemberIDs: ["charlie", "alice", "bob"]
        )
        guard case .success(let items) = res else {
            Issue.record("Expected split success")
            return
        }
        #expect(items.map(\.amountMinor).reduce(0, +) == 10_000)
        // 余数相同按 actorID ASC：alice 得 3334，bob/charlie 得 3333
        #expect(items == [
            SharedSplitAllocation(actorID: "alice", amountMinor: 3334),
            SharedSplitAllocation(actorID: "bob", amountMinor: 3333),
            SharedSplitAllocation(actorID: "charlie", amountMinor: 3333)
        ])
    }

    @Test("A2 极小金额 0.01 / 3 确定性分配给首位成员")
    func equalAllOneCentByThree() {
        let res = SharedLedgerSplitEngine.allocate(
            totalMinor: 1,
            mode: .equalAll,
            activeMemberIDs: ["b", "a", "c"]
        )
        guard case .success(let items) = res else {
            Issue.record("Expected split success")
            return
        }
        #expect(items == [
            SharedSplitAllocation(actorID: "a", amountMinor: 1),
            SharedSplitAllocation(actorID: "b", amountMinor: 0),
            SharedSplitAllocation(actorID: "c", amountMinor: 0)
        ])
    }

    @Test("A3 指定成员均摊只涵盖选中成员")
    func equalSelectedSplit() {
        let res = SharedLedgerSplitEngine.allocate(
            totalMinor: 5_000,
            mode: .equalSelected(actorIDs: ["bob", "carol"]),
            activeMemberIDs: ["alice", "bob", "carol"]
        )
        #expect(res == .success([
            SharedSplitAllocation(actorID: "bob", amountMinor: 2_500),
            SharedSplitAllocation(actorID: "carol", amountMinor: 2_500)
        ]))
    }

    @Test("A4 按权重份数分摊（最大余数优先）")
    func weightedSplitLargestRemainder() {
        // 100 分按 1 : 2 : 3 分摊 => 16.67, 33.33, 50.00
        let res = SharedLedgerSplitEngine.allocate(
            totalMinor: 100,
            mode: .weighted(shares: [
                SharedMemberShare(actorID: "a", weight: 1),
                SharedMemberShare(actorID: "b", weight: 2),
                SharedMemberShare(actorID: "c", weight: 3)
            ]),
            activeMemberIDs: ["a", "b", "c"]
        )
        #expect(res == .success([
            SharedSplitAllocation(actorID: "a", amountMinor: 17),
            SharedSplitAllocation(actorID: "b", amountMinor: 33),
            SharedSplitAllocation(actorID: "c", amountMinor: 50)
        ]))
    }

    @Test("A5 按权重超大金额分摊无 Int64 溢出且恒等零误差")
    func weightedSplitHugeAmountNoOverflow() {
        let total: Int64 = 100_000_000_000_000 // 1万亿元（分）
        let res = SharedLedgerSplitEngine.allocate(
            totalMinor: total,
            mode: .weighted(shares: [
                SharedMemberShare(actorID: "a", weight: 7),
                SharedMemberShare(actorID: "b", weight: 13),
                SharedMemberShare(actorID: "c", weight: 29)
            ]),
            activeMemberIDs: ["a", "b", "c"]
        )
        guard case .success(let items) = res else {
            Issue.record("Expected overflow-safe split success")
            return
        }
        #expect(items.reduce(Int64(0)) { $0 + $1.amountMinor } == total)
    }

    @Test("A6 精确金额校验：一致放行，不匹配或非法值拦截")
    func exactAmountsValidation() {
        let ok = SharedLedgerSplitEngine.allocate(
            totalMinor: 1000,
            mode: .exactAmounts(items: [
                SharedExactAllocation(actorID: "b", amountMinor: 400),
                SharedExactAllocation(actorID: "a", amountMinor: 600)
            ]),
            activeMemberIDs: ["a", "b"]
        )
        #expect(ok == .success([
            SharedSplitAllocation(actorID: "a", amountMinor: 600),
            SharedSplitAllocation(actorID: "b", amountMinor: 400)
        ]))

        let mismatch = SharedLedgerSplitEngine.allocate(
            totalMinor: 1000,
            mode: .exactAmounts(items: [
                SharedExactAllocation(actorID: "a", amountMinor: 600),
                SharedExactAllocation(actorID: "b", amountMinor: 399)
            ]),
            activeMemberIDs: ["a", "b"]
        )
        #expect(mismatch == .failure(.exactAmountMismatch(expected: 1000, actual: 999)))

        let badWeight = SharedLedgerSplitEngine.allocate(
            totalMinor: 1000,
            mode: .weighted(shares: [SharedMemberShare(actorID: "a", weight: 0)]),
            activeMemberIDs: ["a"]
        )
        #expect(badWeight == .failure(.invalidWeight))
    }

    @Test("A7 两人与三人闭环债务化简")
    func simplifyDebtsTwoAndThreePeople() {
        let balances = [
            SharedMemberBalance(actorID: "alice", paidMinor: 30_000, owedMinor: 10_000, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: 20_000),
            SharedMemberBalance(actorID: "bob", paidMinor: 0, owedMinor: 10_000, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: -10_000),
            SharedMemberBalance(actorID: "carol", paidMinor: 0, owedMinor: 10_000, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: -10_000)
        ]
        let transfers = SharedLedgerSettlementEngine.simplifyDebts(balances: balances)
        #expect(transfers.count == 2)
        #expect(transfers == [
            SharedSettlementTransfer(fromActorID: "bob", toActorID: "alice", amountMinor: 10_000),
            SharedSettlementTransfer(fromActorID: "carol", toActorID: "alice", amountMinor: 10_000)
        ])
    }

    @Test("A8 五人复杂债务化简笔数 <= N-1 且零和守恒")
    func simplifyDebtsFivePeopleBound() {
        let balances = [
            SharedMemberBalance(actorID: "m1", paidMinor: 0, owedMinor: 0, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: 15_000),
            SharedMemberBalance(actorID: "m2", paidMinor: 0, owedMinor: 0, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: 5_000),
            SharedMemberBalance(actorID: "m3", paidMinor: 0, owedMinor: 0, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: -8_000),
            SharedMemberBalance(actorID: "m4", paidMinor: 0, owedMinor: 0, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: -7_000),
            SharedMemberBalance(actorID: "m5", paidMinor: 0, owedMinor: 0, settlementSentMinor: 0, settlementReceivedMinor: 0, netMinor: -5_000)
        ]
        let transfers = SharedLedgerSettlementEngine.simplifyDebts(balances: balances)
        #expect(transfers.count <= 4)
        #expect(transfers.reduce(Int64(0)) { $0 + $1.amountMinor } == 20_000)
    }

    @Test("A9 共用资金池支付不产生个人垫付债权")
    func poolExpenseDoesNotCreatePersonalCredit() {
        let book = makeBook(mode: .activity)
        let pool = SharedPoolAccount(bookID: book.id, name: "公费池", openingBalanceMinor: 50_000)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 12_000,
            createdByActorID: "alice",
            sharedPoolID: pool.id
        )
        let state = SharedLedgerBookState(book: book, members: [alice, bob], pools: [pool], entries: [entry])
        let balances = SharedLedgerSettlementEngine.memberBalances(in: state)
        #expect(balances.allSatisfy { $0.paidMinor == 0 && $0.netMinor == 0 })

        let summary = SharedLedgerSettlementEngine.bookFlowSummary(in: state)
        #expect(summary.totalExpenseMinor == 12_000)
        #expect(summary.poolBalancesMinor[pool.id] == 38_000)
    }

    @Test("A10 settlement 结清冲抵净额，且严格不计入支出或收入统计")
    func settlementOffsetsNetWithoutPollutingFlowSummary() {
        let book = makeBook(mode: .activity)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let expense = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 10_000,
            createdByActorID: "alice",
            payerActorID: "alice",
            splitAllocations: [
                SharedSplitAllocation(actorID: "alice", amountMinor: 5_000),
                SharedSplitAllocation(actorID: "bob", amountMinor: 5_000)
            ]
        )
        let settle = SharedLedgerEntry(
            bookID: book.id,
            kind: .settlement,
            amountMinor: 5_000,
            createdByActorID: "bob",
            settlementFromActorID: "bob",
            settlementToActorID: "alice"
        )
        let state = SharedLedgerBookState(book: book, members: [alice, bob], entries: [expense, settle])
        let balances = SharedLedgerSettlementEngine.memberBalances(in: state)
        #expect(balances.allSatisfy { $0.netMinor == 0 })
        #expect(SharedLedgerSettlementEngine.simplifyDebts(balances: balances).isEmpty)

        let summary = SharedLedgerSettlementEngine.bookFlowSummary(in: state)
        #expect(summary.totalExpenseMinor == 10_000)
        #expect(summary.totalIncomeMinor == 0)
        #expect(summary.netFlowMinor == -10_000)
    }

    // MARK: - C · 多端离线合并与冲突隔离（9 项）

    @Test("C1 同账号多设备修改不同非核心字段自动三路合并")
    func threeWayMergeDisjointNonCoreFields() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let base = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 5_000,
            date: Self.fixedDate,
            categoryName: "餐饮",
            note: "午餐",
            createdByActorID: "alice",
            revision: 1,
            payerActorID: "alice"
        )
        var local = base
        local.note = "拉面午餐"
        local.revision = 2
        local.updatedAt = Self.fixedDate.addingTimeInterval(60)
        local.fieldModifiedAt["note"] = local.updatedAt

        var remote = base
        remote.categoryName = "三餐"
        remote.revision = 2
        remote.updatedAt = Self.fixedDate.addingTimeInterval(120)
        remote.fieldModifiedAt["categoryName"] = remote.updatedAt

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [local],
            remote: [remote],
            baseSnapshots: [base.id: base],
            members: [alice],
            book: book,
            now: Self.fixedDate.addingTimeInterval(200)
        )
        #expect(result.conflicts.isEmpty)
        #expect(result.mergedEntries.count == 1)
        #expect(result.mergedEntries[0].note == "拉面午餐")
        #expect(result.mergedEntries[0].categoryName == "三餐")
        #expect(result.mergedEntries[0].revision == 3)
    }

    @Test("C2 同字段核心财务金额冲突严禁 LWW 静默覆盖")
    func coreAmountConflictIsolated() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 5_000, createdByActorID: "alice", revision: 1, payerActorID: "alice")
        var local = base
        local.amountMinor = 5_200
        local.baseAmountMinor = 5_200
        local.revision = 2
        var remote = base
        remote.amountMinor = 5_500
        remote.baseAmountMinor = 5_500
        remote.revision = 2

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [local],
            remote: [remote],
            baseSnapshots: [base.id: base],
            members: [alice],
            book: book
        )
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].reason == .sameFieldAmountOrSplit)
        #expect(result.mergedEntries.first?.amountMinor == 5_000)
    }

    @Test("C3 编辑与删除并发分歧触发 editVsDelete 冲突隔离")
    func editVsDeleteConflict() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 3_000, createdByActorID: "alice", revision: 1)
        var local = base
        local.note = "补备注"
        local.revision = 2
        var remote = base
        remote.isDeleted = true
        remote.revision = 2

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [local],
            remote: [remote],
            baseSnapshots: [base.id: base],
            members: [alice],
            book: book
        )
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].reason == .editVsDelete)
    }

    @Test("C4 已降级为 viewer 的迟到新增写入被归入 unauthorizedLateWrite")
    func viewerLateWriteRejected() {
        let book = makeBook()
        let bobViewer = makeMember("bob", name: "Bob", role: .viewer)
        let lateEntry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 9_900, createdByActorID: "bob")

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [],
            remote: [lateEntry],
            baseSnapshots: [:],
            members: [bobViewer],
            book: book
        )
        #expect(result.mergedEntries.isEmpty)
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].reason == .unauthorizedLateWrite)
    }

    @Test("C5 已移出成员的迟到修改被拦截且不污染本地主状态")
    func removedMemberLateEditRejected() {
        let book = makeBook()
        let bobRemoved = makeMember("bob", name: "Bob", role: .member, status: .removed)
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1_000, createdByActorID: "bob", revision: 1)
        var tampered = base
        tampered.amountMinor = 9_000
        tampered.revision = 2

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [base],
            remote: [tampered],
            baseSnapshots: [base.id: base],
            members: [bobRemoved],
            book: book
        )
        #expect(result.mergedEntries == [base])
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].reason == .unauthorizedLateWrite)
    }

    @Test("C6 阶段一跨作者远端改写被归入 unauthorizedLateWrite")
    func crossAuthorRemoteEditRejected() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1_000, createdByActorID: "bob", revision: 1)
        var aliceModified = base
        aliceModified.note = "所有者改"
        aliceModified.lastModifiedByActorID = "alice"
        aliceModified.revision = 2

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [base],
            remote: [aliceModified],
            baseSnapshots: [base.id: base],
            members: [alice, bob],
            book: book
        )
        #expect(result.mergedEntries == [base])
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].reason == .unauthorizedLateWrite)
    }

    @Test("C7 合并引擎满足交换律与幂等性")
    func mergeCommutativityAndIdempotency() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 2_000, date: Self.fixedDate, categoryName: "餐饮", note: "A", createdByActorID: "alice", revision: 1)
        var left = base
        left.note = "B"
        left.revision = 2
        left.updatedAt = Self.fixedDate.addingTimeInterval(10)
        var right = base
        right.categoryName = "交通"
        right.revision = 2
        right.updatedAt = Self.fixedDate.addingTimeInterval(20)

        let ab = SharedLedgerSyncMergeEngine.merge(local: [left], remote: [right], baseSnapshots: [base.id: base], members: [alice], book: book)
        let ba = SharedLedgerSyncMergeEngine.merge(local: [right], remote: [left], baseSnapshots: [base.id: base], members: [alice], book: book)
        #expect(ab.mergedEntries == ba.mergedEntries)
        #expect(ab.conflicts.isEmpty && ba.conflicts.isEmpty)

        // 幂等性
        let idem = SharedLedgerSyncMergeEngine.merge(
            local: ab.mergedEntries,
            remote: ab.mergedEntries,
            baseSnapshots: ab.newBaseSnapshots,
            members: [alice],
            book: book
        )
        #expect(idem.mergedEntries == ab.mergedEntries)
        #expect(idem.conflicts.isEmpty)
    }

    @Test("C8 单侧修改直接采纳无需冲突隔离")
    func singleSideModificationAdopted() {
        let book = makeBook()
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1_000, createdByActorID: "alice", revision: 1)
        var remote = base
        remote.amountMinor = 1_500
        remote.baseAmountMinor = 1_500
        remote.revision = 2

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [base],
            remote: [remote],
            baseSnapshots: [base.id: base],
            members: [alice],
            book: book
        )
        #expect(result.conflicts.isEmpty)
        #expect(result.mergedEntries == [remote])
    }

    @Test("C9 冲突三选一解决：保留我的 / 采用对方 / 另存为两笔")
    func conflictResolutionThreeWays() {
        let book = makeBook()
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1_000, createdByActorID: "alice", revision: 1)
        var local = base
        local.amountMinor = 1_200
        local.baseAmountMinor = 1_200
        local.revision = 2
        var remote = base
        remote.amountMinor = 1_800
        remote.baseAmountMinor = 1_800
        remote.revision = 3

        let conflict = SharedEntryConflict(bookID: book.id, entryID: base.id, reason: .sameFieldAmountOrSplit, baseSnapshot: base, localVersion: local, remoteVersion: remote)

        let kept = SharedLedgerSyncMergeEngine.resolveConflict(conflict, resolution: .keepLocal, in: [base])
        #expect(kept.count == 1 && kept[0].amountMinor == 1_200 && kept[0].revision == 4)

        let accepted = SharedLedgerSyncMergeEngine.resolveConflict(conflict, resolution: .acceptRemote, in: [base])
        #expect(accepted.count == 1 && accepted[0].amountMinor == 1_800 && accepted[0].revision == 4)

        let both = SharedLedgerSyncMergeEngine.resolveConflict(conflict, resolution: .keepBothAsCopy, in: [base])
        #expect(both.count == 2)
        #expect(Set(both.map(\.amountMinor)) == [1_200, 1_800])
        #expect(Set(both.map(\.id)).count == 2)
    }

    // MARK: - E · P02 商业化配额与到期降级保护（7 项）

    @Test("E1 defaultConfig 中 sharedLedgers 为 .quotaLimited(1)")
    func sharedLedgersFeatureInitiallyPlanned() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(config.policy(for: .sharedLedgers) == .quotaLimited(freeLimit: 1))
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .sharedLedgers, currentCount: 0, entitlement: .lifetimePro(source: .appStore), config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .sharedLedgers, currentCount: 1, entitlement: .free, config: config) == .locked(feature: .sharedLedgers, freeLimit: 1))
    }

    @Test("E2 受邀加入共享账本永久零门槛放行")
    func joinAlwaysAllowed() {
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerJoin() == .allowed)
    }

    @Test("E3 免费版创建共享账本：第 1 本放行，第 2 本拦截")
    func freeCreateSharedLedgerQuota() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(existingOwnedActiveCount: 0, entitlement: .free, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(existingOwnedActiveCount: 1, entitlement: .free, config: config) == .locked(feature: .sharedLedgers, freeLimit: 1))
    }

    @Test("E4 Pro 创建共享账本无限放行")
    func proCreateSharedLedgerUnlimited() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(existingOwnedActiveCount: 25, entitlement: .lifetimePro(source: .appStore), config: config) == .allowed)
    }

    @Test("E5 成员上限：免费 6 人放行第 7 人拦截；Pro 12 人放行第 13 人拦截")
    func inviteMemberLimits() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 5, ownerEntitlement: .free, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 6, ownerEntitlement: .free, config: config) == .locked(feature: .sharedLedgers, freeLimit: 6))

        let pro = LedgerEntitlementState.lifetimePro(source: .appStore)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 11, ownerEntitlement: pro, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 12, ownerEntitlement: pro, config: config) == .locked(feature: .sharedLedgers, freeLimit: 12))
    }

    @Test("E6 Pro 到期降级保护：历史只读与 AA 结算永不锁死")
    func proExpiryNeverLocksReadOrSettlement() {
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerReadAndSettle() == .allowed)
        // 即使已有 3 本或 6 人，读取/结算依然永久放行，仅拦截继续新增
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(existingOwnedActiveCount: 3, entitlement: .free, config: config) == .locked(feature: .sharedLedgers, freeLimit: 1))
    }

    @Test("E7 旧版无 sharedLedgerQuota 字段的 LedgerMonetizationConfig JSON 向后兼容解码")
    func legacyMonetizationConfigDecodesWithDefaultQuota() throws {
        let legacyJSON = """
        {
          "version": 1,
          "productSlots": [
            {
              "id": "local.apollo.apollocost.pro.yearly.2990",
              "period": "yearly",
              "fallbackPriceDisplay": "¥29.90",
              "isRecommended": true
            }
          ],
          "featurePolicies": {
            "cloudSync": { "planned": {} }
          }
        }
        """
        let decoded = try JSONDecoder().decode(LedgerMonetizationConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.sharedLedgerQuota == .defaultConfig)
        #expect(decoded.sharedLedgerQuota.freeCreatedSharedBooksLimit == 1)
        #expect(decoded.sharedLedgerQuota.freeSharedBookMaxMembers == 6)
        #expect(decoded.sharedLedgerQuota.proSharedBookMaxMembers == 12)
        #expect(decoded.sharedLedgerQuota.familyTierReservedMaxMembers == 20)
        #expect(decoded.sharedLedgerQuota.familySharedRequiresPro == true)
    }

    // MARK: - V2 · 账本类型三枚举、家庭4档权限、AA实时公开、公费池、预算与审计日志（12 项）

    @Test("V1 账本类型三枚举与默认预算周期映射")
    func bookKindAndDefaultBudgetCycles() {
        #expect(LedgerBookKind.personal.chineseTitle == "日常账本")
        #expect(LedgerBookKind.familyShared.chineseTitle == "家庭共享")
        #expect(LedgerBookKind.groupAA.chineseTitle == "AA 共享")
        #expect(SharedBudgetCycle.event.chineseTitle == "活动预算")
        #expect(SharedBudgetCycle.monthly.chineseTitle == "月度预算")
        #expect(SharedBudgetCycle.yearly.chineseTitle == "年度预算")
        #expect(LedgerBookKind.familyShared.defaultSharedBudgetCycle == .monthly)
        #expect(LedgerBookKind.groupAA.defaultSharedBudgetCycle == .event)
    }

    @Test("V2 新版 P02 商业化门禁：家庭共享 Pro 专属、AA 累计含归档限 1 本、受邀免费")
    func v2MonetizationMatrix() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .personal, existingLifetimeGroupAACount: 99, entitlement: .free, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .familyShared, existingLifetimeGroupAACount: 0, entitlement: .free, config: config) == .locked(feature: .sharedLedgers, freeLimit: nil))
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .familyShared, existingLifetimeGroupAACount: 0, entitlement: .lifetimePro(source: .appStore), config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .groupAA, existingLifetimeGroupAACount: 0, entitlement: .free, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .groupAA, existingLifetimeGroupAACount: 1, entitlement: .free, config: config) == .locked(feature: .sharedLedgers, freeLimit: 1))
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .groupAA, existingLifetimeGroupAACount: 5, entitlement: .lifetimePro(source: .appStore), config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerJoin() == .allowed)
    }

    @Test("V3 家庭开放账户 4 档权限：edit 可 CRUD 他人流水，record 仅改删本人，view 仅看，none 不可见")
    func familyAccountFourTierPermissions() {
        let book = SharedLedgerBook(name: "家庭账本", mode: .family, bookKind: .familyShared, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let carol = makeMember("carol", name: "Carol", role: .member)
        let dave = makeMember("dave", name: "Dave", role: .member)

        let familyCard = SharedPoolAccount(
            bookID: book.id,
            name: "家庭生活卡",
            isPublicPool: false,
            memberPermissions: [
                "bob": .edit,
                "carol": .record,
                "dave": .view
            ]
        )
        let hiddenCard = SharedPoolAccount(bookID: book.id, name: "家庭备用卡", isPublicPool: false, defaultMemberPermission: SharedAccountPermission.none, memberPermissions: [:])
        let aliceEntry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 3_000, createdByActorID: "alice", sharedPoolID: familyCard.id)

        #expect(SharedLedgerPermissionEvaluator.canViewAccount(actorID: "bob", member: bob, account: familyCard, book: book))
        #expect(SharedLedgerPermissionEvaluator.canEditEntry(actorID: "bob", member: bob, entry: aliceEntry, book: book, pools: [familyCard]))
        #expect(SharedLedgerPermissionEvaluator.canDeleteEntry(actorID: "bob", member: bob, entry: aliceEntry, book: book, pools: [familyCard]))

        #expect(SharedLedgerPermissionEvaluator.canRecordInAccount(actorID: "carol", member: carol, account: familyCard, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "carol", member: carol, entry: aliceEntry, book: book, pools: [familyCard]))

        #expect(SharedLedgerPermissionEvaluator.canViewAccount(actorID: "dave", member: dave, account: familyCard, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canRecordInAccount(actorID: "dave", member: dave, account: familyCard, book: book))

        #expect(!SharedLedgerPermissionEvaluator.canViewAccount(actorID: "bob", member: bob, account: hiddenCard, book: book))
        #expect(SharedLedgerPermissionEvaluator.canViewAccount(actorID: "alice", member: alice, account: hiddenCard, book: book))
    }

    @Test("V4 AA 个人私卡流水硬红线：即便 owner 也不可编辑/删除他人私卡流水")
    func groupAAPersonalEntryStrictlyOwnerOnly() {
        let book = SharedLedgerBook(name: "冲绳 AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let bobEntry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 5_000, createdByActorID: "bob", payerActorID: "bob")

        #expect(SharedLedgerPermissionEvaluator.canEditEntry(actorID: "bob", member: bob, entry: bobEntry, book: book, pools: []))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "alice", member: alice, entry: bobEntry, book: book, pools: []))
        #expect(!SharedLedgerPermissionEvaluator.canDeleteEntry(actorID: "alice", member: alice, entry: bobEntry, book: book, pools: []))
    }

    @Test("V5 AA 个人账户永远彻底脱敏（决定 3A：绝不向外披露卡名或余额）")
    func personalDisclosureThreeLevelsAndRevoke() {
        let book = SharedLedgerBook(name: "冲绳 AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        var disclosure = SharedPersonalAccountDisclosure(bookID: book.id, ownerActorID: "alice", level: .hidden)
        let entry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 36_000, createdByActorID: "alice", payerActorID: "alice", disclosureID: disclosure.id)

        #expect(entry.payerDisplayLabel(members: [alice], pools: [], disclosures: [disclosure]) == "由 Alice 付款")

        disclosure.apply(level: .nameOnly, accountName: "旅游小荷包", balanceMinor: 700_000, currencyCode: "CNY", now: Self.fixedDate)
        #expect(entry.payerDisplayLabel(members: [alice], pools: [], disclosures: [disclosure]) == "由 Alice 付款")

        disclosure.apply(level: .nameAndLiveBalance, accountName: "旅游小荷包", balanceMinor: 700_000, currencyCode: "CNY", now: Self.fixedDate)
        #expect(entry.payerDisplayLabel(members: [alice], pools: [], disclosures: [disclosure]) == "由 Alice 付款")
    }

    @Test("V6 AA 公费池 3 档写编策略")
    func groupAAPublicPoolPolicies() {
        let book = SharedLedgerBook(name: "冲绳 AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let carol = makeMember("carol", name: "Carol", role: .member)

        let adminOnlyPool = SharedPoolAccount(bookID: book.id, name: "公费池", isPublicPool: true, poolPolicy: .adminOnly)
        #expect(SharedLedgerPermissionEvaluator.canViewAccount(actorID: "bob", member: bob, account: adminOnlyPool, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canRecordInAccount(actorID: "bob", member: bob, account: adminOnlyPool, book: book))
        #expect(SharedLedgerPermissionEvaluator.canRecordInAccount(actorID: "alice", member: alice, account: adminOnlyPool, book: book))

        let designatedPool = SharedPoolAccount(bookID: book.id, name: "公费池", isPublicPool: true, memberPermissions: ["bob": .edit], poolPolicy: .designatedManagers)
        let carolPoolEntry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 2_000, createdByActorID: "carol", sharedPoolID: designatedPool.id)
        #expect(SharedLedgerPermissionEvaluator.canEditEntry(actorID: "bob", member: bob, entry: carolPoolEntry, book: book, pools: [designatedPool]))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "carol", member: carol, entry: SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1_000, createdByActorID: "bob", sharedPoolID: designatedPool.id), book: book, pools: [designatedPool]))
    }

    @Test("V7 公费池注资与余款退回严格不计入支出/收入与预算")
    func poolTransferAndRefundExcludedFromExpenseAndBudget() {
        let book = SharedLedgerBook(name: "冲绳 AA", mode: .activity, bookKind: .groupAA, budgetCycle: .event, monthlyBudgetMinor: 100_000, ownerActorID: "alice")
        let pool = SharedPoolAccount(bookID: book.id, name: "冲绳公费池", openingBalanceMinor: 0, isPublicPool: true)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)

        let topupA = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 50_000, createdByActorID: "alice", payerActorID: "alice", sharedPoolID: pool.id)
        let topupB = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 50_000, createdByActorID: "bob", payerActorID: "bob", sharedPoolID: pool.id)
        let spend = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 60_000, createdByActorID: "alice", sharedPoolID: pool.id, splitAllocations: [
            SharedSplitAllocation(actorID: "alice", amountMinor: 30_000),
            SharedSplitAllocation(actorID: "bob", amountMinor: 30_000)
        ])
        let refundA = SharedLedgerEntry(bookID: book.id, kind: .poolRefund, amountMinor: 20_000, createdByActorID: "alice", sharedPoolID: pool.id, settlementToActorID: "alice")
        let state = SharedLedgerBookState(book: book, members: [alice, bob], pools: [pool], entries: [topupA, topupB, spend, refundA])

        let summary = SharedLedgerSettlementEngine.bookFlowSummary(in: state)
        #expect(summary.totalExpenseMinor == 60_000)
        #expect(summary.totalIncomeMinor == 0)
        #expect(summary.poolBalancesMinor[pool.id] == 20_000)

        let budget = SharedLedgerSettlementEngine.evaluateBudget(in: state)
        #expect(budget?.spentMinor == 60_000)
        #expect(budget?.percentUsed == 60)
        #expect(budget?.alertLevel == .healthy)
    }

    @Test("V8 公费池余款退回 3 种算法整数分恒等零误差")
    func poolRefundModesExact() {
        let book = SharedLedgerBook(name: "冲绳 AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let pool = SharedPoolAccount(bookID: book.id, name: "公费池", openingBalanceMinor: 0, isPublicPool: true)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let topupA = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 60_000, createdByActorID: "alice", payerActorID: "alice", sharedPoolID: pool.id)
        let topupB = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 30_000, createdByActorID: "bob", payerActorID: "bob", sharedPoolID: pool.id)
        let spend = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 30_000, createdByActorID: "alice", sharedPoolID: pool.id, splitAllocations: [
            SharedSplitAllocation(actorID: "alice", amountMinor: 15_000),
            SharedSplitAllocation(actorID: "bob", amountMinor: 15_000)
        ])
        let state = SharedLedgerBookState(book: book, members: [alice, bob], pools: [pool], entries: [topupA, topupB, spend])
        // 公费池余款 60_000
        if case .success(let ratioItems) = SharedLedgerSettlementEngine.planPoolRefund(poolID: pool.id, mode: .byContributionRatio, state: state) {
            #expect(ratioItems.reduce(Int64(0)) { $0 + $1.amountMinor } == 60_000)
            #expect(ratioItems.first { $0.actorID == "alice" }?.amountMinor == 40_000)
            #expect(ratioItems.first { $0.actorID == "bob" }?.amountMinor == 20_000)
        } else {
            Issue.record("Expected byContributionRatio success")
        }

        if case .success(let equalItems) = SharedLedgerSettlementEngine.planPoolRefund(poolID: pool.id, mode: .equalMembers, state: state) {
            #expect(equalItems.allSatisfy { $0.amountMinor == 30_000 })
        } else {
            Issue.record("Expected equalMembers success")
        }

        if case .success(let diffItems) = SharedLedgerSettlementEngine.planPoolRefund(poolID: pool.id, mode: .byNetContributionDiff, state: state) {
            #expect(diffItems.reduce(Int64(0)) { $0 + $1.amountMinor } == 60_000)
            // 水桶削峰：Alice 注资 600、Bob 注资 300，余款 600 => 先削 Alice 300 拉平至 300，剩 300 均分（各 150）=> Alice 450, Bob 150
            #expect(diffItems.first { $0.actorID == "alice" }?.amountMinor == 45_000)
            #expect(diffItems.first { $0.actorID == "bob" }?.amountMinor == 15_000)
        } else {
            Issue.record("Expected byNetContributionDiff success")
        }
    }

    // MARK: - V3 · 审计收口新增回归测试（1C / 2A / 3A / 4B / 5A + 全部 P0/P1）

    @Test("V3-01 水桶削峰不退给未注资者且防只注资不分摊造假债")
    func waterFillingRefundNeverPaysNonContributorOrCreatesFakeDebt() {
        let book = SharedLedgerBook(name: "冲绳 AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let pool = SharedPoolAccount(bookID: book.id, name: "公费池", openingBalanceMinor: 0, isPublicPool: true)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let carol = makeMember("carol", name: "Carol", role: .member)

        let aliceFlight = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 300_000, createdByActorID: "alice", payerActorID: "alice", splitAllocations: [
            SharedSplitAllocation(actorID: "alice", amountMinor: 100_000),
            SharedSplitAllocation(actorID: "bob", amountMinor: 100_000),
            SharedSplitAllocation(actorID: "carol", amountMinor: 100_000)
        ])
        let bobTopup = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 60_000, createdByActorID: "bob", payerActorID: "bob", sharedPoolID: pool.id)
        let carolTopup = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 60_000, createdByActorID: "carol", payerActorID: "carol", sharedPoolID: pool.id)
        let state = SharedLedgerBookState(book: book, members: [alice, bob, carol], pools: [pool], entries: [aliceFlight, bobTopup, carolTopup])

        guard case .success(let refunds) = SharedLedgerSettlementEngine.planPoolRefund(poolID: pool.id, mode: .byNetContributionDiff, state: state) else {
            Issue.record("Expected refund success"); return
        }
        // Alice 未向公费池注资，绝不退公费给 Alice
        #expect(refunds.first { $0.actorID == "alice" } == nil)
        #expect(refunds.first { $0.actorID == "bob" }?.amountMinor == 60_000)
        #expect(refunds.first { $0.actorID == "carol" }?.amountMinor == 60_000)
    }

    @Test("V3-02 公费池收入冲减保证退余款后零和守恒且不锁死退群")
    func poolIncomeOffsetsOwedAndPreservesZeroSum() {
        let book = SharedLedgerBook(name: "冲绳 AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let pool = SharedPoolAccount(bookID: book.id, name: "公费池", openingBalanceMinor: 0, isPublicPool: true)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let income = SharedLedgerEntry(bookID: book.id, kind: .income, amountMinor: 50_000, createdByActorID: "alice", sharedPoolID: pool.id)
        let refundA = SharedLedgerEntry(bookID: book.id, kind: .poolRefund, amountMinor: 25_000, createdByActorID: "alice", sharedPoolID: pool.id, settlementToActorID: "alice")
        let refundB = SharedLedgerEntry(bookID: book.id, kind: .poolRefund, amountMinor: 25_000, createdByActorID: "alice", sharedPoolID: pool.id, settlementToActorID: "bob")
        let state = SharedLedgerBookState(book: book, members: [alice, bob], pools: [pool], entries: [income, refundA, refundB])

        let balances = SharedLedgerSettlementEngine.memberBalances(in: state)
        #expect(balances.allSatisfy { $0.netMinor == 0 })
        #expect(SharedLedgerSettlementEngine.preSettlementPoolCheck(in: state).needsStepOne == false)
    }

    @Test("V3-03 byContributionRatio 消除 UUID 排序依赖")
    func contributionRatioOrderIndependent() {
        let book = SharedLedgerBook(name: "AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let pool = SharedPoolAccount(bookID: book.id, name: "公费池", openingBalanceMinor: 0, isPublicPool: true)
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        // 刻意把 refund 排在 transfer 前面模拟 UUID 乱序
        let refundA = SharedLedgerEntry(bookID: book.id, kind: .poolRefund, amountMinor: 40_000, createdByActorID: "alice", sharedPoolID: pool.id, settlementToActorID: "alice")
        let topupA = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 60_000, createdByActorID: "alice", payerActorID: "alice", sharedPoolID: pool.id)
        let topupB = SharedLedgerEntry(bookID: book.id, kind: .poolTransfer, amountMinor: 20_000, createdByActorID: "bob", payerActorID: "bob", sharedPoolID: pool.id)
        let state = SharedLedgerBookState(book: book, members: [alice, bob], pools: [pool], entries: [refundA, topupA, topupB])

        guard case .success(let items) = SharedLedgerSettlementEngine.planPoolRefund(poolID: pool.id, mode: .byContributionRatio, state: state) else {
            Issue.record("Expected refund success"); return
        }
        // Alice 净注资 20_000，Bob 净注资 20_000 => 1:1 均分剩余 40_000
        #expect(items.first { $0.actorID == "alice" }?.amountMinor == 20_000)
        #expect(items.first { $0.actorID == "bob" }?.amountMinor == 20_000)
    }

    @Test("V3-04 SharedLedgerCurrency 零小数 JPY/KRW 解析与展示")
    func zeroDecimalCurrencySupport() {
        #expect(SharedLedgerCurrency.decimalDigits(for: "JPY") == 0)
        #expect(SharedLedgerCurrency.decimalDigits(for: "KRW") == 0)
        #expect(SharedLedgerCurrency.parseMinorUnits("12500", code: "JPY") == 12500)
        #expect(SharedLedgerCurrency.parseMinorUnits("125.5", code: "JPY") == nil)
        #expect(SharedLedgerCurrency.display(12500, code: "JPY") == "JP¥12,500")
        #expect(SharedLedgerCurrency.display(12500, code: "CNY") == "¥125.00")
    }

    @Test("V3-05 离线托管成员 Guest 创建与认领无缝迁移历史账目")
    func guestMemberClaimMigratesHistory() {
        let book = SharedLedgerBook(name: "东京 AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let guest = SharedLedgerMember(actorID: "guest-1", displayNameSnapshot: "小王", role: .member, identityKind: .guest)
        let entry = SharedLedgerEntry(
            bookID: book.id,
            kind: .expense,
            amountMinor: 10_000,
            createdByActorID: "alice",
            payerActorID: "guest-1",
            splitAllocations: [
                SharedSplitAllocation(actorID: "alice", amountMinor: 5_000),
                SharedSplitAllocation(actorID: "guest-1", amountMinor: 5_000)
            ]
        )
        let state = SharedLedgerBookState(book: book, members: [alice, guest], entries: [entry])
        guard case .success(let claimed) = SharedLedgerMemberLifecycle.claimGuestMember(guestActorID: "guest-1", newActorID: "wang-real", newDisplayName: "王明", in: state) else {
            Issue.record("Expected guest claim success"); return
        }
        #expect(claimed.entries[0].payerActorID == "wang-real")
        #expect(claimed.entries[0].splitAllocations.map(\.actorID).contains("wang-real"))
        #expect(!claimed.entries[0].splitAllocations.map(\.actorID).contains("guest-1"))
        #expect(claimed.members.first { $0.actorID == "guest-1" }?.claimedByActorID == "wang-real")
    }

    @Test("V3-06 canEditEntry 拦截降权作者、归档账户作者及结算/退余款编辑")
    func canEditEntryBlocksDemotedArchivedAndSystemEntries() {
        let book = SharedLedgerBook(name: "家庭账本", mode: .family, bookKind: .familyShared, ownerActorID: "alice")
        let bob = makeMember("bob", name: "Bob", role: .member)
        let viewer = makeMember("carol", name: "Carol", role: .viewer)
        let card = SharedPoolAccount(bookID: book.id, name: "家庭卡", isPublicPool: false, defaultMemberPermission: .record, memberPermissions: ["bob": .view, "carol": .edit])
        let archivedCard = SharedPoolAccount(bookID: book.id, name: "旧卡", isArchived: true, isPublicPool: false, defaultMemberPermission: .record)
        let bobEntry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1000, createdByActorID: "bob", sharedPoolID: card.id)
        let archivedEntry = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 1000, createdByActorID: "bob", sharedPoolID: archivedCard.id)
        let settleEntry = SharedLedgerEntry(bookID: book.id, kind: .settlement, amountMinor: 500, createdByActorID: "bob", settlementFromActorID: "bob", settlementToActorID: "alice")

        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "bob", member: bob, entry: bobEntry, book: book, pools: [card]))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "bob", member: bob, entry: archivedEntry, book: book, pools: [archivedCard]))
        #expect(!SharedLedgerPermissionEvaluator.canEditEntry(actorID: "bob", member: bob, entry: settleEntry, book: book, pools: []))
        #expect(SharedLedgerPermissionEvaluator.canDeleteEntry(actorID: "bob", member: bob, entry: settleEntry, book: book, pools: []))
        // viewer 即使被误配 .edit 也钳制为 .view
        #expect(SharedLedgerPermissionEvaluator.effectiveAccountPermission(actorID: "carol", member: viewer, account: card, book: book) == .view)
    }

    @Test("V3-07 三路合并原子财务元组防跨字段拼单与 localOnly 鉴权")
    func mergeBlocksCrossFieldFinancialSpliceAndUnauthorizedLocal() {
        let book = SharedLedgerBook(name: "AA", mode: .activity, bookKind: .groupAA, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bobRemoved = makeMember("bob", name: "Bob", role: .member, status: .removed)
        let pool = SharedPoolAccount(bookID: book.id, name: "公费池", isPublicPool: true, defaultMemberPermission: .record)

        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 30_000, createdByActorID: "alice", revision: 1, payerActorID: nil, sharedPoolID: pool.id)
        var local = base
        local.sharedPoolID = nil
        local.payerActorID = "alice"
        local.revision = 2
        var remote = base
        remote.amountMinor = 40_000
        remote.baseAmountMinor = 40_000
        remote.revision = 2

        let res = SharedLedgerSyncMergeEngine.merge(local: [local], remote: [remote], baseSnapshots: [base.id: base], members: [alice], book: book, pools: [pool])
        #expect(res.conflicts.count == 1)
        #expect(res.conflicts[0].reason == .sameFieldAmountOrSplit)

        let unauthLocal = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 5_000, createdByActorID: "bob")
        let res2 = SharedLedgerSyncMergeEngine.merge(local: [unauthLocal], remote: [], baseSnapshots: [:], members: [alice, bobRemoved], book: book, pools: [pool])
        #expect(res2.mergedEntries.isEmpty)
        #expect(res2.conflicts.first?.reason == .unauthorizedLateWrite)
    }

    @Test("V3-08 evaluateBudget 超大金额防溢出崩溃且 AA 人均排除 viewer")
    func evaluateBudgetOverflowSafeAndExcludesViewer() {
        let book = SharedLedgerBook(name: "AA", mode: .activity, bookKind: .groupAA, budgetCycle: .event, monthlyBudgetMinor: 1, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let viewer = makeMember("carol", name: "Carol", role: .viewer)
        let huge = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: Int64.max / 2, createdByActorID: "alice")
        let state = SharedLedgerBookState(book: book, members: [alice, bob, viewer], entries: [huge])
        let progress = SharedLedgerSettlementEngine.evaluateBudget(in: state)
        #expect(progress?.alertLevel == .exceeded)
        #expect(progress?.percentUsed == Int.max)

        let normalBook = SharedLedgerBook(name: "AA", mode: .activity, bookKind: .groupAA, budgetCycle: .event, monthlyBudgetMinor: 20_000, ownerActorID: "alice")
        let normalState = SharedLedgerBookState(book: normalBook, members: [alice, bob, viewer], entries: [])
        #expect(SharedLedgerSettlementEngine.evaluateBudget(in: normalState)?.perCapitaBudgetMinor == 10_000)
    }

    @Test("V3-09 4B 体验卡不可建家庭本与有效核销额度判定")
    func promotionalCannotCreateFamilyAndQualifiedQuota() {
        let config = LedgerMonetizationConfig.defaultConfig
        let promo = LedgerEntitlementState.promotionalPro(expiresAt: Date().addingTimeInterval(86400))
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .familyShared, existingLifetimeGroupAACount: 0, entitlement: promo, config: config) == .locked(feature: .sharedLedgers, freeLimit: nil))
        #expect(!LedgerEntitlementEvaluator.isQualifiedAAUsage(registeredMemberCount: 1, nonDeletedEntryCount: 4, hasSettlement: false, isArchived: false))
        #expect(LedgerEntitlementEvaluator.isQualifiedAAUsage(registeredMemberCount: 2, nonDeletedEntryCount: 0, hasSettlement: false, isArchived: false))
        #expect(LedgerEntitlementEvaluator.isQualifiedAAUsage(registeredMemberCount: 1, nonDeletedEntryCount: 5, hasSettlement: false, isArchived: false))
    }

    @Test("V3-10 SharedLedgerLocalStore 单本损坏隔离加载")
    func localStoreIsolatesCorruptedBook() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let localStore = SharedLedgerLocalStore(baseDirectory: dir)
        let goodBook = makeBook(mode: .family)
        let badID = UUID()
        try localStore.saveBookState(SharedLedgerBookState(book: goodBook, members: [makeMember("alice", name: "Alice", role: .owner)]))
        let badDir = localStore.rootDirectory.appendingPathComponent(badID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
        try Data("{corrupted-json".utf8).write(to: badDir.appendingPathComponent("state.json"))
        var index = try localStore.loadIndex()
        index.bookIDs.append(badID)
        try localStore.saveIndex(index)

        let books = try localStore.listBooks()
        #expect(books.map(\.id) == [goodBook.id])
        #expect(localStore.corruptedBookIDs == [badID])
    }

    @Test("V9 共享预算 3 阶色阶预警：healthy / warning / exceeded")
    func sharedBudgetAlertThresholds() {
        let baseBook = SharedLedgerBook(name: "家庭日常", mode: .family, bookKind: .familyShared, budgetCycle: .monthly, monthlyBudgetMinor: 10_000, budgetWarningThresholdPercent: 80, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)

        let e50 = SharedLedgerEntry(bookID: baseBook.id, kind: .expense, amountMinor: 5_000, date: Self.fixedDate, createdByActorID: "alice")
        let sHealthy = SharedLedgerBookState(book: baseBook, members: [alice], entries: [e50])
        #expect(SharedLedgerSettlementEngine.evaluateBudget(in: sHealthy, asOf: Self.fixedDate)?.alertLevel == .healthy)

        let e85 = SharedLedgerEntry(bookID: baseBook.id, kind: .expense, amountMinor: 8_500, date: Self.fixedDate, createdByActorID: "alice")
        let sWarn = SharedLedgerBookState(book: baseBook, members: [alice], entries: [e85])
        #expect(SharedLedgerSettlementEngine.evaluateBudget(in: sWarn, asOf: Self.fixedDate)?.alertLevel == .warning)

        let e110 = SharedLedgerEntry(bookID: baseBook.id, kind: .expense, amountMinor: 11_000, date: Self.fixedDate, createdByActorID: "alice")
        let sOver = SharedLedgerBookState(book: baseBook, members: [alice], entries: [e110])
        #expect(SharedLedgerSettlementEngine.evaluateBudget(in: sOver, asOf: Self.fixedDate)?.alertLevel == .exceeded)
    }

    @Test("V10 归档与取消归档权限：仅 owner 可操作，归档保留 R08 includesInAssets")
    func archiveAndUnarchivePermissions() {
        let book = SharedLedgerBook(name: "家庭日常", mode: .family, bookKind: .familyShared, isArchived: true, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .admin)
        #expect(SharedLedgerPermissionEvaluator.canArchiveOrUnarchiveBook(member: alice, book: book))
        #expect(!SharedLedgerPermissionEvaluator.canArchiveOrUnarchiveBook(member: bob, book: book))

        let pool = SharedPoolAccount(bookID: book.id, name: "停用卡", isArchived: true, includesInAssets: false, isPublicPool: false)
        #expect(pool.includesInAssets == false)
    }

    @Test("V11 操作审计日志并集合并恒定只追加不删除且去重有序")
    func auditLogMergeAppendOnlyAndDeterministic() {
        let bookID = UUID()
        let e1 = SharedLedgerAuditEvent(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, bookID: bookID, actorID: "alice", actorNameSnapshot: "Alice", action: .entryCreated, summary: "新增午餐", timestamp: Self.fixedDate)
        let e2 = SharedLedgerAuditEvent(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, bookID: bookID, actorID: "bob", actorNameSnapshot: "Bob", action: .budgetUpdated, summary: "调整预算", timestamp: Self.fixedDate.addingTimeInterval(60))
        let e3 = SharedLedgerAuditEvent(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, bookID: bookID, actorID: "alice", actorNameSnapshot: "Alice", action: .permissionChanged, summary: "授权 Bob 可管理", timestamp: Self.fixedDate.addingTimeInterval(120))

        let merged = SharedLedgerSyncMergeEngine.mergeAuditLogs(local: [e1, e2], remote: [e2, e3])
        #expect(merged == [e1, e2, e3])
    }

    @Test("V12 家庭账户 edit 权限成员的远端修改在合并引擎中被合法放行")
    func mergeAllowsFamilyAccountEditMember() {
        let book = SharedLedgerBook(name: "家庭日常", mode: .family, bookKind: .familyShared, ownerActorID: "alice")
        let alice = makeMember("alice", name: "Alice", role: .owner)
        let bob = makeMember("bob", name: "Bob", role: .member)
        let card = SharedPoolAccount(bookID: book.id, name: "家庭生活卡", isPublicPool: false, memberPermissions: ["bob": .edit])
        let base = SharedLedgerEntry(bookID: book.id, kind: .expense, amountMinor: 2_000, createdByActorID: "alice", revision: 1, sharedPoolID: card.id)
        var bobEdited = base
        bobEdited.note = "Bob 补备注"
        bobEdited.lastModifiedByActorID = "bob"
        bobEdited.revision = 2

        let result = SharedLedgerSyncMergeEngine.merge(
            local: [base],
            remote: [bobEdited],
            baseSnapshots: [base.id: base],
            members: [alice, bob],
            book: book,
            pools: [card]
        )
        #expect(result.conflicts.isEmpty)
        #expect(result.mergedEntries == [bobEdited])
    }

    @Test("V13 共享账本币种感知错误文案正确格式化 JPY 零小数金额")
    func currencyAwareErrorMessagesFormatZeroDecimalCurrencies() {
        let memberMsg = SharedMemberLifecycleError.unsettledBalanceBlocked(amountMinor: -1_000)
            .localizedMessage(currencyCode: "JPY")
        #expect(memberMsg.contains("JP¥1,000"))
        #expect(!memberMsg.contains("¥10.00"))

        let splitMsg = SharedSplitError.exactAmountMismatch(expected: 1_000, actual: 900)
            .localizedMessage(currencyCode: "JPY")
        #expect(splitMsg.contains("JP¥1,000"))
        #expect(splitMsg.contains("JP¥900"))
        #expect(!splitMsg.contains("¥10.00"))
    }

    @Test("V14 Pro 到期动作真值表与体验卡家庭本门禁")
    func proExpiryActionTruthTableAndPromotionalFamilyGate() {
        let free = LedgerEntitlementState.free
        let promo = LedgerEntitlementState.promotionalPro(expiresAt: Self.fixedDate.addingTimeInterval(86_400))
        let pro = LedgerEntitlementState.lifetimePro(source: .appStore)

        // 免费第 1 本 AA 允许扩容与恢复
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.addPool, bookKind: .groupAA, isExcessBook: false, ownerEntitlement: free) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.inviteMember, bookKind: .groupAA, isExcessBook: false, ownerEntitlement: free) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.unarchiveExcessBook, bookKind: .groupAA, isExcessBook: false, ownerEntitlement: free) == .allowed)

        // Pro 到期后，家庭本与超额第 2 本 AA 冻结新增账户、邀人扩容与恢复，但允许查看/清账/归档/记账
        for kind in [LedgerBookKind.familyShared, LedgerBookKind.groupAA] {
            let excess = kind == .groupAA
            #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.viewAndExport, bookKind: kind, isExcessBook: excess, ownerEntitlement: free) == .allowed)
            #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.settleAndRefund, bookKind: kind, isExcessBook: excess, ownerEntitlement: free) == .allowed)
            #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.archiveOrLeave, bookKind: kind, isExcessBook: excess, ownerEntitlement: free) == .allowed)
            #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.recordEntry, bookKind: kind, isExcessBook: excess, ownerEntitlement: free) == .allowed)

            #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.addPool, bookKind: kind, isExcessBook: excess, ownerEntitlement: free) != .allowed)
            #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.inviteMember, bookKind: kind, isExcessBook: excess, ownerEntitlement: free) != .allowed)
            #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.unarchiveExcessBook, bookKind: kind, isExcessBook: excess, ownerEntitlement: free) != .allowed)
        }

        // 体验卡不可创建或扩容家庭共享本
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerCreate(kind: .familyShared, existingLifetimeGroupAACount: 0, entitlement: promo) != .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.addPool, bookKind: .familyShared, isExcessBook: false, ownerEntitlement: promo) != .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.inviteMember, bookKind: .familyShared, isExcessBook: false, ownerEntitlement: promo) != .allowed)

        // 正式 Pro 全部放行
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.addPool, bookKind: .familyShared, isExcessBook: false, ownerEntitlement: pro) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerAction(.unarchiveExcessBook, bookKind: .groupAA, isExcessBook: true, ownerEntitlement: pro) == .allowed)
    }
}
