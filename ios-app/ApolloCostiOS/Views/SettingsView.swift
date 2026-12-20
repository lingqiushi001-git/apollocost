import ApolloCostCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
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
        let items: [Route]
    }

    private enum Route: String, Identifiable {
        case password, cloud, billImport, excelExport, screenshot
        case recurring, installments, categories, tags, budget, reimbursements, currency
        case assets, statistics, templates, refunds, books, savings, locationAndMap, billImages
        case backup, efficiency, personalization, appearance
        case faq, guide, feedback, share, language
        case search, receipt, membership

        var id: Self { self }

        var label: (chinese: String, english: String, icon: String) {
            switch self {
            case .password: ("密码保护", "Password protection", "lock")
            case .cloud: ("iCloud 云同步", "iCloud sync", "icloud")
            case .billImport: ("账单导入", "Import transactions", "tray.and.arrow.down")
            case .excelExport: ("Excel 导出", "Excel export", "tablecells")
            case .screenshot: ("截图导入", "Import screenshots", "text.viewfinder")
            case .recurring: ("周期记账", "Recurring transactions", "repeat")
            case .installments: ("消费分期", "Installments", "creditcard")
            case .categories: ("分类管理", "Categories", "square.grid.2x2")
            case .tags: ("标签管理", "Tags", "tag")
            case .budget: ("预算管理", "Budgets", "chart.pie")
            case .reimbursements: ("报销管理", "Reimbursements", "arrow.uturn.backward")
            case .currency: ("货币与汇率", "Currencies and rates", "dollarsign.circle")
            case .assets: ("资产设置", "Asset settings", "wallet.bifold")
            case .statistics: ("统计设置", "Statistics settings", "chart.bar")
            case .templates: ("记账模板", "Transaction templates", "doc.on.clipboard")
            case .refunds: ("退款与报销设置", "Refund & reimbursement settings", "arrowshape.turn.up.backward")
            case .books: ("多账本管理", "Manage ledgers", "books.vertical")
            case .savings: ("存钱计划", "Savings plans", "target")
            case .locationAndMap: ("记账位置与地图", "Location & map", "map")
            case .billImages: ("账单图片", "Transaction images", "photo")
            case .backup: ("备份与恢复", "Backup and restore", "archivebox")
            case .efficiency: ("效率设置", "Efficiency", "timer")
            case .personalization: ("个性化设置", "Personalization", "slider.horizontal.3")
            case .appearance: ("外观与系统图标", "Appearance and system icons", "sun.max")
            case .faq: ("常见问题", "Frequently asked questions", "questionmark.circle")
            case .guide: ("使用指南", "User guide", "book")
            case .feedback: ("意见反馈草稿", "Feedback draft", "square.and.pencil")
            case .share: ("分享应用", "Share app", "square.and.arrow.up")
            case .language: ("语言设置", "Language", "globe")
            case .search: ("搜索账单", "Search transactions", "magnifyingglass")
            case .receipt: ("分享与小票", "Share & receipts", "receipt")
            case .membership: ("Free / Pro 权益说明", "Free / Pro overview", "seal")
            }
        }

        var badge: (chinese: String, english: String)? {
            switch self {
            case .password, .cloud: ("Phase 5", "Phase 5")
            case .locationAndMap: ("Backlog", "Backlog")
            default: nil
            }
        }

        var usesNavigationPush: Bool {
            switch self {
            case .tags, .assets, .refunds, .billImages, .efficiency, .personalization,
                 .appearance, .language, .faq, .guide, .feedback, .share,
                 .password, .cloud, .locationAndMap, .membership:
                true
            case .billImport, .screenshot, .excelExport, .receipt, .backup,
                 .books, .categories, .budget, .reimbursements, .recurring,
                 .installments, .savings, .templates, .currency, .statistics, .search:
                false
            }
        }
    }

    private let sections: [SectionGroup] = [
        SectionGroup(id: "data", chineseTitle: "数据与导入导出", englishTitle: "Data, import & export",
                     items: [.billImport, .screenshot, .excelExport, .receipt, .backup]),
        SectionGroup(id: "workflows", chineseTitle: "账本与专项管理", englishTitle: "Ledgers & workflows",
                     items: [.books, .categories, .tags, .budget, .reimbursements, .recurring, .installments, .savings, .templates]),
        SectionGroup(id: "preferences", chineseTitle: "偏好与外观设置", englishTitle: "Preferences & appearance",
                     items: [.personalization, .appearance, .currency, .assets, .statistics, .refunds, .billImages, .efficiency, .language]),
        SectionGroup(id: "roadmap", chineseTitle: "规划中功能", englishTitle: "Planned roadmap",
                     items: [.password, .cloud, .locationAndMap]),
        SectionGroup(id: "help", chineseTitle: "帮助与关于", englishTitle: "Help & about",
                     items: [.guide, .faq, .feedback, .share])
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    workbenchCard
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(ledgerLocalized(locale, section.chineseTitle, section.englishTitle))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(theme.muted)
                                .padding(.horizontal, 6)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(section.items) { destination in
                                    rowControl(for: destination)
                                    if destination != section.items.last {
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
                .padding(.bottom, 24)
            }
            .background(theme.background)
            .navigationTitle(ledgerLocalized(locale, "我的", "Settings"))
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

    private var workbenchCard: some View {
        let summary = LedgerSettingsWorkbenchSummary.make(from: controller.store, isViewingRestoredCopy: controller.isViewingRestoredCopy)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(theme.accentText)
                    .frame(width: 38, height: 38)
                    .background(theme.soft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.activeBookName)
                        .font(.headline)
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if summary.isViewingRestoredCopy {
                        Text(ledgerLocalized(locale, "恢复副本 · 只读预览", "Restored copy · Read-only"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    } else {
                        Text(ledgerLocalized(locale, "本地存储 · Schema v45", "Local storage · Schema v45"))
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                    }
                }
                Spacer()
            }
            HStack(spacing: 12) {
                workbenchMetric(ledgerLocalized(locale, "账本", "Ledgers"), value: summary.activeBookCount)
                workbenchMetric(ledgerLocalized(locale, "账户", "Accounts"), value: summary.activeAccountCount)
                workbenchMetric(ledgerLocalized(locale, "本账本流水", "Entries"), value: summary.activeBookEntryCount)
            }
            Divider()
            NavigationLink {
                MembershipOverviewView()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "seal")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.accentText)
                    Text(ledgerLocalized(locale, "Free / Pro 权益说明（规划预览）", "Free / Pro overview (planned)"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    Spacer()
                    Text(ledgerLocalized(locale, "免费完整版", "Free"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(theme.soft, in: Capsule())
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.muted.opacity(0.75))
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.membership")
        }
        .padding(14)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
    }

    private func workbenchMetric(_ label: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(theme.muted)
            Text(String(value))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func rowControl(for destination: Route) -> some View {
        if destination.usesNavigationPush {
            NavigationLink {
                pushedDestinationView(destination)
            } label: {
                rowContent(for: destination)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings." + destination.rawValue)
        } else {
            Button {
                modalRoute = destination
            } label: {
                rowContent(for: destination)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings." + destination.rawValue)
        }
    }

    private func rowContent(for destination: Route) -> some View {
        HStack(spacing: 12) {
            Image(systemName: destination.label.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.accentText)
                .frame(width: 28, height: 28)
                .background(theme.soft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title(destination))
                .font(.body)
                .foregroundStyle(theme.text)
                .lineLimit(1)
            Spacer()
            if let badge = destination.badge {
                Text(ledgerLocalized(locale, badge.chinese, badge.english))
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
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private var toolsMenu: some View {
        Menu {
            Button(title(.search), systemImage: Route.search.label.icon) { modalRoute = .search }
            #if DEBUG
            Section(ledgerLocalized(locale, "本机账本", "Local ledger")) {
                Button(Replacement.demo.rawValue) { replacement = .demo }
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
        case .personalization: PersonalizationSettingsView()
        case .appearance: AppearanceSettingsView()
        case .language: LanguageSettingsView()
        case .faq: SettingsHelpView(kind: .faq)
        case .guide: SettingsHelpView(kind: .guide)
        case .feedback: SettingsFeedbackView()
        case .share: SettingsHelpView(kind: .share)
        case .membership: MembershipOverviewView()
        case .password:
            plannedInfoView(destination,
                            "Phase 5 将在 Apple 开发者账号就绪后开放密码与生物识别保护。",
                            "Password and biometric protection are planned for Phase 5 once the Apple Developer account is ready.")
        case .cloud:
            plannedInfoView(destination,
                            "当前账本保存在本机。Phase 5 将使用 ApolloCost 自有的 iCloud 私有同步空间。",
                            "Your ledger is stored on this device. Phase 5 will use ApolloCost’s own private iCloud sync container.")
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
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale

    private let overview = LedgerMembershipOverview.v1Preview

    var body: some View {
        LedgerForm {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(ledgerLocalized(locale, "本地免费完整版", "Local Free Full Edition"))
                            .font(.headline)
                        Text(ledgerLocalized(locale, "未开放扣款", "No billing active"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.accentText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(theme.soft, in: Capsule())
                    }
                    Text(ledgerLocalized(locale,
                        "当前版本全部已实现功能均可免费使用。此页面仅用于说明未来 P02 商业化分层与永久免费承诺。",
                        "All implemented features are free in this build. This page documents the planned P02 tier boundary and permanent free guarantees."))
                        .font(.footnote)
                        .foregroundStyle(theme.muted)
                }
                .padding(.vertical, 4)
            }
            Section(ledgerLocalized(locale, "Free 永久可用", "Free forever")) {
                ForEach(overview.freeBenefits) { item in
                    benefitRow(item)
                }
            }
            Section(ledgerLocalized(locale, "Pro 规划进阶能力（暂不售卖）", "Planned Pro capabilities (not for sale)")) {
                ForEach(overview.proPlannedBenefits) { item in
                    benefitRow(item)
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
        .navigationTitle(ledgerLocalized(locale, "Free / Pro 权益说明", "Free / Pro overview"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func benefitRow(_ item: LedgerMembershipOverview.BenefitItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(theme.accentText)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(ledgerLocalized(locale, item.chineseTitle, item.englishTitle))
                    .font(.subheadline.weight(.semibold))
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
