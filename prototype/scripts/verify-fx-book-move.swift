import Foundation
@main struct FXBookMoveChecks {
 @MainActor static func main() throws {
  var count=0
  func check(_ value:Bool,_ label:String){precondition(value,label);count += 1}
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-fx-move-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  var doc=LedgerDocument.starter();doc.entries=[];doc.accounts=Array(doc.accounts.prefix(1));doc.accounts[0].openingBalanceMinor=100000
  let source=doc.books[0].id,target=LedgerBook(name:"实验外币迁移目标",sortOrder:1);doc.books.append(target)
  let cat=doc.categories.first{$0.kind == .expense}!,a=doc.accounts[0].id,date=Date(timeIntervalSince1970:1794600000)
  let expense=LedgerEntry(date:date,kind:.expense,amountMinor:669,accountID:a,category:cat.name,note:"实验美元原币迁移",bookID:source,categoryID:cat.id,currencyCode:"USD",exchangeRate:"6.68507154",originalAmountMinor:100,createdAt:date,updatedAt:date)
  doc.entries=[expense]
  for kind in [EntryKind.expense, .income] {
  for (code,rate) in [("USD","6.68507154"),("HKD","0.85215242"),("GBP","8.85283637")] {
   var sample=doc;sample.entries[0].currencyCode=code;sample.entries[0].exchangeRate=rate;sample.entries[0].amountMinor=LedgerCurrency.convert(100,rate:rate)!
   sample.entries[0].kind = kind
   let sourceCategory = sample.categories.first { $0.bookID==source && $0.kind==kind }!
   sample.entries[0].categoryID = sourceCategory.id;sample.entries[0].category = sourceCategory.name
   let base=sample.entries[0].amountMinor,expectedCash=100000 + (kind == .income ? base : -base),file=root.appendingPathComponent(kind.rawValue+code+".json");try LedgerPersistence(fileURL:file).save(sample)
   let store=LedgerStore(fileURL:file);store.selectBook(source)
   check(store.balanceMinor(for:a)==expectedCash,"original base cash posts once: "+code)
   check(store.batchMoveRecords(entryIDs:[expense.id],to:target.id)==nil,"metadata-consistent ordinary foreign expense moves: "+code)
   let moved=try LedgerPersistence(fileURL:file).loadOrSeed();let record=moved.entries.first!
   check(record.id==expense.id && record.bookID==target.id && record.amountMinor==base && record.originalAmountMinor==100 && record.currencyCode==code && record.exchangeRate==rate,"preserve entire base/original/rate identity without fresh rate: "+code)
   check(record.accountID==a && record.date==date && record.createdAt==date && record.note==expense.note,"preserve endpoint and chronology: "+code)
   check(store.balanceMinor(for:a,in:source)==expectedCash && moved.entries.count==1 && moved.accounts.count==1,"no repeated cash or account cloning: "+code)
   let totals=LedgerSearchEngine.summary(moved.entries,document:moved)!
   check((kind == .income ? totals.income : totals.expense)==base && LedgerCurrency.displayEntryAmount(record)==LedgerCurrency.display(100,code:code),"statistics use base while row uses original: "+code)
   let loaded=LedgerStore(fileURL:file);loaded.selectBook(target.id)
   check(loaded.entries.first?.exchangeRate==rate && loaded.balanceMinor(for:a,in:source)==expectedCash,"reload keeps exact saved rate and cash: "+code)
   check(loaded.batchMoveRecords(entryIDs:[expense.id],to:source)==nil && loaded.entries.first?.categoryID==sourceCategory.id && loaded.entries.first?.originalAmountMinor==100,"roundtrip reuses original category and native cents: "+code)
   loaded.pendingDeleteID=expense.id;loaded.deletePendingEntry()
   check(loaded.entries.isEmpty && loaded.balanceMinor(for:a)==100000,"isolated cleanup restores cash: "+code)
  }
  }
  for mode in ["missing-rate","invalid-rate","mismatch","missing-original","zero-base","linked-income","transfer","refund","pending","discount","fee","unknown-currency"] {
   var invalid=doc
   switch mode {
   case "missing-rate":invalid.entries[0].exchangeRate=nil
   case "invalid-rate":invalid.entries[0].exchangeRate="0"
   case "mismatch":invalid.entries[0].amountMinor=670
   case "missing-original":invalid.entries[0].originalAmountMinor=nil
   case "zero-base":invalid.entries[0].amountMinor=0;invalid.entries[0].exchangeRate="0.00000001"
   case "linked-income":invalid.entries[0].kind = .income;invalid.entries[0].sourceExpenseID=UUID()
   case "transfer":invalid.entries[0].kind = .transfer
   case "refund":invalid.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,accountID:a,sourceExpenseID:expense.id,category:"退款",note:"实验关联退款",bookID:source))
   case "pending":invalid.entries[0].isReimbursable=true;invalid.entries[0].reimbursementStatus = .pending
   case "discount":invalid.entries[0].discountMinor=1
   case "fee":invalid.entries[0].feeMinor=1;invalid.entries[0].feeAccountID=a
   default:invalid.entries[0].currencyCode="UNKNOWN"
   }
   let file=root.appendingPathComponent(mode+".json");try LedgerPersistence(fileURL:file).save(invalid)
   let rejected=LedgerStore(fileURL:file);rejected.selectBook(source);let bytes=try Data(contentsOf:file)
   check(rejected.batchMoveRecords(entryIDs:[expense.id],to:target.id) != nil && (try? Data(contentsOf:file))==bytes,"unverified or inconsistent foreign branch writes nothing: "+mode)
  }
  print("PASS: \(count) isolated original-currency batch-move checks")
 }
}
