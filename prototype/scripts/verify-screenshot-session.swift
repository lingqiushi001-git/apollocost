import Foundation

actor ControlledScreenshotRecognizer {
    private struct Pending {
        let url: URL
        let continuation: CheckedContinuation<LedgerScreenshotRecognition.Result, Error>
    }

    private var pending: [Int: Pending] = [:]
    private var callURLs: [URL] = []
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func recognize(_ url: URL) async throws -> LedgerScreenshotRecognition.Result {
        let index = callURLs.count
        return try await withCheckedThrowingContinuation { continuation in
            callURLs.append(url)
            pending[index] = Pending(url: url, continuation: continuation)
            resumeSatisfiedWaiters()
        }
    }

    func waitForCallCount(_ expected: Int) async {
        guard callURLs.count < expected else { return }
        await withCheckedContinuation { continuation in
            waiters.append((expected, continuation))
        }
    }

    func callCount() -> Int { callURLs.count }
    func url(for index: Int) -> URL? { callURLs.indices.contains(index) ? callURLs[index] : nil }

    func succeed(_ index: Int, with result: LedgerScreenshotRecognition.Result) {
        guard let item = pending.removeValue(forKey: index) else {
            fatalError("No pending recognizer call at index \(index)")
        }
        item.continuation.resume(returning: result)
    }

    func fail(_ index: Int, with error: Error) {
        guard let item = pending.removeValue(forKey: index) else {
            fatalError("No pending recognizer call at index \(index)")
        }
        item.continuation.resume(throwing: error)
    }

    private func resumeSatisfiedWaiters() {
        let ready = waiters.filter { callURLs.count >= $0.0 }
        waiters.removeAll { callURLs.count >= $0.0 }
        ready.forEach { $0.1.resume() }
    }
}

@main
struct ScreenshotSessionCheck {
    @MainActor private static var checks = 0

    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotSessionCheck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileA = root.appendingPathComponent("a.png")
        let fileB = root.appendingPathComponent("b.jpeg")
        let unsupported = root.appendingPathComponent("c.gif")
        let bytesA = Data("synthetic image A".utf8)
        let bytesB = Data("synthetic image B".utf8)
        try bytesA.write(to: fileA)
        try bytesB.write(to: fileB)
        try Data("synthetic gif".utf8).write(to: unsupported)

        let controlled = ControlledScreenshotRecognizer()
        let session = LedgerScreenshotSession(recognizer: { url in
            try await controlled.recognize(url)
        })
        let bookA = UUID()
        let bookB = UUID()
        let accountA = UUID()
        let accountB = UUID()

        session.parse()
        check(session.errorMessage != nil, "parse without a file gives a prompt")
        session.selectFiles(Array(repeating: fileA, count: LedgerScreenshotSession.maximumFiles + 1))
        check(session.fileCount == 0 && session.errorMessage != nil, "oversize batch rejected as a batch")

        session.selectBook(bookA)
        session.selectAccount(accountA)
        let sameBookGeneration = session.generation
        session.selectBook(bookA)
        check(session.generation == sameBookGeneration && session.accountID == accountA,
              "selecting the same book keeps the account and generation")

        session.selectFiles([fileA, fileB, unsupported])
        session.parse()
        await controlled.waitForCallCount(1)
        let firstURL = await controlled.url(for: 0)
        check(firstURL == fileA, "first image is read first")
        session.parse()
        let firstCount = await controlled.callCount()
        check(firstCount == 1, "repeated parse cannot start a duplicate task")
        let firstResult = makeResult(text: nil, marker: "empty")
        await controlled.succeed(0, with: firstResult)
        await controlled.waitForCallCount(2)
        let secondURL = await controlled.url(for: 1)
        check(secondURL == fileB, "next valid image is read after the first")
        await controlled.fail(1, with: SessionFailure.expected)
        await waitUntil { session.hasPreview && !session.isParsing }
        check(session.items[0].result == firstResult, "empty OCR remains a review item")
        check(session.items[1].status == .failed("受控识别失败"), "failure recorded for its row")
        check(session.items[2].status == .failed("请选择本机 PNG 或 JPEG 图片。"), "unsupported file recorded without reading it")

