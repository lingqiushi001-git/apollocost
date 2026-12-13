import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Combine

private enum ReplicaImportSource: String, CaseIterable {
    case template = "模板文件"
    case wechat = "微信"
}

@MainActor private final class ReplicaCSVImportState: ObservableObject {
    @Published var fileURL: URL?
    @Published var fileName: String?
    @Published var options = LedgerImportReviewOptions()
    @Published var preview: LedgerCSVImportPreview?
    @Published var isParsing = false
    @Published var showsPreview = false
    @Published var confirmsImport = false
    @Published var isCommitting = false
    @Published var commitAttempted = false
    @Published var commitSucceeded = false
    @Published var resultMessage: String?
    @Published var message: String?
    @Published var generation = 0
    @Published var showsHistory = false
    @Published var source: ReplicaImportSource = .template
    @Published var handleWechatTransfers = true
    @Published var wechatInspection: LedgerWechatFile.Inspection?
    @Published var wechatFinancialPreview: LedgerCSVImportPreview?
    @Published var showsWechatInspection = false
    @Published var wechatRefundSources: [Int: UUID] = [:]

    func invalidatePreview(_ message: String) {
        guard !commitAttempted else { return }
        generation += 1
        wechatRefundSources = [:]
        options = .init()
        guard isParsing || preview != nil || wechatInspection != nil || wechatFinancialPreview != nil else { return }
        isParsing = false
        preview = nil
        showsPreview = false
        wechatInspection = nil
        wechatFinancialPreview = nil
        showsWechatInspection = false
        self.message = message
    }
}

struct ReplicaCSVImportView: View {
    @ObservedObject var store: LedgerStore
    let chooserDirectory: URL?
    let close: () -> Void
    var embedded = false

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var state = ReplicaCSVImportState()

