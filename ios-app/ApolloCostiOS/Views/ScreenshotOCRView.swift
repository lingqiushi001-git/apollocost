import ApolloCostCore
import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private struct LocalScreenshot: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let info = try received.file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info.isRegularFile == true, let size = info.fileSize,
                  size <= LedgerScreenshotRecognition.maximumFileBytes else {
                throw ScreenshotFormError("请选择 24 MiB 以内的本机图片。")
            }
            guard let source = CGImageSourceCreateWithURL(received.file as CFURL, nil),
                  let uti = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg"].contains(uti) else {
                throw ScreenshotFormError("请选择 PNG 或 JPEG 图片。")
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(uti == "public.png" ? "png" : "jpg")
            try FileManager.default.copyItem(at: received.file, to: url)
            return Self(url: url)
        }
    }
}

private struct ScreenshotFormError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct ScreenshotDraft: Identifiable {
    let id = UUID()
    let identity: LedgerScreenshotRowIdentity
    var kind: EntryKind
    var currency: String
    var amount: String
    var date: Date
    var rate: String
    var accountID: UUID?
    var categoryID: UUID?
    var included: Bool
}

private struct ScreenshotPage: Identifiable {
    let id = UUID()
    let title: String
    var text = ""
    var message: String?
    var drafts: [ScreenshotDraft] = []
}

private struct ScreenshotBatch: Identifiable {
    let id = UUID()
    var previews: [LedgerScreenshotRowPreview]
    var labels: [String]
    var similar: Set<Int>
}

