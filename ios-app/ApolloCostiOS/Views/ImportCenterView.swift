import ApolloCostCore
import SwiftUI
import UniformTypeIdentifiers

struct ImportCenterView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var isPicking = false
    @State private var isWechat = false
    @State private var pickingWechat = false
    @State private var source: ImportFile?
    @State private var preview: LedgerCSVImportPreview?
    @State private var options = LedgerImportReviewOptions()
    @State private var editing: LedgerCSVImportRowPreview?
    @State private var deleting: LedgerImportHistory?
    @State private var request = UUID()
    @State private var isLoading = false
    @State private var message: String?
    @State private var confirming = false
    @State private var rebind = false
    @State private var lastBatch: UUID?
    @State private var showingBatch = false

    private struct ImportFile {
        let data: Data
        let name: String

        static func read(_ url: URL) async throws -> Self {
            try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let limit = 5 * 1024 * 1024
                var data = Data()
                while data.count <= limit, let part = try handle.read(upToCount: min(65_536, limit + 1 - data.count)), !part.isEmpty {
                    data.append(part)
                }
                guard data.count <= limit else {
                    throw NSError(domain: "ApolloCost.Import", code: 1, userInfo: [NSLocalizedDescriptionKey: "文件超过 5 MiB 上限。"])
                }
                return ImportFile(data: data, name: url.lastPathComponent)
            }.value
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { choose(wechat: true) } label: {
                        Label("微信账单 CSV", systemImage: "doc.text")
                    }
                    Button { choose(wechat: false) } label: {
                        Label("模板 CSV / 单表 XLSX", systemImage: "tablecells")
                    }
                } header: { Text(controller.store.activeBook?.name ?? "当前账本") }.listRowBackground(theme.card)
                if isLoading { Section { ProgressView("正在解析账单…") }.listRowBackground(theme.card) }
                if let message {
                    Section {
                        Text(message).accessibilityIdentifier("import.message")
                        if lastBatch != nil { Button("查看批次") { showingBatch = true } }
                    }.listRowBackground(theme.card)
                }
                if let preview {
                    Section {
                        Text(preview.decisionTitle).font(.headline)
                        if preview.duplicateRowCount > 0 {
                            Text(preview.duplicateSummary)
                        }
                        if !preview.newAccountNames.isEmpty {
                            LabeledContent("全量导入将新建账户", value: preview.newAccountNames.joined(separator: "、"))
                        }
                        if !preview.errors.isEmpty {
                            Text("无效 \(preview.rows.count - preview.validCount) 条 · " + (preview.errors.first ?? "")).font(.footnote).foregroundStyle(theme.expense)
                        }
                        Button("确认导入") { rebind = false; confirming = true }
                            .disabled(!preview.canSubmitReview || isLoading)
                            .accessibilityIdentifier("import.commit")
                    } header: { Text(preview.fileName) }.listRowBackground(theme.card)
                    Section("逐行核对") {
                        ForEach(preview.rows) { row in
                            Button { editing = row } label: { rowLabel(row) }
                                .buttonStyle(.plain)
                        }
                    }.listRowBackground(theme.card)
                }
                Section("导入历史") {
                    if controller.store.importOperations.isEmpty { Text("暂无导入批次").foregroundStyle(theme.muted) }
                    ForEach(controller.store.importOperations) { batch in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(batch.fileName).lineLimit(2)
                                Text(batch.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Text("\(batch.operationCount) 笔").font(.subheadline).monospacedDigit()
                            Button(role: .destructive) { deleting = batch } label: {
                                Image(systemName: "trash").foregroundStyle(theme.destructive)
                            }
                            .buttonStyle(.borderless).accessibilityLabel("删除导入批次")
                        }
                    }
                }.listRowBackground(theme.card)
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden).background(theme.background)
            .tint(theme.accentText)
            .navigationTitle("账单导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { AutoMappingButton() }
            }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: pickingWechat ? [.commaSeparatedText] : [.commaSeparatedText, UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
                switch result {
                case .success(let url):
                    isWechat = pickingWechat
                    let token = reset()
                    isLoading = true
                    Task {
                        do {
                            let file = try await ImportFile.read(url)
                            guard request == token else { return }
                            source = file
                            await parse(file, token: token, suggestMappings: true)
                        } catch {
                            guard request == token else { return }
                            isLoading = false
                            message = error.localizedDescription
                        }
                    }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
                }
            }
            .sheet(isPresented: $confirming) {
                if let preview { decisionPanel(preview) }
            }
            .sheet(isPresented: $showingBatch) {
                NavigationStack {
                    List {
                        ForEach(controller.store.importOperations.filter { $0.id == lastBatch }) { batch in
                            Section {
                                Text(batch.fileName)
                                Text(batch.createdAt.formatted())
                                Text("实际导入 \(batch.operationCount) 条 · 跳过 \((batch.validCount ?? batch.operationCount) - batch.operationCount) 条")
                                Text("批次 " + batch.id.uuidString).font(.caption).textSelection(.enabled)
                            }.listRowBackground(theme.card)
                        }
                    }
                    .environment(\.defaultMinListRowHeight, 48)
                    .listSectionSpacing(16)
                    .scrollContentBackground(.hidden).background(theme.background)
                    .tint(theme.accentText)
                    .navigationTitle("本次导入").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { showingBatch = false } }
                }
            }
            .sheet(item: $editing) { row in
                ImportRowMappingView(row: row, candidates: preview?.rows ?? [], options: preview.map { options.bound(to: $0) } ?? options, save: { revised in
                    options = revised
                    reparse()
                })
            }
            .confirmationDialog("删除这个导入批次？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { batch in
                Button("仅删除导入历史", role: .destructive) { remove(batch, bills: false) }
                Button("删除历史和本批账单", role: .destructive) { remove(batch, bills: true) }
                Button("取消", role: .cancel) {}
            } message: { batch in Text(batch.fileName + " · " + controller.store.importRemovalSummary(batch)) }
            .onChange(of: controller.store.activeBookID) { _, _ in _ = reset() }
            .onDisappear { request = UUID() }
        }.tint(theme.accentText)
    }

    private func rowLabel(_ row: LedgerCSVImportRowPreview) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(row.lineLabel).font(.caption).foregroundStyle(theme.muted)
                Text(row.kindName ?? "待核对").font(.caption.bold())
                Spacer()
                if let value = row.amountMinor {
                    Text(moneyDisplay.currency(value, code: row.currencyCode)).monospacedDigit()
                }
            }
            if row.currencyCode != "CNY", let base = row.baseAmountMinor, let rate = row.exchangeRate {
                Text("折合 \(moneyDisplay.amount(base)) · 汇率 \(rate)")
                    .font(.caption).monospacedDigit().foregroundStyle(theme.muted)
            }
            let child = options.categoryIDs[row.id].flatMap { id in
                controller.store.ordinaryEntryCategories.first { $0.id == id && $0.parentID != nil }?.name
            }
            Text([row.categoryName, child ?? "", row.accountName, row.note].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).lineLimit(2)
            if let hint = row.similarityHint { Text(hint).font(.caption) }
            if let reason = row.duplicateExplanation {
                Text("可能重复 · " + reason).font(.caption).foregroundStyle(theme.muted)
            } else if let error = row.errors.first {
                Text(error).font(.caption).foregroundStyle(theme.expense)
            }
        }.padding(.vertical, 4)
    }

    private func choose(wechat: Bool) {
        pickingWechat = wechat
        isPicking = true
    }

    @discardableResult private func reset() -> UUID {
        request = UUID()
        confirming = false
        showingBatch = false
        lastBatch = nil
        isLoading = false
        preview = nil
        source = nil
        options = .init()
        message = nil
        return request
    }

    private func parse(_ file: ImportFile, token: UUID, suggestMappings: Bool = false) async {
        let store = controller.store
        var reviewed = await store.reviewImport(data: file.data, fileName: file.name, isWechat: isWechat, options: options)
        guard request == token else { return }
        // Only initialize once. Clearing a suggestion during review must survive every subsequent reparse.
        if suggestMappings, reviewed.bookID == store.activeBookID, !reviewed.rows.isEmpty {
            var proposed = options.bound(to: reviewed)
            let categories = store.ordinaryEntryCategories
            let accounts = store.selectableAccounts()
            let rules = store.recordPreferencesSnapshot.merchantMappingRules ?? []
            let history = Array(store.overviewEntries.prefix(200))
            for (index, row) in reviewed.rows.enumerated() {
                if index.isMultiple(of: 64) {
                    await Task.yield()
                    guard request == token else { return }
                }
                guard !row.isTransfer, !row.isRefundCandidate, row.categoryName != "退款",
                      row.kindName == "支出" || row.kindName == "收入" else { continue }
                let kind: EntryKind = row.isIncome ? .income : .expense
                // WeChat supplies a transaction type as a provisional category, not a user taxonomy.
                let unmappedType = isWechat && !categories.contains { $0.kind == kind && $0.name == row.categoryName }
                let needsCategory = !row.hasSecondaryCategory && (row.categoryName.isEmpty || unmappedType)
                let needsAccount = row.accountName.isEmpty
                guard needsCategory || needsAccount else { continue }
                let suggestion = LedgerAutoMapper.suggest(text: row.merchantMappingText ?? row.note,
                    kind: kind, currencyCode: row.currencyCode, rules: rules, historyEntries: history,
                    categories: categories, accounts: accounts)
                if needsCategory { proposed.categoryIDs[row.id] = suggestion.category?.id }
                if needsAccount { proposed.accountIDs[row.id] = suggestion.account?.id }
            }
            if !proposed.categoryIDs.isEmpty || !proposed.accountIDs.isEmpty {
                // Re-run the existing file-bound review, including duplicate detection, before presenting.
                reviewed = await store.reviewImport(data: file.data, fileName: file.name, isWechat: isWechat, options: proposed)
                guard request == token else { return }
                options = proposed
            }
        }
        isLoading = false
        preview = reviewed
    }

    private func reparse() {
        guard let source else { return }
        let token = UUID()
        request = token
        isLoading = true
        preview = nil
        Task { await parse(source, token: token) }
    }

    private func decisionPanel(_ reviewed: LedgerCSVImportPreview) -> some View {
        NavigationStack {
            List {
                Section {
                    Text(reviewed.decisionTitle).font(.headline)
                    if reviewed.duplicateRowCount > 0 { Text(reviewed.duplicateSummary) }
                } header: { Text(reviewed.bookName ?? "当前账本") }.listRowBackground(theme.card)
                if reviewed.duplicateRowCount > 0 {
                    Section {
                        ForEach(reviewed.rebindHints, id: \.self) { Text($0).font(.footnote) }
                        if !reviewed.rebindHints.isEmpty && !reviewed.hasAmbiguousRefund {
                            Toggle("确认按上述原消费改绑退款", isOn: $rebind)
                        }
                        Button("重复 · 仅导入 \(reviewed.readyCount) 条") { commit(reviewed, .skipDuplicates) }
                            .disabled(reviewed.hasAmbiguousRefund || (!reviewed.rebindHints.isEmpty && !rebind))
                    } footer: { Text(reviewed.impact(.skipDuplicates)) }.listRowBackground(theme.card)
                }
                Section {
                    if reviewed.duplicateRowCount > 0 { Text("相似记录也将计入余额").foregroundStyle(.orange) }
                    Button(reviewed.duplicateRowCount > 0 ? "不重复 · 全量导入 \(reviewed.validCount) 条" : "确定导入") {
                        commit(reviewed, .importAll)
                    }
                } footer: { Text(reviewed.impact(.importAll)) }.listRowBackground(theme.card)
                ForEach(reviewed.rows.filter { $0.duplicateExplanation != nil || $0.similarityHint != nil }) { row in
                    DisclosureGroup(row.comparisonLabel) { rowLabel(row) }.listRowBackground(theme.card)
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden).background(theme.background)
            .tint(theme.accentText)
            .navigationTitle("确认导入").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { confirming = false } } }
        }.presentationDetents([.medium, .large])
    }

    private func commit(_ reviewed: LedgerCSVImportPreview, _ decision: LedgerImportDecision) {
        guard confirming, preview?.batchID == reviewed.batchID else { return }
        confirming = false
        if let error = controller.store.submitImport(reviewed, decision: decision, confirmRebinding: rebind) {
            message = error
            if error != "没有新记录" { reparse() }
            return
        }
        _ = reset()
        lastBatch = reviewed.batchID
        message = reviewed.resultMessage(decision)
    }

    private func remove(_ batch: LedgerImportHistory, bills: Bool) {
        let error = controller.store.deleteImportHistory(batch, deleteBills: bills)
        message = error ?? (bills ? "已删除批次及其账单。" : "已删除导入历史，账单已保留。")
        if error == nil { lastBatch = nil; reparse() }
    }
}

