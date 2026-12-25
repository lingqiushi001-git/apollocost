import ApolloCostCore
import AVFoundation
import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum OCRImageStaging {
    static let maximumNormalizedSide: CGFloat = 4_096
    static let maximumPixelCount = 25_000_000
    static let jpegQuality: CGFloat = 0.92

    static func stagePickedImage(from receivedURL: URL) throws -> URL {
        let info = try receivedURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize else {
            throw ScreenshotFormError("请选择本机图片。")
        }
        guard let source = CGImageSourceCreateWithURL(receivedURL as CFURL, nil) else {
            throw ScreenshotFormError("无法读取所选图片。")
        }
        let uti = CGImageSourceGetType(source) as String?
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let withinDimensions = width > 0 && height > 0
            && max(width, height) <= Int(maximumNormalizedSide)
            && width * height <= maximumPixelCount
        if let uti, ["public.png", "public.jpeg"].contains(uti),
           size <= LedgerScreenshotRecognition.maximumFileBytes, withinDimensions {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(uti == "public.png" ? "png" : "jpg")
            try FileManager.default.copyItem(at: receivedURL, to: url)
            return url
        }
        guard let image = UIImage(contentsOfFile: receivedURL.path) else {
            throw ScreenshotFormError("图片格式暂不支持或文件已损坏。")
        }
        return try writeNormalizedJPEG(from: image)
    }

    static func writeNormalizedJPEG(from image: UIImage) throws -> URL {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth > 0, pixelHeight > 0 else {
            throw ScreenshotFormError("图片尺寸无效。")
        }
        let maxSide = max(pixelWidth, pixelHeight)
        let sideScale = maxSide > maximumNormalizedSide ? maximumNormalizedSide / maxSide : 1
        let targetWidth = max(1, (pixelWidth * sideScale).rounded(.down))
        let targetHeight = max(1, (pixelHeight * sideScale).rounded(.down))
        let areaScale = targetWidth * targetHeight > CGFloat(maximumPixelCount)
            ? sqrt(CGFloat(maximumPixelCount) / (targetWidth * targetHeight)) : 1
        let finalSize = CGSize(
            width: max(1, (targetWidth * areaScale).rounded(.down)),
            height: max(1, (targetHeight * areaScale).rounded(.down))
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: finalSize, format: format)
        let normalized = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: finalSize))
            image.draw(in: CGRect(origin: .zero, size: finalSize))
        }
        guard let data = normalized.jpegData(compressionQuality: jpegQuality),
              data.count <= LedgerScreenshotRecognition.maximumFileBytes else {
            throw ScreenshotFormError("图片体积超过 24 MiB 识别上限，请裁剪后重试。")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("jpg")
        try data.write(to: url, options: .atomic)
        return url
    }
}

private struct LocalScreenshot: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            Self(url: try OCRImageStaging.stagePickedImage(from: received.file))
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

enum ScreenshotOCRInitialAction: String, Identifiable {
    case photos, files, camera
    var id: Self { self }
}

struct ScreenshotOCRView: View {
    private let initialAction: ScreenshotOCRInitialAction?
    @State private var didRunInitialAction = false
    @State private var showPhotos = false

    init(initialAction: ScreenshotOCRInitialAction? = nil) {
        self.initialAction = initialAction
    }

    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var session = LedgerScreenshotSession(allowManualOnVisionFailure: true)
    @State private var pageIDs: [UUID: UUID] = [:]
    @State private var processed = Set<UUID>()
    @State private var seenHashes = Set<String>()
    @State private var temporaryPhotos: [URL] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var pages: [ScreenshotPage] = []
    @State private var work: Task<Void, Never>?
    @State private var progress: String?
    @State private var message: String?
    @State private var batch: ScreenshotBatch?
    @State private var reviewID: UUID?

