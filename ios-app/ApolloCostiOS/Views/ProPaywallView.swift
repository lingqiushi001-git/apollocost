import ApolloCostCore
import StoreKit
import SwiftUI

struct ProBadgeView: View {
    enum Style {
        case pro
        case free
        case comingSoon
    }

    @Environment(\.ledgerTheme) private var theme
    let style: Style
    var customText: String? = nil

    var body: some View {
        let text: String = {
            if let customText { return customText }
            switch style {
            case .pro: return "Pro"
            case .free: return "免费"
            case .comingSoon: return "暂未开放"
            }
        }()

        let fg: Color = {
            switch style {
            case .pro: return Color(ledgerRGB: 0x8F5A12)
            case .free: return theme.accentText
            case .comingSoon: return theme.muted
            }
        }()

        let bg: Color = {
            switch style {
            case .pro: return Color(ledgerRGB: 0xF5E3C2).opacity(theme.dark ? 0.25 : 0.85)
            case .free: return theme.soft
            case .comingSoon: return theme.soft.opacity(0.8)
            }
        }()

        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(style == .pro && theme.dark ? Color(ledgerRGB: 0xF6C775) : fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(bg, in: Capsule())
    }
}

struct ProPaywallView: View {
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme

    let presentation: PaywallPresentation

    @State private var selectedSlotID: String = ""
    @State private var showingRedeem = false
    @State private var showingOfferCode = false
    @State private var feedbackMessage: String?

    private var slots: [LedgerMonetizationConfig.ProductSlot] {
        monetization.config.productSlots
    }

    private var selectedSlot: LedgerMonetizationConfig.ProductSlot? {
        slots.first { $0.id == selectedSlotID }
            ?? slots.first { $0.isRecommended }
            ?? slots.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroHeader
                    if let trigger = presentation.feature {
                        contextBanner(trigger)
                    }
                    pricingSection
                    primaryCTAButton
                    benefitsComparisonCard
                    footerActions
                    complianceNotice
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(theme.background)
            .navigationTitle("ApolloCost Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("稍后再说") { dismiss() }
                }
            }
            .onAppear {
                if selectedSlotID.isEmpty {
                    selectedSlotID = slots.first(where: \.isRecommended)?.id ?? slots.first?.id ?? ""
                }
            }
            .sheet(isPresented: $showingRedeem) {
                RedeemCodeSheet()
                    .environmentObject(monetization)
            }
            .offerCodeRedemption(isPresented: $showingOfferCode) { result in
                if case .success = result {
                    Task { await monetization.refreshStoreEntitlements() }
                }
            }
            .alert("会员提示", isPresented: Binding(
                get: { feedbackMessage != nil || monetization.statusMessage != nil },
                set: { if !$0 { feedbackMessage = nil; monetization.statusMessage = nil } }
            )) {
                Button("好", role: .cancel) {
                    feedbackMessage = nil
                    monetization.statusMessage = nil
                }
            } message: {
                Text(feedbackMessage ?? monetization.statusMessage ?? "")
            }
        }
    }

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.20), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("升级 ApolloCost Pro")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Text("核心记账永久免费 · 按需解锁装扮与无限规则")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.86))
                }
                Spacer()
            }
            if monetization.isPro {
                Text("当前状态：\(monetization.entitlementState.displayTitle)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.18), in: Capsule())
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [theme.accent, theme.accent.opacity(0.78)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .shadow(color: .black.opacity(theme.dark ? 0.25 : 0.10), radius: 10, y: 4)
    }

    private func contextBanner(_ feature: LedgerProFeature) -> some View {
        HStack(spacing: 10) {
            Image(systemName: feature.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accentText)
                .frame(width: 30, height: 30)
                .background(theme.soft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(presentation.contextHint ?? presentation.freeLimit.map { "免费版上限 \($0) 条 · \(feature.chineseTitle)" } ?? "Pro 专享 · \(feature.chineseTitle)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.text)
                Text(feature.chineseDetail)
                    .font(.caption)
                    .foregroundStyle(theme.muted)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 5, y: 1.5)
    }

    private var pricingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("选择方案")
                    .font(.headline)
                    .foregroundStyle(theme.text)
                Spacer()
                if monetization.isLoadingProducts {
                    ProgressView().scaleEffect(0.8)
                }
            }
            VStack(spacing: 10) {
                ForEach(slots) { slot in
                    let isSelected = slot.id == (selectedSlot?.id ?? "")
                    let showTrial = monetization.isEligibleForIntroTrial(for: slot)
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            selectedSlotID = slot.id
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? theme.accentText : theme.muted.opacity(0.6))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(slot.period.chineseTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(theme.text)
                                    if slot.isRecommended {
                                        Text("推荐")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(theme.accentForeground)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(theme.accent, in: Capsule())
                                    }
                                    if showTrial, let days = slot.trialDays {
                                        Text("享 \(days) 天免费试用")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(theme.income)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(theme.income.opacity(theme.dark ? 0.22 : 0.12), in: Capsule())
                                    }
                                }
                                if let note = slot.fallbackMonthlyNote {
                                    Text(note)
                                        .font(.caption)
                                        .foregroundStyle(theme.muted)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                // Apple 3.1.2: 实际扣款金额必须为最醒目的价格元素
                                Text(monetization.displayPrice(for: slot))
                                    .font(.title3.bold().monospacedDigit())
                                    .foregroundStyle(theme.text)
                                Text(slot.period.chinesePeriodSuffix)
                                    .font(.caption2)
                                    .foregroundStyle(theme.muted)
                            }
                        }
                        .padding(14)
                        .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(isSelected ? theme.accent : theme.hairline, lineWidth: isSelected ? 2 : 1)
                        }
                        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.04), radius: 5, y: 1.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var primaryCTAButton: some View {
        let slot = selectedSlot
        let buttonTitle: String = {
            if monetization.isProcessingPurchase { return "正在处理..." }
            guard let slot else { return "开通 Pro" }
            if monetization.isEligibleForIntroTrial(for: slot), let days = slot.trialDays {
                return "开始 \(days) 天免费试用（到期 \(monetization.displayPrice(for: slot))/年）"
            }
            if slot.period == .lifetime {
                return "立即永久买断（\(monetization.displayPrice(for: slot))）"
            }
            return "立即开通 \(slot.period.chineseTitle)（\(monetization.displayPrice(for: slot))）"
        }()

        return Button {
            guard let slot else { return }
            Task { await monetization.purchase(slot: slot) }
        } label: {
            Text(buttonTitle)
                .font(.subheadline.bold())
                .foregroundStyle(theme.accentForeground)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(monetization.isProcessingPurchase || selectedSlot == nil)
    }

    private var benefitsComparisonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("权益一览（Free vs Pro）")
                .font(.headline)
                .foregroundStyle(theme.text)
            ForEach(LedgerProFeature.allCases) { feature in
                let policy = monetization.config.policy(for: feature)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: feature.systemImage)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.accentText)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(feature.chineseTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.text)
                            switch policy {
                            case .free:
                                ProBadgeView(style: .free)
                            case .proOnly:
                                ProBadgeView(style: .pro)
                            case .quotaLimited(let limit):
                                ProBadgeView(style: .pro, customText: "Free \(limit) 条 · Pro 无限")
                            case .planned:
                                ProBadgeView(style: .comingSoon)
                            }
                        }
                        Text(feature.chineseDetail)
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                    }
                }
            }
            Divider()
            HStack(spacing: 6) {
                ProBadgeView(style: .free, customText: "永久免费")
                Text("日常记账、语音速记、截图 OCR、账单导入、周期可视化、统计/资产定制、Excel 导出、v3 备份与密码保护")
                    .font(.caption2)
                    .foregroundStyle(theme.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
    }

    private var footerActions: some View {
        HStack(spacing: 16) {
            Button("恢复购买") {
                Task { await monetization.restorePurchases() }
            }
            .disabled(monetization.isProcessingPurchase)
            Text("·").foregroundStyle(theme.muted)
            Button("兑换码激活") { showingRedeem = true }
            Text("·").foregroundStyle(theme.muted)
            Button("Apple 优惠码") { showingOfferCode = true }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(theme.accentText)
        .frame(maxWidth: .infinity)
    }

    private var complianceNotice: some View {
        Text("订阅费用将在确认购买时通过 Apple ID 扣款。自动续订方案将在当前周期结束前至少 24 小时自动续费，你可随时在「系统设置 → Apple ID → 订阅」中取消。永久买断不含未来独立 AI 服务用量。停费或过期不会删除或锁死任何历史账单与本地备份。")
            .font(.caption2)
            .foregroundStyle(theme.muted)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 6)
    }
}

