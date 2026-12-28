import ApolloCostCore
import SwiftUI
import UIKit

struct SharedLedgerHomeView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var showsBooks = false
    @State private var showsEditor = false
    @State private var editingEntry: SharedLedgerEntry?
    @State private var viewingSystemEntry: SharedLedgerEntry?
    @State private var showsMembers = false
    @State private var showsSettlement = false
    @State private var pendingDelete: SharedLedgerEntry?
    @State private var claimingRefund: SharedPendingRefundClaim?
    @State private var selectedClaimAccountID: UUID?
    @State private var selectedMemberFilterID: String?
    @State private var addButtonHeight: CGFloat = 46

    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues {
        controller.store.recordPreferencesSnapshot
    }
    private var hidden: Bool { preferences.hidesAssetAmounts ?? false }
    private var state: SharedLedgerBookState? { sharedLedger.activeState }
    private var currencyCode: String { state?.book.baseCurrencyCode ?? "CNY" }
    private var budgetCycle: SharedBudgetCycle { state?.book.budgetCycle ?? .monthly }

    private var period: DateInterval {
        controller.store.periodRules.monthInterval(containing: controller.month)
            ?? DateInterval(start: controller.month, duration: 0)
    }

    private var yearInterval: DateInterval {
        Calendar.current.dateInterval(of: .year, for: controller.month)
            ?? DateInterval(start: controller.month, duration: 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            List {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        modeAndActorBar
                        if sharedLedger.isReadOnlyMode {
                            readOnlyPreviewBanner
                        }
                        if let toast = sharedLedger.budgetToastMessage {
                            budgetToastBanner(toast)
                        }
                        if state?.book.isArchived == true || state?.book.isDissolved == true {
                            archivedReadOnlyBanner
                        }
                        ForEach(sharedLedger.activePendingRefundClaimsForCurrentActor.filter { $0.bookID == state?.book.id }) { claim in
                            pendingClaimBanner(claim)
                        }
                        summaryCard
                        if state?.book.bookKind == .groupAA {
                            settlementPreviewCard
                        }
                        memberFilterBar
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                if filteredEntries.isEmpty {
                    Section {
                        ContentUnavailableView(
                            selectedMemberFilterID == nil ? emptyEntriesTitle : "该成员暂无共享记录",
                            systemImage: "person.2",
                            description: Text(sharedLedger.canCreateEntry ? "点「记一笔」录入共同收支。" : "当前身份或账本状态仅可查看。")
                        )
                        .padding(.vertical, 24)
                        if selectedMemberFilterID != nil {
                            HStack {
                                Spacer()
                                Button("显示全部成员") { selectedMemberFilterID = nil }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.accentText)
                                Spacer()
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(groupedEntries, id: \.date) { day in
                        Section {
                            ForEach(day.entries) { entry in
                                entryCard(entry)
                                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        if sharedLedger.canDelete(entry: entry) {
                                            Button(role: .destructive) {
                                                pendingDelete = entry
                                            } label: {
                                                Label(entry.kind == .settlement || entry.kind == .poolRefund ? "撤销" : "删除", systemImage: "trash")
                                            }
                                            .tint(theme.destructive)
                                        }
                                    }
                            }
                        } header: {
                            Text(day.date, format: .dateTime.month().day().weekday(.wide))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.muted)
                                .textCase(nil)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .listSectionSeparator(.hidden)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, sharedLedger.canCreateEntry ? addButtonHeight + 24 : 8, for: .scrollContent)
            .background(theme.background)
        }
        .background(theme.background)
        .foregroundStyle(theme.text)
        .overlay(alignment: .bottomTrailing) {
            if sharedLedger.canCreateEntry {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    editingEntry = nil
                    showsEditor = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                        Text("记一笔")
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(minHeight: 46)
                    .foregroundStyle(theme.accentForeground)
                    .background(theme.accent, in: Capsule())
                    .shadow(color: .black.opacity(theme.dark ? 0.28 : 0.14), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 16)
                .padding(.bottom, 10)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { addButtonHeight = $0 }
                .accessibilityLabel("记一笔")
            }
        }
        .onChange(of: sharedLedger.activeSharedBookID) { _, _ in
            selectedMemberFilterID = nil
        }
        .sheet(isPresented: $showsBooks) { LedgerBookPicker() }
        .sheet(isPresented: $showsEditor) {
            SharedEntryEditorSheet(existing: editingEntry)
        }
        .sheet(isPresented: $showsMembers) {
            SharedLedgerMembersAndSettingsView()
        }
        .sheet(isPresented: $showsSettlement) {
            SharedLedgerSettlementSheet()
        }
        .confirmationDialog(
            viewingSystemEntry?.kind == .poolRefund ? "公费退回记录" : "结清记录",
            isPresented: Binding(get: { viewingSystemEntry != nil }, set: { if !$0 { viewingSystemEntry = nil } }),
            titleVisibility: .visible,
            presenting: viewingSystemEntry
        ) { entry in
            if sharedLedger.canDelete(entry: entry) {
                Button("撤销此记录", role: .destructive) {
                    _ = sharedLedger.deleteEntry(entry.id)
                    viewingSystemEntry = nil
                }
                .foregroundStyle(theme.destructive)
            }
            Button("关闭", role: .cancel) { viewingSystemEntry = nil }
        } message: { entry in
            Text("\(entry.note.isEmpty ? entry.categoryName : entry.note) · \(display(entry.baseAmountMinor))。此类记录不支持直接修改金额，如需调整请撤销后重记。")
        }
        .confirmationDialog(
            "入账公费退回款",
            isPresented: Binding(get: { claimingRefund != nil }, set: { if !$0 { claimingRefund = nil } }),
            titleVisibility: .visible,
            presenting: claimingRefund
        ) { claim in
            let eligible = eligiblePersonalAccounts(forCurrency: claim.currencyCode)
            ForEach(eligible) { account in
                Button("存入「\(account.name)」") {
                    if let err = sharedLedger.claimRefundReceipt(claim.id, intoPersonalAccountID: account.id) {
                        sharedLedger.lastError = err
                    }
                    claimingRefund = nil
                }
            }
            Button("仅标记已收款（不写入个人账本）") {
                if let err = sharedLedger.dismissRefundReceiptWithoutMirror(claim.id) {
                    sharedLedger.lastError = err
                }
                claimingRefund = nil
            }
            Button("稍后处理", role: .cancel) { claimingRefund = nil }
        } message: { claim in
            let eligible = eligiblePersonalAccounts(forCurrency: claim.currencyCode)
            let amt = SharedLedgerCurrency.display(claim.amountMinor, code: claim.currencyCode)
            if eligible.isEmpty {
                Text("「\(claim.poolName)」向你退回 \(amt)。个人主账本暂无同币种（或不支持零小数）账户，可直接标记已收款。")
            } else {
                Text("「\(claim.poolName)」向你退回 \(amt)，请选择存入哪张个人账户。")
            }
        }
        .confirmationDialog(
            pendingDelete?.kind == .settlement || pendingDelete?.kind == .poolRefund ? "撤销这笔记录？" : "删除这笔共享流水？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { entry in
            Button(entry.kind == .settlement || entry.kind == .poolRefund ? "确认撤销" : "删除流水", role: .destructive) {
                _ = sharedLedger.deleteEntry(entry.id)
                pendingDelete = nil
            }
            .foregroundStyle(theme.destructive)
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { _ in
            Text("删除后将自动重新计算汇总与待结清差额，并保留变动记录。")
        }
        .alert("操作提示", isPresented: Binding(
            get: { sharedLedger.lastError != nil },
            set: { if !$0 { sharedLedger.lastError = nil } }
        )) {
            Button("好") { sharedLedger.lastError = nil }
        } message: {
            Text(sharedLedger.lastError ?? "")
        }
    }

    private var emptyEntriesTitle: String {
        switch budgetCycle {
        case .event: return "暂无共享流水"
        case .monthly: return "本月暂无共享流水"
        case .yearly: return "本年暂无共享流水"
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            if !dynamicType.isAccessibilitySize {
                HStack(spacing: 4) {
                    bookButton
                    Spacer(minLength: 0)
                    if budgetCycle != .event {
                        periodNavigation
                    }
                    Spacer(minLength: 0)
                    memberStackButton
                }
            }
            VStack(spacing: 2) {
                HStack { bookButton; Spacer(); memberStackButton }
                if budgetCycle != .event {
                    periodNavigation
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
    }

    private var bookButton: some View {
        Button { showsBooks = true } label: {
            HStack(spacing: 5) {
                Circle().fill(theme.accent).frame(width: 7, height: 7)
                Text(state?.book.name ?? "共享账本")
                    .font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .padding(.horizontal, 9).frame(minHeight: 32)
            .frame(maxWidth: dynamicType.isAccessibilitySize ? nil : 150, alignment: .leading)
            .background(theme.card, in: Capsule())
            .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("shared.books")
    }

    private var periodNavigation: some View {
        HStack(spacing: 0) {
            Button { shiftPeriod(-1) } label: { Image(systemName: "chevron.left").frame(width: 26, height: 44) }
                .accessibilityLabel(budgetCycle == .yearly ? "上一年" : "上个月")
            Button { controller.month = Date() } label: {
                if budgetCycle == .yearly {
                    Text(controller.month, format: .dateTime.year())
                        .font(.subheadline.bold()).monospacedDigit().fixedSize().frame(minHeight: 44)
                } else {
                    Text(period.start, format: .dateTime.year().month())
                        .font(.subheadline.bold()).monospacedDigit().fixedSize().frame(minHeight: 44)
                }
            }
            .accessibilityHint("回到当前周期")
            Button { shiftPeriod(1) } label: { Image(systemName: "chevron.right").frame(width: 26, height: 44) }
                .accessibilityLabel(budgetCycle == .yearly ? "下一年" : "下个月")
        }
    }

    private var memberStackButton: some View {
        Button { showsMembers = true } label: {
            HStack(spacing: -8) {
                ForEach(Array((state?.members.filter { $0.status == .active }.prefix(2) ?? []).enumerated()), id: \.element.actorID) { _, member in
                    Text(String(member.displayNameSnapshot.prefix(1)))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(theme.accentForeground)
                        .frame(width: 26, height: 26)
                        .background(theme.accent, in: Circle())
                        .overlay { Circle().strokeBorder(theme.card, lineWidth: 1.5) }
                }
            }
            .frame(minWidth: 40, minHeight: 44)
        }
        .accessibilityLabel("成员与账本设置")
        .accessibilityIdentifier("shared.members")
    }

    private var modeAndActorBar: some View {
        HStack(spacing: 8) {
            Text(state?.book.bookKind.chineseTitle ?? "共享账本")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.accentText)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.soft, in: Capsule())
            Text(budgetCycle.chineseTitle)
                .font(.caption2.weight(.medium))
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(theme.card, in: Capsule())
                .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
            Spacer()
            #if DEBUG
            Menu {
                ForEach(state?.members ?? []) { member in
                    Button {
                        sharedLedger.switchCurrentActor(to: member.actorID)
                    } label: {
                        if member.actorID == sharedLedger.currentActorID {
                            Label(member.displayNameWithStatus, systemImage: "checkmark")
                        } else {
                            Text(member.displayNameWithStatus)
                        }
                    }
                }
            } label: {
                Text("视角 · \(sharedLedger.memberName(sharedLedger.currentActorID))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accentText)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(theme.card, in: Capsule())
                    .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
            }
            #endif
        }
    }

    private var memberFilterBar: some View {
        let members = (state?.members ?? []).filter { $0.status == .active || $0.status == .left }
        return Group {
            if members.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip("全部", selected: selectedMemberFilterID == nil) {
                            selectedMemberFilterID = nil
                        }
                        ForEach(members) { member in
                            let label = member.actorID == sharedLedger.currentActorID ? "我" : member.displayNameSnapshot
                            filterChip(label, selected: selectedMemberFilterID == member.actorID) {
                                selectedMemberFilterID = member.actorID
                            }
                        }
                    }
                }
            }
        }
    }

    private func filterChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? theme.accentForeground : theme.muted)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(selected ? theme.accent : theme.card, in: Capsule())
                .overlay { Capsule().strokeBorder(selected ? Color.clear : theme.hairline, lineWidth: 0.7) }
        }
        .buttonStyle(.plain)
    }

    private var readOnlyPreviewBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(theme.muted)
            Text("当前正在查看备份恢复预览，共享账本暂为只读。")
                .font(.footnote)
                .foregroundStyle(theme.muted)
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(theme.soft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func pendingClaimBanner(_ claim: SharedPendingRefundClaim) -> some View {
        Button {
            selectedClaimAccountID = controller.store.accounts.first { !$0.isArchived && $0.selectableForRecords != false }?.id
            claimingRefund = claim
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(theme.income)
                VStack(alignment: .leading, spacing: 2) {
                    Text("收到公费退回 \(SharedLedgerCurrency.display(claim.amountMinor, code: claim.currencyCode))")
                        .font(.footnote.weight(.semibold)).foregroundStyle(theme.text)
                    Text("来自「\(claim.poolName)」，点击存入你的个人账户")
                        .font(.caption).foregroundStyle(theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
        }
        .buttonStyle(.plain)
    }

    private func budgetToastBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.badge.fill")
                .foregroundStyle(theme.dark ? Color(ledgerRGB: 0xFF9C47) : Color(ledgerRGB: 0xD96818))
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(theme.text)
            Spacer()
            Button { sharedLedger.budgetToastMessage = nil } label: {
                Image(systemName: "xmark").font(.caption).foregroundStyle(theme.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
    }

    private var archivedReadOnlyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox.fill").foregroundStyle(theme.muted)
            Text(state?.book.isDissolved == true
                 ? "本账本已解散（只读封存），历史记录与余额完整保留。"
                 : "本账本已封存归档（只读），历史记录与余额完整保留。")
                .font(.footnote)
                .foregroundStyle(theme.muted)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(theme.soft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var summaryTitle: String {
        switch budgetCycle {
        case .event: return "活动总支出"
        case .monthly: return "本月支出"
        case .yearly: return "本年支出"
        }
    }

    private var summaryCard: some View {
        let summary = periodFlowSummary
        let visiblePoolIDs = state.map { Set(sharedLedger.visiblePools(in: $0).map(\.id)) }
        let budget = state.flatMap {
            SharedLedgerSettlementEngine.evaluateBudget(
                in: $0,
                asOf: controller.month,
                periodInterval: budgetCycle == .monthly ? period : nil,
                visiblePoolIDs: visiblePoolIDs
            )
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(summaryTitle).font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted)
                Spacer()
                if let budget {
                    budgetStatusBadge(budget)
                }
                Button {
                    _ = controller.store.updateRecordPreferences {
                        $0.hidesAssetAmounts = !($0.hidesAssetAmounts ?? false)
                    }
                } label: {
                    Image(systemName: hidden ? "eye.slash" : "eye").frame(minWidth: 40, minHeight: 40)
                }
                .accessibilityLabel(hidden ? "显示金额" : "隐藏金额")
            }
            Text(display(summary.expense))
                .ledgerHero(dynamicType.isAccessibilitySize ? 28 : 38).minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(theme.expense)
                .monospacedDigit()
                .accessibilityLabel(hidden ? "已隐藏" : "\(summaryTitle) " + display(summary.expense))

            if let budget {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: budget.clampedFraction)
                        .tint(budgetColor(budget.alertLevel))
                    Group {
                        if dynamicType.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(budget.cycle.chineseTitle) \(display(budget.spentMinor)) / \(display(budget.budgetMinor))")
                                remainingBudgetText(budget)
                            }
                        } else {
                            HStack {
                                Text("\(budget.cycle.chineseTitle) \(display(budget.spentMinor)) / \(display(budget.budgetMinor))")
                                Spacer()
                                remainingBudgetText(budget)
                            }
                        }
                    }
                    .font(.caption2)
                    .monospacedDigit()

                    if let perCapitaSpent = budget.perCapitaSpentMinor,
                       let perCapitaBudget = budget.perCapitaBudgetMinor {
                        Text("人均参考：\(display(perCapitaSpent)) / \(display(perCapitaBudget))")
                            .font(.caption2)
                            .foregroundStyle(theme.muted)
                            .monospacedDigit()
                    }
                }
            }

            HStack {
                Text("收入 ") + Text(display(summary.income)).foregroundColor(theme.income).bold()
                Spacer()
                Text("结余 ") + Text(display(summary.net)).bold()
            }
            .font(.caption)
            .monospacedDigit()
        }
        .ledgerCard()
    }

    @ViewBuilder private func remainingBudgetText(_ budget: SharedBudgetProgress) -> some View {
        if budget.remainingMinor < 0 {
            Text("超支 \(display(abs(budget.remainingMinor)))")
                .foregroundStyle(theme.destructive)
                .fontWeight(.semibold)
        } else {
            Text("剩余 \(display(budget.remainingMinor))")
                .foregroundStyle(theme.muted)
        }
    }

    private func budgetColor(_ level: SharedBudgetAlertLevel) -> Color {
        switch level {
        case .healthy: return theme.accent
        case .warning: return theme.dark ? Color(ledgerRGB: 0xFF9C47) : Color(ledgerRGB: 0xD96818)
        case .exceeded: return theme.destructive
        }
    }

    private func budgetStatusBadge(_ budget: SharedBudgetProgress) -> some View {
        let color = budgetColor(budget.alertLevel)
        let text = budget.alertLevel.chineseBadge ?? "已用 \(budget.percentUsed)%"
        return Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(theme.dark ? 0.22 : 0.12), in: Capsule())
    }

    private var settlementPreviewCard: some View {
        let transfers = currentTransfers
        let poolRemaining = publicPoolBalance
        return Button { showsSettlement = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("谁欠谁 · 去结账").font(.subheadline.weight(.semibold))
                    Spacer()
                    if poolRemaining > 0 {
                        Text("公费池余 \(display(poolRemaining))")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.accentText)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(theme.soft, in: Capsule())
                    } else if poolRemaining < 0 {
                        Text("公费池透支 \(display(abs(poolRemaining)))")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.destructive)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(theme.destructive.opacity(0.12), in: Capsule())
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
                }
                if transfers.isEmpty && poolRemaining == 0 {
                    Text("当前已全部平账").font(.footnote).foregroundStyle(theme.muted)
                } else if transfers.isEmpty {
                    Text("请先处理公费池余额").font(.footnote).foregroundStyle(theme.muted)
                } else {
                    ForEach(Array(transfers.prefix(3).enumerated()), id: \.offset) { _, transfer in
                        HStack {
                            Text("\(sharedLedger.memberName(transfer.fromActorID)) → \(sharedLedger.memberName(transfer.toActorID))")
                                .font(.footnote)
                            Spacer()
                            Text(display(transfer.amountMinor)).font(.footnote.weight(.semibold)).monospacedDigit()
                        }
                    }
                }
            }
            .ledgerCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shared.settlement")
    }

    private func entryCard(_ entry: SharedLedgerEntry) -> some View {
        let isSystem = entry.kind == .settlement || entry.kind == .poolRefund
        let editable = sharedLedger.canEdit(entry: entry)
        let tappable = isSystem || editable
        return Button {
            if isSystem {
                viewingSystemEntry = entry
            } else if editable {
                editingEntry = entry
                showsEditor = true
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: iconName(for: entry))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(iconColor(for: entry))
                    .frame(width: 38, height: 38)
                    .background(iconColor(for: entry).opacity(theme.dark ? 0.22 : 0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entry.note.isEmpty ? entry.categoryName : entry.note)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if isSystem {
                            Text("不计支出")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(theme.muted)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(theme.soft, in: Capsule())
                        } else if !editable && entry.createdByActorID != sharedLedger.currentActorID {
                            Text("仅查看")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.muted)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(theme.soft, in: Capsule())
                        }
                    }
                    Text(subtitle(for: entry))
                        .font(.caption)
                        .foregroundStyle(theme.muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 2)
                Text(display(entry.baseAmountMinor))
                    .font(.subheadline.bold())
                    .monospacedDigit()
                    .foregroundStyle(amountColor(for: entry))
            }
            .padding(14)
            .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
        }
        .buttonStyle(.plain)
        .disabled(!tappable)
    }

    private var periodEntries: [SharedLedgerEntry] {
        (state?.entries ?? [])
            .filter { entry in
                guard sharedLedger.canView(entry: entry) else { return false }
                switch budgetCycle {
                case .event: return true
                case .monthly: return period.contains(entry.date)
                case .yearly: return yearInterval.contains(entry.date)
                }
            }
            .sorted { $0.date > $1.date }
    }

    private var filteredEntries: [SharedLedgerEntry] {
        guard let filterID = selectedMemberFilterID else { return periodEntries }
        return periodEntries.filter { entry in
            entry.createdByActorID == filterID
                || entry.payerActorID == filterID
                || entry.settlementFromActorID == filterID
                || entry.settlementToActorID == filterID
                || entry.splitAllocations.contains { $0.actorID == filterID }
        }
    }

    private var groupedEntries: [(date: Date, entries: [SharedLedgerEntry])] {
        Dictionary(grouping: filteredEntries) { Calendar.current.startOfDay(for: $0.date) }
            .map { (date: $0.key, entries: $0.value) }
            .sorted { $0.date > $1.date }
    }

    private var periodFlowSummary: (expense: Int64, income: Int64, net: Int64) {
        var expense: Int64 = 0
        var income: Int64 = 0
        for entry in periodEntries {
            switch entry.kind {
            case .expense: expense = Money.saturatedSum([expense, entry.baseAmountMinor])
            case .income: income = Money.saturatedSum([income, entry.baseAmountMinor])
            case .poolTransfer, .poolRefund, .settlement: break
            }
        }
        return (expense, income, Money.saturatedSubtract(income, expense))
    }

    private var publicPoolBalance: Int64 {
        guard let state else { return 0 }
        let summary = SharedLedgerSettlementEngine.bookFlowSummary(in: state)
        return state.pools
            .filter { !$0.isArchived && $0.isPublicPool }
            .reduce(Int64(0)) { Money.saturatedSum([$0, summary.poolBalancesMinor[$1.id] ?? 0]) }
    }

    private var currentTransfers: [SharedSettlementTransfer] {
        guard let state else { return [] }
        return SharedLedgerSettlementEngine.simplifyDebts(
            balances: SharedLedgerSettlementEngine.memberBalances(in: state)
        )
    }

    private func subtitle(for entry: SharedLedgerEntry) -> String {
        guard let state else { return entry.categoryName }
        let label = entry.payerDisplayLabel(
            members: state.members,
            pools: state.pools,
            disclosures: []
        )
        var parts = [label]
        if state.book.bookKind == .groupAA, entry.kind == .expense, !entry.splitAllocations.isEmpty {
            if let mine = entry.splitAllocations.first(where: { $0.actorID == sharedLedger.currentActorID })?.amountMinor {
                parts.append("我摊 \(display(mine))")
            } else {
                parts.append("未参与")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func iconName(for entry: SharedLedgerEntry) -> String {
        switch entry.kind {
        case .expense: return "tag.fill"
        case .income: return "tray.and.arrow.down.fill"
        case .poolTransfer: return "arrow.down.circle.fill"
        case .poolRefund: return "arrow.uturn.backward.circle.fill"
        case .settlement: return "arrow.left.arrow.right"
        }
    }

    private func iconColor(for entry: SharedLedgerEntry) -> Color {
        switch entry.kind {
        case .expense: return theme.accentText
        case .income, .poolTransfer, .poolRefund: return theme.income
        case .settlement: return theme.transfer
        }
    }

    private func amountColor(for entry: SharedLedgerEntry) -> Color {
        switch entry.kind {
        case .expense: return theme.expense
        case .income, .poolRefund: return theme.income
        case .poolTransfer, .settlement: return theme.transfer
        }
    }

    private func display(_ minor: Int64) -> String {
        hidden ? "••••" : SharedLedgerCurrency.display(minor, code: currencyCode)
    }

    private func eligiblePersonalAccounts(forCurrency code: String) -> [LedgerAccount] {
        guard SharedLedgerCurrency.decimalDigits(for: code) == 2 else { return [] }
        return controller.store.accounts.filter {
            !$0.isArchived
                && $0.selectableForRecords != false
                && $0.currencyCode.uppercased() == code.uppercased()
        }
    }

    private func shiftPeriod(_ step: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let component: Calendar.Component = budgetCycle == .yearly ? .year : .month
        let base = budgetCycle == .yearly ? controller.month : period.start
        if let date = Calendar.current.date(byAdding: component, value: step, to: base) {
            controller.month = date
        }
    }
}
