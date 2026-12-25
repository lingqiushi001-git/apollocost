import ApolloCostCore
import SwiftUI

struct TaskCenterView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.ledgerTheme) private var theme

    @State private var feedback: String?
    @State private var showingRedeem = false

    private var todayKey: String { LedgerTaskCenterEngine.dayKey(for: Date()) }
    private var weekKey: String { LedgerTaskCenterEngine.weekKey(for: Date()) }

    private var hasEntryToday: Bool {
        let cal = Calendar.current
        return controller.store.entries.contains {
            [.expense, .income, .transfer].contains($0.kind) && cal.isDateInToday($0.accountingDate)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                pointsHeaderCard
                dailyTasksSection
                redemptionSection
                referralPlannedSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .background(theme.background)
        .navigationTitle("任务中心")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("兑换码") { showingRedeem = true }
            }
        }
        .sheet(isPresented: $showingRedeem) {
            RedeemCodeSheet()
                .environmentObject(monetization)
        }
        .alert("任务中心", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button("好", role: .cancel) { feedback = nil }
        } message: {
            Text(feedback ?? "")
        }
    }

    private var pointsHeaderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("当前可用积分")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("\(monetization.taskState.points)")
                        .ledgerHero(36)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(monetization.entitlementState.displayTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.20), in: Capsule())
                    Text("连续签到 \(monetization.taskState.checkInStreak) 天")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.82))
                }
            }
            if case .promotionalPro(let expiresAt) = monetization.entitlementState {
                Text("体验卡有效期至 \(expiresAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.88))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [theme.accent, theme.accent.opacity(0.80)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .shadow(color: .black.opacity(theme.dark ? 0.22 : 0.10), radius: 8, y: 3)
    }

    private var dailyTasksSection: some View {
        let checkedIn = monetization.taskState.lastCheckInDayKey == todayKey
        let bookedClaimed = monetization.taskState.lastBookkeepingClaimDayKey == todayKey
        let receiptClaimed = monetization.taskState.lastReceiptClaimWeekKey == weekKey

        return VStack(alignment: .leading, spacing: 8) {
            Text("日常任务")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                taskRow(
                    icon: "calendar.badge.checkmark",
                    title: "每日签到",
                    detail: "每天 +10 分 · 连续 7 天额外 +20 分",
                    buttonTitle: checkedIn ? "已签到" : "签到",
                    disabled: checkedIn
                ) {
                    switch monetization.claimDailyCheckIn() {
                    case .success(let earned): feedback = "签到成功，获得 +\(earned) 积分。"
                    case .failure(let error): feedback = error.localizedDescription
                    }
                }
                Divider().padding(.leading, 52)
                taskRow(
                    icon: "square.and.pencil",
                    title: "每日记账打卡",
                    detail: hasEntryToday ? "今日已记账，点击领取 +15 分" : "今日完成 1 笔记账后领取 +15 分",
                    buttonTitle: bookedClaimed ? "已领取" : "领取",
                    disabled: bookedClaimed
                ) {
                    switch monetization.claimDailyBookkeeping(hasEntryToday: hasEntryToday) {
                    case .success(let earned): feedback = "打卡成功，获得 +\(earned) 积分。"
                    case .failure(let error): feedback = error.localizedDescription
                    }
                }
                Divider().padding(.leading, 52)
                taskRow(
                    icon: "receipt",
                    title: "每周小票复盘",
                    detail: "每周可领 1 次，奖励 +10 分",
                    buttonTitle: receiptClaimed ? "本周已领" : "领取",
                    disabled: receiptClaimed
                ) {
                    switch monetization.claimWeeklyReceipt() {
                    case .success(let earned): feedback = "领取成功，获得 +\(earned) 积分。"
                    case .failure(let error): feedback = error.localizedDescription
                    }
                }
            }
            .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
        }
    }

    private func taskRow(icon: String, title: String, detail: String, buttonTitle: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.accentText)
                .frame(width: 32, height: 32)
                .background(theme.soft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(theme.text)
                Text(detail).font(.caption).foregroundStyle(theme.muted)
            }
            Spacer(minLength: 8)
            Button(action: action) {
                Text(buttonTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(disabled ? theme.muted : theme.accentForeground)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(disabled ? theme.soft : theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var redemptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("积分兑换限时 Pro 体验卡")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 4)
            VStack(spacing: 8) {
                ForEach(LedgerTaskRedemptionItem.catalog) { item in
                    let enough = monetization.taskState.points >= item.pointsCost
                    HStack(spacing: 12) {
                        Image(systemName: "gift.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(ledgerRGB: 0x8F5A12))
                            .frame(width: 32, height: 32)
                            .background(Color(ledgerRGB: 0xF5E3C2).opacity(theme.dark ? 0.25 : 0.85), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.chineseTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.text)
                            Text("\(item.pointsCost) 积分")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.muted)
                        }
                        Spacer()
                        Button {
                            switch monetization.redeemTaskPoints(item: item) {
                            case .success(let expiry):
                                feedback = "兑换成功！Pro 体验有效期至 \(expiry.formatted(date: .abbreviated, time: .shortened))。"
                            case .failure(let error):
                                feedback = error.localizedDescription
                            }
                        } label: {
                            Text("兑换")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(enough ? theme.accentForeground : theme.muted)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 30)
                                .background(enough ? theme.accent : theme.soft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
                }
            }
        }
    }

    private var referralPlannedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("拉新与分享奖励")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                plannedRow(icon: "person.badge.plus", title: "邀请好友注册", detail: "待服务端账号体系上线后开放（走合规优惠码）")
                Divider().padding(.leading, 52)
                plannedRow(icon: "crown", title: "邀请好友订阅", detail: "待服务端订单归因与防刷风控上线后开放")
            }
            .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
        }
    }

    private func plannedRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.muted)
                .frame(width: 32, height: 32)
                .background(theme.soft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(theme.text)
                    ProBadgeView(style: .comingSoon)
                }
                Text(detail).font(.caption).foregroundStyle(theme.muted)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}