struct RedeemCodeSheet: View {
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme

    @State private var codeText = ""
    @State private var resultText: String?
    @State private var isError = false

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section {
                    TextField("输入兑换码（APOLLO-...）", text: $codeText)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .monospaced()
                    Button {
                        switch monetization.redeem(code: codeText) {
                        case .success(let grant):
                            isError = false
                            resultText = "激活成功：\(grant.chineseTitle)"
                            codeText = ""
                        case .failure(let error):
                            isError = true
                            resultText = error.localizedDescription
                        }
                    } label: {
                        Text("立即激活")
                            .font(.subheadline.bold())
                            .foregroundStyle(theme.accentForeground)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                } header: {
                    Text("激活 Pro 权益")
                } footer: {
                    Text("支持激活 Pro 月卡（+30 天）、年卡（+365 天，自动顺延叠加）或永久买断权益。兑换码仅在校验通过后写入本机受保护存储，不会写入账本文件。")
                }

                if let resultText {
                    Section("激活结果") {
                        Label(resultText, systemImage: isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(isError ? theme.expense : theme.income)
                    }
                }

                #if DEBUG
                Section("本地验收测试码（仅 Debug 构建）") {
                    debugCodeRow("月卡 +30 天", code: LedgerRedeemCodeEngine.debugMonthlyCode)
                    debugCodeRow("年卡 +365 天", code: LedgerRedeemCodeEngine.debugYearlyCode)
                    debugCodeRow("永久 Pro", code: LedgerRedeemCodeEngine.debugLifetimeCode)
                    Button("重置本地测试会员与积分", role: .destructive) {
                        monetization.resetLocalMonetizationForDebug()
                        resultText = "已重置本地测试状态。"
                        isError = false
                    }
                }
                #endif
            }
            .navigationTitle("兑换码激活")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func debugCodeRow(_ label: String, code: String) -> some View {
        Button {
            codeText = code
        } label: {
            HStack {
                Text(label).foregroundStyle(theme.text)
                Spacer()
                Text(code)
                    .font(.caption.monospaced())
                    .foregroundStyle(theme.muted)
            }
        }
    }
}
