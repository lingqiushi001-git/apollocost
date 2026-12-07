import Foundation
@main struct NativeBookMoveChecks {
 @MainActor static func main() throws {
  var count=0
  func check(_ value:Bool,_ label:String){precondition(value,label);count += 1}
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-native-book-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  var doc=LedgerDocument.starter();doc.entries=[]
  let source=doc.books[0].id,target=LedgerBook(name:"实验原币迁移目标",sortOrder:1);doc.books.append(target)
  let sourceCategory=doc.categories.first{$0.kind == .expense}!,targetIncome=LedgerCategory(bookID:target.id,name:"实验原币目标收入",kind:.income)
  doc.categories.append(targetIncome)
  let path=root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL:path).save(doc)
  let store=LedgerStore(fileURL:path);store.selectBook(source);let originalTotal=store.totalBalanceMinor
  check(store.createReplicaAccount(name:"实验原币迁移账户",note:"",typeID:"现金钱包",balanceText:"10",currencyCode:"USD",ownerBookID:nil,includesInAssets:true,selectableForRecords:true,valuationRate:"6.68507154")==nil,"AY new native USD10 account creates")
  let account=store.accounts.first{$0.name=="实验原币迁移账户"}!,id=account.id
  let expenseDraft=store.makeDraft(kind:.expense);store.selectRecordAccount(id,draft:expenseDraft);expenseDraft.amountText="1";expenseDraft.category=sourceCategory.name;expenseDraft.note="实验原币支出迁移"
  check(store.save(expenseDraft)==nil,"native dollar expense saves on source")
  let expense=store.entries.first{$0.note==expenseDraft.note}!
  check(store.balanceMinor(for:id)==900 && store.assetBalanceMinor(for:id)==6017,"USD9 and CNY60.17 distinct before move")
  check(store.batchMoveRecords(entryIDs:[expense.id],to:target.id)==nil,"AY native ordinary expense can move to another CNY book")
  var moved=try LedgerPersistence(fileURL:path).loadOrSeed()
  let nativeRows=moved.entries.filter{$0.accountID==id}
  check(nativeRows.count==1 && nativeRows[0].id==expense.id && nativeRows[0].bookID==target.id,"one original financial identity moved without clone")
  check(store.balanceMinor(for:id)==900 && store.assetBalanceMinor(for:id)==6017 && store.totalBalanceMinor==6017,"move retains native and converted asset balances exactly")
  check(moved.accounts.first{$0.id==id}?.sharedAcrossBooks==true && moved.accounts.first{$0.id==id}?.openingBalanceMinor==1000 && moved.accounts.first{$0.id==id}?.assetValuationRate=="6.68507154","source ALL-books availability, native opening and valuation snapshot retained")
  check(doc.accounts.allSatisfy { old in moved.accounts.first{$0.id==old.id}==old },"all original CNY accounts unchanged")
  let incomeDraft=store.makeDraft(kind:.income);store.selectRecordAccount(id,draft:incomeDraft);incomeDraft.amountText="1";incomeDraft.category=targetIncome.name;incomeDraft.note="实验原币目标收入迁移"
  check(store.save(incomeDraft)==nil,"same native shared account accepts income on target")
  let income=store.entries.first{$0.note==incomeDraft.note}!
  check(income.bookID==target.id && income.amountMinor==669 && income.originalAmountMinor==100,"target income has one native dollar and base6.69")
  check(store.balanceMinor(for:id)==1000 && store.assetBalanceMinor(for:id)==6685 && store.totalBalanceMinor==6685,"target income restores native10 and base66.85 once")
  let rows=store.accountLedgerRows(id)
  check(rows.count==2 && Set(rows.compactMap(\.change))==Set([Int64(-100),100]) && Set(rows.map(\.balance))==Set([Int64(900),1000]),"account flow amounts/running balances remain native cents across books")
  let stat=store.incomeExpenseStatistics(from:.distantPast,to:.distantFuture)
  check(stat.expense==669 && stat.income==669,"target ordinary statistics remain base cents")
  moved=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(try LedgerBackupInspector.preview(LedgerBackupDocument(format:"ApolloCostBackup",schemaVersion:1,createdAt:Date(),ledger:moved,filters:[])).warnings.isEmpty,"native shared account and foreign records have no dangling references")
  let loaded=LedgerStore(fileURL:path);loaded.selectBook(target.id)
  check(loaded.balanceMinor(for:id)==1000 && loaded.assetBalanceMinor(for:id)==6685,"restart preserves native/base values and saved rate")
  check(loaded.batchMoveRecords(entryIDs:[expense.id,income.id],to:source)==nil,"both native records reverse in one batch")
  let returned=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(returned.entries.allSatisfy{$0.bookID==source} && Set(returned.entries.map(\.id))==[expense.id,income.id],"both same identities return to source")
  check(returned.entries.first{$0.id==expense.id}?.categoryID==sourceCategory.id,"reverse expense reuses original source classification")
  check(loaded.balanceMinor(for:id)==1000 && loaded.assetBalanceMinor(for:id)==6685 && loaded.totalBalanceMinor==originalTotal+6685,"reverse ownership never posts cash again; original source assets remain visible")
  check(returned.entries.allSatisfy{$0.originalAmountMinor==100 && $0.amountMinor==669 && $0.exchangeRate=="6.68507154"},"both records keep exact original/base/rate triple")
  for mode in ["credit","loan","mismatched-account-currency","missing-valuation","CNY-record","foreign-transfer","rate-mismatch","linked-refund"] {
   var invalid=returned;let ai=invalid.accounts.firstIndex{$0.id==id}!,ei=invalid.entries.firstIndex{$0.id==expense.id}!
   switch mode {
   case "credit":invalid.accounts[ai].kind = .credit
   case "loan":invalid.accounts[ai].kind = .loan
   case "mismatched-account-currency":invalid.accounts[ai].currencyCode="HKD"
   case "missing-valuation":invalid.accounts[ai].assetValuationRate=nil
   case "CNY-record":invalid.entries[ei].currencyCode="CNY";invalid.entries[ei].originalAmountMinor=nil;invalid.entries[ei].exchangeRate=nil
   case "foreign-transfer":invalid.entries[ei].kind = .transfer;invalid.entries[ei].fromAccountID=id
   case "rate-mismatch":invalid.entries[ei].exchangeRate="7"
   default:invalid.entries.append(LedgerEntry(date:Date(),kind:.refund,amountMinor:1,accountID:id,sourceExpenseID:expense.id,category:"退款",note:"实验外币退款",bookID:source))
   }
   let file=root.appendingPathComponent(mode+".json");try LedgerPersistence(fileURL:file).save(invalid)
   let rejected=LedgerStore(fileURL:file);rejected.selectBook(source);let bytes=try Data(contentsOf:file)
   check(rejected.batchMoveRecords(entryIDs:[expense.id],to:target.id) != nil && (try? Data(contentsOf:file))==bytes,"unsupported native-account branch writes nothing: "+mode)
  }
  check(loaded.batchDeleteRecords(entryIDs:[expense.id,income.id])==nil && loaded.balanceMinor(for:id)==1000,"removing new balanced pair restores native opening exactly")
  check(loaded.deleteAccountSafely(id)==nil && loaded.totalBalanceMinor==originalTotal,"new native account cleanup restores original total")
  print("PASS: \(count) isolated native-account batch-move checks")
 }
}
