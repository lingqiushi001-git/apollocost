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
  let refundText="交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-16 12:00:00,服饰-退款,合成店,商品,收入,¥5.00,\(account.name),退款成功,EXPLICIT-REFUND-1\r\n"
  let linked=await store.previewWechatImportForCommit(data:Data(refundText.utf8),fileName:"合成退款.csv",refundSources:[2:source.id])
  guard linked.canCommit else { throw NSError(domain:linked.errors.joined(separator:";"),code:1) }
  precondition(store.commitCSVImport(linked)==nil)
  let reopened=LedgerStore(fileURL:url,preferences:prefs)
  precondition(reopened.entries.count==2 && reopened.remainingRefundMinor(for:source.id)==734 && reopened.balanceMinor(for:account.id)==account.openingBalanceMinor-734)
  let baseline = try Data(contentsOf:url)
  let noSelection = await reopened.previewWechatImportForCommit(data:Data(refundText.replacingOccurrences(of:"EXPLICIT-REFUND-1",with:"UNSELECTED").utf8),fileName:"未选择.csv")
  precondition(!noSelection.canCommit)
  let excessiveText=refundText.replacingOccurrences(of:"¥5.00",with:"¥8.00").replacingOccurrences(of:"EXPLICIT-REFUND-1",with:"EXCESS")
  let excessive=await reopened.previewWechatImportForCommit(data:Data(excessiveText.utf8),fileName:"超额.csv",refundSources:[2:source.id])
  precondition(!excessive.canCommit && reopened.commitCSVImport(excessive) != nil)
  let duplicate=await reopened.previewWechatImportForCommit(data:Data(refundText.utf8),fileName:"重复.csv",refundSources:[2:source.id])
  precondition(!duplicate.canCommit && duplicate.canSubmitReview && duplicate.duplicateRowCount == 1)
  precondition(reopened.submitImport(duplicate, decision: .skipDuplicates) == "没有新记录")
  let afterRejects=try Data(contentsOf:url);precondition(afterRejects==baseline)
  let lines=refundText.components(separatedBy:"\r\n")
  let row=lines[1].replacingOccurrences(of:"¥5.00",with:"¥4.00")
  let multi=lines[0]+"\r\n"+row.replacingOccurrences(of:"EXPLICIT-REFUND-1",with:"MULTI-A")+"\r\n"+row.replacingOccurrences(of:"EXPLICIT-REFUND-1",with:"MULTI-B")+"\r\n"
  let combined=await reopened.previewWechatImportForCommit(data:Data(multi.utf8),fileName:"同批累计.csv",refundSources:[2:source.id,3:source.id])
  precondition(!combined.canCommit && reopened.commitCSVImport(combined) != nil)
  let afterCombined=try Data(contentsOf:url);precondition(afterCombined==baseline)
  let partialText=refundText.replacingOccurrences(of:"¥5.00",with:"¥2.00").replacingOccurrences(of:"EXPLICIT-REFUND-1",with:"SECOND-PARTIAL")
  let stale=await reopened.previewWechatImportForCommit(data:Data(partialText.utf8),fileName:"旧预览.csv",refundSources:[2:source.id])
  precondition(stale.canCommit)
  let edit=reopened.makeDraft(kind:.expense,editing:source.id);edit.note="合成来源更新"
  precondition(reopened.save(edit)==nil)
  let afterEdit=try Data(contentsOf:url)
  precondition(reopened.commitCSVImport(stale) != nil)
  let afterStale=try Data(contentsOf:url);precondition(afterStale==afterEdit)
  let changedSources=LedgerWechatFile.boundRefundSources([2:source.id],selectedSourceHash:"old",actualSourceHash:"new")
  let changedFile=await reopened.previewWechatImportForCommit(data:Data(partialText.utf8),fileName:"已替换文件.csv",refundSources:changedSources)
  precondition(!changedFile.canCommit)
  let fresh=LedgerStore(fileURL:url,preferences:prefs)
  let batchRefund=partialText.components(separatedBy:"\r\n")[1].replacingOccurrences(of:"SECOND-PARTIAL",with:"MIXED-REFUND")
  let newExpense=text.components(separatedBy:"\r\n")[1].replacingOccurrences(of:"SOURCE-REFUND-CROSS",with:"MIXED-EXPENSE").replacingOccurrences(of:"¥12.34",with:"¥3.00")
  let mixed=lines[0]+"\r\n"+batchRefund+"\r\n"+newExpense+"\r\n"
  let mixedPreview=await fresh.previewWechatImportForCommit(data:Data(mixed.utf8),fileName:"退款消费混合.csv",refundSources:[2:source.id])
  precondition(mixedPreview.canCommit && fresh.commitCSVImport(mixedPreview)==nil)
  let afterMixed=LedgerStore(fileURL:url,preferences:prefs)
  precondition(afterMixed.entries.count==4 && afterMixed.remainingRefundMinor(for:source.id)==534 && afterMixed.balanceMinor(for:account.id)==account.openingBalanceMinor-834)
  let conflictText=partialText.replacingOccurrences(of:"SECOND-PARTIAL",with:"CROSS-SESSION")
  let crossPreview=await afterMixed.previewWechatImportForCommit(data:Data(conflictText.utf8),fileName:"跨会话.csv",refundSources:[2:source.id])
  precondition(crossPreview.canCommit)
  let writer=LedgerStore(fileURL:url,preferences:prefs)
  let update=writer.makeDraft(kind:.expense,editing:source.id);update.note="另一会话更新来源"
  precondition(writer.save(update)==nil)
  let winning=try Data(contentsOf:url)
  precondition(afterMixed.commitCSVImport(crossPreview) != nil)
  let losing=try Data(contentsOf:url);precondition(losing==winning)
  let historyStore=LedgerStore(fileURL:url,preferences:prefs)
  let mixedID=LedgerWechatFile.candidateEntryID("MIXED-REFUND")!
  let mixedHistory=historyStore.importHistory.first { $0.entryIDs.contains(mixedID) }!
  precondition(historyStore.deleteImportHistory(mixedHistory,deleteBills:true) != nil)
  let afterDeleteAttempt=try Data(contentsOf:url);precondition(afterDeleteAttempt==winning)
  precondition(historyStore.deleteImportHistory(mixedHistory,deleteBills:false)==nil)
  let historyReload=LedgerStore(fileURL:url,preferences:prefs)
  precondition(historyReload.entries.count==4 && historyReload.remainingRefundMinor(for:source.id)==534)
  let isolated = root.appendingPathComponent("isolated.json")
  try LedgerPersistence(fileURL: isolated).save(doc)
  let refundOnly = LedgerStore(fileURL: isolated, preferences: prefs)
  let originalPreview = await refundOnly.previewWechatImportForCommit(data: Data(text.utf8), fileName: "原单.csv")
  precondition(refundOnly.commitCSVImport(originalPreview) == nil)
  let only = await refundOnly.previewWechatImportForCommit(data: Data(refundText.utf8), fileName: "仅退款.csv", refundSources: [2:source.id])
  precondition(refundOnly.commitCSVImport(only) == nil)
  let undo = refundOnly.importHistory.first { $0.id == only.batchID }!
  precondition(refundOnly.deleteImportHistory(undo, deleteBills: true) == nil)
  let checked = LedgerStore(fileURL: isolated, preferences: prefs)
  precondition(checked.entries.map(\.id) == [source.id] && checked.remainingRefundMinor(for: source.id) == 1234)
  print("PASS refund-only undo preserves the external source and restores refundable amount")
  print("PASS mixed batch external source dependency blocks linked deletion; history-only deletion retains all bills")
  print("PASS replaced-file selection invalidates; mixed refund/expense batch reopens exact; independent stale session refuses without partial writes")
  print("PASS refund selection required; excessive and repeated refund refuse; stale source snapshot refuses without writes")
  print("PASS explicit WeChat refund import links source and reopens with remaining7.34 and exact balance")
 }
}
