import Combine
import Foundation

/// Read-only OCR for caller-selected images. A batch reads one image at a time.
@MainActor
public final class LedgerScreenshotSession: ObservableObject {
    public static let maximumFiles = 12
    typealias Recognizer = @Sendable (URL) async throws -> LedgerScreenshotRecognition.Result

    public struct Item: Identifiable {
        public enum Status: Equatable {
            case pending
            case recognized(LedgerScreenshotRecognition.Result)
            case failed(String)
            case imported
        }

        public let id = UUID()
        public let url: URL
        public internal(set) var status: Status = .pending

        public var result: LedgerScreenshotRecognition.Result? {
            if case .recognized(let value) = status { return value }
            return nil
        }

        public var canRetry: Bool {
            switch status {
            case .failed: return true
            case .recognized(let result):
                return LedgerScreenshotBillCandidate.read(result.lines.map(\.text)) == nil
            case .pending, .imported: return false
            }
        }
    }

    @Published public private(set) var items: [Item] = []
    @Published public private(set) var bookID: UUID?
    @Published public private(set) var accountID: UUID?
    @Published public private(set) var isParsing = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var generation: UInt64 = 0

    var fileCount: Int { items.count }
    var hasPreview: Bool { !isParsing && items.contains { $0.status != .pending } }

    private let recognizer: Recognizer
    private var activeTask: Task<Void, Never>?
    private var isClosed = false

    public convenience init(allowManualOnVisionFailure: Bool = false) {
        self.init(recognizer: { try await LedgerScreenshotRecognition.recognize(fileURL: $0, allowManualOnVisionFailure: allowManualOnVisionFailure) })
    }

    init(recognizer: @escaping Recognizer) {
        self.recognizer = recognizer
    }

    public func selectFiles(_ urls: [URL]) {
        guard !isClosed else { return }
        invalidateRound()
        guard urls.count <= Self.maximumFiles else {
            items = []
            errorMessage = "每次最多选择 \(Self.maximumFiles) 张图片。"
            return
        }
        items = urls.map { Item(url: $0) }
    }

    public func selectBook(_ id: UUID?) {
        guard !isClosed, id != bookID else { return }
        invalidateRound()
        bookID = id
        accountID = nil
    }

    public func selectAccount(_ id: UUID?) {
        guard !isClosed, id != accountID else { return }
        invalidateRound()
        accountID = id
    }

    public func parse() {
        guard !isClosed, !isParsing else { return }
        if items.isEmpty {
            if errorMessage == nil { errorMessage = "请先选择 PNG 或 JPEG 图片。" }
            return
        }
        start(items.filter { $0.status == .pending })
    }

    public func retry(_ id: UUID) {
        guard !isClosed, !isParsing, let index = items.firstIndex(where: { $0.id == id && $0.canRetry }) else { return }
        items[index].status = .pending
        start([items[index]])
    }

    public func markImported(_ id: UUID) {
        guard !isClosed, let index = items.firstIndex(where: { $0.id == id && $0.result != nil }) else { return }
        items[index].status = .imported
    }

    public func cancelParsing() {
        guard isParsing else { return }
        invalidateRound()
    }

    public func close() {
        guard !isClosed else { return }
        invalidateRound()
        isClosed = true
        items = []
        bookID = nil
        accountID = nil
    }

    private func start(_ pending: [Item]) {
        guard !pending.isEmpty else { return }
        let capturedGeneration = generation
        let recognizer = self.recognizer
        isParsing = true
        errorMessage = nil
        activeTask = Task { [weak self] in
            for item in pending {
                guard !Task.isCancelled else { return }
                let status: Item.Status
                if !item.url.isFileURL || !["png", "jpg", "jpeg"].contains(item.url.pathExtension.lowercased()) {
                    status = .failed("请选择本机 PNG 或 JPEG 图片。")
                } else {
                    do { status = .recognized(try await recognizer(item.url)) }
                    catch { status = .failed(error.localizedDescription) }
                }
                guard !Task.isCancelled, let owner = self, owner.generation == capturedGeneration,
                      let index = owner.items.firstIndex(where: { $0.id == item.id }) else { return }
                owner.items[index].status = status
            }
            guard let owner = self, owner.generation == capturedGeneration else { return }
            owner.activeTask = nil
            owner.isParsing = false
        }
    }

    private func invalidateRound() {
        generation &+= 1
        activeTask?.cancel()
        activeTask = nil
        isParsing = false
        errorMessage = nil
        for index in items.indices { items[index].status = .pending }
    }
}
