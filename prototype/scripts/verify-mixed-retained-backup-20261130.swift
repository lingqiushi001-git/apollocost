import Foundation
import CryptoKit

@main struct MixedRetainedBackupVerification {
 @MainActor static func main() throws {
  let sourceFixture=URL(fileURLWithPath:CommandLine.arguments[1])
  let image=URL(fileURLWithPath:CommandLine.arguments[2])
  let root=URL(fileURLWithPath:CommandLine.arguments[3],isDirectory:true)
  let fm=FileManager.default
  guard !fm.fileExists(atPath:root.path) else { fatalError("Result directory must be new") }
  try fm.createDirectory(at:root,withIntermediateDirectories:true)
  let source=root.appendingPathComponent("source",isDirectory:true)
  try fm.createDirectory(at:source,withIntermediateDirectories:true)
  let initialBytes=try Data(contentsOf:sourceFixture)
  let ledgerURL=source.appendingPathComponent("ledger.json");try initialBytes.write(to:ledgerURL)
  let prefs=try LedgerFilePreferences(fileURL:source.appendingPathComponent("ledger.preferences.json"))
  let store=LedgerStore(fileURL:ledgerURL,preferences:prefs)
  let bookID=UUID(uuidString:"56D1C355-53E7-48DA-839C-699D1A20D062")!
  let cardID=UUID(uuidString:"8CCF9313-0279-4F7C-869F-D4330ED66A13")!
  store.selectBook(bookID)
  var checks=[String]()
  func check(_ ok:@autoclosure () -> Bool,_ name:String) {
   guard ok() else { fputs("FAIL: \(name)\n",stderr);exit(1) }
   checks.append(name);print("PASS: \(name)");fflush(stdout)
  }
  func disk(_ url:URL) throws -> LedgerDocument { try LedgerPersistence(fileURL:url).loadOrSeed() }
  let baseline=try disk(ledgerURL)
  let retained=baseline.entries.filter { $0.retainedInstallmentContext != nil }
  check(baseline.entries.count==18 && retained.count==2 && (baseline.installmentPlans ?? []).isEmpty,"fixture18 has two retained bills and no active installment")
  let ordinary=store.entries.first { $0.note=="B分类标签闭环-2.34" }!
  check(store.saveRecordTemplate(entryID:ordinary.id,name:"合成混合备份-普通支出2.34")==nil,"create nonempty template through Store")
  let preset=LedgerFilterPreset(bookID:bookID,name:"合成混合备份-B现金标签",query:"B分类标签闭环",amountQuery:"2.34",kind:.expense,accountID:ordinary.accountID,period:.all,categoryID:ordinary.categoryID,tagID:ordinary.tagIDs.first)
  check(store.saveFilter(preset)==nil,"create nonempty qualified filter through Store")
  check(store.replaceImages(for:ordinary.id,with:[.file(image)])==nil,"attach owned synthetic image through Store")
  let category=store.categories.first { $0.kind == .expense && $0.name=="数码" }!
  let now=Date(timeIntervalSince1970:1795978100)
  let draft=LedgerInstallmentPlanDraft(bookID:bookID,name:"合成混合恢复-新分期10",creditAccountID:cardID,categoryID:category.id,principalMinor:1000,termCount:2,interestMinor:0,firstPlannedAt:now,note:"与已删计划保留账单并存")
  check(store.createInstallmentPlan(draft,now:now)==nil,"create separate new plan without altering retained history")
  let document=try disk(ledgerURL)
  check(document.entries.count==18 && document.entries.filter { $0.retainedInstallmentContext != nil }==retained,"fixture construction retains prior bills exactly")
  check(store.balanceMinor(for:cardID)==(-4202) && store.estimatedCreditAvailableMinor(for:cardID)==44798,"new pending10 reserves credit only: debt42.02 available447.98")
  let linked=document.entries.first { $0.id==ordinary.id }!.attachmentPaths[0]
  let attachment=source.appendingPathComponent(linked)
  let attachmentBytes=try Data(contentsOf:attachment)
  let orphan=source.appendingPathComponent("attachments/unreferenced-marker.png")
  try Data(contentsOf:image).write(to:orphan)
  let beforeExport=try Data(contentsOf:ledgerURL)
  let templateBefore=try Data(contentsOf:source.appendingPathComponent("ledger.templates.json"))
  let filterBefore=try Data(contentsOf:source.appendingPathComponent("ledger.filters.json"))
  let backupURL=root.appendingPathComponent("mixed-nonempty-backup.json")
  check(store.exportBackup(to:backupURL)==nil,"export actual complete mixed backup")
  let decoder=JSONDecoder();decoder.dateDecodingStrategy = .iso8601
  let backup=try decoder.decode(LedgerBackupDocument.self,from:Data(contentsOf:backupURL))
  _ = try LedgerBackupInspector.preview(backupURL)
  check(backup.ledger==document,"backup preserves whole saved ledger including old retained context/new plan/recurring")
  check(backup.filters==[preset] && backup.templates?.count==1,"backup contains nonzero exact filter and template")
  check(backup.ledger.books.count==2 && backup.ledger.accounts.count==4 && backup.ledger.recurringPlans?.count==1 && backup.ledger.installmentPlans?.count==1,"backup keeps2 books/4 accounts/1 recurring/1 installment")
  let payloads=backup.supplement!.attachments
  check(payloads.count==1 && payloads[0].relativePath==linked,"backup includes referenced image only; excludes orphan")
  let decoded=payloads[0].data
  check(decoded==attachmentBytes,"backup payload bytes match stored image")
  let restored=root.appendingPathComponent("restored",isDirectory:true)
  try LedgerBackupRestore.restoreCopy(from:backupURL,to:restored)
  _ = try LedgerBackupRestore.copyLocation(at:restored)
  let restoredURL=restored.appendingPathComponent("ledger.json")
  let restoredDocument=try disk(restoredURL)
  check(restoredDocument==document,"independent restore preserves complete document exactly")
  let restoredFilters=try FilterPresetPersistence(fileURL:restored.appendingPathComponent("ledger.filters.json")).load()
  let sourceTemplates=try LedgerBackupTemplateCodec.load(from:source.appendingPathComponent("ledger.templates.json"))
  let restoredTemplates=try LedgerBackupTemplateCodec.load(from:restored.appendingPathComponent("ledger.templates.json"))
  check(restoredTemplates==sourceTemplates && restoredFilters==[preset],"restored template snapshots and filter IDs/references preserved")
  let restoredAttachmentBytes=try Data(contentsOf:restored.appendingPathComponent(linked))
  check(restoredAttachmentBytes==attachmentBytes && !fm.fileExists(atPath:restored.appendingPathComponent("attachments/unreferenced-marker.png").path),"restore recreates exact linked image without orphan")
  let afterExport=try Data(contentsOf:ledgerURL)
  check(afterExport==beforeExport,"export/preflight/restore leaves source ledger byte identical")
  let copyPrefs=try LedgerFilePreferences(fileURL:restored.appendingPathComponent("ledger.preferences.json"))
  let copy=LedgerStore(fileURL:restoredURL,preferences:copyPrefs)
  check(copy.activeBookID==bookID && copy.savedRecordTemplates.count==1 && copy.savedFilters==[preset],"restored Store loads active B and nonempty sidecars")
  check(copy.balanceMinor(for:cardID)==(-4202) && copy.estimatedCreditAvailableMinor(for:cardID)==44798,"restored balances/reservation match source")
  let newPlan=copy.currentInstallmentPlans[0]
  check(copy.postInstallmentTerms(planID:newPlan.id,capturedTermIDs:[newPlan.terms[0].id],now:now)==nil,"restored new plan can actually post its first5 principal")
  let afterPost=try disk(restoredURL)
  check(afterPost.entries.count==19 && afterPost.entries.filter { $0.retainedInstallmentContext != nil }==retained,"restored posting adds only one row and preserves both retained bills")
  let oldIDs=Set(document.entries.map(\.id));let newRows=afterPost.entries.filter { !oldIDs.contains($0.id) }
  let expectedOld=Dictionary(uniqueKeysWithValues:document.entries.map { ($0.id,$0) })
  let actualOld=Dictionary(uniqueKeysWithValues:afterPost.entries.filter { oldIDs.contains($0.id) }.map { ($0.id,$0) })
  check(actualOld==expectedOld,"restored posting preserves every old18 entry field by ID")
  check(newRows.count==1 && newRows[0].amountMinor==500 && newRows[0].installmentPlanID==newPlan.id && newRows[0].installmentComponent == .principal,"new row belongs only to new plan and amount5")
  check(copy.balanceMinor(for:cardID)==(-4702) && copy.estimatedCreditAvailableMinor(for:cardID)==44798,"actual5 replaces reserved5 without double occupancy")
  let sourceAfterCopyWrite=try Data(contentsOf:ledgerURL)
  let sourceTemplateAfter=try Data(contentsOf:source.appendingPathComponent("ledger.templates.json"))
  let sourceFilterAfter=try Data(contentsOf:source.appendingPathComponent("ledger.filters.json"))
  check(sourceAfterCopyWrite==beforeExport && sourceTemplateAfter==templateBefore && sourceFilterAfter==filterBefore,"restored posting cannot change source ledger/template/filter bytes")
  let reloaded=LedgerStore(fileURL:restoredURL,preferences:copyPrefs)
  check(reloaded.currentInstallmentPlans[0].terms[0].hasActualOwnerEntries && reloaded.balanceMinor(for:cardID)==(-4702),"reopened restored Store retains actual first term")
  let afterReload=try disk(restoredURL)
  check(afterReload==afterPost,"Store reopen adds no duplicate entries")
  let fixtureAfter=try Data(contentsOf:sourceFixture)
  check(fixtureAfter==initialBytes,"read-only retained-history fixture unchanged")
  let result:[String:Any] = ["passed":checks.count,"checks":checks,"scope":"owned Store/backup APIs only, not native UI","sourceEntries":18,"restoredAfterWriteEntries":19,"templates":1,"filters":1,"attachments":1,"orphanExcluded":true,"sourceCreditBalanceMinor":-4202,"restoredCreditBalanceMinor":-4702,"availableMinor":44798]
  try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("results.json"))
  print("PASS: \(checks.count) mixed retained-history backup assertions")
 }
}
