import ApolloCostCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @AppStorage("ios.statistics.colorsBalance") private var colorsBalance = true
    @State private var route: Route?
    @State private var returnAfterDismissal = false
    @State private var replacement: Replacement?
    @State private var error: String?
    var onReturnToLedger: () -> Void

    private enum Replacement: String, Identifiable {
        case demo = "载入纯合成演示数据", clear = "清空本地演示账本"
        var id: Self { self }
    }

    private enum Route: String, Identifiable {
        case password, cloud, billImport, excelExport, screenshot
        case recurring, installments, categories, tags, budget, reimbursements, currency
        case assets, statistics, templates, refunds, books, savings, location, billImages, time
        case map, backup, efficiency, personalization, appearance
        case faq, guide, feedback, share, language
        case search, receipt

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
            case .refunds: ("退款设置", "Refund settings", "arrowshape.turn.up.backward")
            case .books: ("多账本管理", "Manage ledgers", "books.vertical")
            case .savings: ("存钱计划", "Savings plans", "target")
            case .location: ("记账位置", "Transaction location", "location")
            case .billImages: ("账单图片", "Transaction images", "photo")
            case .time: ("时间设置", "Time settings", "clock")
            case .map: ("记账地图", "Transaction map", "map")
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
            case .receipt: ("记账小票", "Receipt", "receipt")
            }
        }
    }

    private let groups: [[Route]] = [
        [.password], [.cloud], [.billImport, .excelExport], [.screenshot],
        [.recurring, .installments, .categories, .tags, .budget, .reimbursements, .currency],
        [.assets, .statistics, .templates, .refunds, .books, .savings, .location, .billImages, .time],
        [.map], [.backup], [.efficiency, .personalization, .appearance],
        [.faq, .guide], [.feedback, .share], [.language]
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(ledgerLocalized(locale, "我的", "Settings")).font(.title2.bold())
                    Spacer()
                    toolsMenu
                }
                .padding(.bottom, 2)
                ForEach(groups.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(groups[index]) { destination in
                            Button { route = destination } label: {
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
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.muted.opacity(0.75))
                                }
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityIdentifier("settings." + destination.rawValue)
                            if destination != groups[index].last { Divider().padding(.leading, 40) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
                }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 20)
        }
        .sheet(item: $route, onDismiss: {
            guard returnAfterDismissal else { return }
            returnAfterDismissal = false
            onReturnToLedger()
        }) { destination in
            destinationView(destination)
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

    private var toolsMenu: some View {
        Menu {
            Button(title(.search), systemImage: Route.search.label.icon) { route = .search }
            Button(title(.receipt), systemImage: Route.receipt.label.icon) { route = .receipt }
            Section(ledgerLocalized(locale, "本机账本", "Local ledger")) {
                Button(Replacement.demo.rawValue) { replacement = .demo }
                Button(Replacement.clear.rawValue, role: .destructive) { replacement = .clear }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel(ledgerLocalized(locale, "账本工具", "Ledger tools"))
    }

    private func title(_ destination: Route) -> String {
        ledgerLocalized(locale, destination.label.chinese, destination.label.english)
    }

    @ViewBuilder private func destinationView(_ destination: Route) -> some View {
        switch destination {
        case .billImport: ImportCenterView()
        case .excelExport: ExcelExportView()
        case .screenshot: ScreenshotOCRView()
        case .recurring: RecurringView()
        case .installments: InstallmentsView()
        case .categories: CategoryManagerSheet()
        case .tags: SettingsPage { TagManagerView() }
        case .budget: BudgetCenterView(date: controller.month)
        case .reimbursements: ReimbursementCenterView()
        case .currency: CurrencySettingsView()
        case .assets: SettingsPage { AssetSettingsView() }
        case .statistics: StatisticsSettingsSheet(colorsBalance: $colorsBalance)
        case .templates: TemplatesView(management: true, onReturnHome: { returnAfterDismissal = true })
        case .refunds: SettingsPage { RefundSettingsView() }
        case .books: LedgerBookPicker(managesBooks: true)
        case .savings: SavingsView()
        case .billImages: SettingsPage { BillImageSettingsView() }
        case .time: SettingsPage { TimeSettingsView() }
        case .backup: BackupRestoreView(onOpenRestoredCopy: { onReturnToLedger() })
        case .efficiency: SettingsPage { EfficiencySettingsView() }
        case .personalization: SettingsPage { PersonalizationSettingsView() }
        case .appearance: SettingsPage { AppearanceSettingsView() }
        case .language: SettingsPage { LanguageSettingsView() }
        case .search: LedgerSearchView()
        case .receipt: ReceiptShareView()
        case .password:
            information(destination, "Phase 5 将在 Apple 开发者账号就绪后开放密码与生物识别保护。",
                        "Password and biometric protection are planned for Phase 5 once the Apple Developer account is ready.")
        case .cloud:
            information(destination, "当前账本保存在本机。Phase 5 将使用 ApolloCost 自有的 iCloud 私有同步空间。",
                        "Your ledger is stored on this device. Phase 5 will use ApolloCost’s own private iCloud sync container.")
        case .location:
            information(destination, "此版本暂缓记录位置。账单保留时间、分类和备注。",
                        "Location recording is deferred in this version. Transactions keep their date, category and note.")
        case .map:
            information(destination, "记账地图将在位置功能开放后提供。当前可在账本或搜索页查看流水。",
                        "The transaction map will be available when location recording is enabled. You can browse transactions in the ledger or search.")
        case .faq: SettingsPage { SettingsHelpView(kind: .faq) }
        case .guide: SettingsPage { SettingsHelpView(kind: .guide) }
        case .feedback: SettingsPage { SettingsFeedbackView() }
        case .share: SettingsPage { SettingsHelpView(kind: .share) }
        }
    }

    private func information(_ destination: Route, _ chinese: String, _ english: String) -> some View {
        SettingsPage {
            ContentUnavailableView(title(destination), systemImage: destination.label.icon,
                                   description: Text(ledgerLocalized(locale, chinese, english)))
                .background(theme.background)
                .navigationTitle(title(destination)).navigationBarTitleDisplayMode(.inline)
        }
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
