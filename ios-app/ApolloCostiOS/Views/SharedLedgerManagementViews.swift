import ApolloCostCore
import SwiftUI

struct SharedLedgerSettlementSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var pendingTransfer: SharedSettlementTransfer?
    @State private var selectedAccountID: UUID?
    @State private var refundMode: SharedPoolRefundMode = .byNetContributionDiff
    @State private var refundPoolID: UUID?
    @State private var customRefundTexts: [String: String] = [:]
    @State private var showsRefundConfirm = false
    @State private var refundMessage: String?

    private var hidden: Bool {
        controller.store.recordPreferencesSnapshot.hidesAssetAmounts ?? false
    }
    private var state: SharedLedgerBookState? { sharedLedger.activeState }
    private var currencyCode: String { state?.book.baseCurrencyCode ?? "CNY" }
    private var balances: [SharedMemberBalance] {
        guard let state else { return [] }
        return SharedLedgerSettlementEngine.memberBalances(in: state)
    }
    private var transfers: [SharedSettlementTransfer] {
        SharedLedgerSettlementEngine.simplifyDebts(balances: balances)
    }
    private var poolCheck: SharedLedgerSettlementEngine.PreSettlementPoolCheck? {
        guard let state else { return nil }
        return SharedLedgerSettlementEngine.preSettlementPoolCheck(in: state)
    }
    private var publicPools: [(pool: SharedPoolAccount, balance: Int64)] {
        guard let state else { return [] }
        let summary = SharedLedgerSettlementEngine.bookFlowSummary(in: state)
        return state.pools
            .filter { !$0.isArchived && $0.isPublicPool }
            .map { ($0, summary.poolBalancesMinor[$0.id] ?? 0) }
    }
    private var activeRefundPool: (pool: SharedPoolAccount, balance: Int64)? {
        if let refundPoolID, let matched = publicPools.first(where: { $0.pool.id == refundPoolID }) {
            return matched
        }
        return publicPools.first
    }
    private var activeMembers: [SharedLedgerMember] {
        (state?.members ?? []).filter { $0.status == .active && $0.role != .viewer }
    }
    private var customRefundAllocations: [SharedExactAllocation]? {
        let items = activeMembers.compactMap { m -> SharedExactAllocation? in
            guard let minor = SharedLedgerCurrency.parseMinorUnits(customRefundTexts[m.actorID, default: "0"], code: currencyCode), minor >= 0 else {
                return nil
            }
            return SharedExactAllocation(actorID: m.actorID, amountMinor: minor)
        }
        return items.count == activeMembers.count ? items : nil
    }
    private var plannedRefundResult: Result<[SharedSplitAllocation], SharedSplitError> {
        guard let state, let target = activeRefundPool, target.balance > 0 else {
            return .success([])
        }
        if refundMode == .exactAmounts {
            guard let items = customRefundAllocations else {
                return .failure(.negativeExactAmount)
            }
            return SharedLedgerSettlementEngine.planPoolRefund(
                poolID: target.pool.id,
                mode: .exactAmounts,
                state: state,
                customAmounts: items
            )
        }
        return SharedLedgerSettlementEngine.planPoolRefund(
            poolID: target.pool.id,
            mode: refundMode,
            state: state
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 第 1 步：公费池余款退回 / 透支提醒
                    if let target = activeRefundPool {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("第 1 步 · 处理公费池").font(.headline)
                                Spacer()
                                if target.balance > 0 {
                                    Text("待退 \(display(target.balance))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.accentText)
                                        .monospacedDigit()
                                } else if target.balance < 0 {
                                    Text("透支 \(display(abs(target.balance)))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.destructive)
                                        .monospacedDigit()
                                } else {
                                    Text("已清零")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.income)
                                }
                            }
                            if publicPools.count > 1 {
                                Picker("选择公费池", selection: $refundPoolID) {
                                    ForEach(publicPools, id: \.pool.id) { item in
                                        Text(item.pool.name).tag(Optional(item.pool.id))
                                    }
                                }
                            }
                            if target.balance < 0 {
                                Text("公费池已透支 \(display(abs(target.balance)))，请先由垫付成员通过「记一笔 → 转入公费」补足余额后再清账。")
                                    .font(.footnote)
                                    .foregroundStyle(theme.destructive)
                            } else if target.balance == 0 {
                                Text("「\(target.pool.name)」当前余额已清零，可直接进行第 2 步。")
                                    .font(.footnote).foregroundStyle(theme.muted)
                            } else {
                                StatisticsChoicePicker(
                                    title: "退回方式",
                                    selection: $refundMode,
                                    choices: [.byNetContributionDiff, .exactAmounts],
                                    label: { $0 == .byNetContributionDiff ? "按出资多退少补" : "手动指定金额" }
                                )
                                Text(refundMode == .byNetContributionDiff
                                     ? "优先将多出资成员拉平至同水位，避免反向生成新欠款。"
                                     : "请确保手填金额合计等于可退余额 \(display(target.balance))。")
                                    .font(.caption2)
                                    .foregroundStyle(theme.muted)

                                if refundMode == .exactAmounts {
                                    ForEach(activeMembers) { member in
                                        HStack {
                                            Text(member.displayNameSnapshot).font(.subheadline)
                                            Spacer()
                                            TextField("0", text: Binding(
                                                get: { customRefundTexts[member.actorID, default: "0"] },
                                                set: { customRefundTexts[member.actorID] = $0 }
                                            ))
                                            .keyboardType(SharedLedgerCurrency.decimalDigits(for: currencyCode) == 0 ? .numberPad : .decimalPad)
                                            .multilineTextAlignment(.trailing)
                                            .monospacedDigit()
                                            .frame(width: 110)
                                        }
                                    }
                                }

                                switch plannedRefundResult {
                                case .success(let items):
                                    ForEach(items, id: \.actorID) { item in
                                        HStack {
                                            Text(sharedLedger.memberName(item.actorID)).font(.subheadline)
                                            Spacer()
                                            Text(display(item.amountMinor)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                        }
                                    }
                                    if let member = sharedLedger.currentMember,
                                       let book = state?.book,
                                       SharedLedgerPermissionEvaluator.canManageBookSettings(member: member, book: book) {
                                        Button("执行公费退回") {
                                            showsRefundConfirm = true
                                        }
                                        .font(.subheadline.bold())
                                        .foregroundStyle(theme.accentForeground)
                                        .frame(maxWidth: .infinity, minHeight: 42)
                                        .background(theme.accent, in: Capsule())
                                        .buttonStyle(.plain)
                                    }
                                case .failure(let error):
                                    Text(error.localizedMessage(currencyCode: currencyCode))
                                        .font(.footnote)
                                        .foregroundStyle(theme.destructive)
                                }
                                Text("退回款将在各成员本机提示入账，不会静默改动他人个人账户；且不计入支出、收入或预算。")
                                    .font(.caption2)
                                    .foregroundStyle(theme.muted)
                            }
                            if let refundMessage {
                                Text(refundMessage).font(.caption).foregroundStyle(theme.income)
                            }
                        }
                        .ledgerCard()
                    }

                    // 第 2 步：最小转账路径
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(activeRefundPool != nil ? "第 2 步 · 互相转账结清" : "最小转账路径").font(.headline)
                            Spacer()
                            if poolCheck?.needsStepOne == true {
                                Text("建议先完成第 1 步")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(theme.muted)
                            }
                        }
                        if transfers.isEmpty {
                            Text("当前已全部结清").font(.footnote).foregroundStyle(theme.muted)
                        } else {
                            ForEach(Array(transfers.enumerated()), id: \.offset) { _, transfer in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(sharedLedger.memberName(transfer.fromActorID)) → \(sharedLedger.memberName(transfer.toActorID))")
                                            .font(.subheadline.weight(.semibold))
                                        Text(display(transfer.amountMinor))
                                            .font(.footnote).monospacedDigit().foregroundStyle(theme.muted)
                                    }
                                    Spacer()
                                    if let member = sharedLedger.currentMember,
                                       let book = state?.book,
                                       SharedLedgerPermissionEvaluator.canRecordSettlement(
                                        actorID: sharedLedger.currentActorID,
                                        member: member,
                                        fromActorID: transfer.fromActorID,
                                        toActorID: transfer.toActorID,
                                        book: book
                                       ) {
                                        Button("标记已结清") {
                                            selectedAccountID = nil
                                            pendingTransfer = transfer
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.accentText)
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: 30)
                                        .background(theme.soft, in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                    .ledgerCard()

                    // 成员净额总表（补齐 settlementSentMinor）
                    ForEach(balances) { balance in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(sharedLedger.memberName(balance.actorID))
                                .font(.subheadline.weight(.semibold))
                            metric("实付/转入公费", balance.paidMinor)
                            metric("应摊", balance.owedMinor)
                            metric("已付结清", balance.settlementSentMinor)
                            metric("已收/已退", balance.settlementReceivedMinor)
                            Divider()
                            metric("当前净额", balance.netMinor)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .ledgerCard()
                    }
                }
                .padding(16)
            }
            .background(theme.background)
            .navigationTitle("清账结算")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .onAppear {
                for m in activeMembers {
                    if customRefundTexts[m.actorID] == nil {
                        customRefundTexts[m.actorID] = "0"
                    }
                }
            }
            .confirmationDialog(
                "登记这笔结清？",
                isPresented: Binding(get: { pendingTransfer != nil }, set: { if !$0 { pendingTransfer = nil } }),
                titleVisibility: .visible,
                presenting: pendingTransfer
            ) { transfer in
                if (sharedLedger.currentActorID == transfer.fromActorID || sharedLedger.currentActorID == transfer.toActorID),
                   SharedLedgerCurrency.decimalDigits(for: currencyCode) == 2 {
                    ForEach(controller.store.accounts.filter {
                        !$0.isArchived && $0.selectableForRecords != false && $0.currencyCode.uppercased() == currencyCode.uppercased()
                    }) { account in
                        Button("标记已结清并同步到「\(account.name)」") {
                            _ = sharedLedger.recordSettlement(
                                from: transfer.fromActorID,
                                to: transfer.toActorID,
                                amountMinor: transfer.amountMinor,
                                personalAccountID: account.id
                            )
                            pendingTransfer = nil
                        }
                    }
                }
                Button("仅标记已结清（不关联私卡）") {
                    _ = sharedLedger.recordSettlement(
                        from: transfer.fromActorID,
                        to: transfer.toActorID,
                        amountMinor: transfer.amountMinor,
                        personalAccountID: nil
                    )
                    pendingTransfer = nil
                }
                Button("取消", role: .cancel) { pendingTransfer = nil }
            } message: { transfer in
                Text("将记录 \(sharedLedger.memberName(transfer.fromActorID)) 向 \(sharedLedger.memberName(transfer.toActorID)) 结清 \(display(transfer.amountMinor))。结清不计入支出统计。")
            }
            .confirmationDialog(
                "确认退回剩余公费？",
                isPresented: $showsRefundConfirm,
                titleVisibility: .visible
            ) {
                Button("确认退回") {
                    if let target = activeRefundPool, case .success(let items) = plannedRefundResult {
                        let err = sharedLedger.executePoolRefund(poolID: target.pool.id, allocations: items, mode: refundMode)
                        refundMessage = err ?? "已完成余款退回，成员可在本机认领入账。"
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将按「\(refundMode == .byNetContributionDiff ? "按出资多退少补" : "手动指定金额")」退回「\(activeRefundPool?.pool.name ?? "公费池")」余款。")
            }
        }
        .tint(theme.accentText)
    }

    private func metric(_ title: String, _ amount: Int64) -> some View {
        HStack {
            Text(title).foregroundStyle(theme.muted)
            Spacer()
            Text(display(amount)).monospacedDigit()
        }
        .font(.footnote)
    }

    private func display(_ minor: Int64) -> String {
        hidden ? "••••" : SharedLedgerCurrency.display(minor, code: currencyCode)
    }
}

struct SharedLedgerMembersAndSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var inviteName = ""
    @State private var inviteRole: SharedBookRole = .member
    @State private var guestName = ""
    @State private var poolName = ""
    @State private var poolOpeningText = "0"
    @State private var budgetCycle: SharedBudgetCycle = .monthly
    @State private var budgetAmountText = ""
    @State private var warningPercent = 80
    @State private var pendingRemoval: SharedLedgerMember?
    @State private var pendingForceRemoval: SharedLedgerMember?
    @State private var pendingArchivePool: SharedPoolAccount?
    @State private var showsArchiveBookAlert = false
    @State private var showsDissolveAlert = false
    @State private var showsDeleteDraftAlert = false
    @State private var archiveWarningText: String?
    @State private var showsSettlement = false
    @State private var showsAuditLog = false
    @State private var message: String?
    @State private var localPaywall: PaywallPresentation?

    private var state: SharedLedgerBookState? { sharedLedger.activeState }
    private var currencyCode: String { state?.book.baseCurrencyCode ?? "CNY" }
    private var isGroupAA: Bool { state?.book.bookKind == .groupAA }
    private var canManage: Bool {
        guard !sharedLedger.isReadOnlyMode, let state, let member = sharedLedger.currentMember else { return false }
        return SharedLedgerPermissionEvaluator.canManageBookSettings(member: member, book: state.book)
    }
    private var canArchiveBook: Bool {
        guard !sharedLedger.isReadOnlyMode, let state, let member = sharedLedger.currentMember else { return false }
        return SharedLedgerPermissionEvaluator.canArchiveOrUnarchiveBook(member: member, book: state.book)
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                if let book = state?.book {
                    Section("账本信息") {
                        LabeledContent("账本类型", value: book.bookKind.chineseTitle)
                        LabeledContent("结算币种", value: "\(SharedLedgerCurrency.chineseName(book.baseCurrencyCode))（\(book.baseCurrencyCode)）")
                        LabeledContent("协同模式", value: "本机多人协同（云同步暂未开放）")
                        #if DEBUG
                        LabeledContent("本地调试邀请码", value: sharedLedger.invitationCode(for: book.id))
                        #endif
                        LabeledContent("活跃成员", value: "\(state?.members.filter { $0.status == .active }.count ?? 0) 人")
                    }

                    Section("预算设置") {
                        Picker("预算周期", selection: $budgetCycle) {
                            ForEach(SharedBudgetCycle.allCases) { cycle in
                                Text(cycle.chineseTitle).tag(cycle)
                            }
                        }
                        .disabled(!canManage)

                        HStack {
                            Text("预算金额")
                            Spacer()
                            TextField("留空暂不设置", text: $budgetAmountText)
                                .keyboardType(SharedLedgerCurrency.decimalDigits(for: currencyCode) == 0 ? .numberPad : .decimalPad)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .disabled(!canManage)
                        }
                        Stepper("预警阈值：\(warningPercent)%", value: $warningPercent, in: 50...100, step: 5)
                            .disabled(!canManage)
                        if canManage {
                            Button("保存预算设置") {
                                saveBudget()
                            }
                        }
                    }
                }

                Section("成员花名册") {
                    ForEach(state?.members ?? []) { member in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(member.displayNameWithStatus)
                                    if member.isGuest {
                                        Text("离线成员")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(theme.accentText)
                                            .padding(.horizontal, 6).padding(.vertical, 1)
                                            .background(theme.soft, in: Capsule())
                                    }
                                }
                                Text(roleTitle(member.role))
                                    .font(.caption).foregroundStyle(theme.muted)
                            }
                            Spacer()
                            if canManage && member.status != .active && member.claimedByActorID == nil {
                                Button("恢复") {
                                    message = sharedLedger.reinviteMember(targetActorID: member.actorID) ?? "已恢复该成员。"
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accentText)
                            } else if let state, let actor = sharedLedger.currentMember,
                                      SharedLedgerPermissionEvaluator.canManageMembers(actor: actor, target: member, book: state.book) {
                                Button("移出") { pendingRemoval = member }
                                    .foregroundStyle(theme.destructive)
                            }
                        }
                    }
                }

                if canManage {
                    Section("添加成员") {
                        HStack {
                            TextField("添加协同成员（免装 App，支持代记）", text: $guestName)
                            Button("添加") {
                                let result = sharedLedger.addGuestMember(
                                    name: guestName,
                                    ownerEntitlement: monetization.entitlementState,
                                    config: monetization.config
                                )
                                switch result {
                                case .allowed:
                                    guestName = ""
                                    message = "已添加协同成员，可在记账与转入公费时选择代记。"
                                case .permissionDenied(let reason):
                                    message = reason
                                case .locked(let feature, let limit, let hint):
                                    localPaywall = PaywallPresentation(feature: feature, freeLimit: limit ?? monetization.freeLimit(for: feature), contextHint: hint)
                                case .comingSoon:
                                    message = "云同步将在后续开放。"
                                }
                            }
                        }
                        LabeledContent("多设备云端邀请") {
                            Text("暂未开放")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.muted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(theme.soft, in: Capsule())
                        }
                        Text("多设备实时协同将随 iCloud 同步上线，届时支持同伴一键认领现有历史账目。")
                            .font(.caption)
                            .foregroundStyle(theme.muted)

                        #if DEBUG
                        Divider()
                        Text("本地调试：模拟实名成员加入")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.muted)
                        TextField("模拟成员称呼", text: $inviteName)
                        Picker("角色", selection: $inviteRole) {
                            Text("普通成员").tag(SharedBookRole.member)
                            Text("只读成员").tag(SharedBookRole.viewer)
                            Text("管理员").tag(SharedBookRole.admin)
                        }
                        Button("模拟成员加入") {
                            let result = sharedLedger.inviteMember(
                                name: inviteName,
                                role: inviteRole,
                                ownerEntitlement: monetization.entitlementState,
                                config: monetization.config
                            )
                            switch result {
                            case .allowed:
                                inviteName = ""
                                message = sharedLedger.lastError ?? "已添加成员。"
                            case .permissionDenied(let reason):
                                message = reason
                            case .locked(let feature, let limit, let hint):
                                localPaywall = PaywallPresentation(feature: feature, freeLimit: limit ?? monetization.freeLimit(for: feature), contextHint: hint)
                            case .comingSoon:
                                message = "云同步将在后续开放。"
                            }
                        }
                        #endif
                    }
                }

                Section(isGroupAA ? "公费池管理" : "家庭共用账户") {
                    if let book = state?.book, book.bookKind == .familyShared {
                        Text("放入家庭共享的账户全员可见，成员可记账并改删本人记录；私密资金请留在个人账本。")
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                    }
                    ForEach(state?.pools ?? []) { pool in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(pool.name).font(.subheadline.weight(.semibold))
                                    if pool.isArchived {
                                        Text("已封存").font(.caption2).foregroundStyle(theme.muted)
                                            .padding(.horizontal, 6).padding(.vertical, 1)
                                            .background(theme.soft, in: Capsule())
                                    }
                                }
                                if !pool.isPublicPool {
                                    Text("期初 \(SharedLedgerCurrency.display(pool.openingBalanceMinor, code: pool.currencyCode))")
                                        .font(.caption).foregroundStyle(theme.muted).monospacedDigit()
                                }
                            }
                            Spacer()
                            if canManage {
                                if pool.isArchived {
                                    Button("恢复") {
                                        message = sharedLedger.setAccountArchived(pool.id, archived: false)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.accentText)
                                } else {
                                    Button("封存") {
                                        pendingArchivePool = pool
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.destructive)
                                }
                            }
                        }
                    }

                    if canManage {
                        TextField(isGroupAA ? "新建公费池名称" : "新建家庭共用账户名称", text: $poolName)
                        if !isGroupAA {
                            TextField("期初余额", text: $poolOpeningText)
                                .keyboardType(SharedLedgerCurrency.decimalDigits(for: currencyCode) == 0 ? .numberPad : .decimalPad)
                                .monospacedDigit()
                        }
                        Button(isGroupAA ? "新增公费池" : "新增家庭共用账户") {
                            let minor: Int64 = isGroupAA ? 0 : (SharedLedgerCurrency.parseMinorUnits(poolOpeningText, code: currencyCode) ?? -1)
                            let result = sharedLedger.addSharedPool(
                                name: poolName,
                                openingBalanceMinor: minor,
                                ownerEntitlement: monetization.entitlementState,
                                config: monetization.config
                            )
                            switch result {
                            case .allowed:
                                poolName = ""
                                poolOpeningText = "0"
                                message = "已创建。"
                            case .permissionDenied(let reason):
                                message = reason
                            case .locked(let feature, let limit, let hint):
                                localPaywall = PaywallPresentation(feature: feature, freeLimit: limit ?? monetization.freeLimit(for: feature), contextHint: hint)
                            case .comingSoon:
                                message = "云同步将在后续开放。"
                            }
                        }
                    }
                }

                Section("记录与封存") {
                    Button {
                        showsAuditLog = true
                    } label: {
                        HStack {
                            Label("变动记录", systemImage: "clock.arrow.circlepath")
                                .foregroundStyle(theme.text)
                            Spacer()
                            Text("\(state?.auditLog.count ?? 0) 条")
                                .font(.caption)
                                .foregroundStyle(theme.muted)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.muted)
                        }
                    }

                    if let book = state?.book, sharedLedger.canDeleteDraftBook(book) {
                        Button("删除草稿并退还免费额度") {
                            showsDeleteDraftAlert = true
                        }
                        .foregroundStyle(theme.destructive)
                    }

                    if let book = state?.book, canArchiveBook {
                        if book.isArchived {
                            Button("取消归档（恢复为活跃账本）") {
                                let result = sharedLedger.setBookArchived(
                                    false,
                                    bookID: book.id,
                                    ownerEntitlement: monetization.entitlementState,
                                    config: monetization.config
                                )
                                switch result {
                                case .allowed:
                                    message = "已恢复账本。"
                                case .permissionDenied(let reason):
                                    message = reason
                                case .locked(let feature, let limit, let hint):
                                    localPaywall = PaywallPresentation(feature: feature, freeLimit: limit ?? monetization.freeLimit(for: feature), contextHint: hint)
                                case .comingSoon:
                                    message = "云同步将在后续开放。"
                                }
                            }
                            .foregroundStyle(theme.accentText)
                        } else {
                            Button("封存归档本账本") {
                                archiveWarningText = sharedLedger.preArchiveWarning(for: book.id)
                                showsArchiveBookAlert = true
                            }
                            .foregroundStyle(theme.destructive)
                        }
                        Button("解散本账本（永久只读封存）") {
                            showsDissolveAlert = true
                        }
                        .foregroundStyle(theme.destructive)
                    }

                    if let member = sharedLedger.currentMember, member.role != .owner, member.status == .active, !sharedLedger.isReadOnlyMode {
                        Button("退出共享账本") { pendingRemoval = member }
                            .foregroundStyle(theme.destructive)
                    }
                }

                if let message {
                    Section { Text(message).foregroundStyle(theme.muted) }
                }
            }
            .navigationTitle("成员与账本设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .onAppear {
                if let book = state?.book {
                    budgetCycle = book.budgetCycle
                    budgetAmountText = book.monthlyBudgetMinor.map { SharedLedgerCurrency.inputString($0, code: currencyCode) } ?? ""
                    warningPercent = book.budgetWarningThresholdPercent
                }
            }
            .sheet(isPresented: $showsSettlement) { SharedLedgerSettlementSheet() }
            .sheet(isPresented: $showsAuditLog) { SharedLedgerAuditTimelineView() }
            .sheet(item: $localPaywall) { presentation in
                ProPaywallView(presentation: presentation)
            }
            .confirmationDialog(
                "确认封存「\(pendingArchivePool?.name ?? "")」？",
                isPresented: Binding(get: { pendingArchivePool != nil }, set: { if !$0 { pendingArchivePool = nil } }),
                titleVisibility: .visible,
                presenting: pendingArchivePool
            ) { pool in
                Button("封存该共享账户", role: .destructive) {
                    message = sharedLedger.setAccountArchived(pool.id, archived: true)
                    pendingArchivePool = nil
                }
                .foregroundStyle(theme.destructive)
                Button("取消", role: .cancel) { pendingArchivePool = nil }
            } message: { _ in
                Text("封存后仅从记账列表隐藏，历史流水与余额完整保留，随时可恢复。")
            }
            .confirmationDialog(
                archiveWarningText == nil ? "封存归档本账本？" : "仍有未结清项或公费余额",
                isPresented: $showsArchiveBookAlert,
                titleVisibility: .visible
            ) {
                if archiveWarningText != nil {
                    Button("先去清账结算") { showsSettlement = true }
                }
                Button(archiveWarningText == nil ? "确认封存归档" : "仍直接归档", role: .destructive) {
                    if let bookID = state?.book.id {
                        let result = sharedLedger.setBookArchived(
                            true,
                            bookID: bookID,
                            ownerEntitlement: monetization.entitlementState,
                            config: monetization.config
                        )
                        switch result {
                        case .allowed:
                            message = "账本已封存归档。"
                        case .permissionDenied(let reason):
                            message = reason
                        case .locked(let feature, let limit, let hint):
                            localPaywall = PaywallPresentation(feature: feature, freeLimit: limit ?? monetization.freeLimit(for: feature), contextHint: hint)
                        case .comingSoon:
                            message = "云同步将在后续开放。"
                        }
                    }
                }
                .foregroundStyle(theme.destructive)
                Button("取消", role: .cancel) {}
            } message: {
                if let archiveWarningText {
                    Text("\(archiveWarningText)。建议先完成清账结算再封存归档。")
                } else {
                    Text("封存后变为只读状态，历史记录完整保留，随时可恢复。")
                }
            }
            .confirmationDialog(
                "确认解散本账本？",
                isPresented: $showsDissolveAlert,
                titleVisibility: .visible
            ) {
                Button("永久解散并封存为只读", role: .destructive) {
                    if let bookID = state?.book.id {
                        message = sharedLedger.dissolveBook(bookID: bookID) ?? "账本已解散并转为只读封存。"
                    }
                }
                .foregroundStyle(theme.destructive)
                Button("取消", role: .cancel) {}
            } message: {
                Text("解散后所有成员仅可只读查阅历史记录，无法再恢复编辑或写入。")
            }
            .confirmationDialog(
                "删除草稿并退还免费额度？",
                isPresented: $showsDeleteDraftAlert,
                titleVisibility: .visible
            ) {
                Button("确认删除草稿", role: .destructive) {
                    if let bookID = state?.book.id {
                        let err = sharedLedger.deleteUnqualifiedDraftBook(bookID: bookID)
                        if let err { message = err } else { dismiss() }
                    }
                }
                .foregroundStyle(theme.destructive)
                Button("取消", role: .cancel) {}
            } message: {
                Text("该账本尚未开始多人协作，删除后将为您退还 1 次免费 AA 创建额度。")
            }
            .confirmationDialog(
                pendingRemoval?.actorID == sharedLedger.currentActorID ? "退出共享账本？" : "移出该成员？",
                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                titleVisibility: .visible,
                presenting: pendingRemoval
            ) { target in
                Button(target.actorID == sharedLedger.currentActorID ? "退出" : "移出", role: .destructive) {
                    let isSelf = target.actorID == sharedLedger.currentActorID
                    let err = sharedLedger.removeOrLeaveMember(targetActorID: target.actorID, isSelfLeave: isSelf, forceWithUnsettledBalance: false)
                    if let err, err.contains("未结清") {
                        pendingForceRemoval = target
                    } else {
                        message = err
                    }
                    pendingRemoval = nil
                }
                .foregroundStyle(theme.destructive)
                Button("取消", role: .cancel) { pendingRemoval = nil }
            } message: { _ in
                Text("移出后保留历史署名，管理员后续仍可恢复该成员。")
            }
            .confirmationDialog(
                "存在未结清余额，仍继续？",
                isPresented: Binding(get: { pendingForceRemoval != nil }, set: { if !$0 { pendingForceRemoval = nil } }),
                titleVisibility: .visible,
                presenting: pendingForceRemoval
            ) { target in
                Button("确认移出并保留未结清记录", role: .destructive) {
                    let isSelf = target.actorID == sharedLedger.currentActorID
                    message = sharedLedger.removeOrLeaveMember(targetActorID: target.actorID, isSelfLeave: isSelf, forceWithUnsettledBalance: true)
                    pendingForceRemoval = nil
                }
                .foregroundStyle(theme.destructive)
                Button("取消", role: .cancel) { pendingForceRemoval = nil }
            }
        }
        .tint(theme.accentText)
    }

    private func saveBudget() {
        let trimmed = budgetAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
        let minor: Int64?
        if trimmed.isEmpty {
            minor = nil
        } else {
            guard let parsed = SharedLedgerCurrency.parseMinorUnits(trimmed, code: currencyCode), parsed > 0 else {
                message = "请输入有效的正数预算金额，或留空清除预算。"
                return
            }
            minor = parsed
        }
        message = sharedLedger.updateBudget(cycle: budgetCycle, amountMinor: minor, warningThresholdPercent: warningPercent) ?? "预算已更新。"
    }

    private func roleTitle(_ role: SharedBookRole) -> String {
        switch role {
        case .owner: return "所有者"
        case .admin: return "管理员"
        case .member: return "普通成员"
        case .viewer: return "只读成员"
        }
    }
}

