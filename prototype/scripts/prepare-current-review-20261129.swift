import Foundation
import CryptoKit

@main @MainActor struct CurrentReviewFixture {
 static func main() async throws {
  guard CommandLine.arguments.count == 2 else { fatalError("Provide fresh review output directory") }
  let fm = FileManager.default
  let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
  let preview = out.appendingPathComponent("preview", isDirectory: true)
  try fm.createDirectory(at: preview, withIntermediateDirectories: true)
  let app = preview.appendingPathComponent("ApolloCost.app")
  let ledger = LedgerPortablePreview.ledgerURL(beside: app)
  precondition(!fm.fileExists(atPath: ledger.deletingLastPathComponent().path), "Fresh fixture required; never reset a used preview")
  try LedgerPortablePreview.prepare(ledgerURL: ledger)
  let original = try Data(contentsOf: ledger)
  let doc = try LedgerPersistence(fileURL: ledger).loadOrSeed(allowSeeding: false)
  let cash = doc.accounts.first { $0.name == "虚构现金" }!
  precondition(doc.entries.isEmpty && doc.accounts.allSatisfy { $0.openingBalanceMinor == 0 })
  let header = "交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n"
  func expense(_ id: String, amount: String = "12.34") -> String {
   "2026-11-15 12:00:00,服饰,合成店,商品,支出,¥\(amount),虚构现金,支付成功,\(id)\r\n"
  }
  let first = header + expense("REVIEW-PAY-A") + expense("REVIEW-PAY-B")
  let overlap = header + expense("REVIEW-PAY-A") + expense("REVIEW-PAY-C", amount: "3.00")
  let mixed = header + "2026-11-16 12:00:00,服饰-退款,合成店,商品,收入,¥5.00,虚构现金,退款成功,REVIEW-REFUND-A\r\n" + expense("REVIEW-PAY-D", amount: "3.00")
  let files = ["01-同额不同交易.csv": first, "02-部分重叠整批拒写.csv": overlap, "03-显式退款与新支出.csv": mixed]
  let fixtureDir = out.appendingPathComponent("合成账单", isDirectory: true)
  try fm.createDirectory(at: fixtureDir, withIntermediateDirectories: true)
  for (name, text) in files { try Data(text.utf8).write(to: fixtureDir.appendingPathComponent(name)) }
  // Simulate the planned user sequence on a disposable copy only.
  let temp = fm.temporaryDirectory.appendingPathComponent("ApolloCostReviewSequence-" + UUID().uuidString)
  try fm.copyItem(at: ledger.deletingLastPathComponent(), to: temp)
  defer { try? fm.removeItem(at: temp) }
  let testLedger = temp.appendingPathComponent("ledger.json")
  let prefs = try LedgerFilePreferences(fileURL: temp.appendingPathComponent("ledger.preferences.json"))
  var store = LedgerStore(fileURL: testLedger, preferences: prefs)
  let p1 = await store.previewWechatImportForCommit(data: Data(first.utf8), fileName: "01.csv")
  precondition(p1.canCommit && p1.rows.map(\.sourceTransactionID) == ["REVIEW-PAY-A", "REVIEW-PAY-B"])
  precondition(store.commitCSVImport(p1) == nil)
  store = LedgerStore(fileURL: testLedger, preferences: prefs)
  precondition(store.entries.count == 2 && store.balanceMinor(for: cash.id) == -2468)
  print("PASS sequence01: 2 distinct payments, cash=-2468 minor after reopen")
  let before = try Data(contentsOf: testLedger)
  let p2 = await store.previewWechatImportForCommit(data: Data(overlap.utf8), fileName: "02.csv")
  precondition(!p2.canCommit && store.commitCSVImport(p2) != nil)
  let after = try Data(contentsOf: testLedger)
  precondition(before == after && store.entries.count == 2 && store.balanceMinor(for: cash.id) == -2468)
  print("PASS sequence02: overlapping batch refuses, old bytes/2 entries/-2468 unchanged")
  let source = LedgerWechatFile.candidateEntryID("REVIEW-PAY-A")!
  let noChoice = await store.previewWechatImportForCommit(data: Data(mixed.utf8), fileName: "03.csv")
  precondition(!noChoice.canCommit)
  let p3 = await store.previewWechatImportForCommit(data: Data(mixed.utf8), fileName: "03.csv", refundSources: [2: source])
  precondition(p3.canCommit && store.commitCSVImport(p3) == nil)
  store = LedgerStore(fileURL: testLedger, preferences: prefs)
  precondition(store.entries.count == 4 && store.balanceMinor(for: cash.id) == -2268 && store.remainingRefundMinor(for: source) == 734)
  print("PASS sequence03: explicit refund5+expense3, 4 entries/cash=-2268/source remaining734 after reopen")
  let preserved = try Data(contentsOf: ledger)
  precondition(preserved == original, "Actual review fixture must remain empty")
  let expected: [String: Any] = ["bookID": doc.books[0].id.uuidString, "cashAccountID": cash.id.uuidString,
    "sourceExpenseID": source.uuidString, "initialEntries": 0, "initialCashMinor": 0,
    "steps": [["file": "01-同额不同交易.csv", "entries": 2, "cashMinor": -2468],
              ["file": "02-部分重叠整批拒写.csv", "entries": 2, "cashMinor": -2468, "commitAllowed": false],
              ["file": "03-显式退款与新支出.csv", "entries": 4, "cashMinor": -2268, "remainingRefundMinor": 734]],
    "ledgerSHA256": SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined(), "fictionalOnly": true,
    "uiVerified": false]
  try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys, .prettyPrinted]).write(to: out.appendingPathComponent("expected.json"))
  print("PASS fresh review fixture preserved; no app launched")
 }
}
