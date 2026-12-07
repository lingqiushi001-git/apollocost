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
  let refund=store.makeDraft(kind:.refund)
  refund.sourceExpenseID=source.id;refund.accountID=account.id;refund.amountText="5.00";refund.date=source.date.addingTimeInterval(86400)
  let result=store.save(refund)
  guard result == nil else { throw NSError(domain:result!,code:1) }
  precondition(store.remainingRefundMinor(for:source.id)==734)
  let history=store.importHistory.first!
  let bytes=try Data(contentsOf:url), balance=store.balanceMinor(for:account.id)
  precondition(store.deleteImportHistory(history,deleteBills:true) != nil)
  let after=try Data(contentsOf:url)
  precondition(after==bytes && store.balanceMinor(for:account.id)==balance)
  let reopened=LedgerStore(fileURL:url,preferences:prefs)
  precondition(reopened.entries.count==2 && reopened.remainingRefundMinor(for:source.id)==734 && reopened.balanceMinor(for:account.id)==account.openingBalanceMinor-734)
  precondition(reopened.deleteImportHistory(history,deleteBills:false)==nil)
  let final=try LedgerPersistence(fileURL:url).loadOrSeed()
  precondition(final.entries.count==2 && final.entries.contains(source))
  print("PASS: WeChat source identity supports explicit existing refund workflow; remaining 7.34; linked deletion refuses atomically; reopen and history-only deletion preserve both bills")
 }
}
