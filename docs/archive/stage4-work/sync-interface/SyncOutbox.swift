import Foundation

// Isolated prototype: no CloudKit and no connection to application ledgers.
struct SyncOperation: Codable, Equatable {
    let id: String
    let ledgerID: String
    let recordID: String
    let baseRevision: Int
    let amount: Int?
}
protocol SyncTransport { func send(_ operation: SyncOperation) throws }
private struct OutboxState: Codable {
    let ledgerID: String
    var pending: [SyncOperation]
}
private enum OutboxError: Error { case invalidIdentity, duplicateOperation }
final class SyncOutbox {
    private let url: URL
    private let ledgerID: String
    private var state: OutboxState
    var pending: [SyncOperation] { state.pending }

    init(url: URL, ledgerID: String) throws {
        guard !ledgerID.isEmpty else { throw OutboxError.invalidIdentity }
        self.url = url
        self.ledgerID = ledgerID
        if FileManager.default.fileExists(atPath: url.path) {
            let loaded = try JSONDecoder().decode(OutboxState.self, from: Data(contentsOf: url))
            guard loaded.ledgerID == ledgerID && loaded.pending.allSatisfy({ $0.ledgerID == ledgerID }) else {
                throw OutboxError.invalidIdentity
            }
            state = loaded
        } else {
            state = OutboxState(ledgerID: ledgerID, pending: [])
        }
    }
    private func persist(_ next: OutboxState) throws {
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        state = next
    }
    func enqueue(_ operation: SyncOperation) throws {
        guard operation.ledgerID == ledgerID, !operation.id.isEmpty, !operation.recordID.isEmpty,
              operation.baseRevision >= 0 else { throw OutboxError.invalidIdentity }
        if let existing = state.pending.first(where: { $0.id == operation.id }) {
            guard existing == operation else { throw OutboxError.duplicateOperation }
            return
        }
        var next = state
        next.pending.append(operation)
        try persist(next)
    }
    func sendNext(using transport: SyncTransport) throws {
        guard let operation = state.pending.first else { return }
        try transport.send(operation)
        var next = state
        next.pending.removeFirst()
        try persist(next)
    }
}
