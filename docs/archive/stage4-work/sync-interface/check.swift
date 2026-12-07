import Foundation
@main struct Check {
 static func main() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollo-sync-interface-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appendingPathComponent("queue.json")
  let op = SyncOperation(id: "op-1", ledgerID: "fictional-ledger", recordID: "A", baseRevision: 0, amount: -1000)
  let q = try SyncOutbox(url: url, ledgerID: "fictional-ledger")
  try q.enqueue(op)
  let reopened = try SyncOutbox(url: url, ledgerID: "fictional-ledger")
  precondition(reopened.pending == [op])
  do { _ = try SyncOutbox(url: url, ledgerID: "other-ledger"); fatalError("wrong identity accepted") } catch {}
  let transport = FakeTransport()
  transport.failure = true
  do { try reopened.sendNext(using: transport); fatalError("failure ignored") } catch {}
  let retained = try SyncOutbox(url: url, ledgerID: "fictional-ledger")
  precondition(retained.pending == [op])
  transport.failure = false
  try reopened.sendNext(using: transport)
  let acknowledged = try SyncOutbox(url: url, ledgerID: "fictional-ledger")
  precondition(acknowledged.pending.isEmpty)
  print("PASS: Swift outbox restart, identity, failure retention, acknowledgment")
 }
}
final class FakeTransport: SyncTransport {
 var failure = false
 func send(_ operation: SyncOperation) throws {
  if failure { throw NSError(domain: "fictional-offline", code: 1) }
 }
}
