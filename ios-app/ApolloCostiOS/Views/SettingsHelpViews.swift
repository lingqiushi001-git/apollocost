import ApolloCostCore
import SwiftUI

struct SettingsHelpView: View {
    enum Kind { case faq, guide, share }
    let kind: Kind
    @Environment(\.locale) private var locale

    var body: some View {
        LedgerForm {
            switch kind {
            case .faq:
                answer("账本存在哪里？", "Where is my ledger stored?",
                       "账本保存在本机应用内。可在「备份与恢复」生成完整备份。",
                       "The ledger stays on your device. Create a full backup in Backup and Restore.")
                answer("Excel 可以用来恢复账本吗？", "Can I restore from Excel?",
                       "请使用「备份与恢复」生成的 JSON 完整备份恢复。Excel 工作簿适合查阅和分析。",
                       "Restore from a full JSON backup created in Backup and Restore. Excel workbooks are for review and analysis.")
                answer("打开记账链接会保存流水吗？", "Does opening a recording link save a transaction?",
                       "链接会打开草稿。核对后点「确认保存」，流水才会写入账本。",
                       "A link opens a draft. Check the details and tap Confirm Save to add the transaction.")
            case .guide:
                answer("记一笔", "Record a transaction",
                       "在账本页点「记一笔」，选择收支类型、分类和账户，输入金额后点「完成」。",
                       "Tap Record in the ledger. Choose a type, category and account, enter an amount, then tap Done.")
                answer("导入与导出", "Import and export",
                       "在「我的」中选择账单导入、截图导入或 Excel 导出。保存前请核对导入预览。",
                       "In Settings, choose Import Transactions, Import Screenshots or Excel Export. Review the import preview before saving.")
                answer("查看恢复副本", "View a restored copy",
                       "到「备份与恢复」预检 JSON 文件，再打开独立副本。查看完成后点「返回主账本」。",
                       "Open Backup and Restore to review a JSON backup and open its isolated copy. Tap Return to Primary Ledger when finished.")
            case .share:
                Text(label("通过系统分享菜单发送 ApolloCost 介绍。", "Share an introduction to ApolloCost using the system share sheet."))
                ShareLink(item: label("ApolloCost · 本地个人记账，支持预算、报销、周期记账和多账本。",
                                      "ApolloCost · Local personal bookkeeping with budgets, reimbursements, recurring transactions and multiple ledgers.")) {
                    Label(label("分享 ApolloCost", "Share ApolloCost"), systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }

    private var title: String {
        switch kind {
        case .faq: label("常见问题", "Frequently asked questions")
        case .guide: label("使用指南", "User guide")
        case .share: label("分享应用", "Share app")
        }
    }

    private func answer(_ heading: String, _ englishHeading: String, _ body: String, _ englishBody: String) -> some View {
        Section(label(heading, englishHeading)) { Text(label(body, englishBody)) }
    }

    private func label(_ chinese: String, _ english: String) -> String { ledgerLocalized(locale, chinese, english) }
}

struct SettingsFeedbackView: View {
    @Environment(\.locale) private var locale
    @AppStorage("ios.feedbackDraft") private var draft = ""

    var body: some View {
        LedgerForm {
            Section {
                TextEditor(text: $draft).frame(minHeight: 150)
                    .accessibilityLabel(label("意见反馈", "Feedback"))
            } header: {
                Text(label("描述问题或建议", "Describe a problem or suggest an improvement"))
            } footer: {
                Text(label("草稿保存在本机。分享前请移除私人账务信息。",
                           "Your draft stays on this device. Remove private financial details before sharing."))
            }
            if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ShareLink(item: draft, subject: Text("ApolloCost")) {
                    Label(label("分享反馈草稿", "Share feedback draft"), systemImage: "square.and.arrow.up")
                }
            }
        }.navigationTitle(label("意见反馈草稿", "Feedback draft")).navigationBarTitleDisplayMode(.inline)
    }

    private func label(_ chinese: String, _ english: String) -> String { ledgerLocalized(locale, chinese, english) }
}
