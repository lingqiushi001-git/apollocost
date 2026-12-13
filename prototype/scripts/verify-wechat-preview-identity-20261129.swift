import Foundation
@main @MainActor struct WechatRefundBoundary {
 static func main() async throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("WechatRefundBoundary-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer { try? FileManager.default.removeItem(at:root) }
  var doc=LedgerDocument.starter();doc.entries=[]
  let book=doc.books[0].id, account=doc.accounts[0]
  let url=root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL:url).save(doc)
  let prefs=try LedgerFilePreferences(fileURL:root.appendingPathComponent("preferences.json"))
  precondition(prefs.set(book.uuidString,forKey:LedgerLocalPreferenceSnapshot.activeBookIDKey))
  let store=LedgerStore(fileURL:url,preferences:prefs)
  let text="交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,服饰,合成店,商品,支出,¥12.34,\(account.name),支付成功,SOURCE-REFUND-CROSS\r\n"
  let preview=await store.previewWechatImportForCommit(data:Data(text.utf8),fileName:"合成.csv")
  precondition(preview.canCommit && store.commitCSVImport(preview)==nil)
  let source=store.entries.first { $0.id == LedgerWechatFile.candidateEntryID("SOURCE-REFUND-CROSS") }!
  precondition(source.importSourceKey == source.id.uuidString)
  precondition(preview.rows.first?.sourceTransactionID == "SOURCE-REFUND-CROSS", "confirmation must retain original source transaction ID")
  let second=text.components(separatedBy:"\r\n")[1].replacingOccurrences(of:"SOURCE-REFUND-CROSS",with:"DISTINCT-SAME-AMOUNT")
  let pair=text+second+"\r\n"
  let pairPreview=await store.previewWechatImport(data:Data(pair.utf8),fileName:"同额双交易.csv")
  precondition(pairPreview.rows.map(\.sourceTransactionID) == ["SOURCE-REFUND-CROSS","DISTINCT-SAME-AMOUNT"])
  let financial = await store.previewWechatImportForCommit(data: Data(pair.utf8), fileName: "同额双交易.csv")
  precondition(financial.duplicateRowCount == 1 && financial.canSubmitReview && financial.rows.last?.similarityHint != nil)
  precondition(store.commitCSVImport(financial) != nil)
  precondition(store.submitImport(financial, decision: .importAll) == nil)
  let batch = store.importHistory.first { $0.id == financial.batchID }!
  precondition(!batch.entryIDs.contains(source.id) && batch.rowMappings?.first?.isForcedReplica == true)
  precondition(store.deleteImportHistory(batch, deleteBills: true) == nil && store.entries == [source])
  print("PASS original source IDs remain distinguishable in row previews")
 }
}