        let itemB = session.items[1].id
        session.retry(itemB)
        await controlled.waitForCallCount(3)
        let retryURL = await controlled.url(for: 2)
        check(retryURL == fileB, "retry only reads selected failed image")
        let retryResult = makeResult(text: "retry succeeded", marker: "retry")
        await controlled.succeed(2, with: retryResult)
        await waitUntil { session.items[1].result == retryResult && !session.isParsing }
        session.markImported(itemB)
        session.retry(itemB)
        let afterImportCount = await controlled.callCount()
        check(session.items[0].result == firstResult && session.items[1].status == .imported && afterImportCount == 3,
              "successful sibling stays intact and imported row cannot be retried")

        session.selectFiles([fileA])
        session.parse()
        await controlled.waitForCallCount(4)
        let capturedGeneration = session.generation
        session.selectAccount(accountB)
        check(session.generation > capturedGeneration && !session.isParsing, "account change cancels the generation")
        session.parse()
        await controlled.waitForCallCount(5)
        await controlled.succeed(3, with: makeResult(text: "stale", marker: "stale"))
        await settle()
        check(session.items[0].result == nil && session.isParsing, "late OCR does not publish or end a new generation")
        session.selectBook(bookB)
        check(session.accountID == nil && !session.isParsing, "book switch clears old account")
        await controlled.succeed(4, with: retryResult)
        await settle()
        check(!session.hasPreview, "late OCR after book switch is ignored")

        session.parse()
        await controlled.waitForCallCount(6)
        session.cancelParsing()
        await controlled.succeed(5, with: retryResult)
        await settle()
        check(!session.hasPreview && !session.isParsing, "cancel is silent and old result cannot appear")
        session.parse()
        await controlled.waitForCallCount(7)
        session.close()
        await controlled.succeed(6, with: retryResult)
        await settle()
        session.selectFiles([fileB])
        session.parse()
        check(session.items.isEmpty && session.accountID == nil && session.bookID == nil && !session.isParsing,
              "closed session stays cleared and cannot restart")

        let finalBytesA = try Data(contentsOf: fileA)
        let finalBytesB = try Data(contentsOf: fileB)
        check(finalBytesA == bytesA && finalBytesB == bytesB,
              "controller never changes selected input files")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        check(files == ["a.png", "b.jpeg", "c.gif"], "session creates no output files")

        print("PASS: \(checks) assertions across multi-image selection, isolated retry, cancellation races and read-only behavior")
    }

    @MainActor
    private static func waitUntil(
        timeoutIterations: Int = 300,
        _ predicate: @MainActor () -> Bool
    ) async {
        for _ in 0..<timeoutIterations {
            if predicate() { return }
            await Task.yield()
        }
        check(predicate(), "asynchronous state transition completes before timeout")
    }

    @MainActor
    private static func settle() async {
        for _ in 0..<12 { await Task.yield() }
    }

    @MainActor
    private static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
    }

    private static func makeResult(text: String?, marker: String) -> LedgerScreenshotRecognition.Result {
        let lines: [LedgerScreenshotRecognition.TextLine]
        if let text {
            lines = [LedgerScreenshotRecognition.TextLine(
                text: text,
                confidence: 0.9,
                bounds: .init(x: 0.1, y: 0.2, width: 0.3, height: 0.1)
            )]
        } else {
            lines = []
        }
        return LedgerScreenshotRecognition.Result(
            documentSHA256: marker,
            pixelWidth: 100,
            pixelHeight: 200,
            lines: lines
        )
    }
}

private enum SessionFailure: LocalizedError {
    case expected
    var errorDescription: String? { "受控识别失败" }
}
