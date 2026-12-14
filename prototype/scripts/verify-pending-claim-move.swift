import Foundation
@main struct PendingClaimMoveChecks {
 @MainActor static func main() throws {
  var checks=0
  func check(_ ok:Bool,_ label:String){precondition(ok,label);checks += 1}
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-pending-move-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  var doc=LedgerDocument.starter();doc.entries=[];doc.accounts=Array(doc.accounts.prefix(1));doc.accounts[0].openingBalanceMinor=10000
  let source=doc.books[0].id,target=LedgerBook(name:"实验待报销目标",sortOrder:1);doc.books.append(target)
  let category=doc.categories.first{$0.kind == .expense}!,a=doc.accounts[0].id,date=Date(timeIntervalSince1970:1794600000)
  let expense=LedgerEntry(date:date,kind:.expense,amountMinor:1000,accountID:a,category:category.name,note:"实验待报销迁移",bookID:source,categoryID:category.id,isReimbursable:true,reimbursementStatus:.pending,createdAt:date,updatedAt:date)
  doc.entries=[expense]
  var filter=LedgerSearchFilter();filter.query=expense.note
  let summary=LedgerSearchEngine.summary(rows:LedgerSearchEngine.resultRows(doc,using:filter,asOf:date),document:doc)!
  check(summary.expense==0 && summary.income==0 && summary.pendingReimbursement==1000,"AS pending amount appears only in pending summary")
  check(LedgerSearchEngine.resultRows(doc,using:filter,asOf:date).count==1,"pending does not fabricate a receipt or income component")
  let path=root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL:path).save(doc)
  let store=LedgerStore(fileURL:path);store.selectBook(source)
  check(store.balanceMinor(for:a)==9000,"pending expense is a real cash outflow")
  check(store.batchMoveRecords(entryIDs:[expense.id],to:target.id)==nil,"AS one unpaid pending expense can batch-move")
  let moved=try LedgerPersistence(fileURL:path).loadOrSeed();let record=moved.entries.first!
  check(record.bookID==target.id && record.id==expense.id,"same pending identity now belongs to target")
  check(record.isReimbursable && record.reimbursementStatus == .pending && record.reimbursementAmountMinor==0 && record.reimbursementBatchID==nil && record.reimbursementAllocations==nil,"pending state and lack of settlement persist")
  check(record.amountMinor==expense.amountMinor && record.accountID==a && record.note==expense.note && record.date==date && record.createdAt==date,"cash endpoint nominal amount dates and note preserved")
  check(store.balanceMinor(for:a,in:source)==9000 && store.balanceMinor(for:a,in:target.id)==nil,"migration does not pay or duplicate pending cash")
  check(moved.entries.count==1 && moved.accounts.count==1,"no hidden settlement receipt or account clone")
  check(LedgerSearchEngine.summary(moved.entries,document:moved)?.pendingReimbursement==1000 && LedgerSearchEngine.summary(moved.entries,document:moved)?.expense==0,"target pending amount retained separately from ordinary expenses")
  check(try LedgerBackupInspector.preview(LedgerBackupDocument(format:"ApolloCostBackup",schemaVersion:1,createdAt:date,ledger:moved,filters:[])).warnings.isEmpty,"pending migration has valid account/category references")
  let loaded=LedgerStore(fileURL:path);loaded.selectBook(target.id)
  check(loaded.balanceMinor(for:a,in:source)==9000 && loaded.balanceMinor(for:a,in:target.id)==nil && loaded.entries.first?.reimbursementStatus == .pending,"restart retains cash and pending state")
  check(loaded.batchMoveRecords(entryIDs:[expense.id],to:source)==nil,"pending reverse move succeeds")
  let returned=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(returned.entries.first?.categoryID==category.id && returned.entries.first?.bookID==source,"roundtrip reuses source category and retains identity")
  for mode in ["partial","completed","closed","refunded","settled-amount","batch","allocation","refund"] {
   var invalid=doc
   switch mode {
   case "partial":invalid.entries[0].reimbursementStatus = .partial
   case "completed":invalid.entries[0].reimbursementStatus = .completed
   case "closed":invalid.entries[0].reimbursementStatus = .closed
   case "refunded":invalid.entries[0].reimbursementStatus = .refunded
   case "settled-amount":invalid.entries[0].reimbursementAmountMinor=1
   case "batch":invalid.entries[0].reimbursementBatchID=UUID()
   case "allocation":invalid.entries[0].reimbursementAllocations=[expense.id.uuidString:1]
   default:invalid.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:100,accountID:a,sourceExpenseID:expense.id,category:"退款",note:"实验关联退款",bookID:source))
   }
   let file=root.appendingPathComponent(mode+".json");try LedgerPersistence(fileURL:file).save(invalid)
   let rejected=LedgerStore(fileURL:file);rejected.selectBook(source);let bytes=try Data(contentsOf:file)
   check(rejected.batchMoveRecords(entryIDs:[expense.id],to:target.id) != nil && (try? Data(contentsOf:file))==bytes,"unverified settled/linked state writes nothing: "+mode)
  }
  loaded.pendingDeleteID=expense.id;loaded.deletePendingEntry()
  check(loaded.entries.isEmpty && loaded.balanceMinor(for:a)==10000,"deleting isolated pending source restores opening cash")
  print("PASS: \(checks) isolated pending-claim batch-move checks")
 }
}