/// 一期隐藏 UI 入口，保留结构兼容后续云同步冲突核对。
struct SharedLedgerConflictSheet: View {
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if sharedLedger.activeConflicts.isEmpty {
                        ContentUnavailableView("暂无待核对冲突", systemImage: "checkmark.circle")
                    } else {
                        ForEach(sharedLedger.activeConflicts) { conflict in
                            VStack(alignment: .leading, spacing: 12) {
                                Text(conflict.reason == .editVsDelete ? "编辑与删除冲突" : "金额或分摊冲突")
                                    .font(.headline)
                                HStack(alignment: .top, spacing: 10) {
                                    versionColumn("我的版本", conflict.localVersion)
                                    versionColumn("远端版本", conflict.remoteVersion)
                                }
                                VStack(spacing: 8) {
                                    resolutionButton("保留我的", conflict, .keepLocal)
                                    resolutionButton("采用对方", conflict, .acceptRemote)
                                    if conflict.reason == .sameFieldAmountOrSplit {
                                        resolutionButton("另存为两笔", conflict, .keepBothAsCopy)
                                    }
                                }
                            }
                            .ledgerCard()
                        }
                    }
                }
                .padding(16)
            }
            .background(theme.background)
            .navigationTitle("冲突核对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .tint(theme.accentText)
    }

    private func versionColumn(_ title: String, _ entry: SharedLedgerEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
            Text(SharedLedgerCurrency.display(entry.amountMinor, code: entry.currencyCode))
                .font(.subheadline.bold()).monospacedDigit()
            Text(entry.note.isEmpty ? entry.categoryName : entry.note).font(.footnote)
            Text("修订 #\(entry.revision) · \(sharedLedger.memberName(entry.lastModifiedByActorID))")
                .font(.caption2).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(theme.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func resolutionButton(_ title: String, _ conflict: SharedEntryConflict, _ resolution: SharedConflictResolution) -> some View {
        Button {
            _ = sharedLedger.resolveConflict(conflict, resolution: resolution)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accentText)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(theme.soft, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 统一创建或加入账本抽屉：单本单币种（支持 JPY/KRW）、预算可选随时可改。
struct SharedLedgerCreateOrJoinSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private enum Tab: String, CaseIterable, Hashable {
        case create = "新建账本"
        case join = "加入共享"
    }

    let startsOnJoin: Bool
    @State private var tab: Tab = .create
    @State private var name = ""
    @State private var selectedKind: LedgerBookKind = .personal
    @State private var personalPreset = 0
    @State private var currencyCode = "CNY"
    @State private var budgetCycle: SharedBudgetCycle = .monthly
    @State private var budgetText = ""
    @State private var invitationCode = ""
    @State private var displayName = "我"
    @State private var selectedClaimGuestID: String?
    @State private var message: String?
    @State private var localPaywall: PaywallPresentation?

    var body: some View {
        NavigationStack {
            LedgerForm {
                #if DEBUG
                Section {
                    StatisticsChoicePicker(
                        title: "操作",
                        selection: $tab,
                        choices: Tab.allCases,
                        label: { $0.rawValue }
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
                #endif

                if tab == .create {
                    Section("账本类型与名称") {
                        StatisticsChoicePicker(
                            title: "账本类型",
                            selection: $selectedKind,
                            choices: LedgerBookKind.allCases,
                            label: { $0.chineseTitle }
                        )
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .onChange(of: selectedKind) { _, kind in
                            budgetCycle = kind.defaultSharedBudgetCycle
                        }

                        Text(kindHint)
                            .font(.caption)
                            .foregroundStyle(theme.muted)

                        TextField("账本名称", text: $name)
                    }

                    if selectedKind == .personal {
                        Section("预设分类") {
                            Picker("预设分类", selection: $personalPreset) {
                                ForEach(ReferenceBookPresets.titles.indices, id: \.self) {
                                    Text(ReferenceBookPresets.titles[$0]).tag($0)
                                }
                            }
                        }
                    } else {
                        Section("币种与预算（随时可调整）") {
                            Picker("结算币种", selection: $currencyCode) {
                                ForEach(SharedLedgerCurrency.codes, id: \.self) { code in
                                    Text("\(SharedLedgerCurrency.chineseName(code))（\(code)）").tag(code)
                                }
                            }
                            StatisticsChoicePicker(
                                title: "预算周期",
                                selection: $budgetCycle,
                                choices: SharedBudgetCycle.allCases,
                                label: { $0.chineseTitle }
                            )
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            TextField("预算金额（可选留空）", text: $budgetText)
                                .keyboardType(SharedLedgerCurrency.decimalDigits(for: currencyCode) == 0 ? .numberPad : .decimalPad)
                                .monospacedDigit()
                        }
                    }

                    Section {
                        Button("创建「\(selectedKind.chineseTitle)」", action: create)
                    }
                } else {
                    Section("通过邀请码加入（永久免费）") {
                        TextField("邀请码", text: $invitationCode)
                            .onChange(of: invitationCode) { _, _ in
                                selectedClaimGuestID = nil
                            }
                        TextField("我的称呼", text: $displayName)
                        let guests = sharedLedger.claimableGuests(forInvitationCode: invitationCode)
                        if !guests.isEmpty {
                            Picker("认领已有离线成员（可选）", selection: $selectedClaimGuestID) {
                                Text("作为新成员加入").tag(Optional<String>.none)
                                ForEach(guests) { guest in
                                    Text("认领「\(guest.displayNameSnapshot)」").tag(Optional(guest.actorID))
                                }
                            }
                        }
                        Button("加入共享账本") {
                            let err = sharedLedger.joinSharedBook(
                                invitationCode: invitationCode,
                                displayName: displayName,
                                claimGuestActorID: selectedClaimGuestID
                            )
                            if let err { message = err } else { dismiss() }
                        }
                    }
                }

                if let message {
                    Section { Text(message).foregroundStyle(theme.expense) }
                }
            }
            .navigationTitle(tab.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .onAppear {
                #if DEBUG
                tab = startsOnJoin ? .join : .create
                #else
                tab = .create
                #endif
            }
            .sheet(item: $localPaywall) { presentation in
                ProPaywallView(presentation: presentation)
            }
        }
        .tint(theme.accentText)
    }

    private var kindHint: String {
        switch selectedKind {
        case .personal:
            return "单人日常记账，免费无限创建，个人资产独立保管。"
        case .groupAA:
            return "适合出游、合租与聚餐：支持本机多人协同代记与 AA 清账（免费 1 本、最多 6 人，草稿删退额度）；多设备实时同步将随 iCloud 上线。"
        case .familyShared:
            return "付费/买断 Pro 专享创建：当前支持本机家庭多人协同代记，账户全员可见；多设备实时同步将随 iCloud 上线。"
        }
    }

    private func create() {
        message = nil
        if selectedKind == .personal {
            guard ReferenceBookPresets.available(personalPreset) else {
                message = "分类模板未能读取。"
                return
            }
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let index = personalPreset
            let err = controller.store.addBook(
                name: title.isEmpty ? ReferenceBookPresets.titles[index] : title,
                symbolName: ReferenceBookPresets.symbols[index],
                colorHex: ReferenceBookPresets.colors[index],
                categoryPreset: { ReferenceBookPresets.categories(index: index, bookID: $0) ?? [] }
            )
            if let err {
                message = err
            } else {
                sharedLedger.returnToPersonalLedger()
                dismiss()
            }
            return
        }

        let trimmedBudget = budgetText.trimmingCharacters(in: .whitespacesAndNewlines)
        let budgetMinor: Int64?
        if trimmedBudget.isEmpty {
            budgetMinor = nil
        } else {
            guard let parsed = SharedLedgerCurrency.parseMinorUnits(trimmedBudget, code: currencyCode), parsed > 0 else {
                message = "请输入有效的正数预算金额，或留空暂不设置。"
                return
            }
            budgetMinor = parsed
        }
        let access = sharedLedger.createSharedBook(
            name: name,
            kind: selectedKind,
            currencyCode: currencyCode,
            budgetCycle: budgetCycle,
            budgetAmountMinor: budgetMinor,
            entitlement: monetization.entitlementState,
            config: monetization.config
        )
        switch access {
        case .allowed:
            if let err = sharedLedger.lastError { message = err } else { dismiss() }
        case .locked(let feature, let limit):
            let hint: String
            if selectedKind == .familyShared {
                hint = monetization.entitlementState.isPromotional
                    ? "积分体验卡不支持创建家庭共享账本，升级付费 Pro 即可开启"
                    : "家庭共享账本为付费/买断 Pro 专享"
            } else {
                hint = "免费版已使用 \(limit ?? 1) 本有效 AA 账本额度，升级 Pro 解锁无限本"
            }
            localPaywall = PaywallPresentation(feature: feature, freeLimit: limit ?? monetization.freeLimit(for: feature), contextHint: hint)
        case .comingSoon:
            message = "云同步将在后续开放。"
        }
    }
}