struct ScreenshotOCRView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @StateObject private var session = LedgerScreenshotSession(allowManualOnVisionFailure: true)
    @State private var pageIDs: [UUID: UUID] = [:]
    @State private var processed = Set<UUID>()
    @State private var seenHashes = Set<String>()
    @State private var temporaryPhotos: [URL] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var pages: [ScreenshotPage] = []
    @State private var work: Task<Void, Never>?
    @State private var progress: String?
    @State private var message: String?
    @State private var batch: ScreenshotBatch?
    @State private var reviewID: UUID?

    private enum Source {
        case photo(PhotosPickerItem)
        case file(URL)
    }

    private var store: LedgerStore { controller.store }
    private var progressLabel: String? {
        if let progress { return progress }
        guard session.isParsing else { return nil }
        return "正在识别 \(min(processed.count + 1, session.items.count))/\(session.items.count)"
    }
    private var count: Int { pages.reduce(0) { $0 + $1.drafts.filter(\.included).count } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $photos, maxSelectionCount: LedgerScreenshotSession.maximumFiles, selectionBehavior: .ordered,
                                 matching: .images, preferredItemEncoding: .current) {
                        Label("从照片选择截图", systemImage: "photo.on.rectangle")
                    }
                    Button { showFiles = true } label: { Label("从文件选择图片", systemImage: "folder") }
                } footer: { Text("每批最多 12 张 PNG 或 JPEG，在本机离线识别。") }
                if let progressLabel {
                    Section { HStack { ProgressView(); Text(progressLabel); Spacer(); Button("取消") { cancel() } } }
                }
                if let message { Section { Text(message).accessibilityIdentifier("ocr.message") } }
                ForEach($pages) { $page in
                    Section {
                        if let hint = page.message { Text(hint).font(.subheadline).foregroundStyle(theme.muted) }
                        if let id = pageIDs.first(where: { $0.value == page.id })?.key,
                           let item = session.items.first(where: { $0.id == id }), case .failed = item.status {
                            Button("重试识别") {
                                processed.remove(id)
                                page.message = nil
                                session.retry(id)
                            }.disabled(session.isParsing)
                        }
                        ForEach($page.drafts) { $draft in
                            let status = store.screenshotRowStatus(draft.identity, bookID: store.activeBookID)
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("\(draft.kind == .income ? "收入" : "支出") · \(draft.currency) \(draft.amount.isEmpty ? "待补金额" : draft.amount)")
                                        .monospacedDigit()
                                    Text(statusTitle(status, date: draft.date)).font(.caption).foregroundStyle(theme.muted)
                                }
                                Spacer()
                                if status == .available {
                                    Button {
                                        if draft.amount.isEmpty { draft.included = true }
                                        reviewID = draft.id
                                    } label: {
                                        if draft.amount.isEmpty { Text("手动补录") } else { Image(systemName: "pencil") }
                                    }
                                    .buttonStyle(.borderless).accessibilityLabel(draft.amount.isEmpty ? "手动补录" : "核对字段")
                                    Toggle("纳入本批", isOn: $draft.included).labelsHidden().fixedSize()
                                }
                            }
                        }
                        if !page.text.isEmpty {
                            DisclosureGroup("识别原文") { Text(page.text).font(.footnote).textSelection(.enabled) }
                        }
                    } header: { Text(page.title) }
                }
                if !pages.isEmpty && progressLabel == nil {
                    Section {
                        Button("核对并入账（\(count) 笔）", action: prepare)
                            .disabled(count == 0).accessibilityIdentifier("ocr.review")
                    }
                }
            }
            .navigationTitle("截图识别").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(theme.background)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .onChange(of: photos) { _, selection in if !selection.isEmpty { start(selection.map(Source.photo)) } }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.png, .jpeg], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): start(urls.map(Source.file))
                case .failure(let error): if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
                }
            }
            .sheet(isPresented: Binding(get: { reviewID != nil }, set: { if !$0 { reviewID = nil } })) {
                if let id = reviewID,
                   let i = pages.firstIndex(where: { $0.drafts.contains { $0.id == id } }),
                   let j = pages[i].drafts.firstIndex(where: { $0.id == id }) {
                    ScreenshotEditor(draft: $pages[i].drafts[j])
                }
            }
            .sheet(item: $batch) { pending in
                ScreenshotConfirmation(batch: pending) { confirmed in
                    do {
                        try store.commitScreenshotRows(pending.previews, confirmedSimilarRows: confirmed)
                        for i in pages.indices {
                            for j in pages[i].drafts.indices { pages[i].drafts[j].included = false }
                        }
                        message = "已入账 \(pending.previews.count) 笔。"
                    } catch { message = error.localizedDescription }
                    batch = nil
                }
            }
            .onChange(of: store.activeBookID) { _, _ in cancel(); pages = []; batch = nil; reviewID = nil; photos = [] }
            .onReceive(session.$items, perform: receive)
            .onDisappear {
                work?.cancel()
                session.cancelParsing()
                removeTemporaryPhotos()
            }
        }.tint(theme.accentText)
    }

    private func cancel() {
        work?.cancel()
        work = nil
        session.cancelParsing()
        session.selectFiles([])
        removeTemporaryPhotos()
        pages = []
        progress = nil
        photos = []
        message = "已取消本批识别。"
    }

    private func removeTemporaryPhotos() {
        for url in temporaryPhotos { try? FileManager.default.removeItem(at: url) }
        temporaryPhotos = []
    }

    private func statusTitle(_ status: LedgerScreenshotRowStatus, date: Date) -> String {
        switch status {
        case .available: return date.formatted(date: .abbreviated, time: .shortened)
        case .confirmed: return "已入账"
        case .layoutChanged: return "与已入账截图的版面不一致"
        case .otherBook: return "已在其他账本核对"
        }
    }

    private func start(_ sources: [Source]) {
        guard !sources.isEmpty else { return }
        guard sources.count <= LedgerScreenshotSession.maximumFiles else { message = "每批最多选择 12 张图片。"; return }
        work?.cancel()
        session.cancelParsing()
        session.selectFiles([])
        removeTemporaryPhotos()
        pages = []
        pageIDs = [:]
        processed = []
        seenHashes = []
        message = nil
        batch = nil
        progress = "正在读取图片…"
        work = Task { @MainActor in
            var selections: [(id: UUID, url: URL)] = []
            for (i, source) in sources.enumerated() {
                guard !Task.isCancelled else { return }
                var page = ScreenshotPage(title: "截图 \(i + 1)")
                do {
                    let url: URL
                    switch source {
                    case .file(let file):
                        url = file
                        page = ScreenshotPage(title: file.lastPathComponent)
                    case .photo(let item):
                        guard let file = try await item.loadTransferable(type: LocalScreenshot.self) else {
                            throw ScreenshotFormError("照片无法读取，请选择 PNG 或 JPEG。")
                        }
                        if Task.isCancelled {
                            try? FileManager.default.removeItem(at: file.url)
                            return
                        }
                        url = file.url
                        temporaryPhotos.append(url)
                    }
                    selections.append((page.id, url))
                } catch {
                    guard !Task.isCancelled else { return }
                    page.message = error.localizedDescription
                }
                pages.append(page)
            }
            session.selectBook(store.activeBookID)
            session.selectFiles(selections.map(\.url))
            pageIDs = Dictionary(uniqueKeysWithValues: zip(session.items, selections).map { ($0.0.id, $0.1.id) })
            if !selections.isEmpty { session.parse() }
            progress = nil
            work = nil
            photos = []
        }
    }

    private func receive(_ items: [LedgerScreenshotSession.Item]) {
        for item in items where !processed.contains(item.id) {
            guard let pageID = pageIDs[item.id], let index = pages.firstIndex(where: { $0.id == pageID }) else { continue }
            switch item.status {
            case .recognized(let result):
                var page = pages[index]
                if seenHashes.insert(result.documentSHA256).inserted {
                    populate(&page, result: result)
                } else { page.message = "本批已选择同一张图片，已跳过。" }
                pages[index] = page
            case .failed(let error): pages[index].message = error
            case .pending, .imported: continue
            }
            processed.insert(item.id)
        }
    }

    private func populate(_ page: inout ScreenshotPage, result: LedgerScreenshotRecognition.Result) {
        let lines = result.lines.map(\.text)
        page.text = lines.joined(separator: "\n")
        let candidates = LedgerScreenshotBillCandidate.recognizedRecords(lines)
        let hash = LedgerScreenshotBillCandidate.recognitionHash(candidates)
        if candidates.isEmpty {
            page.message = "未识别出完整账单，可手动补录一笔。"
            let identity = LedgerScreenshotRowIdentity.manual(imageHash: result.documentSHA256)
            page.drafts = [draft(candidate: nil, identity: identity)]
        } else {
            page.drafts = candidates.enumerated().map { index, candidate in
                draft(candidate: candidate, identity: .init(imageHash: result.documentSHA256, recognitionHash: hash,
                                                             index: index, count: candidates.count))
            }
        }
    }

    private func draft(candidate: LedgerScreenshotBillCandidate?, identity: LedgerScreenshotRowIdentity) -> ScreenshotDraft {
        let kind: EntryKind = candidate?.kind == "收入" ? .income : .expense
        let currency = candidate?.currencyCode ?? "CNY"
        return ScreenshotDraft(identity: identity, kind: kind, currency: currency, amount: candidate?.amountText ?? "",
            date: candidate.flatMap { Self.formatter.date(from: $0.dateText) } ?? Date(),
            rate: currency == "CNY" ? "" : store.cachedCurrencyRate(currency),
            accountID: store.selectableAccounts().first { store.screenshotAccountSupports($0, currency: currency) }?.id,
            categoryID: store.ordinaryEntryCategories.first { $0.kind == kind && !$0.isArchived && $0.parentID == nil }?.id,
            included: candidate != nil && store.screenshotRowStatus(identity, bookID: store.activeBookID) == .available)
    }

    private static var formatter: DateFormatter {
        LedgerCSVImport.ordinaryDateFormatter(timeZoneID: TimeZone.current.identifier)
    }

    private func prepare() {
        guard let bookID = store.activeBookID else { return }
        var previews: [LedgerScreenshotRowPreview] = []
        var labels: [String] = []
        for page in pages {
            for (index, row) in page.drafts.enumerated() where row.included {
                let title = "\(page.title) · 第 \(index + 1) 笔"
                do {
                    guard let accountID = row.accountID, let categoryID = row.categoryID else {
                        throw ScreenshotFormError("请选择可用账户和一级分类。")
                    }
                    let preview = try store.prepareScreenshotRow(row.identity, bookID: bookID, accountID: accountID,
                        categoryID: categoryID, kind: row.kind, currency: row.currency, amountText: row.amount,
                        dateText: Self.formatter.string(from: row.date), rateText: row.currency == "CNY" ? "" : row.rate)
                    previews.append(preview)
                    let account = store.accounts.first { $0.id == accountID }?.name ?? ""
                    let category = store.ordinaryEntryCategories.first { $0.id == categoryID }?.name ?? ""
                    let date = row.date.formatted(date: .abbreviated, time: .shortened)
                    var label = "\(title) · \(date)\n\(row.currency) \(row.amount) · \(category) · \(account)"
                    if row.currency != "CNY" {
                        label += "\n折合 \(LedgerMoneyDisplayOptions().amount(preview.baseAmountMinor)) · 汇率 \(row.rate)"
                    }
                    labels.append(label)
                } catch {
                    message = title + "：" + error.localizedDescription
                    reviewID = row.id
                    return
                }
            }
        }
        message = nil
        guard !previews.isEmpty else { return }
        batch = .init(previews: previews, labels: labels, similar: store.similarScreenshotRows(previews))
    }
}