    private var pageColor: Color { colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957) }
    private var cardColor: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("请按步骤顺序操作")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                    }
                    .padding(.bottom, 12)

                    sectionLabel("选择数据文件（CSV / XLSX）")
                    formRow(title: "文件路径", value: state.fileName ?? "点此选择",
                            accessibility: state.fileName.map { "已选择文件 \($0)；更换账单文件" } ?? "选择账单文件",
                            action: chooseImportFile)

                    sectionLabel("选择导入来源")
                    HStack {
                        Text("导入来源").font(.system(size: 13))
                        Spacer()
                        Picker("导入来源", selection: $state.source) {
                            ForEach(ReplicaImportSource.allCases, id: \.self) { source in
                                Text(source.rawValue).tag(source)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                        .disabled(state.isParsing)
                    }
                    .padding(.horizontal, 15)
                    .frame(height: 40)
                    .background(cardColor, in: RoundedRectangle(cornerRadius: 20))

                    if state.source == .wechat {
                        sectionLabel("转账处理")
                        Toggle("识别转账", isOn: $state.handleWechatTransfers)
                            .font(.system(size: 13))
                            .padding(.horizontal, 15)
                            .frame(height: 40)
                            .background(cardColor, in: RoundedRectangle(cornerRadius: 20))
                            .disabled(state.isParsing)
                    }

                    sectionLabel("选择账户或账本")
                    formRow(title: "关联账本", value: store.activeBook?.name ?? "请先选择账本")

                    sectionLabel("导入记录")
                    formRow(title: "导入记录", value: "查看记录") { state.showsHistory = true }

                    sectionLabel("支持范围")
                    Text(state.source == .wechat ? "微信 CSV 支持确认后导入明确成功的普通收支和现有人民币双账户转账；退款须在检查页明确选择原消费后重新解析；其他状态需另行核对。文件上限 5 MB、8000 行。" : "支持 CSV 和单工作表 XLSX 中的普通支出、收入、转账、退款、一级及二级分类和标签。人民币转账单侧留空视为外部账户；跨币种转账需要支持的两个本地账户。外币账单需要有效汇率和与账本同目录的可校验偏好文件，预览显示原币和折算金额。文件须使用模板的 10 列，可额外添加账单 ID 列关联同批原支出与退款；XLSX 公式须粘贴为值。未识别的账户会新建为人民币“其他资产”。不支持的内容会阻止整批导入。文件上限 5 MB、5000 行。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardColor, in: RoundedRectangle(cornerRadius: 14))

                    if state.isParsing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在解析账单文件…").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .padding(.top, 18)
                    }
                    if let message = state.message {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 14)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: embedded ? 0 : 980, minHeight: embedded ? 0 : 680)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
        .background(pageColor)
        .sheet(isPresented: previewBinding) {
            if let preview = state.preview {
                ReplicaCSVImportPreviewView(
                    preview: preview,
                    store: store,
                    chooseRefund: { line, source in
                        state.options = state.options.bound(to: preview)
                        state.options.refundSources[line] = source
                        state.showsPreview = false
                        parseSelectedFile()
                    },
                    message: state.resultMessage,
                    succeeded: state.commitSucceeded,
                    commitAttempted: state.commitAttempted,
                    isCommitting: state.isCommitting,
                    confirmsImport: $state.confirmsImport,
                    requestImport: beginConfirmation,
                    confirmImport: commitPreview,
                    close: closePreview
                )
                .frame(width: 616, height: 616)
            }
        }
        .sheet(isPresented: $state.showsHistory) {
            ReplicaImportHistoryView(store: store, close: { state.showsHistory = false })
                .frame(width: 616, height: 616)
        }
        .sheet(isPresented: $state.showsWechatInspection) {
            if let inspection = state.wechatInspection {
                ReplicaWechatInspectionView(inspection: inspection, projection: state.wechatFinancialPreview, fileName: state.fileName ?? "微信账单", expenses: store.refundableExpenses, refundSources: $state.wechatRefundSources) {
                    state.showsWechatInspection = false
                }
                .frame(width: 616, height: 616)
            }
        }
        .onChange(of: state.source) { _ in
            state.generation += 1
            state.wechatRefundSources = [:]
            state.fileURL = nil
            state.fileName = nil
            state.preview = nil
            state.wechatInspection = nil
            state.wechatFinancialPreview = nil
            state.message = nil
        }
        .onChange(of: state.handleWechatTransfers) { _ in
            state.invalidatePreview("转账处理设置已变化，请重新解析文件。")
        }
        .onChange(of: store.activeBookID) { _ in
            state.invalidatePreview("当前账本已变化。请重新解析文件，再确认导入目标。")
        }
        .onReceive(store.$entries.dropFirst()) { _ in
            state.invalidatePreview("账本内容已变化。请重新解析文件，再确认导入。")
        }
        .onReceive(store.$accounts.dropFirst()) { _ in
            state.invalidatePreview("账户列表已变化。请重新解析文件，再确认导入。")
        }
        .onReceive(store.$categories.dropFirst()) { _ in
            state.invalidatePreview("分类列表已变化。请重新解析文件，再确认导入。")
        }
        .onReceive(store.$books.dropFirst()) { _ in
            state.invalidatePreview("账本列表已变化。请重新解析文件，再确认导入。")
        }
        .preference(key: ReplicaSettingsHeaderTitleKey.self, value: embedded ? "导入数据" : "")
        .onExitCommand(perform: closePage)
    }

    private var header: some View {
        HStack(spacing: 0) {
            if embedded { Color.clear.frame(width: 34, height: 34) } else {
            Button(action: closePage) {
                ReplicaIcon(name: "filter_record_close", size: 20)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭账单导入")
            .opacity(embedded ? 0 : 1).allowsHitTesting(!embedded).accessibilityHidden(embedded)
            }
            Spacer()
            Text(embedded ? "" : "导入数据")
                .font(.system(size: 14, weight: .semibold))
            Spacer()
            Button(action: parseSelectedFile) {
                Text(state.isParsing ? "正在解析…" : "解析")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(canParse ? Color.blue : Color.secondary)
                    .frame(minWidth: 44, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .disabled(!canParse)
            .accessibilityLabel("解析账单文件")
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
    }

    private var canParse: Bool {
        state.fileURL != nil && store.activeBookID != nil && !state.isParsing
    }

    private var previewBinding: Binding<Bool> {
        Binding(
            get: { state.showsPreview && state.preview != nil },
            set: { if !$0 { closePreview() } }
        )
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.leading, 1)
            .padding(.top, 18)
            .padding(.bottom, 7)
    }

    private func formRow(title: String, value: String, accessibility: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13))
            Spacer(minLength: 12)
            if let action {
                Button(action: action) {
                    HStack(spacing: 5) {
                        Text(value).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(state.fileName == nil ? Color.secondary : Color.primary.opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(state.isParsing)
                .accessibilityLabel(accessibility ?? "\(title)，\(value)")
            } else {
                Text(value)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 40)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 20))
    }

    private func chooseImportFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = state.source == .wechat ? [.commaSeparatedText] : [.commaSeparatedText, UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet")]
        panel.directoryURL = chooserDirectory
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = state.source == .wechat ? "选择微信账单 CSV 文件。" : "选择账单模板文件（CSV 或 XLSX）。"
        panel.prompt = "选择"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard (state.source == .wechat ? ["csv"] : ["csv", "xlsx"]).contains(url.pathExtension.lowercased()) else {
            state.message = state.source == .wechat ? "请选择 CSV 文件。" : "请选择 CSV 或 XLSX 文件。"
            return
        }
        state.generation += 1
        state.wechatRefundSources = [:]
        state.options = .init()
        state.fileURL = url
        state.fileName = url.lastPathComponent
        state.preview = nil
        state.wechatInspection = nil
        state.wechatFinancialPreview = nil
        state.resultMessage = nil
        state.commitAttempted = false
        state.commitSucceeded = false
        state.message = nil
    }

    private func parseSelectedFile() {
        guard let url = state.fileURL, let activeBookID = store.activeBookID, !state.isParsing else { return }
        let generation = state.generation
        let fileName = url.lastPathComponent
        let source = state.source
        let handleTransfers = state.handleWechatTransfers
        let refundSources = state.wechatRefundSources
        let selectedSourceHash = state.wechatInspection?.sourceHash
        let maximumBytes = LedgerCSVImport.maximumFileBytes
        state.isParsing = true
        state.message = nil

        Task { @MainActor in
            let hasSecurityScope = url.startAccessingSecurityScopedResource()
            defer { if hasSecurityScope { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    return try handle.read(upToCount: maximumBytes + 1) ?? Data()
                }.value
                guard generation == state.generation, store.activeBookID == activeBookID else { return }
                guard data.count <= maximumBytes else {
                    state.isParsing = false
                    state.message = "账单文件不能超过 5 MB。"
                    return
                }
                if source == .wechat {
                    let inspection = try await Task.detached(priority: .userInitiated) {
                        try LedgerWechatFile.inspect(data)
                    }.value
                    guard generation == state.generation, store.activeBookID == activeBookID else { return }
                    let boundSources = LedgerWechatFile.boundRefundSources(refundSources, selectedSourceHash: selectedSourceHash, actualSourceHash: inspection.sourceHash)
                    if boundSources != refundSources { state.wechatRefundSources = [:] }
                    let projection = await store.previewWechatImportForCommit(data: data, fileName: fileName, handleTransfers: handleTransfers, refundSources: boundSources)
                    guard generation == state.generation, store.activeBookID == activeBookID else { return }
                    state.isParsing = false
                    state.wechatInspection = inspection
                    state.wechatFinancialPreview = projection
                    if projection.canSubmitReview {
                        state.preview = projection
                        state.showsPreview = true
                    } else { state.showsWechatInspection = true }
                    return
                }
                let preview = await store.reviewImport(data: data, fileName: fileName, isWechat: false, options: state.options)
                guard generation == state.generation, store.activeBookID == activeBookID else { return }
                guard preview.bookID == activeBookID else {
                    state.isParsing = false
                    state.message = "当前账本已变化。请重新选择文件并解析。"
                    return
                }
                state.isParsing = false
                state.preview = preview
                state.showsPreview = true
            } catch {
                guard generation == state.generation else { return }
                state.isParsing = false
                state.message = "无法读取账单文件：\(error.localizedDescription)"
            }
        }
    }

    private func closePage() {
        state.generation += 1
        state.isParsing = false
        state.showsPreview = false
        close()
    }

    private func beginConfirmation() {
        guard let preview = state.preview, preview.canSubmitReview, !state.commitAttempted else { return }
        state.confirmsImport = true
    }

    private func commitPreview(_ decision: LedgerImportDecision, _ rebind: Bool) {
        guard let preview = state.preview, preview.canSubmitReview, !state.commitAttempted else { return }
        state.confirmsImport = false
        state.commitAttempted = true
        state.isCommitting = true
        if let error = store.submitImport(preview, decision: decision, confirmRebinding: rebind) {
            state.commitSucceeded = false
            state.resultMessage = "导入没有完成：\(error)"
        } else {
            state.commitSucceeded = true
            state.resultMessage = preview.resultMessage(decision)
        }
        state.isCommitting = false
    }

    private func closePreview() {
        state.showsPreview = false
        guard state.commitAttempted else { return }
        let result = state.resultMessage ?? (state.commitSucceeded ? "导入完成。" : "导入未完成。")
        state.message = result
        if state.commitSucceeded {
            state.fileURL = nil
            state.fileName = nil
        }
        state.preview = nil
        state.commitAttempted = false
        state.commitSucceeded = false
        state.resultMessage = nil
    }
}

private struct ReplicaWechatInspectionView: View {
    let inspection: LedgerWechatFile.Inspection
    let projection: LedgerCSVImportPreview?
    let fileName: String
    let expenses: [LedgerEntry]
    @Binding var refundSources: [Int: UUID]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("微信账单预览").font(.headline)
                Spacer()
                Button("关闭", action: close)
            }
            Text(fileName).font(.subheadline).lineLimit(1)
            Text("共 \(inspection.candidates.count) 行。请修正错误或选择退款原消费后重新解析。")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(inspection.warnings, id: \.self) { warning in
                Text(warning).font(.caption).foregroundStyle(.orange)
            }
            if let projection, projection.rows.isEmpty {
                ForEach(projection.errors.filter { !inspection.warnings.contains($0) }, id: \.self) { error in
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
            if inspection.candidates.isEmpty {
                Text("没有找到交易行。").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(inspection.candidates.enumerated()), id: \.element.sourceLine) { index, candidate in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("第 \(candidate.sourceLine) 行").font(.subheadline.weight(.semibold))
                                if candidate.fields.count > 1 && candidate.fields[1].contains("退款") {
                                    Menu {
                                        Button("不选择原消费") { refundSources.removeValue(forKey: candidate.sourceLine) }
                                        ForEach(projection?.rows.filter { $0.wechatExpenseID != nil } ?? []) { row in
                                            Button("同批 · " + row.comparisonLabel) {
                                                refundSources[candidate.sourceLine] = row.wechatExpenseID
                                            }
                                        }
                                        ForEach(expenses) { source in
                                            Button("\(source.date.formatted(date: .numeric, time: .omitted)) · \(source.note.isEmpty ? source.category : source.note) · \(source.amountMinor) 分 · \(source.id.uuidString.prefix(8))") {
                                                refundSources[candidate.sourceLine] = source.id
                                            }
                                        }
                                    } label: {
                                        Text(refundSources[candidate.sourceLine].map { "已选原消费 \($0.uuidString.prefix(8))" } ?? "选择原消费（不自动匹配）")
                                    }
                                    Text("选择后关闭本页，再点击解析以重新校验。")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if let projection, index < projection.rows.count {
                                    let row = projection.rows[index]
                                    Text("识别结果：\(label(for: row)) · \(row.categoryName)")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if row.kind == .transfer {
                                        Text(row.accountName).font(.caption).foregroundStyle(.secondary)
                                    }
                                    ForEach(row.errors, id: \.self) { issue in
                                        Text(issue).font(.caption).foregroundStyle(.orange)
                                    }
                                    if let duplicate = row.duplicateCandidate {
                                        ForEach(duplicate.details, id: \.self) { detail in
                                            Text(detail).font(.caption).foregroundStyle(.orange)
                                        }
                                    }
                                } else {
                                    ForEach(candidate.issues, id: \.self) { issue in
                                        Text(issue).font(.caption).foregroundStyle(.orange)
                                    }
                                }
                                ForEach(Array(candidate.fields.enumerated()), id: \.offset) { index, value in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(index < inspection.header.count && !inspection.header[index].isEmpty
                                             ? inspection.header[index] : "第 \(index + 1) 列")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 96, alignment: .leading)
                                        Text(value.isEmpty ? "—" : value)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .font(.caption)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
    }

    private func label(for row: LedgerCSVImportRowPreview) -> String {
        if let hint = row.sourceHint { return hint }
        switch row.kind {
        case .expense: return "支出"
        case .income: return "收入"
        case .transfer: return "转账（待确认）"
        default: return "待确认"
        }
    }
}

@MainActor private final class ReplicaImportHistoryState: ObservableObject {
    @Published var ascending = false
    @Published var selected: LedgerImportHistory? = nil
    @Published var chooseAction = false
    @Published var confirmDelete = false
    @Published var deleteBills = false
    @Published var message: String? = nil
}

private struct ReplicaImportHistoryView: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    var operationID: UUID? = nil
    @StateObject private var historyState = ReplicaImportHistoryState()

    private var rows: [LedgerImportHistory] {
        store.importOperations.filter { operationID == nil || $0.id == operationID }.sorted {
            if $0.createdAt == $1.createdAt { return $0.id.uuidString < $1.id.uuidString }
            return historyState.ascending ? $0.createdAt < $1.createdAt : $0.createdAt > $1.createdAt
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("关闭", action: close).buttonStyle(.plain)
                Spacer()
                Text("导入记录").font(.system(size: 15, weight: .semibold))
                Spacer()
                Menu("排序方式") {
                    Button("时间升序（旧→新）") { historyState.ascending = true }
                    Button("时间降序（新→旧）") { historyState.ascending = false }
                }.menuStyle(.borderlessButton)
            }.padding(18)
            Divider()
            if rows.isEmpty {
                Spacer()
                Text("暂无导入记录").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(rows) { item in
                            Button {
                                historyState.selected = item
                                historyState.chooseAction = true
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.fileName).lineLimit(1)
                                        Text("\(item.sourceType.uppercased()) · \(item.operationCount) 笔")
                                            .font(.system(size: 11)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(item.createdAt, style: .date).font(.system(size: 11)).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
                                }.padding(14).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }.padding(18)
                }
            }
            if let message = historyState.message {
                Text(message).font(.system(size: 12)).foregroundStyle(.red).padding(12)
            }
        }
        .confirmationDialog("删除导入数据？", isPresented: $historyState.chooseAction, titleVisibility: .visible) {
            Button("仅删除导入记录") { historyState.deleteBills = false; historyState.confirmDelete = true }
            Button("同时删除导入账单", role: .destructive) { historyState.deleteBills = true; historyState.confirmDelete = true }
            Button("取消", role: .cancel) { historyState.selected = nil }
        } message: {
            Text("如仅删除导入记录，该次导入的账单将无法通过此方式批量删除。")
        }
        .alert("确定执行删除吗？", isPresented: $historyState.confirmDelete) {
            Button("取消", role: .cancel) { historyState.selected = nil }
            Button("确定", role: .destructive) {
                guard let selected = historyState.selected else { return }
                historyState.message = store.deleteImportHistory(selected, deleteBills: historyState.deleteBills)
                historyState.selected = nil
            }
        } message: { Text((historyState.selected.map(store.importRemovalSummary) ?? "") + "该操作无法撤销。") }
        .onChange(of: store.activeBookID) { _ in
            historyState.selected = nil
            historyState.chooseAction = false
            historyState.confirmDelete = false
            historyState.message = nil
        }
    }
}