    private enum Source {
        case photo(PhotosPickerItem)
        case file(URL)
        case camera(UIImage)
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
                    Button { showPhotos = true } label: {
                        Label("上传图片（相册）", systemImage: "photo.on.rectangle.angled")
                    }
                    .accessibilityIdentifier("ocr.upload.photos")
                    Button(action: openCamera) {
                        Label("拍照识别", systemImage: "camera")
                    }
                    .accessibilityIdentifier("ocr.camera")
                    Button { showFiles = true } label: {
                        Label("从文件上传图片", systemImage: "folder")
                    }
                    .accessibilityIdentifier("ocr.upload.files")
                } header: {
                    Text("识别方式")
                } footer: {
                    Text("支持上传相册/文件图片（每批最多 12 张）或直接拍照识别，全程在本机离线完成。")
                }
                .listRowBackground(theme.card)
                if let progressLabel {
                    Section { HStack { ProgressView(); Text(progressLabel); Spacer(); Button("取消") { cancel() } } }
                        .listRowBackground(theme.card)
                }
                if let message {
                    Section { Text(message).accessibilityIdentifier("ocr.message") }
                        .listRowBackground(theme.card)
                }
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
                    .listRowBackground(theme.card)
                }
                if !pages.isEmpty && progressLabel == nil {
                    Section {
                        Button("核对并入账（\(count) 笔）", action: prepare)
                            .disabled(count == 0).accessibilityIdentifier("ocr.review")
                    }
                    .listRowBackground(theme.card)
                }
            }
            .navigationTitle("截图识别").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(theme.background)
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .tint(theme.accentText)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { AutoMappingButton() }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photos, maxSelectionCount: LedgerScreenshotSession.maximumFiles,
                          selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .compatible)
            .onAppear {
                guard let initialAction, !didRunInitialAction else { return }
                didRunInitialAction = true
                switch initialAction {
                case .photos: showPhotos = true
                case .files: showFiles = true
                case .camera: openCamera()
                }
            }
            .onChange(of: photos) { _, selection in if !selection.isEmpty { start(selection.map(Source.photo)) } }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.png, .jpeg], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): start(urls.map(Source.file))
                case .failure(let error): if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraCaptureView(
                    onCapture: { image in
                        showCamera = false
                        start([.camera(image)])
                    },
                    onCancel: { showCamera = false }
                )
                .ignoresSafeArea()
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
        }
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

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            message = "当前设备或模拟器暂不支持相机，请使用「上传图片（相册）」或「从文件上传图片」，或在真机上使用拍照识别。"
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showCamera = true
        case .notDetermined:
            Task { @MainActor in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                if granted {
                    showCamera = true
                } else {
                    message = "未获得相机权限，请在系统设置中允许 ApolloCost 使用相机后重试。"
                }
            }
        case .denied, .restricted:
            message = "相机权限已关闭，请在系统设置中允许 ApolloCost 使用相机后重试。"
        @unknown default:
            message = "无法访问相机，请稍后再试。"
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
                            throw ScreenshotFormError("照片无法读取，请尝试其他图片。")
                        }
                        if Task.isCancelled {
                            try? FileManager.default.removeItem(at: file.url)
                            return
                        }
                        url = file.url
                        temporaryPhotos.append(url)
                    case .camera(let image):
                        page = ScreenshotPage(title: "拍照识别 \(i + 1)")
                        let stagedURL = try OCRImageStaging.writeNormalizedJPEG(from: image)
                        if Task.isCancelled {
                            try? FileManager.default.removeItem(at: stagedURL)
                            return
                        }
                        url = stagedURL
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
        let text = page.text
        let history = Array(store.overviewEntries.prefix(200))
        let candidates = LedgerScreenshotBillCandidate.recognizedRecords(lines)
        let hash = LedgerScreenshotBillCandidate.recognitionHash(candidates)
        if candidates.isEmpty {
            page.message = "未识别出完整账单，可手动补录一笔。"
            let identity = LedgerScreenshotRowIdentity.manual(imageHash: result.documentSHA256)
            page.drafts = [draft(candidate: nil, text: text, history: history, identity: identity)]
        } else {
            page.drafts = candidates.enumerated().map { index, candidate in
                draft(candidate: candidate, text: text, history: history, identity: .init(imageHash: result.documentSHA256, recognitionHash: hash,
                                                             index: index, count: candidates.count))
            }
        }
    }

    private func draft(candidate: LedgerScreenshotBillCandidate?, text: String, history: [LedgerEntry],
                       identity: LedgerScreenshotRowIdentity) -> ScreenshotDraft {
        let kind: EntryKind = candidate?.kind == "收入" ? .income : .expense
        let currency = candidate?.currencyCode ?? "CNY"
        let accounts = store.selectableAccounts().filter { store.screenshotAccountSupports($0, currency: currency) }
        let suggestion = LedgerAutoMapper.suggest(text: text, kind: kind, currencyCode: currency,
            rules: store.recordPreferencesSnapshot.merchantMappingRules ?? [], historyEntries: history,
            categories: store.ordinaryEntryCategories, accounts: accounts)
        return ScreenshotDraft(identity: identity, kind: kind, currency: currency, amount: candidate?.amountText ?? "",
            date: candidate.flatMap { Self.formatter.date(from: $0.dateText) } ?? Date(),
            rate: currency == "CNY" ? "" : store.cachedCurrencyRate(currency),
            accountID: suggestion.account?.id ?? accounts.first?.id,
            categoryID: suggestion.category?.id ?? store.ordinaryEntryCategories.first { $0.kind == kind && !$0.isArchived && $0.parentID == nil }?.id,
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
                        label += "\n折合 \(moneyDisplay.amount(preview.baseAmountMinor)) · 汇率 \(row.rate)"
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
            LedgerForm {
                Section {
                    StatisticsChoicePicker(title: "类型", selection: $draft.kind, choices: [EntryKind.expense, .income]) { $0.title }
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
                    Picker("分类", selection: $draft.categoryID) {
                        Text("请选择").tag(nil as UUID?)
                        let choices = controller.store.ordinaryEntryCategories.filter { !$0.isArchived && $0.kind == draft.kind }
                        ForEach(choices) { item in
                            let parent = choices.first { $0.id == item.parentID }
                            Text([parent?.name, item.name].compactMap { $0 }.joined(separator: " · ")).tag(Optional(item.id))
                        }
                    }
                    Toggle("纳入本批", isOn: $draft.included)
                }
            }
            .navigationTitle("核对截图字段").navigationBarTitleDisplayMode(.inline)
            .tint(theme.accentText)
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
                .listRowBackground(theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .tint(theme.accentText)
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

private struct CameraCaptureView: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            } else {
                onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
