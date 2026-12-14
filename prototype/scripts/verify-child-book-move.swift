import Foundation
@main struct ChildBookMoveChecks {
 @MainActor static func main() throws {
  var count=0
  func check(_ ok:Bool,_ label:String){precondition(ok,label);count += 1}
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-child-move-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  var doc=LedgerDocument.starter();doc.entries=[]
  let source=doc.books[0].id,target=LedgerBook(name:"实验子类目标",sortOrder:1);doc.books.append(target)
  let parent=doc.categories.first{$0.kind == .expense && $0.parentID == nil}!
  let child=LedgerCategory(bookID:source,name:"实验三餐",kind:.expense,parentID:parent.id,symbolName:"fork.knife",colorHex:"#FF8800",sortOrder:0)
  let peer=LedgerCategory(bookID:source,name:"实验不迁移子类",kind:.expense,parentID:parent.id,sortOrder:1)
  doc.categories += [child,peer]
  let account=doc.accounts[0].id, date=ISO8601DateFormatter().date(from:"2026-11-13T20:00:00Z")!
  let first=LedgerEntry(date:date,kind:.expense,amountMinor:200,accountID:account,category:child.name,note:"实验子类一",bookID:source,categoryID:child.id,createdAt:date,updatedAt:date)
  var second=first;second.id=UUID();second.note="实验子类二"
  var sentinel=first;sentinel.id=UUID();sentinel.categoryID=peer.id;sentinel.category=peer.name;sentinel.note="实验不迁移记录"
  doc.entries=[first,second,sentinel]
  let path=root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL:path).save(doc)
  let store=LedgerStore(fileURL:path);store.selectBook(source);let starting=store.balanceMinor(for:account)
  check(store.batchMoveRecords(entryIDs:[first.id,second.id],to:target.id)==nil,"two ordinary records with valid missing child migrate")
  let moved=try LedgerPersistence(fileURL:path).loadOrSeed()
  let targetCats=moved.categories.filter{$0.bookID==target.id}
  check(targetCats.count==1 && targetCats[0].name==child.name && targetCats[0].parentID==nil,"source AM policy selected child becomes one target root")
  check(!targetCats.contains{$0.name==parent.name||$0.name==peer.name},"parent and unselected sibling never copied")
  check(targetCats[0].symbolName==child.symbolName && targetCats[0].colorHex==child.colorHex,"standalone target retains selected child icon and color")
  check(moved.entries.filter{$0.id==first.id||$0.id==second.id}.allSatisfy{$0.categoryID==targetCats[0].id && $0.bookID==target.id},"two selected bills reuse one target classification identity")
  check(moved.categories.first{$0.id==child.id}==child && moved.categories.first{$0.id==parent.id}==parent && moved.categories.first{$0.id==peer.id}==peer,"all source classification objects exact")
  check(moved.entries.first{$0.id==sentinel.id}==sentinel && store.balanceMinor(for:account,in:source)==starting && store.balanceMinor(for:account,in:target.id)==nil,"unselected source bill and account total unchanged")
  check(store.entries.allSatisfy{$0.amountMinor==200 && $0.accountID==account && $0.date==date},"nominal amounts endpoints dates unchanged")
  let reload=LedgerStore(fileURL:path);reload.selectBook(target.id)
  check(reload.categories.contains{$0.id==targetCats[0].id && $0.parentID==nil} && reload.entries.count==2,"flattened category and both records survive loader")
  check(try LedgerBackupInspector.preview(LedgerBackupDocument(format:"ApolloCostBackup",schemaVersion:1,createdAt:date,ledger:moved,filters:[])).warnings.isEmpty,"flattened migration leaves no dangling hierarchy")
  check(reload.batchMoveRecords(entryIDs:[first.id,second.id],to:source)==nil,"actual policy roundtrip returns to source")
  check(reload.entries.filter{$0.id==first.id||$0.id==second.id}.allSatisfy{$0.categoryID==child.id} && reload.categories.first{$0.id==child.id}?.parentID==parent.id,"roundtrip reuses original child identity and parent")
  check(reload.balanceMinor(for:account)==starting,"roundtrip never repeats financial effect")
  for mode in ["orphan","archived-parent","wrong-book-parent","deep-parent","archived-child"] {
   var guarded=doc
   let idx=guarded.categories.firstIndex{$0.id==child.id}!, pidx=guarded.categories.firstIndex{$0.id==parent.id}!
   switch mode {
   case "orphan":guarded.categories[idx].parentID=UUID()
   case "archived-parent":guarded.categories[pidx].isArchived=true
   case "wrong-book-parent":guarded.categories[pidx].bookID=target.id
   case "deep-parent":guarded.categories[pidx].parentID=peer.id
   default:guarded.categories[idx].isArchived=true
   }
   let file=root.appendingPathComponent(mode+".json");try LedgerPersistence(fileURL:file).save(guarded)
   let broken=LedgerStore(fileURL:file);broken.selectBook(source);let before=try Data(contentsOf:file)
   check(broken.batchMoveRecords(entryIDs:[first.id,second.id],to:target.id) != nil && (try? Data(contentsOf:file))==before,"malformed or archived hierarchy rejects entire batch: "+mode)
  }
  print("PASS: \(count) isolated child-classification batch-move checks")
 }
}
