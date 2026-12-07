import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Combine

private enum LedgerScreenshotSelectionPanel: String, Identifiable {
    case book, account
    var id: String { rawValue }
}

@MainActor private final class LedgerScreenshotPageState: ObservableObject {
    @Published var showsPreview = false
    @Published var selectedImageID: UUID?
    @Published var selectedRow = 0
    var editors: [UUID: [Int: ReplicaScreenshotPreviewState]] = [:]
    @Published var showsTutorial = false
    @Published var selectionPanel: LedgerScreenshotSelectionPanel?
    @Published var showsAccountCreation = false
    @Published var showsImportSuccess = false
}

struct LedgerScreenshotImportPage: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @ObservedObject var store: LedgerStore
    let chooserDirectory: URL?
    let close: () -> Void
    var embedded = false

    @StateObject private var session = LedgerScreenshotSession()
    @StateObject private var state = LedgerScreenshotPageState()

    private var books: [ReplicaScreenshotImportChoice] {
        store.books.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
            .map { .init(id: $0.id, name: $0.name) }
    }

    private var accounts: [ReplicaScreenshotImportChoice] {
        store.selectableAccounts(in: session.bookID, selectedID: session.accountID)
            .map { .init(id: $0.id, name: $0.name) }
    }

    var body: some View {
        GeometryReader { geometry in
          ReplicaScreenshotImportView(
            books: books, selectedBookID: session.bookID,
            accounts: accounts, selectedAccountID: session.accountID,
            selectedImageCount: session.fileCount,
            isParsing: session.isParsing, hasPreview: session.hasPreview,
            parsedImageCount: session.items.filter { $0.status != .pending }.count, error: session.errorMessage,
            onChooseImages: chooseImage,
            onChooseBook: { state.selectionPanel = .book },
            onChooseAccount: { state.selectionPanel = .account },
            onParse: { if session.hasPreview { openPreview() } else { session.parse() } },
            onClose: { session.close(); close() },
            onShowTutorial: { state.showsTutorial = true },
            embedded: embedded
        )
        .preference(key: ReplicaSettingsHeaderTitleKey.self, value: embedded ? interface["截图导入"] : "")
        .preference(key: ReplicaSettingsPresentationKey.self, value: embedded && (state.selectionPanel != nil || state.showsPreview || state.showsAccountCreation))
        .onAppear { if session.bookID == nil { session.selectBook(store.activeBookID) } }
        .onChange(of: store.activeBookID) { session.selectBook($0) }
        .onChange(of: session.generation) { _ in
            state.showsPreview = false
            state.selectedImageID = nil
            state.selectedRow = 0
            state.editors.removeAll()
        }
        .onChange(of: session.isParsing) { parsing in
            if !parsing && session.hasPreview && !state.showsPreview { openPreview() }
        }
        // Native sheets can temporarily hide the host without leaving this page.
        // Cancel in-flight work here; only explicit navigation permanently closes it.
        .onDisappear { session.cancelParsing() }
        .sheet(item: $state.selectionPanel) { panel in
            switch panel {
            case .book:
                ReplicaBookPanel(books: store.books, title: interface["选择账本"], screenshotStyle: true, close: { state.selectionPanel = nil }) { id in
                    guard books.contains(where: { $0.id == id }) else { return interface["找不到此账本，请重新选择。"] }
                    session.selectBook(id)
                    state.selectionPanel = nil
                    return nil
                }
            case .account:
                ReplicaAccountPanel(store: store, selectedID: session.accountID,
                    screenshotStyle: true,
                    panelHeight: min(904, max(443, geometry.size.height - 80)),
                    accountsOverride: store.selectableAccounts(in: session.bookID, selectedID: session.accountID),
                    balanceOverride: { store.balanceMinor(for: $0, in: session.bookID) ?? 0 },
                    close: { state.selectionPanel = nil },
                    add: { state.showsAccountCreation = true }) { id in
                    guard id == nil || accounts.contains(where: { $0.id == id }) else { return interface["找不到此账本中的账户，请重新选择。"] }
                    session.selectAccount(id)
                    state.selectionPanel = nil
                    return nil
                }
                .sheet(isPresented: $state.showsAccountCreation) {
                    ReplicaAccountCreation(store: store, initialOwnerBookID: session.bookID,
                        close: { state.showsAccountCreation = false })
                }
            }
        }
        .sheet(isPresented: $state.showsPreview) {
            preview
        }
        .alert(interface["截图识别说明"], isPresented: $state.showsTutorial) {
            Button(interface["好"], role: .cancel) {}
        } message: {
            Text(interface.format("可选择最多 %@ 张本机 PNG 或 JPEG。逐笔核对金额、时间、账户和分类，外币还需提供已核实的汇率。", String(LedgerScreenshotSession.maximumFiles)))
        }
        .alert(interface["已导入 1 笔账单"], isPresented: $state.showsImportSuccess) {
            Button(interface["好"], role: .cancel) {}
        }
        }
    }

    private func openPreview() {
        if state.selectedImageID == nil {
            state.selectedImageID = session.items.first?.id
            state.selectedRow = 0
        }
        state.showsPreview = state.selectedImageID != nil
    }

    private func isImported(_ item: LedgerScreenshotSession.Item) -> Bool {
        if item.status == .imported { return true }
        guard let result = item.result else { return false }
        let records = LedgerScreenshotBillCandidate.recognizedRecords(result.lines.map(\.text))
        if store.hasImportedScreenshot(sourceHash: result.documentSHA256) ||
            store.screenshotRowStatus(.manual(imageHash: result.documentSHA256), bookID: session.bookID) == .confirmed {
            return true
        }
        guard !records.isEmpty else { return false }
        let digest = LedgerScreenshotBillCandidate.recognitionHash(records)
        return records.indices.allSatisfy { index in
            store.screenshotRowStatus(.init(imageHash: result.documentSHA256, recognitionHash: digest,
                index: index, count: records.count), bookID: session.bookID) == .confirmed
        }
    }

    private func statusTitle(_ item: LedgerScreenshotSession.Item) -> String {
        if isImported(item) { return interface["已导入"] }
        switch item.status {
        case .pending: return interface["正在解析"]
        case .failed: return interface["解析失败，待确认"]
        case .recognized: return interface["待确认"]
        case .imported: return interface["已导入"]
        }
    }

    private var preview: some View {
        VStack(spacing: 0) {
            if session.fileCount > 1 {
                Picker(interface["选择截图预览"], selection: Binding(get: { state.selectedImageID }, set: { id in
                    state.selectedRow = 0
                    state.selectedImageID = id
                })) {
                    ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
                        Text("\(index + 1). \(item.url.lastPathComponent) · \(statusTitle(item))")
                            .tag(Optional(item.id))
                    }
                }
                .frame(maxWidth: 540).padding(10)
                .accessibilityLabel(interface["选择截图预览"])
            }
            if let item = session.items.first(where: { $0.id == state.selectedImageID }) {
                itemPreview(item).id(item.id)
            }
        }.frame(width: 616)
    }

    private func itemPreview(_ item: LedgerScreenshotSession.Item) -> some View {
        let lines = item.result?.lines.map(\.text) ?? []
        let records = LedgerScreenshotBillCandidate.recognizedRecords(lines)
        let digest = LedgerScreenshotBillCandidate.recognitionHash(records)
        let row = records.indices.contains(state.selectedRow) ? state.selectedRow : 0
        let candidate = records.indices.contains(row) ? records[row] : nil
        let identity = item.result.flatMap { result -> LedgerScreenshotRowIdentity? in
            if candidate != nil {
                return .init(imageHash: result.documentSHA256, recognitionHash: digest, index: row, count: records.count)
            }
            return lines.isEmpty ? nil : .manual(imageHash: result.documentSHA256)
        }
        let rowStatus = identity.map { store.screenshotRowStatus($0, bookID: session.bookID) }
        let incomingBook = store.books.first { $0.id == session.bookID }
        let kind = candidate.flatMap { value in EntryKind.recordableCases.first { $0.title == value.kind } }
        let destinationIssue = reviewIssue(status: rowStatus, book: incomingBook, hasReview: identity != nil)
        let selectableAccounts = store.selectableAccounts(in: incomingBook?.id)
        let availableCategories = store.ordinaryEntryCategories.filter {
            $0.bookID == incomingBook?.id && !$0.isArchived && $0.parentID == nil
        }.sorted { $0.sortOrder < $1.sortOrder }
        let generation = session.generation
        let editor = state.editors[item.id]?[row] ?? ReplicaScreenshotPreviewState(candidate: candidate,
            usesEnglish: interface.usesEnglish,
            accountID: selectableAccounts.first {
                $0.id == session.accountID && store.screenshotAccountSupports($0, currency: candidate?.currencyCode ?? "")
            }?.id)
        if item.status != .pending { state.editors[item.id, default: [:]][row] = editor }
        return VStack(spacing: 0) {
            if records.count > 1, let hash = item.result?.documentSHA256 {
                Picker(interface["选择截图内的账单"], selection: $state.selectedRow) {
                    ForEach(Array(records.enumerated()), id: \.offset) { index, record in
                        let status = store.screenshotRowStatus(.init(imageHash: hash, recognitionHash: digest,
                            index: index, count: records.count), bookID: incomingBook?.id)
                        Text(interface.format("第%@笔 · %@ %@ · %@", String(index + 1), record.currencyCode,
                            record.amountText, status == .confirmed ? interface["已导入"] : interface["待确认"]))
                            .tag(index)
                    }
                }.frame(maxWidth: 540).padding(10)
            }
            ReplicaScreenshotImportPreviewView(
                recognizedTextLines: lines, candidate: candidate, bookName: incomingBook?.name,
                reviewIssue: destinationIssue, allowsManualEntry: candidate == nil && identity != nil,
                accountsForCurrency: { currency in
                    selectableAccounts.filter { store.screenshotAccountSupports($0, currency: currency) }
                },
                categoriesForKind: { kind in availableCategories.filter { $0.kind == kind } },
                validate: { selectedKind, currency, accountID, categoryID, amountText, dateText, rateText in
                    guard generation == session.generation, state.selectedImageID == item.id,
                          state.selectedRow == row, let bookID = incomingBook?.id, let identity,
                          candidate.map({ $0.currencyCode == currency && kind == selectedKind }) ?? editor.isManualEntry else {
                        throw LedgerScreenshotRowError(message: "导入目标已变化，请重新解析截图。")
                    }
                    return try store.prepareScreenshotRow(identity, bookID: bookID, accountID: accountID,
                        categoryID: categoryID, kind: selectedKind, currency: currency, amountText: amountText,
                        dateText: LedgerScreenshotBillCandidate.csvDate(fromPreview: dateText), rateText: rateText)
                },
                commit: { preview, confirmsSimilarBill in
                    guard generation == session.generation, state.selectedImageID == item.id,
                          state.selectedRow == row else {
                        throw LedgerScreenshotRowError(message: "导入目标已变化，请重新解析截图。")
                    }
                    try store.commitScreenshotRow(preview, confirmsSimilarBill: confirmsSimilarBill)
                    if session.fileCount == 1 && records.count <= 1 {
                        state.showsPreview = false
                        state.showsImportSuccess = true
                    }
                },
                onClose: { state.showsPreview = false },
                statusTitle: statusTitle(item), statusMessage: statusMessage(for: item, lines: lines),
                onRetry: destinationIssue == nil && !isImported(item) && candidate == nil && !session.isParsing && item.canRetry ? {
                    state.editors.removeValue(forKey: item.id)
                    session.retry(item.id)
                } : nil,
                state: editor
            )
            .id(row)
        }
    }

    private func reviewIssue(status: LedgerScreenshotRowStatus?, book: LedgerBook?, hasReview: Bool) -> String? {
        if status == .confirmed { return interface["这笔截图账单已确认。"] }
        if status == .layoutChanged { return interface["识别结果与该图已有回执不一致，请手动核对剩余账单。"] }
        if status == .otherBook { return interface["请返回已确认这张截图的账本。"] }
        guard hasReview else { return nil }
        guard let book, book.id == store.activeBookID, book.currencyCode == "CNY" else {
            return interface["请回到当前人民币账本后重新解析。"]
        }
        return nil
    }

    private func statusMessage(for item: LedgerScreenshotSession.Item, lines: [String]) -> String? {
        if isImported(item) { return interface["这张截图已确认入账。"] }
        if case .failed(let error) = item.status { return interface[error] }
        if item.status == .pending { return nil }
        if lines.isEmpty { return interface["图片中没有识别到文字。"] }
        return interface["无法确认账单字段。可检查原始识别文字。"]
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.title = interface["选择账单截图"]
        panel.prompt = interface["打开"]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg]
        panel.directoryURL = chooserDirectory
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            session.selectFiles(panel.urls)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }
}
