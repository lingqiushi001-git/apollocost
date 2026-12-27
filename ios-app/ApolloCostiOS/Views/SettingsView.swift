import ApolloCostCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var modalRoute: Route?
    @State private var returnAfterDismissal = false
    @State private var replacement: Replacement?
    @State private var error: String?
    var onReturnToLedger: () -> Void

    private enum Replacement: String, Identifiable {
        case demo = "载入纯合成演示数据", clear = "清空本地演示账本"
        var id: Self { self }
    }

    private struct SectionGroup: Identifiable {
        let id: String
        let chineseTitle: String
        let englishTitle: String
        let items: [TopLevelItem]
    }

    private enum TopLevelItem: Identifiable, Equatable {
        case hub(Hub)
        case direct(Route)

        var id: String {
            switch self {
            case .hub(let hub): "hub." + hub.rawValue
            case .direct(let route): "direct." + route.rawValue
            }
        }
    }

    private enum Hub: String, Identifiable {
        case ledgerSettings
        case financialPlanning
        case reimbursementRefund
        case importExport
        case securityBackup
        case recordingSettings
        case personalizationSettings
        case helpAbout

        var id: Self { self }

        var chineseTitle: String {
            switch self {
            case .ledgerSettings: "账本设置"
            case .financialPlanning: "财务规划"
            case .reimbursementRefund: "报销退款"
            case .importExport: "导入导出"
            case .securityBackup: "安全备份"
            case .recordingSettings: "记账设置"
            case .personalizationSettings: "个性设置"
            case .helpAbout: "帮助关于"
            }
        }

        var englishTitle: String {
            switch self {
            case .ledgerSettings: "Ledger setup"
            case .financialPlanning: "Planning"
            case .reimbursementRefund: "Claims & refunds"
            case .importExport: "Import & export"
            case .securityBackup: "Backup & security"
            case .recordingSettings: "Recording"
            case .personalizationSettings: "Personalization"
            case .helpAbout: "Help & about"
            }
        }

        var icon: String {
            switch self {
            case .ledgerSettings: "books.vertical"
            case .financialPlanning: "chart.pie"
            case .reimbursementRefund: "arrow.uturn.backward"
            case .importExport: "arrow.up.arrow.down.square"
            case .securityBackup: "externaldrive.badge.checkmark"
            case .recordingSettings: "square.and.pencil"
            case .personalizationSettings: "paintbrush"
            case .helpAbout: "questionmark.circle"
            }
        }

        var routes: [Route] {
            switch self {
            case .ledgerSettings: [.books, .categories, .tags, .templates, .currency]
            case .financialPlanning: [.budget, .savings, .recurring, .installments]
            case .reimbursementRefund: [.reimbursements, .refunds]
            case .importExport: [.billImport, .screenshot, .excelExport, .receipt]
            case .securityBackup: [.backup, .password, .cloud]
            case .recordingSettings: [.recordingBehavior, .autoMapping, .efficiency, .billImages, .locationAndMap]
            case .personalizationSettings: [.appearance, .homeDisplay, .assets, .statistics, .language]
            case .helpAbout: [.guide, .faq, .feedback, .membership, .share]
            }
        }
    }

    private enum Route: String, Identifiable {
        case password, cloud, billImport, excelExport, screenshot
        case recurring, installments, categories, tags, budget, reimbursements, currency
        case assets, statistics, templates, refunds, books, savings, locationAndMap, billImages
        case backup, efficiency, autoMapping, recordingBehavior, homeDisplay, appearance
        case faq, guide, feedback, share, language
        case search, receipt, membership

        var id: Self { self }

        var label: (chinese: String, english: String, icon: String) {
            switch self {
            case .password: ("密码保护", "Password lock", "lock")
            case .cloud: ("云端同步", "Cloud sync", "icloud")
            case .billImport: ("账单导入", "Bill import", "tray.and.arrow.down")
            case .excelExport: ("表格导出", "Excel export", "tablecells")
            case .screenshot: ("截图导入", "OCR import", "text.viewfinder")
            case .recurring: ("周期管理", "Recurring", "repeat")
            case .installments: ("消费分期", "Installments", "creditcard")
            case .categories: ("分类管理", "Categories", "square.grid.2x2")
            case .tags: ("标签管理", "Tags", "tag")
            case .budget: ("预算管理", "Budgets", "chart.pie")
            case .reimbursements: ("报销管理", "Reimbursements", "arrow.uturn.backward")
            case .currency: ("货币汇率", "Currencies", "dollarsign.circle")
            case .assets: ("资产设置", "Assets", "wallet.bifold")
            case .statistics: ("统计设置", "Statistics", "chart.bar")
            case .templates: ("记账模板", "Templates", "doc.on.clipboard")
            case .refunds: ("报销规则", "Claim rules", "arrowshape.turn.up.backward")
            case .books: ("账本管理", "Ledgers", "books.vertical")
            case .savings: ("存钱计划", "Savings", "target")
            case .locationAndMap: ("记账地图", "Location map", "map")
            case .billImages: ("账单图片", "Bill images", "photo")
            case .backup: ("备份恢复", "Backup & restore", "archivebox")
            case .autoMapping: ("自动归类", "Auto-categorization", "wand.and.stars")
            case .efficiency: ("速记提醒", "Quick entry & reminders", "bell.badge")
            case .recordingBehavior: ("记账体验", "Recording experience", "keyboard")
            case .homeDisplay: ("首页显示", "Home & display", "rectangle.3.group")
            case .appearance: ("外观主题", "Appearance", "sun.max")
            case .faq: ("常见问题", "FAQ", "questionmark.circle")
            case .guide: ("使用指南", "User guide", "book")
            case .feedback: ("意见反馈", "Feedback", "square.and.pencil")
            case .share: ("分享应用", "Share app", "square.and.arrow.up")
            case .language: ("语言设置", "Language", "globe")
            case .search: ("搜索账单", "Search", "magnifyingglass")
            case .receipt: ("账单小票", "Receipts", "receipt")
            case .membership: ("权益说明", "Free / Pro", "seal")
            }
        }

        var subtitle: (chinese: String, english: String) {
            switch self {
            case .books: ("新建、重命名与切换多账本", "Create, rename and switch ledgers")
            case .categories: ("维护一级与二级收支分类", "Manage parent and child categories")
            case .tags: ("自定义账单标签与筛选维度", "Manage transaction tags")
            case .templates: ("常用收支一键套用模板", "One-tap reusable templates")
            case .budget: ("月度与分类预算进度管理", "Monthly and category budgets")
            case .savings: ("长期目标与存款进度追踪", "Track savings goals")
            case .recurring: ("支出订阅、固定收入与周期划转", "Subscriptions, income & transfers")
            case .installments: ("分期计划与各期入账核对", "Manage installment plans")
            case .reimbursements: ("待报销与批量入账核销", "Track pending and claimed items")
            case .refunds: ("退款报销开关与批量报销分摊规则", "Refund/claim toggles & batch allocation")
            case .billImport: ("导入微信支付宝等账单文件", "Import CSV/XLSX statements")
            case .screenshot: ("票据照片本机离线 OCR 识别", "Offline receipt OCR import")
            case .excelExport: ("导出标准表格用于核对归档", "Export structured Excel reports")
            case .receipt: ("生成小票与周期分享卡片", "Generate receipt and period cards")
            case .backup: ("完整本地备份与只读恢复校验", "Full backup and safe restore")
            case .password: ("面容 ID 与设备密码保护", "Face ID & passcode lock")
            case .cloud: ("ApolloCost 私有 iCloud 同步", "Planned private iCloud sync")
            case .appearance: ("浅深色、清瓷色板、字体与账单图标", "Theme, palette, fonts & bill icons")
            case .recordingBehavior: ("键盘、时间分类选择、复制与搜索习惯", "Keypad, pickers, duplication & search")
            case .homeDisplay: ("金额格式、分类层级、首页摘要与底部导航", "Money format, categories, summary & dock")
            case .language: ("切换中文或英文界面显示", "Switch app language")
            case .currency: ("启停多币种与维护自定义汇率", "Currencies and custom rates")
            case .assets: ("账户卡片字段与推荐账户规则", "Card fields and default accounts")
            case .statistics: ("统计模块顺序、显隐与统计口径", "Chart order, visibility and rules")
            case .billImages: ("附件图片开关与压缩画质", "Attachment toggle and quality")
            case .autoMapping: ("关键词匹配分类与账户", "Match categories and accounts by keyword")
            case .efficiency: ("秒开记账模式与每日记账提醒", "Instant recording & daily reminders")
            case .locationAndMap: ("默认关闭定位，仅主动记录", "Off by default, planned feature")
            case .guide: ("快速上手核心记账与核对流程", "Quick start walkthrough")
            case .faq: ("常见财务规则与使用疑问解答", "Common rules and answers")
            case .feedback: ("整理本地问题反馈草稿", "Draft feedback locally")
            case .membership: ("Free / Pro 权益边界与数据承诺", "Tier boundaries and promises")
            case .share: ("分享 ApolloCost 给朋友", "Share ApolloCost")
            case .search: ("全局搜索分类、备注与金额", "Global bill search")
            }
        }

        var badge: (chinese: String, english: String)? {
            switch self {
            case .cloud, .locationAndMap: ("暂未开放", "Coming soon")
            default: nil
            }
        }

        var usesNavigationPush: Bool {
            switch self {
            case .tags, .assets, .refunds, .billImages, .efficiency, .autoMapping,
                 .recordingBehavior, .homeDisplay, .appearance, .language, .faq,
                 .guide, .feedback, .share, .password, .cloud, .locationAndMap, .membership:
                true
            case .billImport, .screenshot, .excelExport, .receipt, .backup,
                 .books, .categories, .budget, .reimbursements, .recurring,
                 .installments, .savings, .templates, .currency, .statistics, .search:
                false
            }
        }
    }

    private let sections: [SectionGroup] = [
        SectionGroup(id: "ledger", chineseTitle: "账本工具", englishTitle: "Ledger tools",
                     items: [.hub(.ledgerSettings), .hub(.financialPlanning), .hub(.reimbursementRefund)]),
        SectionGroup(id: "data", chineseTitle: "数据安全", englishTitle: "Data & safety",
                     items: [.hub(.importExport), .hub(.securityBackup)]),
        SectionGroup(id: "system", chineseTitle: "系统设置", englishTitle: "Settings",
                     items: [.hub(.recordingSettings), .hub(.personalizationSettings)]),
        SectionGroup(id: "about", chineseTitle: "关于应用", englishTitle: "About",
                     items: [.hub(.helpAbout)])
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    profileCard
                    membershipBannerCard
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(ledgerLocalized(locale, section.chineseTitle, section.englishTitle))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(theme.muted)
                                .padding(.horizontal, 6)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(section.items) { item in
                                    topLevelRow(item)
                                    if item != section.items.last {
                                        Divider().padding(.leading, 40)
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 4)
                            .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 16)
            }
            .background(theme.background)
            .navigationTitle(ledgerLocalized(locale, "我的", "Me"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    toolsMenu
                }
            }
        }
        .sheet(item: $modalRoute, onDismiss: {
            guard returnAfterDismissal else { return }
            returnAfterDismissal = false
            onReturnToLedger()
        }) { destination in
            modalDestinationView(destination)
        }
        .confirmationDialog(replacement?.rawValue ?? "", isPresented: Binding(get: { replacement != nil },
                            set: { if !$0 { replacement = nil } }), titleVisibility: .visible, presenting: replacement) { action in
            Button(action.rawValue, role: .destructive) { error = controller.replaceWithDemo(populated: action == .demo) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("将替换此应用内的全部账本、账户、流水和导入历史，包括你手动录入的数据。此操作无法撤销。")
        }
        .ledgerSettingsError($error)
    }

    private var membershipBannerCard: some View {
        HStack(spacing: 10) {
            Button {
                monetization.presentPaywall(for: nil)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: monetization.isPro ? "crown.fill" : "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(monetization.isPro ? Color(ledgerRGB: 0xF6C775) : .white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(monetization.entitlementState.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(monetization.isPro ? "已解锁全部装扮与无限规则" : "¥29.9/年 · 解锁装扮与无限规则")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(monetization.isPro ? "详情" : "升级")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 26)
                        .background(Color.white, in: Capsule())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.proBanner")

            NavigationLink {
                TaskCenterView()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "gift.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(monetization.taskState.points)分")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .frame(width: 48, height: 42)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("任务中心")
            .accessibilityIdentifier("settings.taskCenter")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            LinearGradient(
                colors: [theme.accent, theme.accent.opacity(0.80)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .shadow(color: .black.opacity(theme.dark ? 0.20 : 0.08), radius: 6, y: 2)
    }

    private var profileCard: some View {
        let preferences = controller.store.recordPreferencesSnapshot
        let summary = LedgerSettingsWorkbenchSummary.make(from: controller.store, isViewingRestoredCopy: controller.isViewingRestoredCopy)
        let displayName: String = {
            let trimmed = (preferences.profileDisplayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? ledgerLocalized(locale, "本地用户", "Local user") : trimmed
        }()
        let compactSummary = ledgerLocalized(
            locale,
            "\(summary.activeBookName) · \(summary.activeBookCount) 账本 · \(summary.activeAccountCount) 账户 · \(summary.activeBookEntryCount) 流水",
            "\(summary.activeBookName) · \(summary.activeBookCount) ledgers · \(summary.activeAccountCount) accounts · \(summary.activeBookEntryCount) entries"
        )

        return NavigationLink {
            ProfileSettingsView()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ProfileAvatarView(
                        imageData: preferences.profileAvatarImageData,
                        symbol: preferences.profileAvatarSymbol,
                        size: 56
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayName)
                            .font(.headline)
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                        if summary.isViewingRestoredCopy {
                            Text(ledgerLocalized(locale, "恢复副本 · 只读预览", "Restored copy · Read-only"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else {
                            Text(ledgerLocalized(locale, "本机离线档案", "On-device offline profile"))
                                .font(.caption)
                                .foregroundStyle(theme.muted)
                        }
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Text(ledgerLocalized(locale, "编辑资料", "Edit"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.muted)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.muted.opacity(0.75))
                    }
                }
                Divider()
                Text(compactSummary)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(14)
            .background(theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.profile")
    }

    @ViewBuilder private func topLevelRow(_ item: TopLevelItem) -> some View {
        switch item {
        case .hub(let hub):
            NavigationLink {
                hubDetailView(hub)
            } label: {
                rowContent(
                    icon: hub.icon,
                    title: ledgerLocalized(locale, hub.chineseTitle, hub.englishTitle),
                    subtitle: nil,
                    badge: nil
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.hub." + hub.rawValue)
        case .direct(let destination):
            routeRow(destination, showsSubtitle: false)
        }
    }

    private func hubDetailView(_ hub: Hub) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(hub.routes) { destination in
                        routeRow(destination, showsSubtitle: true)
                        if destination != hub.routes.last {
                            Divider().padding(.leading, 40)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .background(theme.background)
        .navigationTitle(ledgerLocalized(locale, hub.chineseTitle, hub.englishTitle))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func routeRow(_ destination: Route, showsSubtitle: Bool) -> some View {
        let subtitle = showsSubtitle ? ledgerLocalized(locale, destination.subtitle.chinese, destination.subtitle.english) : nil
        let badge = destination.badge.map { ledgerLocalized(locale, $0.chinese, $0.english) }
        if destination.usesNavigationPush {
            NavigationLink {
                pushedDestinationView(destination)
            } label: {
                rowContent(icon: destination.label.icon, title: title(destination), subtitle: subtitle, badge: badge)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings." + destination.rawValue)
        } else {
            Button {
                modalRoute = destination
            } label: {
                rowContent(icon: destination.label.icon, title: title(destination), subtitle: subtitle, badge: badge)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings." + destination.rawValue)
        }
    }

    private func rowContent(icon: String, title: String, subtitle: String?, badge: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.accentText)
                .frame(width: 28, height: 28)
                .background(theme.soft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.soft, in: Capsule())
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.muted.opacity(0.75))
        }
        .frame(minHeight: subtitle == nil ? 48 : 56)
        .contentShape(Rectangle())
    }

    private var toolsMenu: some View {
        Menu {
            Button(title(.search), systemImage: Route.search.label.icon) { modalRoute = .search }
            #if DEBUG
            Section(ledgerLocalized(locale, "本机账本", "Local ledger")) {
                Button(Replacement.demo.rawValue) { replacement = .demo }
                Button(ledgerLocalized(locale, "载入共享演示账本", "Load shared demo ledgers")) {
                    sharedLedger.loadDemoSharedLedgers()
                    onReturnToLedger()
                }
                Button(Replacement.clear.rawValue, role: .destructive) { replacement = .clear }
            }
            #endif
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel(ledgerLocalized(locale, "账本工具", "Ledger tools"))
    }

    private func title(_ destination: Route) -> String {
        ledgerLocalized(locale, destination.label.chinese, destination.label.english)
    }

    @ViewBuilder private func pushedDestinationView(_ destination: Route) -> some View {
        switch destination {
        case .tags: TagManagerView()
        case .assets: AssetSettingsView()
        case .refunds: RefundSettingsView()
        case .billImages: BillImageSettingsView()
        case .efficiency: EfficiencySettingsView()
        case .autoMapping: AutoMappingSettingsView()
        case .recordingBehavior: RecordingBehaviorSettingsView()
        case .homeDisplay: HomeDisplaySettingsView()
        case .appearance: AppearanceSettingsView()
        case .language: LanguageSettingsView()
        case .faq: SettingsHelpView(kind: .faq)
        case .guide: SettingsHelpView(kind: .guide)
        case .feedback: SettingsFeedbackView()
        case .share: SettingsHelpView(kind: .share)
        case .membership: MembershipOverviewView()
        case .password:
            AppLockSettingsView()
        case .cloud:
            plannedInfoView(
                destination,
                "当前账本保存在本机。本机已保存 \(sharedLedger.books.count) 本共享账本。Phase 5 将使用 ApolloCost 自有的 iCloud 私有同步空间，并通过 CloudKit CKShare 邀请成员；共享账本同步尚未接入云端。",
                "Your ledger is stored on this device. \(sharedLedger.books.count) shared ledger(s) are saved locally. Phase 5 will use ApolloCost’s own private iCloud sync container and CloudKit CKShare invitations; shared ledger sync is not yet connected to the cloud."
            )
        case .locationAndMap:
            plannedInfoView(destination,
                            "记账位置与记账地图已纳入 Backlog，默认关闭定位权限；开放后仅在主动记录地点时申请。",
                            "Location recording and transaction map are in the backlog with location access off by default.")
        default:
            EmptyView()
        }
    }

    @ViewBuilder private func modalDestinationView(_ destination: Route) -> some View {
        switch destination {
        case .billImport: ImportCenterView()
        case .excelExport: ExcelExportView()
        case .screenshot: ScreenshotOCRView()
        case .recurring: RecurringView()
        case .installments: InstallmentsView()
        case .categories: CategoryManagerSheet()
        case .budget: BudgetCenterView(date: controller.month)
        case .reimbursements: ReimbursementCenterView()
        case .currency: CurrencySettingsView()
        case .statistics: StatisticsSettingsSheet()
        case .templates: TemplatesView(management: true, onReturnHome: { returnAfterDismissal = true })
        case .books: LedgerBookPicker(managesBooks: true)
        case .savings: SavingsView()
        case .backup: BackupRestoreView(onOpenRestoredCopy: { onReturnToLedger() })
        case .search: LedgerSearchView()
        case .receipt: LedgerShareHubView(initialPeriodDate: controller.month)
        default:
            EmptyView()
        }
    }

    private func plannedInfoView(_ destination: Route, _ chinese: String, _ english: String) -> some View {
        ContentUnavailableView(title(destination), systemImage: destination.label.icon,
                               description: Text(ledgerLocalized(locale, chinese, english)))
            .background(theme.background)
            .navigationTitle(title(destination))
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MembershipOverviewView: View {
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var showingRedeem = false

    private let overview = LedgerMembershipOverview.v1Preview

    var body: some View {
        LedgerForm {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(monetization.entitlementState.displayTitle)
                            .font(.headline)
                        ProBadgeView(style: monetization.isPro ? .pro : .free,
                                     customText: monetization.isPro ? "已开通" : "Free")
                    }
                    Text(ledgerLocalized(locale,
                        "核心记账、语音/OCR、账单导入、周期可视化、统计/资产定制、Excel 导出与 v3 备份永久免费。",
                        "Core bookkeeping, voice/OCR, imports, recurring dashboard, stats customization, Excel export, and backups remain free."))
                        .font(.footnote)
                        .foregroundStyle(theme.muted)
                    HStack(spacing: 10) {
                        Button(monetization.isPro ? "查看方案" : "升级 Pro") {
                            monetization.presentPaywall(for: nil)
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.accentForeground)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 32)
                        .background(theme.accent, in: Capsule())
                        .buttonStyle(.plain)

                        Button("兑换码激活") {
                            showingRedeem = true
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(theme.soft, in: Capsule())
                        .buttonStyle(.plain)

                        NavigationLink {
                            TaskCenterView()
                        } label: {
                            Text("任务中心")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accentText)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(theme.soft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Section(ledgerLocalized(locale, "Free 永久可用", "Free forever")) {
                ForEach(overview.freeBenefits) { item in
                    benefitRow(item, badge: .free)
                }
            }
            Section(ledgerLocalized(locale, "Pro 会员权益", "Pro benefits")) {
                ForEach(overview.proPlannedBenefits) { item in
                    benefitRow(item, badge: item.id == "pro.sync" ? .comingSoon : .pro)
                }
            }
            Section(ledgerLocalized(locale, "不可突破的数据承诺", "Data guarantees")) {
                let items = locale.language.languageCode?.identifier == "en"
                    ? overview.guaranteesEnglish
                    : overview.guaranteesChinese
                ForEach(items, id: \.self) { text in
                    Label(text, systemImage: "checkmark.shield")
                        .font(.footnote)
                        .foregroundStyle(theme.text)
                }
            }
        }
        .navigationTitle(ledgerLocalized(locale, "权益说明", "Membership"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingRedeem) {
            RedeemCodeSheet().environmentObject(monetization)
        }
    }

    private func benefitRow(_ item: LedgerMembershipOverview.BenefitItem, badge: ProBadgeView.Style) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(theme.accentText)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ledgerLocalized(locale, item.chineseTitle, item.englishTitle))
                        .font(.subheadline.weight(.semibold))
                    ProBadgeView(style: badge)
                }
                Text(ledgerLocalized(locale, item.chineseDetail, item.englishDetail))
                    .font(.caption)
                    .foregroundStyle(theme.muted)
            }
        }
        .padding(.vertical, 2)
    }
}

struct SettingsPage<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            content.toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ledgerLocalized(locale, "关闭", "Close")) { dismiss() }
                }
            }
        }
    }
}