private struct ReplicaCSVPreviewDay: Identifiable {
    let id: String
    let date: Date?
    let rows: [LedgerCSVImportRowPreview]
}

@MainActor private final class ReplicaCSVImportPreviewState: ObservableObject {
    @Published var showHistory = false
    @Published var noNewRecords = false
    @Published var rebind = false
    @Published var showsImportInfo = false
}

private struct ReplicaCSVImportPreviewView: View {
    let preview: LedgerCSVImportPreview
    let store: LedgerStore
    let chooseRefund: (Int, UUID) -> Void
    let message: String?
    let succeeded: Bool
    let commitAttempted: Bool
    let isCommitting: Bool
    @Binding var confirmsImport: Bool
    let requestImport: () -> Void
    let confirmImport: (LedgerImportDecision, Bool) -> Void
    let close: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var state = ReplicaCSVImportPreviewState()
    private var pageColor: Color { colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957) }
    private var cardColor: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    private var expenseAccent = Color(red: 1, green: 0.51, blue: 0.12)
    private var incomeAccent = Color(red: 0.125, green: 0.592, blue: 0.952)

    private var isReadyPreview: Bool { preview.canSubmitReview && !commitAttempted }
    private var darkReadyPreview: Bool { isReadyPreview && colorScheme == .dark }
    private var invalidRowCount: Int { preview.rows.filter { !$0.errors.isEmpty }.count }
    private var days: [ReplicaCSVPreviewDay] {
        let grouped = Dictionary(grouping: preview.rows) { row in
            row.date.map { Calendar.current.startOfDay(for: $0) }
        }
        return grouped.map { date, rows in
            ReplicaCSVPreviewDay(
                id: date?.timeIntervalSince1970.description ?? "missing-date",
                date: date,
                rows: rows.sorted { $0.rowNumber < $1.rowNumber }
            )
        }
        .sorted { left, right in
            switch (left.date, right.date) {
            case let (left?, right?): return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return false
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(commitAttempted ? (succeeded ? "导入完成" : "导入未完成") : "概览")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.top, 18)
                        .offset(y: isReadyPreview ? -2.5 : 0)
                    if commitAttempted {
                        resultCard
                    } else {
                        summaryCard
                        importInfoRow
                        if !preview.canSubmitReview {
                            Text(reviewNotice)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 9)
                        }
                        Text("账单列表")
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.top, 16)
                        if preview.rows.isEmpty {
                            Text("没有可预览的账单行。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .padding(.top, 16)
                        } else {
                            ForEach(days) { day in
                                daySection(day)
                            }
                        }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 616, height: 616)
        .background(pageColor)
        .sheet(isPresented: $confirmsImport) { decisionPanel }
        .sheet(isPresented: $state.showHistory) {
            ReplicaImportHistoryView(store: store, close: { state.showHistory = false }, operationID: preview.batchID).frame(width: 616, height: 616)
        }
        .alert("没有新记录", isPresented: $state.noNewRecords) { Button("确定") {} }
        .background {
            ReplicaModalEscapeGuard(active: state.showsImportInfo) {
                state.showsImportInfo = false
            }
        }
    }

    private var decisionPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(preview.decisionTitle).font(.headline)
            Text(preview.bookName ?? "当前账本")
            if preview.rows.contains(where: { $0.similarityHint != nil }) {
                Text("部分记录字段相似，微信交易单号不同，已分别计入。").foregroundStyle(.secondary)
            }
            if preview.duplicateRowCount > 0 {
                Text(preview.duplicateSummary)
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(preview.rows.filter { $0.duplicateExplanation != nil || $0.similarityHint != nil }) { row in
                            DisclosureGroup(row.comparisonLabel) {
                                Text([row.duplicateExplanation, row.similarityHint, row.rebindHint].compactMap { $0 }.joined(separator: "\n"))
                            }
                        }
                    }
                }.frame(height: 180)
                if !preview.rebindHints.isEmpty {
                    ScrollView { Text(preview.rebindHints.joined(separator: "\n")) }.frame(maxHeight: 84)
                    if !preview.hasAmbiguousRefund {
                        Toggle("确认去重后按上述原消费改绑退款", isOn: $state.rebind)
                    }
                }
                HStack {
                    Button("重复 · 仅导入 \(preview.readyCount) 条") {
                        if preview.readyCount == 0 { confirmsImport = false; state.noNewRecords = true }
                        else { confirmImport(.skipDuplicates, state.rebind) }
                    }.disabled(preview.hasAmbiguousRefund || (!preview.rebindHints.isEmpty && !state.rebind))
                    Text(preview.impact(.skipDuplicates))
                }
                Text("相似记录也将计入余额").foregroundStyle(.orange)
            }
            HStack {
                Button(preview.duplicateRowCount > 0 ? "不重复 · 全量导入 \(preview.validCount) 条" : "确定导入") {
                    confirmImport(.importAll, false)
                }
                Text(preview.impact(.importAll))
                Spacer()
                Button("取消", role: .cancel) { confirmsImport = false }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 570).onDisappear { state.rebind = false }
    }

    private var reviewNotice: String {
        return invalidRowCount > 0
            ? "有 \(invalidRowCount) 行需要修正，详情见对应记录。当前不会导入部分数据。"
            : preview.errors.joined(separator: "\n")
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 0) {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .regular))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭解析预览")
                Spacer()
                if commitAttempted {
                    Button("完成", action: close)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.blue)
                        .frame(width: 77, height: 34, alignment: .trailing)
                } else {
                    Button(action: requestImport) {
                        Text(isCommitting ? "正在导入…" : "确定导入")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(preview.canSubmitReview && !isCommitting ? Color.primary : Color.secondary)
                            .frame(width: 77, height: 34)
                            .background(cardColor, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!preview.canSubmitReview || isCommitting)
                    .accessibilityLabel("确定导入账单")
                }
            }
            Text(commitAttempted ? "导入结果" : "解析预览")
                .font(.system(size: 13, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .offset(y: isReadyPreview ? 2 : 0)
        .frame(height: 46)
    }

    private var importInfoRow: some View {
        HStack {
            Button { state.showsImportInfo = true } label: {
                Label("导入说明", systemImage: "info.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $state.showsImportInfo, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("文件：\(preview.fileName)")
                    Text("账本：\(preview.bookName ?? "当前账本")")
                    Text(preview.dateTimePolicy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11))
                .padding(12)
                .frame(width: 260, alignment: .leading)
            }
        }
        .frame(height: 14)
        .padding(.top, 5)
    }

    private var summaryCard: some View {
        Text(summaryText)
            .font(.system(size: 12))
            .foregroundStyle(darkReadyPreview ? Color.primary.opacity(0.44) : Color.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 14))
            .padding(.top, 8)
    }

    private var summaryText: String {
        if preview.duplicateRowCount > 0 {
            return preview.decisionTitle + "。 " + preview.duplicateSummary
        }
        var items: [String] = []
        if preview.newExpenseCount > 0 { items.append("支出账单 \(preview.newExpenseCount) 条") }
        if preview.newIncomeCount > 0 { items.append("收入账单 \(preview.newIncomeCount) 条") }
        if preview.newTransferCount > 0 { items.append("转账 \(preview.newTransferCount) 条") }
        if preview.newRefundCount > 0 { items.append("退款 \(preview.newRefundCount) 条") }
        if !preview.newAccountNames.isEmpty { items.append("账户 \(preview.newAccountNames.count) 个") }
        if !preview.stagedCategories.isEmpty { items.append("分类 \(preview.stagedCategories.count) 个（" + preview.stagedCategories.map(\.name).joined(separator: "、") + "）") }
        if !preview.stagedTags.isEmpty { items.append("标签 \(preview.stagedTags.count) 个（" + preview.stagedTags.map(\.name).joined(separator: "、") + "）") }
        return items.isEmpty ? "本次没有可导入的账单。" : "本次解析新增" + items.joined(separator: "，")
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message ?? (succeeded ? "导入完成。" : "导入未完成。"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(succeeded ? Color.primary : Color.red)
            if succeeded { Button("查看批次") { state.showHistory = true } }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 14))
        .padding(.top, 9)
    }

    private func daySection(_ day: ReplicaCSVPreviewDay) -> some View {
        LazyVStack(spacing: 6) {
            HStack {
                Text(monthDayLabel(day.date))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(darkReadyPreview ? Color.primary.opacity(0.36) : Color.secondary)
                    .offset(y: isReadyPreview ? -4 : 0)
                Spacer()
                let expense = total(in: day.rows, kind: .expense)
                let income = total(in: day.rows, kind: .income)
                if expense > 0 {
                    Text("\(isReadyPreview ? "支出" : "预览支出"): \(moneyDisplay.amount(expense))")
                        .foregroundStyle(darkReadyPreview ? Color.primary.opacity(0.36) : Color.primary)
                        .offset(y: isReadyPreview ? -3 : 0)
                }
                if income > 0 {
                    Text("\(isReadyPreview ? "收入" : "预览收入"): \(moneyDisplay.amount(income))")
                        .foregroundStyle(darkReadyPreview ? Color.primary.opacity(0.36) : Color.primary)
                        .offset(y: isReadyPreview ? -3 : 0)
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .padding(.horizontal, 2)
            .padding(.top, 12)

            ForEach(day.rows) { row in
                rowCard(row)
            }
        }
    }

    private func rowCard(_ row: LedgerCSVImportRowPreview) -> some View {
        let duplicate = row.duplicateCandidate
        let isBlocked = duplicate != nil || !row.errors.isEmpty
        return HStack(spacing: 9) {
            ReplicaIcon(name: ReplicaAssets.categoryNames[row.categoryName] ?? "transfer_switch_v2", size: 15.2)
                .foregroundStyle(.white)
                .frame(width: 27, height: 27)
                .background((row.kind == .income || row.kind == .refund) ? incomeAccent : expenseAccent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(row.categoryName.isEmpty ? "未识别分类" : row.categoryName)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(row.note.isEmpty ? "原文件第 \(row.rowNumber) 行" : row.note)
                    .font(.system(size: 10))
                    .foregroundStyle(darkReadyPreview ? Color.primary.opacity(0.47) : Color.secondary)
                    .lineLimit(1)
                if let transactionID = row.sourceTransactionID {
                    Text("交易号：\(transactionID)")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let hint = row.sourceHint {
                    Text(hint).font(.system(size: 10)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let sourceRow = row.sourceRowNumber {
                    Text("关联原支出：第 \(sourceRow) 行")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if !row.tagNames.isEmpty {
                    Text(row.tagNames.map { "#" + $0 }.joined(separator: " "))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let rate = row.exchangeRate, let base = row.baseAmountMinor {
                    Text("1 \(row.currencyCode) = \(rate) CNY · 折合 \(moneyDisplay.amount(base))")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let code = row.refundAccountCurrencyCode, let amount = row.refundAccountAmountMinor {
                    Text("到账 " + moneyDisplay.currency(amount, code: code))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let code = row.destinationCurrencyCode, let amount = row.destinationAmountMinor, let rate = row.destinationRate {
                    Text("转入 \(moneyDisplay.currency(amount, code: code)) · 1 \(row.currencyCode) = \(rate) \(code)")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let code = row.sourceCurrencyCode, let amount = row.sourceAmountMinor, let rate = row.sourceRate {
                    Text("转出 \(moneyDisplay.currency(amount, code: code)) · 1 \(row.currencyCode) = \(rate) \(code)")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let hint = row.similarityHint { Text(hint).foregroundStyle(.secondary) }
                if row.isRefundCandidate && preview.context?.subtype != .wechat {
                    Menu("选择原消费并重新预览") {
                        ForEach(store.refundableExpenses) { source in
                            Button("\(source.date.formatted()) · \(source.note) · \(source.amountMinor) 分") {
                                chooseRefund(row.rowNumber, source.id)
                            }
                        }
                    }
                }
                if let duplicate {
                    Text(row.note.isEmpty ? "待人工辨别" : "第 \(row.rowNumber) 行 · 待人工辨别")
                        .font(.system(size: 10, weight: .semibold))
                    Text(duplicate.details.joined())
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !row.errors.isEmpty {
                    Text(row.errors.joined(separator: "；"))
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(amountLabel(row))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle((row.kind == .income || row.kind == .refund) ? incomeAccent : expenseAccent)
                Text(row.accountName.isEmpty ? "未识别账户" : row.accountName)
                    .font(.system(size: 10))
                    .foregroundStyle(darkReadyPreview ? Color.primary.opacity(0.47) : Color.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: isBlocked ? nil : 51.5)
        .padding(.vertical, isBlocked ? 8 : 0)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 22))
        .padding(.leading, isReadyPreview ? 1 : 0)
        .offset(y: isReadyPreview ? -1.5 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("第 \(row.rowNumber) 行，\(row.categoryName)，\(row.note)，\(amountLabel(row))，\(row.accountName)，\(row.errors.joined(separator: "；"))" +
            (row.sourceTransactionID.map { "，交易号 \($0)" } ?? "") +
            (row.sourceHint.map { "，\($0)" } ?? "") +
            (row.sourceRowNumber.map { "，关联原支出第 \($0) 行" } ?? "") +
            (row.tagNames.isEmpty ? "" : "，标签 " + row.tagNames.joined(separator: "、")) +
            (row.exchangeRate.flatMap { rate in row.baseAmountMinor.map { "，汇率 1 \(row.currencyCode) 等于 \(rate) CNY，折合 \(moneyDisplay.amount($0))" } } ?? "") +
            (row.refundAccountCurrencyCode.flatMap { code in row.refundAccountAmountMinor.map { "，到账 \(moneyDisplay.currency($0, code: code))" } } ?? "") +
            (row.destinationCurrencyCode.flatMap { code in row.destinationAmountMinor.map { "，转入 \(moneyDisplay.currency($0, code: code))" } } ?? "") +
            (row.sourceCurrencyCode.flatMap { code in row.sourceAmountMinor.map { "，转出 \(moneyDisplay.currency($0, code: code))" } } ?? "") +
            (duplicate.map { "待人工辨别。" + $0.details.joined() } ?? ""))
    }

    private func amountLabel(_ row: LedgerCSVImportRowPreview) -> String {
        guard let amount = row.amountMinor else { return "金额无效" }
        let sign = row.kind == .transfer ? "" : ((row.kind == .income || row.kind == .refund) ? "+" : "-")
        return moneyDisplay.currency(amount, code: row.currencyCode, directionRequested: sign)
    }

    private func monthDayLabel(_ date: Date?) -> String {
        guard let date else { return "日期无效" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "M/d EEEE"
        return formatter.string(from: date)
    }

    private func total(in rows: [LedgerCSVImportRowPreview], kind: EntryKind) -> Int64 {
        rows.reduce(Int64(0)) { sum, row in
            guard row.kind == kind, let amount = row.baseAmountMinor else { return sum }
            let (next, overflow) = sum.addingReportingOverflow(amount)
            return overflow ? Int64.max : next
        }
    }
}
