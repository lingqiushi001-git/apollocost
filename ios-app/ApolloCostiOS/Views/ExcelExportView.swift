import SwiftUI

struct ExcelExportView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var workbook: URL?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section {
                    LabeledContent("流水", value: "25 列")
                    LabeledContent("账户", value: "8 列")
                    LabeledContent("账本", value: "4 列")
                } header: {
                    Text(controller.isViewingRestoredCopy ? "独立恢复副本" : "本机主账本")
                } footer: {
                    Text("以只读快照导出全部账本。超过 Excel 15 位有效数字精度的金额以文本保存，避免失真。完整恢复请使用 JSON 备份。")
                }

                Section {
                    Button(action: generate) {
                        Label(workbook == nil ? "生成 Excel 文件" : "重新生成 Excel 文件", systemImage: "tablecells")
                    }
                    if let workbook {
                        ShareLink(item: workbook) {
                            Label("分享或存储 Excel", systemImage: "square.and.arrow.up")
                        }
                    }
                }

                if let errorMessage {
                    Section("Excel 生成失败") {
                        Text(errorMessage).foregroundStyle(theme.expense)
                    }
                }
            }
            .navigationTitle("导出 Excel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .onChange(of: controller.ledgerURL) { _, _ in
                workbook = nil
                errorMessage = nil
            }
        }
    }

    private func generate() {
        errorMessage = nil
        do { workbook = try controller.exportExcelWorkbook() }
        catch { errorMessage = error.localizedDescription }
    }
}
