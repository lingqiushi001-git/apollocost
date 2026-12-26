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

    @Test("M6 已退出成员 displayNameWithStatus 保留（已退出）后缀")
    func inactiveMemberDisplayName() {
        let active = makeMember("alice", name: "Alice", role: .owner, status: .active)
        let left = makeMember("bob", name: "Bob", role: .member, status: .left)
        let removed = makeMember("carol", name: "Carol", role: .member, status: .removed)
        #expect(active.displayNameWithStatus == "Alice")
        #expect(left.displayNameWithStatus == "Bob（已退出）")
        #expect(removed.displayNameWithStatus == "Carol（已退出）")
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
        #expect(removedBob?.displayNameWithStatus == "Bob（已退出）")
        #expect(updated.entries.first?.payerDisplayLabel(members: updated.members, pools: []) == "由 Bob（已退出） 付款")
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

    @Test("E1 defaultConfig 中 sharedLedgers 暂设为 .planned 避免未上线售卖承诺")
    func sharedLedgersFeatureInitiallyPlanned() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(config.policy(for: .sharedLedgers) == .planned)
        #expect(LedgerEntitlementEvaluator.evaluateAccess(feature: .sharedLedgers, currentCount: 0, entitlement: .lifetimePro(source: .appStore), config: config) == .comingSoon(feature: .sharedLedgers))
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

    @Test("E5 成员上限：免费 2 人放行第 3 人拦截；Pro 6 人放行第 7 人拦截")
    func inviteMemberLimits() {
        let config = LedgerMonetizationConfig.defaultConfig
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 1, ownerEntitlement: .free, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 2, ownerEntitlement: .free, config: config) == .locked(feature: .sharedLedgers, freeLimit: 2))

        let pro = LedgerEntitlementState.lifetimePro(source: .appStore)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 5, ownerEntitlement: pro, config: config) == .allowed)
        #expect(LedgerEntitlementEvaluator.evaluateSharedLedgerInvite(currentActiveMemberCount: 6, ownerEntitlement: pro, config: config) == .locked(feature: .sharedLedgers, freeLimit: 6))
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
        #expect(decoded.sharedLedgerQuota.freeSharedBookMaxMembers == 2)
        #expect(decoded.sharedLedgerQuota.proSharedBookMaxMembers == 6)
        #expect(decoded.sharedLedgerQuota.familyTierReservedMaxMembers == 20)
    }
}