private struct ImportRowMappingView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let row: LedgerCSVImportRowPreview
    let candidates: [LedgerCSVImportRowPreview]
    @State var options: LedgerImportReviewOptions
    let save: (LedgerImportReviewOptions) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("当前预览") {
                    LabeledContent("账户", value: row.accountName)
                    LabeledContent("分类", value: row.categoryName)
                    if let date = row.date { LabeledContent("时间", value: date.formatted()) }
                    if let transaction = row.sourceTransactionID { LabeledContent("交易单号", value: transaction) }
                    if let hint = row.sourceHint { Text(hint) }
                    if let duplicate = row.duplicateExplanation { Text("可能重复 · " + duplicate) }
                    ForEach(row.errors.indices, id: \.self) { i in Text(row.errors[i]).foregroundStyle(theme.expense) }
                }.listRowBackground(theme.card)
                Section("映射到当前账本") {
                    accountPicker(row.isTransfer ? "转出账户" : "账户", binding: binding(\.accountIDs))
                    if row.isTransfer {
                        accountPicker("转入账户", binding: binding(\.destinationIDs))
                    } else if !row.isRefundCandidate && row.kindName != "退款" {
                        Picker("分类", selection: binding(\.categoryIDs)) {
                            Text("按文件匹配").tag(nil as UUID?)
                            let categories = controller.store.ordinaryEntryCategories.filter {
                                !$0.isArchived && $0.kind == (row.isIncome ? .income : .expense)
                            }
                            ForEach(categories) { category in
                                let parent = categories.first { $0.id == category.parentID }
                                Text([parent?.name, category.name].compactMap { $0 }.joined(separator: " · ")).tag(Optional(category.id))
                            }
                        }
                    }
                    if row.isRefundCandidate {
                        Picker("关联原消费", selection: binding(\.refundSources)) {
                            Text("选择原消费").tag(nil as UUID?)
                            let fileIDs = Set(candidates.compactMap(\.wechatExpenseID))
                            ForEach(candidates.filter { $0.wechatExpenseID != nil }) { candidate in
                                Text("同批 · " + candidate.comparisonLabel).tag(candidate.wechatExpenseID)
                            }
                            ForEach(controller.store.entries.filter { $0.kind == .expense && !fileIDs.contains($0.id) }) { entry in
                                Text("\(entry.date.formatted()) · \(controller.store.accountName(entry.accountID)) · \(entry.note.isEmpty ? entry.category : entry.note) · 实付 \(entry.amountMinor) 分 · 已退 \(controller.store.refundedMinor(for: entry.id)) 分").tag(Optional(entry.id))
                            }
                        }
                    }
                }.listRowBackground(theme.card)
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden).background(theme.background)
            .tint(theme.accentText)
            .navigationTitle("核对第 \(row.rowNumber) 行").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("重新核对") { save(options); dismiss() } }
            }
        }
    }

    private func binding(_ path: WritableKeyPath<LedgerImportReviewOptions, [Int: UUID]>) -> Binding<UUID?> {
        Binding(get: { options[keyPath: path][row.id] }, set: { options[keyPath: path][row.id] = $0 })
    }

    private func accountPicker(_ label: String, binding: Binding<UUID?>) -> some View {
        Picker(label, selection: binding) {
            Text("按文件匹配").tag(nil as UUID?)
            ForEach(controller.store.selectableAccounts()) { account in
                Text("\(account.name) · \(account.currencyCode)").tag(Optional(account.id))
            }
        }
    }
}
