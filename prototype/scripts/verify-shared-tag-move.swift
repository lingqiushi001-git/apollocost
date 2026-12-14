import Foundation
@main struct SharedTagMoveChecks {
 @MainActor static func main() throws {
  var count=0
  func check(_ ok:Bool,_ text:String){precondition(ok,text);count += 1}
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-tag-move-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  var doc=LedgerDocument.starter();doc.entries=[]
  let source=doc.books[0].id,target=LedgerBook(name:"实验标签目标",sortOrder:1)
  doc.books.append(target)
  let category=doc.categories.first{$0.kind == .expense}!, account=doc.accounts[0].id
  let tag=LedgerTag(bookID:source,name:"实验共用标签",colorHex:"#FF8800",sortOrder:7,groupName:"实验标签组")
  doc.tags.append(tag)
  var first=LedgerEntry(date:Date(),kind:.expense,amountMinor:200,accountID:account,category:category.name,note:"实验迁移标签",bookID:source,categoryID:category.id);first.tagIDs=[tag.id]
  var second=first;second.id=UUID();second.note="实验留在源账本"
  doc.entries=[first,second]
  let path=root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL:path).save(doc)
  let persistedSecond=try LedgerPersistence(fileURL:path).loadOrSeed().entries.first{$0.id==second.id}!
  let store=LedgerStore(fileURL:path);store.selectBook(source)
  let sourceBalance=store.balanceMinor(for:account)
  check(store.batchMoveRecords(entryIDs:[first.id],to:target.id) == nil,"ordinary tagged expense batch migration saves")
  let movedDoc=try LedgerPersistence(fileURL:path).loadOrSeed()
  let moved=movedDoc.entries.first{$0.id == first.id}!, shared=movedDoc.tags.first{$0.id == tag.id}!
  check(moved.id==first.id && moved.tagIDs==first.tagIDs && moved.amountMinor==200 && moved.accountID==account,"record retains same tag identity and original amount/account")
  check(shared.sharedAcrossBooks==true && shared.name==tag.name && shared.colorHex==tag.colorHex && shared.groupName==tag.groupName && shared.sortOrder==tag.sortOrder && shared.bookID==source,"one tag identity becomes shared without clone or metadata loss")
  check(movedDoc.tags.count==doc.tags.count && Set(movedDoc.tags.map(\.id)).count==movedDoc.tags.count,"no duplicate tags created")
  check(store.tags.contains{$0.id==tag.id} && store.currentTagGroups.contains("实验标签组"),"target tag picker and groups publish shared identity")
  check(movedDoc.entries.first{$0.id==second.id}==persistedSecond && store.balanceMinor(for:account,in:source)==sourceBalance && store.balanceMinor(for:account,in:target.id)==nil,"source unmoved tagged record and aggregate money unchanged")
  check(movedDoc.categories.contains{$0.bookID==target.id && $0.name==category.name},"missing target root category copied as observed")
  check(movedDoc.schemaVersion==LedgerDocument.retainedAccountPostingSchemaVersion,"shared tag upgrade explicit")
  check(try FileManager.default.contentsOfDirectory(atPath:root.path).contains{$0.contains("before-batch-book-move")},"format upgrade creates recovery backup")
  let reload=LedgerStore(fileURL:path);reload.selectBook(target.id)
  check(reload.tags.filter{$0.id==tag.id}.count==1 && reload.entries.first?.tagIDs==[tag.id],"real loader republishes one shared tag in target")
  check(reload.deleteUnusedTag(tag.id) != nil,"referenced shared tag cannot be deleted from target")
  let groupGuardBytes=try Data(contentsOf:path)
  check(reload.saveTagGroup(original:"实验标签组",name:"实验新组") != nil && (try? Data(contentsOf:path))==groupGuardBytes,"unverified shared-group rename cannot leave inconsistent book metadata")
  check(reload.deleteTagGroup("实验标签组") != nil && (try? Data(contentsOf:path))==groupGuardBytes,"unverified shared-group deletion stays byte preserving")
  let draft=reload.makeDraft(kind:.expense,editing:first.id);draft.note="实验目标编辑"
  check(reload.save(draft)==nil,"target detail editing accepts its shared tag")
  let edited=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(edited.tags.count==doc.tags.count && edited.tags.filter{$0.id==tag.id}.count==1,"publishing target edits cannot append duplicate owner tag")
  check(reload.saveTag(id:tag.id,name:"实验共用改名",groupName:"实验标签组",colorHex:"#FF8800")==nil,"target tag edit updates same shared identity")
  reload.selectBook(source)
  check(reload.tags.first{$0.id==tag.id}?.name=="实验共用改名","source sees same shared tag rename")
  check(reload.deleteUnusedTag(tag.id) != nil,"source shared reference prevents deleting target-used tag")
  reload.selectBook(target.id)
  check(reload.batchMoveRecords(entryIDs:[first.id],to:source)==nil && reload.entries.first{$0.id==first.id}?.tagIDs==[tag.id],"tagged move roundtrip preserves identity")
  let backup=LedgerBackupDocument(format:"ApolloCostBackup",schemaVersion:1,createdAt:Date(),ledger:try LedgerPersistence(fileURL:path).loadOrSeed(),filters:[LedgerFilterPreset(bookID:target.id,name:"实验共享标签筛选",tagID:tag.id)])
  check(try LedgerBackupInspector.preview(backup).warnings.isEmpty,"shared cross-book tag references validate in backup")
  var conflict=doc;conflict.tags.append(LedgerTag(bookID:target.id,name:tag.name))
  let conflictPath=root.appendingPathComponent("conflict.json");try LedgerPersistence(fileURL:conflictPath).save(conflict)
  let conflicting=LedgerStore(fileURL:conflictPath);conflicting.selectBook(source);let conflictBytes=try Data(contentsOf:conflictPath)
  check(conflicting.batchMoveRecords(entryIDs:[first.id],to:target.id) != nil && (try? Data(contentsOf:conflictPath))==conflictBytes,"same-name different-ID tag conflict never merges or writes")
  var missing=doc;missing.entries[0].tagIDs=[UUID()]
  let missingPath=root.appendingPathComponent("missing.json");try LedgerPersistence(fileURL:missingPath).save(missing)
  let missingStore=LedgerStore(fileURL:missingPath);missingStore.selectBook(source);let missingBytes=try Data(contentsOf:missingPath)
  check(missingStore.batchMoveRecords(entryIDs:[first.id],to:target.id) != nil && (try? Data(contentsOf:missingPath))==missingBytes,"unknown tag remains protected")
  var archived=doc;archived.tags[archived.tags.firstIndex{$0.id==tag.id}!].isArchived=true
  let archivedPath=root.appendingPathComponent("archived.json");try LedgerPersistence(fileURL:archivedPath).save(archived)
  let archivedStore=LedgerStore(fileURL:archivedPath);archivedStore.selectBook(source);let archiveBytes=try Data(contentsOf:archivedPath)
  check(archivedStore.batchMoveRecords(entryIDs:[first.id],to:target.id) != nil && (try? Data(contentsOf:archivedPath))==archiveBytes,"archived tag migration rejected without changes")
  var owner=doc;owner.entries=[];owner.tags[owner.tags.firstIndex{$0.id==tag.id}!].bookID=target.id;owner.tags[owner.tags.firstIndex{$0.id==tag.id}!].sharedAcrossBooks=true
  let ownerPath=root.appendingPathComponent("owner.json");try LedgerPersistence(fileURL:ownerPath).save(owner)
  let ownerStore=LedgerStore(fileURL:ownerPath);ownerStore.selectBook(source);let ownerBytes=try Data(contentsOf:ownerPath)
  check(ownerStore.deleteBook(target.id)?.contains("共用标签")==true && (try? Data(contentsOf:ownerPath))==ownerBytes,"deleting tag-owner book cannot orphan shared tag")
  reload.selectBook(source)
  for id in [first.id,second.id] {reload.pendingDeleteID=id;reload.deletePendingEntry()}
  check(reload.deleteUnusedTag(tag.id)==nil,"new shared tag cleans after all new references gone")
  let clean=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(!clean.entries.contains{$0.id==first.id||$0.id==second.id} && !clean.tags.contains{$0.id==tag.id},"tag cleanup removes only new identities")
  print("PASS: \(count) isolated shared-tag batch-move checks")
 }
}