private struct ScreenshotEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Binding var draft: ScreenshotDraft

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $draft.kind) {
                        Text("支出").tag(EntryKind.expense)
                        Text("收入").tag(EntryKind.income)
                    }.pickerStyle(.segmented)
                    TextField("金额", text: $draft.amount).keyboardType(.decimalPad)
                    DatePicker("日期", selection: $draft.date)
                    Picker("币种", selection: $draft.currency) {
                        ForEach(Array(Set(["CNY", "USD", "HKD", "GBP", draft.currency])).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    if draft.currency != "CNY" {
                        TextField("每 1 \(draft.currency) 折人民币", text: $draft.rate).keyboardType(.decimalPad)
                    }
                    Picker("账户", selection: $draft.accountID) {
                        Text("请选择").tag(nil as UUID?)
                        ForEach(controller.store.selectableAccounts().filter { controller.store.screenshotAccountSupports($0, currency: draft.currency) }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    Picker("一级分类", selection: $draft.categoryID) {
                        Text("请选择").tag(nil as UUID?)
                        ForEach(controller.store.ordinaryEntryCategories.filter { $0.parentID == nil && !$0.isArchived && $0.kind == draft.kind }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    Toggle("纳入本批", isOn: $draft.included)
                }
            }
            .navigationTitle("核对截图字段").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(theme.background)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onChange(of: draft.currency) { _, value in
                draft.rate = value == "CNY" ? "" : controller.store.cachedCurrencyRate(value)
                draft.accountID = controller.store.selectableAccounts().first { controller.store.screenshotAccountSupports($0, currency: value) }?.id
            }
            .onChange(of: draft.kind) { _, value in
                draft.categoryID = controller.store.ordinaryEntryCategories.first { !$0.isArchived && $0.parentID == nil && $0.kind == value }?.id
            }
        }
    }
}

private struct ScreenshotConfirmation: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var confirmed = Set<Int>()
    let batch: ScreenshotBatch
    let commit: (Set<Int>) -> Void

    var body: some View {
        NavigationStack {
            List(batch.labels.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 8) {
                    Text(batch.labels[index]).monospacedDigit()
                    if batch.similar.contains(index) {
                        Toggle("已核实为独立交易", isOn: Binding(get: { confirmed.contains(index) }, set: { enabled in
                            if enabled { confirmed.insert(index) } else { confirmed.remove(index) }
                        }))
                        Text("已有相同字段账单，或本批内有相同账单。").font(.caption).foregroundStyle(theme.muted)
                    }
                }
            }
            .navigationTitle("确认 \(batch.previews.count) 笔账单").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认入账") { commit(confirmed) }.disabled(!batch.similar.isSubset(of: confirmed))
                }
            }
        }
    }
}
