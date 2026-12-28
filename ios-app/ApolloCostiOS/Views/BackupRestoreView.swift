import ApolloCostCore
import SwiftUI
import UniformTypeIdentifiers

struct BackupRestoreView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var exportedPackage: URL?
    @State private var selectedBackup: SelectedBackup?
    @State private var isPicking = false
    @State private var isConfirmingRestore = false
    @State private var errorMessage: String?

    private let onOpenRestoredCopy: (() -> Void)?

    init(onOpenRestoredCopy: (() -> Void)? = nil) {
        self.onOpenRestoredCopy = onOpenRestoredCopy
    }

    private struct SelectedBackup {
        let fileName: String
        let review: AppLedgerController.BackupPackageReview
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                if controller.isViewingRestoredCopy {
                    Section("当前账本") {
                        Label("正在查看独立恢复副本", systemImage: "doc.on.doc")
                        Text("恢复时已清除周期自动执行开关，当前数据仅在独立副本中查看。")
                            .font(.footnote)
                            .foregroundStyle(theme.muted)
                        Button("返回主账本", action: returnToPrimary)
                    }
                }

                Section {
                    Button(action: generateBackup) {
                        Label(exportedPackage == nil ? "生成完整备份" : "重新生成完整备份", systemImage: "archivebox")
                    }
                    if let exportedPackage {
                        ShareLink(item: exportedPackage) {
                            Label("分享或存储备份", systemImage: "square.and.arrow.up")
                        }
                    }
                } header: {
                    Text("导出完整备份（v3）")
                } footer: {
                    Text(backupLimits)
                }

                Section {
                    Button { isPicking = true } label: {
                        Label("选择 JSON 备份并预检", systemImage: "doc.badge.magnifyingglass")
                    }
                } header: {
                    Text("恢复独立副本")
                } footer: {
                    Text("确认后打开独立副本。返回主账本后，副本仍暂留在 App 的临时目录，由系统清理。")
                }

                if let selectedBackup { previewSection(selectedBackup) }

                if let errorMessage {
                    Section("操作失败") {
                        Text(errorMessage).foregroundStyle(theme.expense)
                    }
                }
            }
            .navigationTitle("备份与恢复")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.json], onCompletion: inspectBackup)
            .alert("恢复为独立副本？", isPresented: $isConfirmingRestore, presenting: selectedBackup) { backup in
                Button("恢复并打开") { restore(backup.review) }
                Button("取消", role: .cancel) {}
            } message: { backup in
                Text("将打开「\(backup.fileName)」的独立副本，并清除副本的周期自动执行开关。")
            }
            .onChange(of: controller.ledgerURL) { _, _ in
                exportedPackage = nil
                selectedBackup = nil
            }
        }
    }

    private var backupLimits: String {
        let megabyte = 1024 * 1024
        return "JSON 文件未加密，含账务、附件和本地偏好，请妥善保管。附件最多 \(LedgerBackupAssets.maximumAttachmentCount) 个，单个 \(LedgerBackupAssets.maximumAttachmentBytes / megabyte) MiB，合计 \(LedgerBackupAssets.maximumTotalBytes / megabyte) MiB。备份文件上限 \(LedgerBackupInspector.maximumBackupBytes / megabyte) MiB。当前 v3 完整备份仅包含主日常账本；家庭共享与 AA 共享账本独立保存在本机，将在后续云同步与 v4 备份中纳入。"
    }

    private func previewSection(_ backup: SelectedBackup) -> some View {
        let summary = backup.review.summary
        return Section {
            LabeledContent("格式版本", value: "v\(summary.backupSchemaVersion)")
            LabeledContent("生成时间", value: summary.createdAt.formatted(date: .numeric, time: .shortened))
            LabeledContent("账本", value: summary.bookCount.formatted())
            LabeledContent("账户", value: summary.accountCount.formatted())
            LabeledContent("流水", value: summary.entryCount.formatted())
            LabeledContent("附件", value: "\(summary.attachmentCount) 个 · \(summary.attachmentBytes.formatted(.byteCount(style: .file)))")
            LabeledContent("分组顺序", value: summary.includesGroupOrder ? "包含" : "使用默认顺序")
            LabeledContent("本地偏好", value: summary.includesPreferences ? "包含" : "未包含")
            if summary.filtersWithMissingReferences > 0 {
                Text("\(summary.filtersWithMissingReferences) 个筛选方案引用了已缺失的账户、分类或标签。方案随副本保留，目前无法使用。")
                    .font(.footnote)
                    .foregroundStyle(theme.muted)
            }
            if backup.review.canRestore {
                Button("恢复为独立副本") { isConfirmingRestore = true }
            } else {
                Text(summary.warnings.joined(separator: "\n"))
                    .foregroundStyle(theme.expense)
            }
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                Text(backup.review.canRestore ? "预检通过" : "预检未通过")
                Text(backup.fileName).textCase(nil)
            }
        }
    }

    private func generateBackup() {
        errorMessage = nil
        do { exportedPackage = try controller.exportBackupPackage() }
        catch { errorMessage = "备份生成失败。\n\(error.localizedDescription)" }
    }

    private func inspectBackup(_ result: Result<URL, Error>) {
        errorMessage = nil
        do {
            let url = try result.get()
            selectedBackup = nil
            selectedBackup = SelectedBackup(fileName: url.lastPathComponent, review: try controller.previewBackupPackage(at: url))
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            errorMessage = "无法预检备份。\n\(error.localizedDescription)"
        }
    }

    private func restore(_ review: AppLedgerController.BackupPackageReview) {
        errorMessage = nil
        do {
            try controller.restoreBackupToIsolatedCopy(review)
            if let onOpenRestoredCopy {
                onOpenRestoredCopy()
                dismiss()
            }
        } catch {
            errorMessage = "无法打开恢复副本。\n\(error.localizedDescription)"
        }
    }

    private func returnToPrimary() {
        errorMessage = nil
        do { try controller.returnToPrimaryLedger() }
        catch { errorMessage = "无法返回主账本。\n\(error.localizedDescription)" }
    }
}
