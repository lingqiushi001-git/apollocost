import ApolloCostCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @AppStorage("ios.palette") private var palette = LedgerPalette.celadon
    @AppStorage("ios.dark") private var dark = false
    @AppStorage("ios.semantic") private var mode = LedgerColorMode.redExpense
    @AppStorage(AssetPreferences.enabledKey) private var assetsEnabled = true
    @State private var sheet: Destination?
    @State private var replacement: Replacement?
    @State private var error: String?
    @State private var preferenceError: String?
    @State private var returnToLedgerAfterDismissal = false
    private let onReturnToLedger: (() -> Void)?

    init(onReturnToLedger: (() -> Void)? = nil) {
        self.onReturnToLedger = onReturnToLedger
    }

    private enum Destination: String, Identifiable, CaseIterable {
        case budgets = "预算中心", reimbursements = "报销中心"
        case installments = "消费分期", recurring = "周期记账"
        case savings = "存钱计划", templates = "记账模板", receipt = "记账小票"
        case rates = "汇率管理", categories = "分类管理", files = "文件导入与历史", ocr = "截图识别", search = "搜索账单"
        var id: Self { self }
        var icon: String {
            switch self {
            case .budgets: "chart.bar"
            case .reimbursements: "doc.text"
            case .installments: "creditcard.and.123"
            case .recurring: "calendar.badge.clock"
            case .savings: "target"
            case .templates: "rectangle.on.rectangle"
            case .receipt: "receipt"
            case .rates: "arrow.left.arrow.right"
            case .categories: "square.grid.2x2"
            case .files: "tray.and.arrow.down"
            case .ocr: "text.viewfinder"
            case .search: "magnifyingglass"
            }
        }
    }

    private enum Replacement: String, Identifiable {
        case demo = "载入纯合成演示数据", clear = "清空本地演示账本"
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("我的").font(.title2.bold())
                VStack(alignment: .leading, spacing: 12) {
                    Text("主题配色").font(.headline)
                    HStack(spacing: 5) {
                        ForEach(LedgerPalette.allCases) { item in
                            Button {
                                palette = item
                            } label: {
                                VStack(spacing: 7) {
                                    Circle().fill(LedgerTheme(palette: item, dark: dark, mode: mode).accent)
                                        .frame(width: 30, height: 30)
                                        .overlay {
                                            if palette == item { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(theme.accentForeground) }
                                        }
                                    Text(item.title).font(.caption2).foregroundStyle(theme.text)
                                }.frame(maxWidth: .infinity).padding(.vertical, 8)
                                    .background(palette == item ? theme.soft : .clear, in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain).accessibilityAddTraits(palette == item ? .isSelected : [])
                        }
                    }
                    Divider()
                    Toggle("夜间模式", isOn: $dark).font(.subheadline)
                    Divider()
                    LabeledContent("收支颜色") {
                        Picker("收支颜色", selection: $mode) {
                            ForEach(LedgerColorMode.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden()
                    }.font(.subheadline)
                }.ledgerCard()
                Toggle(isOn: $assetsEnabled) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("启用资产管理").font(.headline)
                        Text("显示资产入口，并在新建普通账单时提供转账选项。")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }
                }.ledgerCard()
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("启用模板快捷入口", isOn: templatePreference(\.templateShortcutsEnabled))
                    Divider()
                    Toggle("模板记账保存后返回首页", isOn: templatePreference(\.returnsHomeAfterTemplateEntry))
                    if let preferenceError {
                        Text(preferenceError).font(.footnote).foregroundStyle(theme.expense)
                    }
                }.font(.subheadline).ledgerCard()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Destination.allCases) { destination in
                        Button { sheet = destination } label: {
                            HStack(spacing: 12) {
                                Image(systemName: destination.icon).foregroundStyle(theme.accentText).frame(width: 24)
                                Text(destination.rawValue)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
                            }.padding(.vertical, 12).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if destination != Destination.allCases.last { Divider() }
                    }
                }.ledgerCard()
                VStack(alignment: .leading, spacing: 14) {
                    Text("本机账本").font(.headline)
                    Text("数据保存于此设备的应用文稿目录。").font(.caption).foregroundStyle(theme.muted)
                    Button(Replacement.demo.rawValue) { replacement = .demo }
                    Divider()
                    Button(Replacement.clear.rawValue, role: .destructive) { replacement = .clear }
                }.frame(maxWidth: .infinity, alignment: .leading).ledgerCard()
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .sheet(item: $sheet, onDismiss: {
            guard returnToLedgerAfterDismissal else { return }
            returnToLedgerAfterDismissal = false
            onReturnToLedger?()
        }) { route in
            switch route {
            case .budgets: BudgetCenterView(date: controller.month)
            case .reimbursements: ReimbursementCenterView()
            case .installments: InstallmentsView()
            case .recurring: RecurringView()
            case .savings: SavingsView()
            case .templates: TemplatesView(management: true, onReturnHome: { returnToLedgerAfterDismissal = true })
            case .receipt: ReceiptShareView()
            case .rates: CurrencySettingsView()
            case .categories: CategoryManagerSheet()
            case .files: ImportCenterView()
            case .ocr: ScreenshotOCRView()
            case .search: LedgerSearchView()
            }
        }
        .confirmationDialog(replacement?.rawValue ?? "", isPresented: Binding(get: { replacement != nil },
                            set: { if !$0 { replacement = nil } }), titleVisibility: .visible, presenting: replacement) { action in
            Button(action.rawValue, role: .destructive) {
                error = controller.replaceWithDemo(populated: action == .demo)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("将替换此应用内的全部账本、账户、流水和导入历史，包括你手动录入的数据。此操作无法撤销。")
        }
        .alert("账本未能替换", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func templatePreference(
        _ keyPath: WritableKeyPath<LedgerLocalPreferenceSnapshot.RecordValues, Bool?>
    ) -> Binding<Bool> {
        Binding(
            get: { controller.store.recordPreferencesSnapshot[keyPath: keyPath] ?? true },
            set: { enabled in
                preferenceError = controller.store.updateRecordPreferences { $0[keyPath: keyPath] = enabled }
            }
        )
    }
}
