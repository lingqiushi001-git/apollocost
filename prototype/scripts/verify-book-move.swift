import Combine
import Foundation
@main struct BookMoveChecks {
 @MainActor static func main() throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-book-move-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  if CommandLine.arguments.contains("--book-preference-after-commit") {
   try checkBookPreferenceAfterCommit(in: root)
   return
  }
  if CommandLine.arguments.contains("--commit-boundary") {
   try checkCommitBoundary(in: root)
   return
  }
  if CommandLine.arguments.contains("--move-write-scope") {
   try checkMoveWriteScope(in: root, probe: CommandLine.arguments.contains("--probe-before-fix"))
   return
  }
  if CommandLine.arguments.contains("--draft-write-scope") {
   try checkDraftWriteScope(in: root, probe: CommandLine.arguments.contains("--probe-before-fix"))
   return
  }
  if CommandLine.arguments.contains("--account-picker") {
   try checkCrossBookAccountPicker(in: root)
   return
  }
  var count=0
  func check(_ ok:Bool,_ label:String){precondition(ok,label);count += 1}
  var doc=LedgerDocument.starter();doc.accounts=Array(doc.accounts.prefix(2));doc.entries=[]
  let source=doc.books[0].id,target=LedgerBook(name:"实验迁移目标",sortOrder:1)
  doc.books.append(target)
  let targetCategory=LedgerCategory(bookID:target.id,name:"损益",kind:.expense)
  doc.categories.append(targetCategory)
  let clothing=doc.categories.first{$0.kind == .expense && $0.name == "服饰"}!
  let a=doc.accounts[0].id,b=doc.accounts[1].id
  doc.accounts[0].openingBalanceMinor=10000;doc.accounts[1].openingBalanceMinor=10000;doc.accounts[1].bookID=target.id
  let date=ISO8601DateFormatter().date(from:"2026-11-11T20:00:00Z")!
  let expense=LedgerEntry(date:date,kind:.expense,amountMinor:1000,accountID:a,category:clothing.name,note:"fictional move",bookID:source,categoryID:clothing.id,createdAt:date,updatedAt:date)
  let other=LedgerEntry(date:date,kind:.income,amountMinor:100,accountID:a,category:"工资",note:"unchanged",bookID:source,categoryID:doc.categories.first{$0.kind == .income}!.id,createdAt:date,updatedAt:date)
  doc.entries=[expense,other]
  let path=root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL:path).save(doc)
  let store=LedgerStore(fileURL:path);store.selectBook(source)
  let original=try Data(contentsOf:path)
  check(store.moveEntry(expense.id,to:target.id,categoryID:clothing.id) != nil && (try? Data(contentsOf:path)) == original,"wrong-book category writes nothing")
  check(store.moveEntry(expense.id,to:target.id,categoryID:targetCategory.id) == nil,"explicit target category permits ordinary move")
  check(store.activeBookID == target.id && store.entries.count == 1 && store.entries[0].id == expense.id,"move changes active book and retains one same-ID entry")
  let moved=store.entries[0]
  check(moved.accountID == a && moved.amountMinor == 1000 && moved.date == date && moved.createdAt == date && moved.note == expense.note,"move preserves amount, account, date, creation and note")
  check(moved.bookID == target.id && moved.categoryID == targetCategory.id && moved.category == "损益","move uses target classification")
  check(!store.accounts.contains { $0.id == a } && moved.retainsPosting(to: a),"only the moved entry retains the private account")
  check(store.balanceMinor(for: a, in: source) == 9100 && store.balanceMinor(for:b) == 10000,"source account balance includes the migrated posting exactly once")
  check(store.totalBalanceMinor == 10000,"target book cards do not double count owner-attributed shared assets")
  let after=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(after.schemaVersion == LedgerDocument.retainedAccountPostingSchemaVersion && after.accounts == doc.accounts && after.entries.count == 2,"only the document schema and moved entry are updated")
  check(after.entries.first{$0.id == other.id} == other,"other original record is unchanged")
  check((try FileManager.default.contentsOfDirectory(atPath:root.path)).contains{$0.contains("before-detail-book-move")},"first new-format move creates a recovery backup")
  let reloaded=LedgerStore(fileURL:path);reloaded.selectBook(target.id)
  check(reloaded.balanceMinor(for: a, in: source) == 9100 && reloaded.entries[0].id == expense.id,"new-format move survives reload")
  let backup=LedgerBackupDocument(format:"ApolloCostBackup",schemaVersion:1,createdAt:date,ledger:after,filters:[])
  check(try LedgerBackupInspector.preview(backup).warnings.isEmpty,"explicit shared link passes backup integrity inspection")
  check(reloaded.moveEntry(expense.id,to:source,categoryID:clothing.id) == nil && reloaded.activeBookID == source,"round-trip move restores book and classification")
  check(reloaded.balanceMinor(for:a) == 9100 && reloaded.entries.count == 2,"round trip keeps financial amount and row count")
  let stable=try Data(contentsOf:path)
  check(reloaded.moveEntry(expense.id,to:source,categoryID:clothing.id) == nil && (try? Data(contentsOf:path)) == stable,"same-book selection is a no-op")
  for variant in ["tag","refund","split","foreign"] {
   var guarded=doc
   if variant == "tag" {guarded.entries[0].tagIDs=[UUID()]}
   if variant == "refund" {guarded.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:10,accountID:a,sourceExpenseID:expense.id,category:"退款",note:"linked",bookID:source))}
   if variant == "split" {guarded.entries[0].splitLines=[LedgerSplitLine(accountID:a,categoryID:clothing.id,category:clothing.name,amountMinor:1000)]}
   if variant == "foreign" {guarded.entries[0].currencyCode="USD";guarded.entries[0].originalAmountMinor=100}
   let file=root.appendingPathComponent(variant+".json");try LedgerPersistence(fileURL:file).save(guarded)
   let g=LedgerStore(fileURL:file);g.selectBook(source);let before=try Data(contentsOf:file)
   check(g.moveEntry(expense.id,to:target.id,categoryID:targetCategory.id) != nil && (try? Data(contentsOf:file)) == before && g.activeBookID == source,variant+" cannot silently discard associations")
  }
  let failPath=root.appendingPathComponent("failure.json");try LedgerPersistence(fileURL:failPath).save(doc)
  let failed=LedgerStore(fileURL:failPath);failed.selectBook(source)
  try FileManager.default.removeItem(at:failPath);try FileManager.default.createDirectory(at:failPath,withIntermediateDirectories:false)
  check(failed.moveEntry(expense.id,to:target.id,categoryID:targetCategory.id) != nil && failed.activeBookID == source && failed.entries.count == 2 && failed.accounts.first{$0.id == a}?.sharedAcrossBooks == nil,"write failure leaves published state and identity unchanged")
  let oldPath=root.appendingPathComponent("old-v5.json");try LedgerPersistence(fileURL:oldPath).save(doc);let oldBytes=try Data(contentsOf:oldPath);_ = try LedgerPersistence(fileURL:oldPath).loadOrSeed()
  check((try? Data(contentsOf:oldPath)) == oldBytes && doc.schemaVersion == 5,"unaffected v5 files remain byte-for-byte unchanged")
  let draftPath=root.appendingPathComponent("draft-move.json");try LedgerPersistence(fileURL:draftPath).save(doc)
  let draftStore=LedgerStore(fileURL:draftPath);draftStore.selectBook(source)
  let edit=draftStore.makeDraft(kind:.expense,editing:expense.id);edit.targetBookID=target.id;edit.category="损益";edit.note="edited and moved";edit.amountText="-1"
  let draftBefore=try Data(contentsOf:draftPath)
  check((try? Data(contentsOf:draftPath)) == draftBefore && draftStore.activeBookID == source,"choosing draft target does not change current book or write")
  check(draftStore.save(edit) != nil && (try? Data(contentsOf:draftPath)) == draftBefore && draftStore.activeBookID == source && draftStore.accounts.first{$0.id == a}?.sharedAcrossBooks == nil && edit.targetBookID == target.id,"invalid destination draft rolls back all state and retains chosen target")
  edit.amountText="12"
  check(draftStore.save(edit) == nil && draftStore.activeBookID == target.id && draftStore.entries.count == 1,"edited amount and destination commit together")
  let saved=draftStore.entries[0]
  check(saved.id == expense.id && saved.amountMinor == 1200 && saved.note == "edited and moved" && saved.date == expense.date && saved.categoryID == targetCategory.id,"one destination save retains ID/date and applies edited fields")
  let editedDocument = try LedgerPersistence(fileURL:draftPath).loadOrSeed()
  check(draftStore.balanceMinor(for: a, in: source) == 8900 && saved.retainsPosting(to: a) && editedDocument.entries.count == 2,"edited move reverses old amount exactly once across both books")
  edit.amountText="13"
  check(draftStore.saveAndPrepareNext(edit) == nil && edit.editingEntryID == nil && edit.targetBookID == nil && edit.amountText.isEmpty && draftStore.activeBookID == target.id,"save-next after destination commit resets transient target and editing identity")
  edit.amountText="2"
  check(edit.accountID == b && draftStore.save(edit) == nil && draftStore.entries.count == 2 && draftStore.balanceMinor(for: a, in: source) == 8800 && draftStore.balanceMinor(for: b) == 9800,"next record uses the destination account without reusing the private historical account")
  let newPath=root.appendingPathComponent("new-target-draft.json");try LedgerPersistence(fileURL:newPath).save(doc)
  let newStore=LedgerStore(fileURL:newPath);newStore.selectBook(source)
  let fresh=newStore.makeDraft(kind:.expense);fresh.accountID=a;fresh.amountText="4";fresh.targetBookID=target.id;fresh.category="损益"
  let freshBytes = try Data(contentsOf: newPath)
  check(newStore.save(fresh) != nil && (try? Data(contentsOf: newPath)) == freshBytes,"a new destination record cannot submit a private source account")
  newStore.reconcileRecordDraftAccounts(fresh, in: target.id, includesHidden: false)
  check(fresh.accountID == nil && fresh.amountText == "4","changing the draft book clears the private source account and retains the amount")
  fresh.accountID = b
  check(newStore.save(fresh) == nil && newStore.entries.count == 1 && newStore.balanceMinor(for: b) == 9600 && newStore.balanceMinor(for: a, in: source) == 9100,"new destination draft writes only to its selected target account")
  check((try LedgerPersistence(fileURL:newPath).loadOrSeed()).entries.first{$0.id == expense.id} == expense,"new destination record leaves original entry untouched")
  let rollbackPath=root.appendingPathComponent("draft-failure.json");try LedgerPersistence(fileURL:rollbackPath).save(doc)
  let rollback=LedgerStore(fileURL:rollbackPath);rollback.selectBook(source);let retry=rollback.makeDraft(kind:.expense,editing:expense.id)
  retry.targetBookID=target.id;retry.category="损益";retry.amountText="14"
  try FileManager.default.removeItem(at:rollbackPath);try FileManager.default.createDirectory(at:rollbackPath,withIntermediateDirectories:false)
  check(rollback.save(retry) != nil && rollback.activeBookID == source && rollback.entries.count == 2 && rollback.entries.contains{$0.id == expense.id && $0.amountMinor == 1000} && rollback.accounts.first{$0.id == a}?.sharedAcrossBooks == nil && retry.amountText == "14" && retry.targetBookID == target.id,"failed destination write restores old book, amount and account scope while retaining retry draft")
  let badPath=root.appendingPathComponent("bad-target-draft.json");let badBytes=Data("broken fictional document".utf8);try badBytes.write(to:badPath)
  let badStore=LedgerStore(fileURL:badPath);let badDraft=EntryDraft(kind:.expense,accounts:[]);badDraft.targetBookID=target.id;badDraft.amountText="1"
  check(badStore.save(badDraft) != nil && (try? Data(contentsOf:badPath)) == badBytes,"unreadable storage cannot be overwritten through destination dispatch")
  let editBookPath=root.appendingPathComponent("stage2-book-edit.json");try LedgerPersistence(fileURL:editBookPath).save(doc)
  let editBookStore=LedgerStore(fileURL:editBookPath);editBookStore.selectBook(source)
  let oldEntries=editBookStore.entries;let oldAccounts=editBookStore.accounts
  check(editBookStore.updateBook(source,name:"新实验账本",symbolName:"lightbulb",colorHex:"#FFCC46") == nil,"book metadata edit succeeds")
  let editBookReloaded=LedgerStore(fileURL:editBookPath);editBookReloaded.selectBook(source)
  check(editBookReloaded.activeBook?.name == "新实验账本" && editBookReloaded.activeBook?.symbolName == "lightbulb" && editBookReloaded.activeBook?.colorHex == "#FFCC46","book metadata persists after reload")
  check(editBookReloaded.entries == oldEntries && editBookReloaded.accounts == oldAccounts,"book metadata leaves all financial records unchanged")
  let editedBytes=try Data(contentsOf:editBookPath)
  check(editBookReloaded.updateBook(source,name:"  ",symbolName:"x",colorHex:"#000000") != nil && (try? Data(contentsOf:editBookPath)) == editedBytes,"blank book name cannot write")
  check(editBookReloaded.updateBook(source,name:target.name,symbolName:"x",colorHex:"#000000") != nil && (try? Data(contentsOf:editBookPath)) == editedBytes,"duplicate book name cannot write")
  try FileManager.default.removeItem(at:editBookPath);try FileManager.default.createDirectory(at:editBookPath,withIntermediateDirectories:false)
  check(editBookReloaded.updateBook(source,name:"写入失败",symbolName:"x",colorHex:"#000000") != nil && editBookReloaded.activeBook?.name == "新实验账本" && editBookReloaded.entries == oldEntries,"metadata write failure does not publish unsaved state")
  var batchSeed = doc;batchSeed.schemaVersion = 6;batchSeed.accounts[1].bookID = source
  let sourceIncome = batchSeed.categories.first { $0.bookID == source && $0.kind == .income }!
  var incomeForBatch = other;incomeForBatch.category = sourceIncome.name;incomeForBatch.categoryID = sourceIncome.id
  let transferForBatch = LedgerEntry(date:date,kind:.transfer,amountMinor:300,fromAccountID:a,toAccountID:b,category:"转账",note:"fictional batch transfer",bookID:source,createdAt:date,updatedAt:date)
  let sentinel = LedgerEntry(date:date,kind:.income,amountMinor:50,accountID:a,category:sourceIncome.name,note:"untouched batch sentinel",bookID:source,categoryID:sourceIncome.id,createdAt:date,updatedAt:date)
  batchSeed.entries = [expense,incomeForBatch,transferForBatch,sentinel]
  let batchIDs: Set<UUID> = [expense.id,incomeForBatch.id,transferForBatch.id]
  let batchPath = root.appendingPathComponent("batch-move-fiction.json");try LedgerPersistence(fileURL:batchPath).save(batchSeed)
  batchSeed = try LedgerPersistence(fileURL:batchPath).loadOrSeed()
  let batch = LedgerStore(fileURL:batchPath);batch.selectBook(source);let batchBytes = try Data(contentsOf:batchPath)
  check(batch.batchMoveRecords(entryIDs:[],to:target.id) != nil && (try? Data(contentsOf:batchPath)) == batchBytes,"empty batch selection cannot write")
  check(batch.batchMoveRecords(entryIDs:[expense.id,UUID()],to:target.id) != nil && (try? Data(contentsOf:batchPath)) == batchBytes,"unknown peer rejects complete move before creating categories")
  check(batch.batchMoveRecords(entryIDs:batchIDs,to:source) == nil && (try? Data(contentsOf:batchPath)) == batchBytes,"same-book batch selection is byte preserving")
  check(batch.batchMoveRecords(entryIDs:batchIDs,to:target.id) == nil && batch.activeBookID == target.id,"ordinary mixed expense income transfer batch commits and selects target")
  let batchMoved = try LedgerPersistence(fileURL:batchPath).loadOrSeed()
  check(batchMoved.entries.filter { batchIDs.contains($0.id) }.allSatisfy { $0.bookID == target.id } && batchMoved.entries.count == 4,"move retains all identities without duplicates")
  check(batchMoved.entries.first { $0.id == sentinel.id } == sentinel && batchMoved.books == batchSeed.books && batchMoved.tags == batchSeed.tags,"unselected record books and tags remain exact")
  check(batchMoved.entries.filter { batchIDs.contains($0.id) }.allSatisfy { value in let old = batchSeed.entries.first { $0.id == value.id }!;return value.amountMinor == old.amountMinor && value.date == old.date && value.createdAt == old.createdAt && value.note == old.note && value.accountID == old.accountID && value.fromAccountID == old.fromAccountID && value.toAccountID == old.toAccountID },"batch move preserves money dates notes and every payment endpoint")
  check(batchMoved.categories.filter { $0.bookID == target.id }.count == 3 && batchMoved.categories.filter { $0.bookID == source } == batchSeed.categories.filter { $0.bookID == source },"only missing target root categories are copied")
  let copiedExpense = batchMoved.categories.first { $0.bookID == target.id && $0.kind == .expense && $0.name == clothing.name }!
  check(copiedExpense.symbolName == clothing.symbolName && copiedExpense.colorHex == clothing.colorHex && copiedExpense.parentID == nil && batchMoved.entries.first { $0.id == expense.id }?.categoryID == copiedExpense.id,"target classification retains source title glyph color and destination identity")
  check(batchMoved.accounts == batchSeed.accounts && batch.selectableAccounts().isEmpty &&
        batch.balanceMinor(for: a, in: source) == 8850 && batch.balanceMinor(for: b, in: source) == 10300,
        "migration retains postings without making either private account selectable")
  let batchReload = LedgerStore(fileURL:batchPath);batchReload.selectBook(target.id)
  check(Set(batchReload.entries.map(\.id)) == batchIDs && batchReload.balanceMinor(for: a, in: source) == 8850,"batch destination survives reload with no repeated effects")
  check(try LedgerBackupInspector.preview(LedgerBackupDocument(format:"ApolloCostBackup",schemaVersion:1,createdAt:date,ledger:batchMoved,filters:[])).warnings.isEmpty,"batch target document has no dangling identities")
  check(batchReload.batchMoveRecords(entryIDs:batchIDs,to:source) == nil && batchReload.entries.count == 4 && batchReload.balanceMinor(for:a) == 8850,"batch round trip reuses original categories and retains financial totals")
  for mode in ["tag","invalid-linked-refund","split","foreign","loan","foreign-account","foreign-book","archived-book","orphan-child","archived-category","mixed-book"] {
   var guarded = batchSeed
   switch mode {
   case "tag": guarded.entries[0].tagIDs = [UUID()]
   case "invalid-linked-refund": guarded.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:100000,accountID:a,sourceExpenseID:expense.id,category:"退款",note:"fictional linked refund",bookID:source))
   case "split": guarded.entries[0].splitLines = [LedgerSplitLine(accountID:a,categoryID:clothing.id,category:clothing.name,amountMinor:1000)]
   case "foreign": guarded.entries[0].currencyCode = "USD";guarded.entries[0].originalAmountMinor = 100
   case "loan": guarded.entries[0].relatedLoanAccountID = UUID()
   case "foreign-account": guarded.accounts[0].currencyCode = "USD";guarded.accounts[0].assetValuationRate = "6.68507154"
   case "foreign-book": guarded.books[1].currencyCode = "USD"
   case "archived-book": guarded.books[1].isArchived = true
   case "orphan-child": let i = guarded.categories.firstIndex { $0.id == clothing.id }!;guarded.categories[i].parentID = UUID()
   case "archived-category": var value = LedgerCategory(bookID:target.id,name:clothing.name,kind:.expense);value.isArchived = true;guarded.categories.append(value)
   default: guarded.entries[1].bookID = target.id
   }
   let file = root.appendingPathComponent("batch-guard-"+mode+".json");try LedgerPersistence(fileURL:file).save(guarded)
   let value = LedgerStore(fileURL:file);let loadMessage = value.storageMessage;value.selectBook(source);let bytes = try Data(contentsOf:file);let cats = value.categories
   if mode == "foreign-account" {
    check(loadMessage?.contains("外币账户包含尚未支持换算的交易") == true && value.batchMoveRecords(entryIDs:batchIDs,to:target.id) != nil && (try? Data(contentsOf:file)) == bytes,"unvalued legacy foreign-payment history is blocked at load without overwriting the file")
   } else {
    check(value.batchMoveRecords(entryIDs:batchIDs,to:target.id) != nil && (try? Data(contentsOf:file)) == bytes && value.activeBookID == source && value.categories == cats,mode+" rejects entire batch without partial migration")
   }
  }
  let reusePath = root.appendingPathComponent("batch-reuse.json");var reuseSeed = batchSeed;reuseSeed.categories[reuseSeed.categories.firstIndex { $0.id == targetCategory.id }!].name = clothing.name;try LedgerPersistence(fileURL:reusePath).save(reuseSeed)
  let reuseStore = LedgerStore(fileURL:reusePath);reuseStore.selectBook(source)
  check(reuseStore.batchMoveRecords(entryIDs:batchIDs,to:target.id) == nil && reuseStore.entries.first { $0.id == expense.id }?.categoryID == targetCategory.id && reuseStore.categories.count == 2,"same-name destination root is reused, only missing income root is added")
  let batchFailPath = root.appendingPathComponent("batch-failure.json");try LedgerPersistence(fileURL:batchFailPath).save(batchSeed)
  let batchFail = LedgerStore(fileURL:batchFailPath);batchFail.selectBook(source);let failEntries = batchFail.entries,failAccounts = batchFail.accounts,failCategories = batchFail.categories
  try FileManager.default.removeItem(at:batchFailPath);try FileManager.default.createDirectory(at:batchFailPath,withIntermediateDirectories:false)
  check(batchFail.batchMoveRecords(entryIDs:batchIDs,to:target.id) != nil && batchFail.activeBookID == source && batchFail.entries == failEntries && batchFail.accounts == failAccounts && batchFail.categories == failCategories,"failed batch persistence publishes no target selection category creation or shared flags")
  // AY/CL: one versus two source roots yield third versus fourth target position.
  for sourceCount in [1, 2] {
   let sourceBook = LedgerBook(name:"实验顺序来源"), destination = LedgerBook(name:"实验顺序目标")
   let names = ["工资","奖金","加班","福利","公积金","红包","兼职","副业","退税","投资","意外收入","其他"]
   let destinationRoots = names.enumerated().map { LedgerCategory(bookID:destination.id,name:$0.element,kind:.income,sortOrder:$0.offset) }
   let roots = (0..<sourceCount).map { LedgerCategory(bookID:sourceBook.id,name:"实验来源\($0)",kind:.income,sortOrder:$0) }
   let cash = LedgerAccount(name:"实验顺序金库",openingBalanceMinor:0,bookID:sourceBook.id)
   let row = LedgerEntry(date:date,kind:.income,amountMinor:100,accountID:cash.id,category:roots.last!.name,note:"实验顺序独立样本",bookID:sourceBook.id,categoryID:roots.last!.id,createdAt:date,updatedAt:date)
   let fixture = LedgerDocument(books:[sourceBook,destination],accounts:[cash],categories:roots+destinationRoots,tags:[],entries:[row])
   let orderPath = root.appendingPathComponent("source-context-order-\(sourceCount).json")
   try LedgerPersistence(fileURL:orderPath).save(fixture)
   let orderBaseline = try LedgerPersistence(fileURL:orderPath).loadOrSeed()
   let orderStore = LedgerStore(fileURL:orderPath);orderStore.selectBook(sourceBook.id)
   check(orderStore.batchMoveRecords(entryIDs:[row.id],to:destination.id) == nil,"source-context copy commits")
   let result = try LedgerPersistence(fileURL:orderPath).loadOrSeed()
   let copied = result.categories.first { $0.bookID == destination.id && $0.name == roots.last!.name }!
   var expected = names;expected.insert(roots.last!.name,at:sourceCount+1)
   check(orderStore.categories.filter { $0.kind == .income }.sorted { $0.sortOrder < $1.sortOrder }.map(\.name) == expected,"AY/CL complete target order matches recorded source")
   check(copied.sortOrder == sourceCount && copied.parentID == nil,"copy stores source-context index and root identity")
   check(Dictionary(uniqueKeysWithValues:result.categories.filter { $0.id != copied.id }.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues:orderBaseline.categories.map { ($0.id,$0) }),"copy leaves all prior category metadata and order slots exact")
   check(result.entries.count == 1 && result.entries[0].id == row.id && result.entries[0].amountMinor == row.amountMinor && result.entries[0].accountID == cash.id && result.entries[0].date == row.date && result.entries[0].note == row.note && result.entries[0].categoryID == copied.id,"copy preserves financial fields with only destination classification changed")
   let orderReload = LedgerStore(fileURL:orderPath);orderReload.selectBook(destination.id)
   check(orderReload.categories.filter { $0.kind == .income }.sorted { $0.sortOrder < $1.sortOrder }.map(\.name) == expected && orderReload.balanceMinor(for: cash.id, in: sourceBook.id) == 100,"complete order and cash survive reload")
   check(orderReload.batchMoveRecords(entryIDs:[row.id],to:sourceBook.id) == nil && orderReload.entries[0].categoryID == roots.last!.id,"reverse reuses original source category")
   check(orderReload.batchMoveRecords(entryIDs:[row.id],to:destination.id) == nil && orderReload.entries[0].categoryID == copied.id && orderReload.categories.count == 13,"repeat migration reuses copied identity without another root")
  }
  // CV: a single child of the last of two dense income roots is copied as a
  // root at the source insertion slot. DE extends sibling/archive/multi contexts.
  for variant in ["CV", "sparse", "extra-child", "archived-root", "multiple-selected"] {
   let sourceBook = LedgerBook(name:"实验子级来源"), destination = LedgerBook(name:"实验子级目标")
   let names = ["工资","奖金","加班","福利","公积金","红包","兼职","副业","退税","投资","意外收入","其他"]
   let destinationRoots = names.enumerated().map { LedgerCategory(bookID:destination.id,name:$0.element,kind:.income,sortOrder:$0.offset) }
   var first = LedgerCategory(bookID:sourceBook.id,name:"实验结汇",kind:.income,sortOrder:0)
   let parent = LedgerCategory(bookID:sourceBook.id,name:"实验CV父类",kind:.income,sortOrder:variant == "sparse" ? 3 : 1)
   let child = LedgerCategory(bookID:sourceBook.id,name:"实验CV子类",kind:.income,parentID:parent.id,sortOrder:0)
   if variant == "archived-root" { first.isArchived = true }
   var categories = [first,parent,child] + destinationRoots
   if variant == "extra-child" { categories.append(LedgerCategory(bookID:sourceBook.id,name:"实验另一子类",kind:.income,parentID:parent.id,sortOrder:1)) }
   let cash = LedgerAccount(name:"实验子级金库",openingBalanceMinor:0,bookID:sourceBook.id)
   let row = LedgerEntry(date:date,kind:.income,amountMinor:100,accountID:cash.id,category:child.name,note:"实验子级顺序独立样本",bookID:sourceBook.id,categoryID:child.id,createdAt:date,updatedAt:date)
   let sentinel = LedgerEntry(date:date,kind:.income,amountMinor:50,accountID:cash.id,category:child.name,note:"实验子级原有样本",bookID:sourceBook.id,categoryID:child.id,createdAt:date,updatedAt:date)
   let fixture = LedgerDocument(books:[sourceBook,destination],accounts:[cash],categories:categories,tags:[],entries:[row,sentinel])
   let file = root.appendingPathComponent("child-context-order-\(variant).json")
   try LedgerPersistence(fileURL:file).save(fixture)
   let baseline = try LedgerPersistence(fileURL:file).loadOrSeed()
   let orderStore = LedgerStore(fileURL:file);orderStore.selectBook(sourceBook.id)
   let selected: Set<UUID> = variant == "multiple-selected" ? [row.id,sentinel.id] : [row.id]
   check(orderStore.batchMoveRecords(entryIDs:selected,to:destination.id) == nil,"child context \(variant) commits")
   let result = try LedgerPersistence(fileURL:file).loadOrSeed()
   let copied = result.categories.first { $0.bookID == destination.id && $0.name == child.name }!
   var expected = names;expected.insert(child.name,at:variant == "sparse" ? names.count : 3)
   check(orderStore.categories.filter { $0.kind == .income }.sorted { $0.sortOrder < $1.sortOrder }.map(\.name) == expected,"child context \(variant) whole target order and bounded fallback")
   if variant != "CV" { continue }
   check(copied.parentID == nil && copied.sortOrder == 2 && !result.categories.contains { $0.bookID == destination.id && $0.name == parent.name },"CV copies child alone as root at source insertion slot")
   check(Dictionary(uniqueKeysWithValues:result.categories.filter { $0.id != copied.id }.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues:baseline.categories.map { ($0.id,$0) }),"CV preserves all original category identities and fields")
   var expectedRow = row;expectedRow.bookID=destination.id;expectedRow.categoryID=copied.id;expectedRow.updatedAt=result.entries.first { $0.id == row.id }!.updatedAt;expectedRow.retainAccountPostings([cash.id])
   check(result.entries.first { $0.id == row.id } == expectedRow && result.entries.first { $0.id == sentinel.id } == sentinel && orderStore.balanceMinor(for: cash.id, in: sourceBook.id) == 150,"CV financial fields and unselected sentinel exact")
   let reloaded = LedgerStore(fileURL:file);reloaded.selectBook(destination.id)
   check(reloaded.categories.sorted { $0.sortOrder < $1.sortOrder }.map(\.name) == expected && reloaded.balanceMinor(for: cash.id, in: sourceBook.id) == 150,"CV full order and balance survive reload")
   check(reloaded.batchMoveRecords(entryIDs:[row.id],to:sourceBook.id) == nil && reloaded.entries.first { $0.id == row.id }?.categoryID == child.id,"CV reverse reuses original child under original parent")
   check(reloaded.batchMoveRecords(entryIDs:[row.id],to:destination.id) == nil && reloaded.entries.first { $0.id == row.id }?.categoryID == copied.id && reloaded.categories.count == 13,"CV repeated move reuses copied root")
  }
  // DC: three roots with two children BEFORE the last root still use root count3.
  // Counting five displayed rows would incorrectly place the copy seventh.
  for variant in ["DC", "archived-child", "sparse-child", "multiple-selected"] {
   let sourceBook = LedgerBook(name:"实验层级来源"), destination = LedgerBook(name:"实验层级目标")
   let names = ["工资","奖金","加班","福利","公积金","红包","兼职","副业","退税","投资","意外收入","其他"]
   let targetRoots = names.enumerated().map { LedgerCategory(bookID:destination.id,name:$0.element,kind:.income,sortOrder:$0.offset) }
   let first = LedgerCategory(bookID:sourceBook.id,name:"实验结汇",kind:.income,sortOrder:0)
   let parent = LedgerCategory(bookID:sourceBook.id,name:"实验DC甲类",kind:.income,sortOrder:1)
   let selectedRoot = LedgerCategory(bookID:sourceBook.id,name:"实验DC乙类",kind:.income,sortOrder:2)
   var child1 = LedgerCategory(bookID:sourceBook.id,name:"实验DC一",kind:.income,parentID:parent.id,sortOrder:0)
   let child2 = LedgerCategory(bookID:sourceBook.id,name:"实验DC二",kind:.income,parentID:parent.id,sortOrder:variant == "sparse-child" ? 4 : 1)
   if variant == "archived-child" { child1.isArchived = true }
   let cash = LedgerAccount(name:"实验层级金库",openingBalanceMinor:0,bookID:sourceBook.id)
   let row = LedgerEntry(date:date,kind:.income,amountMinor:100,accountID:cash.id,category:selectedRoot.name,note:"实验层级DC",bookID:sourceBook.id,categoryID:selectedRoot.id,createdAt:date,updatedAt:date)
   let sentinel = LedgerEntry(date:date,kind:.income,amountMinor:50,accountID:cash.id,category:selectedRoot.name,note:"实验层级保留",bookID:sourceBook.id,categoryID:selectedRoot.id,createdAt:date,updatedAt:date)
   let fixture = LedgerDocument(books:[sourceBook,destination],accounts:[cash],categories:[first,parent,child1,child2,selectedRoot]+targetRoots,tags:[],entries:[row,sentinel])
   let file = root.appendingPathComponent("hierarchy-root-count-\(variant).json");try LedgerPersistence(fileURL:file).save(fixture)
   let baseline = try LedgerPersistence(fileURL:file).loadOrSeed()
   let store = LedgerStore(fileURL:file);store.selectBook(sourceBook.id)
   let ids:Set<UUID> = variant == "multiple-selected" ? [row.id,sentinel.id] : [row.id]
   check(store.batchMoveRecords(entryIDs:ids,to:destination.id) == nil,"hierarchy \(variant) copy commits")
   var expected = names;expected.insert(selectedRoot.name,at:variant == "sparse-child" ? names.count : 4)
   check(store.categories.sorted { $0.sortOrder < $1.sortOrder }.map(\.name) == expected,"hierarchy \(variant) retains root context; sparse child slots fall back")
   if variant != "DC" { continue }
   let result = try LedgerPersistence(fileURL:file).loadOrSeed()
   let copied = result.categories.first { $0.bookID == destination.id && $0.name == selectedRoot.name }!
   check(copied.sortOrder == 3 && copied.parentID == nil && store.categories.count == 13,"DC stores source root count3, visible fifth; no siblings/parent/children copied")
   check(Dictionary(uniqueKeysWithValues:result.categories.filter { $0.id != copied.id }.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues:baseline.categories.map { ($0.id,$0) }),"DC every original category identity, parent and sibling index exact")
   var expectedRow=row;expectedRow.bookID=destination.id;expectedRow.categoryID=copied.id;expectedRow.updatedAt=result.entries.first { $0.id == row.id }!.updatedAt;expectedRow.retainAccountPostings([cash.id])
   check(result.entries.first { $0.id == row.id } == expectedRow && result.entries.first { $0.id == sentinel.id } == sentinel && store.balanceMinor(for: cash.id, in: sourceBook.id) == 150,"DC amount/accounts/notes/date and untouched sentinel exact")
   let reload=LedgerStore(fileURL:file);reload.selectBook(destination.id)
   check(reload.categories.sorted { $0.sortOrder < $1.sortOrder }.map(\.name) == expected && reload.balanceMinor(for: cash.id, in: sourceBook.id) == 150,"DC full order and money survive reload")
   check(reload.batchMoveRecords(entryIDs:[row.id],to:sourceBook.id) == nil && reload.entries.first { $0.id == row.id }?.categoryID == selectedRoot.id,"DC reverse reuses original root with original hierarchy intact")
   check(reload.batchMoveRecords(entryIDs:[row.id],to:destination.id) == nil && reload.entries.first { $0.id == row.id }?.categoryID == copied.id && reload.categories.count == 13,"DC repeated copy reuses target identity")
  }
  // DE: two distinct missing categories, including a selected child and an archived middle root.
  do {
   let source=LedgerBook(name:"实验组合来源"), target=LedgerBook(name:"实验组合目标")
   let names=["工资","奖金","加班","福利","公积金","红包","兼职","副业","退税","投资","意外收入","其他"]
   let roots=names.enumerated().map { LedgerCategory(bookID:target.id,name:$0.element,kind:.income,sortOrder:$0.offset) }
   let first=LedgerCategory(bookID:source.id,name:"实验结汇",kind:.income,sortOrder:0)
   let parent=LedgerCategory(bookID:source.id,name:"实验DE甲",kind:.income,sortOrder:1)
   let child=LedgerCategory(bookID:source.id,name:"实验DE一",kind:.income,parentID:parent.id,sortOrder:0)
   let sibling=LedgerCategory(bookID:source.id,name:"实验DE二",kind:.income,parentID:parent.id,sortOrder:1)
   let last=LedgerCategory(bookID:source.id,name:"实验DE乙",kind:.income,sortOrder:2)
   let cash=LedgerAccount(name:"实验组合金库",openingBalanceMinor:0,bookID:source.id)
   let older=LedgerEntry(date:date,kind:.income,amountMinor:100,accountID:cash.id,category:child.name,note:"实验DE子级",bookID:source.id,categoryID:child.id,createdAt:date,updatedAt:date)
   let later=date.addingTimeInterval(60)
   let newer=LedgerEntry(date:later,kind:.income,amountMinor:200,accountID:cash.id,category:last.name,note:"实验DE根级",bookID:source.id,categoryID:last.id,createdAt:later,updatedAt:later)
   let fixture=LedgerDocument(books:[source,target],accounts:[cash],categories:[first,parent,child,sibling,last]+roots,tags:[],entries:[older,newer])
   let path=root.appendingPathComponent("DE-bundle.json");try LedgerPersistence(fileURL:path).save(fixture)
   let store=LedgerStore(fileURL:path);store.selectBook(source.id)
   func order(_ s:LedgerStore)->[String] { s.categories.filter { $0.kind == .income && $0.parentID == nil && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }.map(\.name) }
   var one=names;one.insert(child.name,at:4)
   var both=one;both.insert(last.name,at:5)
   check(store.batchMoveRecords(entryIDs:[older.id],to:target.id) == nil && order(store) == one,"DE selected child with two siblings is copied fifth")
   let initial=try LedgerPersistence(fileURL:path).loadOrSeed()
   let copy=initial.categories.first { $0.bookID == target.id && $0.name == child.name }!
   check(copy.sortOrder == 3 && copy.parentID == nil && initial.categories.count == fixture.categories.count+1,"DE copies only child as root; parent and sibling not copied")
   check(store.batchMoveRecords(entryIDs:[older.id],to:source.id) == nil && store.entries.first { $0.id == older.id }?.categoryID == child.id,"DE reverse reuses original child")
   store.setCategoryArchived(parent.id,archived:true)
   check(Set(store.categories.filter(\.isArchived).map(\.id)) == Set([parent.id,child.id,sibling.id]),"DE archive affects exactly parent and its two children")
   check(store.batchMoveRecords(entryIDs:[newer.id],to:target.id) == nil && order(store) == both,"DE archived middle root stays in insertion context; later copy sixth")
   let result=try LedgerPersistence(fileURL:path).loadOrSeed()
   check(result.categories.first { $0.bookID == target.id && $0.name == last.name }?.sortOrder == 3 && store.balanceMinor(for: cash.id, in: source.id) == 300,"DE both copies share source slot3; cash unchanged")
   let reload=LedgerStore(fileURL:path);reload.selectBook(target.id)
   check(order(reload) == both && reload.balanceMinor(for: cash.id, in: source.id) == 300,"DE archived-context order and balance survive reload")
   check(reload.batchMoveRecords(entryIDs:[newer.id],to:source.id) == nil && reload.entries.first { $0.id == newer.id }?.categoryID == last.id,"DE root reverse reuses original root")
   reload.setCategoryArchived(parent.id,archived:false)
   check(reload.categories.allSatisfy { !$0.isArchived } && reload.categories.first { $0.id == child.id } == child && reload.categories.first { $0.id == sibling.id } == sibling,"DE unarchive restores exact hierarchy metadata")
   // Fresh destination: older child is stored first, newer root is displayed first.
   let multiPath=root.appendingPathComponent("DE-multiple.json");try LedgerPersistence(fileURL:multiPath).save(fixture)
   let multi=LedgerStore(fileURL:multiPath);multi.selectBook(source.id)
   check(multi.batchMoveRecords(entryIDs:[newer.id,older.id],to:target.id) == nil && order(multi) == both,"DE multiple copies follow stored record sequence, not newest-first search or Set order")
   let moved=try LedgerPersistence(fileURL:multiPath).loadOrSeed()
   let copies=moved.categories.filter { $0.bookID == target.id && !Set(roots.map(\.id)).contains($0.id) }
   check(copies.map(\.name) == [child.name,last.name] && copies.allSatisfy { $0.sortOrder == 3 && $0.parentID == nil },"DE exactly two copied roots at shared slot3")
   check(moved.categories.filter { $0.bookID == source.id } == fixture.categories.filter { $0.bookID == source.id },"DE every source category field preserved")
   for original in fixture.entries {
    let row=moved.entries.first { $0.id == original.id }!;var expected=original
    expected.bookID=target.id;expected.categoryID=copies.first { $0.name == original.category }!.id;expected.updatedAt=row.updatedAt;expected.retainAccountPostings([cash.id])
    check(row == expected,"DE all financial/date/note fields retained for \(original.note)")
   }
   let final=LedgerStore(fileURL:multiPath);final.selectBook(target.id)
   check(order(final) == both && final.balanceMinor(for: cash.id, in: source.id) == 300,"DE simultaneous full order and cash survive reload")
   check(final.batchMoveRecords(entryIDs:[older.id,newer.id],to:source.id) == nil && final.entries.map(\.categoryID) == [child.id,last.id],"DE simultaneous reverse restores both original category identities")
   var invalid=fixture;invalid.categories[2].parentID=UUID();invalid.entries=[newer,older]
   let badPath=root.appendingPathComponent("DE-atomic.json");try LedgerPersistence(fileURL:badPath).save(invalid)
   let bytes=try Data(contentsOf:badPath);let bad=LedgerStore(fileURL:badPath);bad.selectBook(source.id)
   check(bad.batchMoveRecords(entryIDs:[older.id,newer.id],to:target.id) != nil && (try? Data(contentsOf:badPath)) == bytes && bad.activeBookID == source.id,"DE later invalid child leaves no partial category copy, financial change or book switch")
  }
  // DI: direct detail book editing keeps one globally shared tag, with explicit target category.
  do {
   let src=LedgerBook(name:"实验单笔来源"),dst=LedgerBook(name:"实验单笔目标")
   let srcCat=LedgerCategory(bookID:src.id,name:"购汇",kind:.expense),dstCat=LedgerCategory(bookID:dst.id,name:"餐饮",kind:.expense)
   let children=["USD","HKD","RMB","GBP"].enumerated().map { LedgerCategory(bookID:src.id,name:$0.element,kind:.expense,parentID:srcCat.id,sortOrder:$0.offset) }
   var tag=LedgerTag(bookID:src.id,name:"实验DI共享标签");tag.sharedAcrossBooks=true
   let cash=LedgerAccount(name:"实验DI金库",openingBalanceMinor:0,bookID:src.id)
   let row=LedgerEntry(date:date,kind:.expense,amountMinor:200,accountID:cash.id,category:srcCat.name,note:"实验DI单笔",bookID:src.id,categoryID:srcCat.id,tagIDs:[tag.id],createdAt:date,updatedAt:date)
   let sentinel=LedgerEntry(date:date,kind:.income,amountMinor:777,category:"实验保留",note:"实验其他本保留",bookID:dst.id,createdAt:date,updatedAt:date)
   let seed=LedgerDocument(books:[src,dst],accounts:[cash],categories:[srcCat]+children+[dstCat],tags:[tag],entries:[row,sentinel])
   let file=root.appendingPathComponent("DI-single.json");try LedgerPersistence(fileURL:file).save(seed)
   let store=LedgerStore(fileURL:file);store.selectBook(src.id);let baseline=try LedgerPersistence(fileURL:file).loadOrSeed()
   let bytes=try Data(contentsOf:file)
   check(store.moveEntry(row.id,to:dst.id,categoryID:srcCat.id) != nil && (try? Data(contentsOf:file))==bytes && store.activeBookID==src.id,"DI wrong-book category rejects without a move or implicit category copy")
   check(store.moveEntry(row.id,to:dst.id,categoryID:dstCat.id)==nil && store.activeBookID==dst.id,"DI one globally shared tag supports direct detail move with explicit category")
   let moved=try LedgerPersistence(fileURL:file).loadOrSeed();let result=moved.entries.first{$0.id==row.id}!
   var expected=row;expected.bookID=dst.id;expected.categoryID=dstCat.id;expected.category=dstCat.name;expected.updatedAt=result.updatedAt
   expected.retainAccountPostings([cash.id])
   check(result==expected && store.balanceMinor(for: cash.id, in: src.id) == -200,"DI same ID, original amount/date/note/account/tag and global cash posting retained")
   check(moved.books==baseline.books && Dictionary(uniqueKeysWithValues:moved.categories.map { ($0.id,$0) })==Dictionary(uniqueKeysWithValues:baseline.categories.map { ($0.id,$0) }) && moved.tags==baseline.tags && moved.entries.first{$0.id==sentinel.id}==sentinel,"DI never copies categories or edits tag definitions and unrelated rows")
   check(moved.accounts==baseline.accounts,"DI preserves original account scope and opening values")
   let reload=LedgerStore(fileURL:file);reload.selectBook(dst.id)
   check(reload.entries.first{$0.id==row.id}==result && reload.balanceMinor(for: cash.id, in: src.id) == -200,"DI full tagged row and cash survive reload")
   check(reload.moveEntry(row.id,to:src.id,categoryID:srcCat.id)==nil && reload.activeBookID==src.id,"DI explicit original category supports reverse")
   let returned=try LedgerPersistence(fileURL:file).loadOrSeed();var returnedRow=returned.entries.first{$0.id==row.id}!;returnedRow.updatedAt=row.updatedAt
   check(returnedRow==row && Dictionary(uniqueKeysWithValues:returned.categories.map { ($0.id,$0) })==Dictionary(uniqueKeysWithValues:baseline.categories.map { ($0.id,$0) }) && returned.tags==baseline.tags && reload.balanceMinor(for:cash.id) == -200,"DI reverse restores all original row fields and hierarchy; no duplicate expense")
   for mode in ["missing-tag","private-tag","archived-tag","two-tags","income","bank","foreign-account","fee","discount","image","location","split","refund","pending","excluded","missing-target","foreign-book"] {
    var invalid=seed;var chosen=dstCat.id
    switch mode {
    case "missing-tag":invalid.tags=[]
    case "private-tag":invalid.tags[0].sharedAcrossBooks=nil
    case "archived-tag":invalid.tags[0].isArchived=true
    case "two-tags":invalid.entries[0].tagIDs.append(tag.id)
    case "income":invalid.entries[0].kind = .income
    case "bank":invalid.accounts[0].kind = .bank
    case "foreign-account":invalid.accounts[0].currencyCode="USD"
    case "fee":invalid.entries[0].feeMinor=1;invalid.entries[0].feeAccountID=cash.id
    case "discount":invalid.entries[0].discountMinor=1;invalid.entries[0].discountAccountID=cash.id
    case "image":invalid.entries[0].attachmentPaths=["attachments/experimental.png"]
    case "location":invalid.entries[0].location=LedgerLocation(latitude:"0",longitude:"0",label:"实验位置")
    case "split":invalid.entries[0].splitLines=[LedgerSplitLine(accountID:cash.id,category:srcCat.name,amountMinor:200)]
    case "refund":invalid.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,accountID:cash.id,sourceExpenseID:row.id,category:"实验退款",note:"实验",bookID:dst.id))
    case "pending":invalid.entries[0].isReimbursable=true;invalid.entries[0].reimbursementStatus = .pending
    case "excluded":invalid.entries[0].excludeFromIncomeExpense=true
    case "missing-target":chosen=UUID()
    default:invalid.books[1].currencyCode="USD"
    }
    let p=root.appendingPathComponent("DI-"+mode+".json");try LedgerPersistence(fileURL:p).save(invalid)
    let guarded=LedgerStore(fileURL:p);guarded.selectBook(src.id);let bytes=try Data(contentsOf:p),oldRows=guarded.entries,oldAccounts=guarded.accounts,oldBook=guarded.activeBookID
    check(guarded.moveEntry(row.id,to:dst.id,categoryID:chosen) != nil && (try? Data(contentsOf:p))==bytes && guarded.entries==oldRows && guarded.accounts==oldAccounts && guarded.activeBookID==oldBook,"DI guarded tagged combination rejects atomically: "+mode)
   }
   let failedPath=root.appendingPathComponent("DI-fail.json");try LedgerPersistence(fileURL:failedPath).save(seed)
   let failed=LedgerStore(fileURL:failedPath);failed.selectBook(src.id);let rows=failed.entries,accounts=failed.accounts,tags=failed.tags
   try FileManager.default.removeItem(at:failedPath);try FileManager.default.createDirectory(at:failedPath,withIntermediateDirectories:false)
   check(failed.moveEntry(row.id,to:dst.id,categoryID:dstCat.id) != nil && failed.entries==rows && failed.accounts==accounts && failed.tags==tags && failed.activeBookID==src.id,"DI failed write publishes no partial book/category/account/tag changes")
  }
  // DK: one two-cash same-category split payment is moved through detail editing.
  do {
   let src=LedgerBook(name:"实验组合来源"),dst=LedgerBook(name:"实验组合目标")
   let srcCat=LedgerCategory(bookID:src.id,name:"餐饮",kind:.expense),dstCat=LedgerCategory(bookID:dst.id,name:"购汇",kind:.expense)
   let cash1=LedgerAccount(name:"实验DK现金A",openingBalanceMinor:99800,bookID:src.id),cash2=LedgerAccount(name:"实验DK现金B",openingBalanceMinor:50300,bookID:src.id)
   let lines=[cash1,cash2].map { LedgerSplitLine(accountID:$0.id,categoryID:srcCat.id,category:srcCat.name,amountMinor:100) }
   var row=LedgerEntry(date:date,kind:.expense,amountMinor:200,accountID:cash1.id,category:srcCat.name,note:"实验DK组合",bookID:src.id,categoryID:srcCat.id,createdAt:date,updatedAt:date);row.splitLines=lines
   let sentinel=LedgerEntry(date:date,kind:.income,amountMinor:777,category:"实验保留",note:"实验其他本保留",bookID:dst.id,createdAt:date,updatedAt:date)
   let fixture=LedgerDocument(books:[src,dst],accounts:[cash1,cash2],categories:[srcCat,dstCat],tags:[],entries:[row,sentinel])
   let file=root.appendingPathComponent("DK-split.json");try LedgerPersistence(fileURL:file).save(fixture)
   let store=LedgerStore(fileURL:file);store.selectBook(src.id)
   check(store.balanceMinor(for:cash1.id)==99700 && store.balanceMinor(for:cash2.id)==50200,"DK each cash account pays exactly its one-yuan allocation")
   let draft=store.makeDraft(kind:.expense,editing:row.id)
   check(draft.isSplitPayment && draft.splitLines.map(\.id)==lines.map(\.id),"DK editing a split payment preserves allocation identities")
   check(store.saveRecordTemplate(entryID:row.id,name:"实验DK模板身份") == nil,"DK split source can be saved as a local fictional template")
   let templateID=store.currentBookTemplates.first { $0.name == "实验DK模板身份" }!.id
   let copyA=store.makeDraftFromTemplate(templateID)!,copyB=store.makeDraftFromTemplate(templateID)!
   let originalLineIDs=Set(lines.map(\.id)),copyAIDs=Set(copyA.splitLines.map(\.id)),copyBIDs=Set(copyB.splitLines.map(\.id))
   check(copyA.editingEntryID == nil && copyAIDs.count == 2 && copyAIDs.isDisjoint(with:originalLineIDs) && copyBIDs.isDisjoint(with:originalLineIDs) && copyAIDs.isDisjoint(with:copyBIDs) && copyA.splitLines.map(\.accountID) == lines.map(\.accountID) && copyA.splitLines.map(\.amountText) == ["1","1"],"DK original editing retains identities while each template-generated draft creates independent allocation IDs")
   check(store.moveEntry(row.id,to:dst.id,categoryID:dstCat.id)==nil && store.activeBookID==dst.id,"DK direct split move commits explicit destination root")
   let saved=try LedgerPersistence(fileURL:file).loadOrSeed();let moved=saved.entries.first{$0.id==row.id}!
   var expected=row;expected.bookID=dst.id;expected.categoryID=dstCat.id;expected.category=dstCat.name;expected.updatedAt=moved.updatedAt
   for i in expected.splitLines.indices { expected.splitLines[i].categoryID=dstCat.id;expected.splitLines[i].category=dstCat.name }
   expected.retainAccountPostings([cash1.id, cash2.id])
   check(moved==expected,"DK parent and both allocation IDs/amounts/accounts/notes/dates retained; each classification remapped with parent")
   check(store.balanceMinor(for: cash1.id, in: src.id)==99700 && store.balanceMinor(for: cash2.id, in: src.id)==50200,"DK move never debits either cash account again")
   check(saved.accounts==fixture.accounts && store.selectableAccounts().isEmpty,"DK retains both allocation accounts without changing ownership/openings")
   check(Dictionary(uniqueKeysWithValues:saved.categories.map{($0.id,$0)})==Dictionary(uniqueKeysWithValues:fixture.categories.map{($0.id,$0)}) && saved.tags==fixture.tags && saved.entries.first{$0.id==sentinel.id}==sentinel,"DK no category copies, tag changes or unrelated financial changes")
   let reload=LedgerStore(fileURL:file);reload.selectBook(dst.id)
   check(reload.entries.first{$0.id==row.id}==moved && reload.balanceMinor(for: cash1.id, in: src.id)==99700 && reload.balanceMinor(for: cash2.id, in: src.id)==50200,"DK whole linked allocation structure and both cash balances survive reload")
   check(reload.moveEntry(row.id,to:src.id,categoryID:srcCat.id)==nil,"DK reverse through original root commits")
   let returned=try LedgerPersistence(fileURL:file).loadOrSeed();var back=returned.entries.first{$0.id==row.id}!;back.updatedAt=row.updatedAt
   check(back==row && reload.balanceMinor(for:cash1.id)==99700 && reload.balanceMinor(for:cash2.id)==50200,"DK reverse restores exact parent and every original allocation field")
   for mode in ["one-line","three-lines","duplicate-account","duplicate-line-id","mismatched-parent-account","wrong-total","zero-allocation","overflow-total","mixed-category","missing-category","child-source","child-target","bank","USD","archived-account","private-foreign-owner","tag","discount","image","location","pending","refund","foreign-book"] {
    var bad=fixture;let chosen=dstCat.id
    switch mode {
    case "one-line":bad.entries[0].splitLines.removeLast()
    case "three-lines":bad.entries[0].splitLines.append(LedgerSplitLine(accountID:cash1.id,categoryID:srcCat.id,category:srcCat.name,amountMinor:1))
    case "duplicate-account":bad.entries[0].splitLines[1].accountID=cash1.id
    case "duplicate-line-id":bad.entries[0].splitLines[1].id=lines[0].id
    case "mismatched-parent-account":bad.entries[0].accountID=cash2.id
    case "wrong-total":bad.entries[0].amountMinor=201
    case "zero-allocation":bad.entries[0].splitLines[0].amountMinor=0
    case "overflow-total":bad.entries[0].splitLines[0].amountMinor=Int64.max;bad.entries[0].splitLines[1].amountMinor=Int64.max
    case "mixed-category":bad.entries[0].splitLines[1].categoryID=dstCat.id;bad.entries[0].splitLines[1].category=dstCat.name
    case "missing-category":bad.categories.removeFirst()
    case "child-source":bad.categories[0].parentID=UUID()
    case "child-target":bad.categories[1].parentID=UUID()
    case "bank":bad.accounts[1].kind = .bank
    case "USD":bad.accounts[1].currencyCode="USD"
    case "archived-account":bad.accounts[1].isArchived=true
    case "private-foreign-owner":bad.accounts[1].bookID=dst.id
    case "tag":bad.entries[0].tagIDs=[UUID()]
    case "discount":bad.entries[0].discountMinor=1;bad.entries[0].discountAccountID=cash1.id
    case "image":bad.entries[0].attachmentPaths=["attachments/experimental.png"]
    case "location":bad.entries[0].location=LedgerLocation(latitude:"0",longitude:"0",label:"实验位置")
    case "pending":bad.entries[0].isReimbursable=true;bad.entries[0].reimbursementStatus = .pending
    case "refund":bad.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,accountID:cash1.id,sourceExpenseID:row.id,category:"实验退款",note:"实验",bookID:dst.id))
    default:bad.books[1].currencyCode="USD"
    }
    let p=root.appendingPathComponent("DK-"+mode+".json");try LedgerPersistence(fileURL:p).save(bad)
    let guarded=LedgerStore(fileURL:p);guarded.selectBook(src.id);let bytes=try Data(contentsOf:p),rows=guarded.entries,accounts=guarded.accounts,book=guarded.activeBookID
    check(guarded.moveEntry(row.id,to:dst.id,categoryID:chosen) != nil && (try? Data(contentsOf:p))==bytes && guarded.entries==rows && guarded.accounts==accounts && guarded.activeBookID==book,"DK invalid/unobserved allocation graph rejects atomically: "+mode)
   }
   let failPath=root.appendingPathComponent("DK-failure.json");try LedgerPersistence(fileURL:failPath).save(fixture)
   let failed=LedgerStore(fileURL:failPath);failed.selectBook(src.id);let rows=failed.entries,accounts=failed.accounts
   try FileManager.default.removeItem(at:failPath);try FileManager.default.createDirectory(at:failPath,withIntermediateDirectories:false)
   check(failed.moveEntry(row.id,to:dst.id,categoryID:dstCat.id) != nil && failed.entries==rows && failed.accounts==accounts && failed.activeBookID==src.id,"DK failed persistence publishes no partial allocation remapping or account sharing")
  }
  print("PASS: \(count) isolated book move and metadata checks")
 }

 @MainActor private static func checkMoveWriteScope(in root: URL, probe: Bool) throws {
  let date = Date(timeIntervalSince1970: 1_795_482_000)
  let source = LedgerBook(name: "虚构迁移甲", createdAt: date)
  let target = LedgerBook(name: "虚构迁移乙", createdAt: date, sortOrder: 1)
  let cash = LedgerAccount(name: "虚构共用现金", openingBalanceMinor: 20_000, bookID: source.id)
  let historyCash = LedgerAccount(name: "虚构历史现金", openingBalanceMinor: 10_000, bookID: source.id)
  let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 30_000, bookID: target.id)
  let sourceCategory = LedgerCategory(bookID: source.id, name: "虚构餐饮", kind: .expense)
  let targetCategory = LedgerCategory(bookID: target.id, name: sourceCategory.name, kind: .expense)
  let sourceRefund = LedgerCategory(bookID: source.id, name: "虚构退款", kind: .refund)
  let targetRefund = LedgerCategory(bookID: target.id, name: sourceRefund.name, kind: .refund)
  let targetIncome = LedgerCategory(bookID: target.id, name: "虚构工资", kind: .income)
  let red = LedgerTag(bookID: source.id, name: "虚构红")
  let blue = LedgerTag(bookID: source.id, name: "虚构蓝", sortOrder: 1)
  let unrelatedTag = LedgerTag(bookID: target.id, name: "虚构乙标签")
  let pending = LedgerEntry(date: date, kind: .expense, amountMinor: 150, accountID: historyCash.id,
    category: sourceCategory.name, note: "虚构未选历史报销", bookID: source.id, categoryID: sourceCategory.id,
    isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
  let pendingRefund = LedgerEntry(date: date, kind: .refund, amountMinor: 150, accountID: historyCash.id,
    sourceExpenseID: pending.id, category: sourceRefund.name, note: "虚构未选历史全额退款", bookID: source.id,
    categoryID: sourceRefund.id, createdAt: date, updatedAt: date)
  let plain = LedgerEntry(date: date, kind: .expense, amountMinor: 400, accountID: cash.id,
    category: sourceCategory.name, note: "虚构所选普通支出", bookID: source.id, categoryID: sourceCategory.id,
    createdAt: date, updatedAt: date)
  var linked = LedgerEntry(date: date, kind: .expense, amountMinor: 800, accountID: cash.id,
    category: sourceCategory.name, note: "虚构所选部分退款支出", bookID: source.id, categoryID: sourceCategory.id,
    createdAt: date, updatedAt: date)
  linked.tagIDs = [red.id, blue.id]
  let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 200, accountID: cash.id,
    sourceExpenseID: linked.id, category: sourceRefund.name, note: "虚构所选支出关联退款", bookID: source.id,
    categoryID: sourceRefund.id, createdAt: date, updatedAt: date)
  let otherRow = LedgerEntry(date: date, kind: .income, amountMinor: 150, accountID: otherCash.id,
    category: targetIncome.name, note: "虚构乙账已有收入", bookID: target.id, categoryID: targetIncome.id,
    createdAt: date, updatedAt: date)
  let seed = LedgerDocument(books: [source, target], accounts: [cash, otherCash, historyCash],
    categories: [sourceCategory, targetCategory, sourceRefund, targetRefund, targetIncome],
    tags: [red, unrelatedTag, blue], entries: [pending, otherRow, plain, pendingRefund, linked, refund])

  let suite = "ApolloCost.MoveWriteScope." + UUID().uuidString
  let preferences = UserDefaults(suiteName: suite)!
  defer { preferences.removePersistentDomain(forName: suite) }
  func makeStore(_ path: URL) -> LedgerStore {
   LedgerStore(fileURL: path, preferences: preferences)
  }
  var checks = 0
  func check(_ value: Bool, _ label: String) throws {
   guard value else { throw NSError(domain: "MoveWriteScope", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
   checks += 1
   print("PASS \(label)")
  }

  for batch in [false, true] {
   let label = batch ? "batch" : "detail"
   let path = root.appendingPathComponent(label + ".json")
   let disk = LedgerPersistence(fileURL: path)
   try disk.save(seed)
   let baseline = try disk.loadOrSeed()
   let store = makeStore(path)
   store.selectBook(source.id)
   try check(store.entries.first { $0.id == pending.id }?.reimbursementStatus == .refunded &&
      baseline.entries.first { $0.id == pending.id }?.reimbursementStatus == .pending,
      "\(label) displays the calculated status while the historical row stays pending on disk")
   let result = batch ? store.batchMoveRecords(entryIDs: [plain.id, linked.id], to: target.id)
      : store.moveEntry(plain.id, to: target.id, categoryID: targetCategory.id)
   try check(result == nil && store.activeBookID == target.id, "\(label) commits and selects the destination\(result.map { ": " + $0 } ?? "")")
   let saved = try disk.loadOrSeed()
   if probe {
    print("BEFORE-FIX \(label) unrelated-status-rewritten=\(saved.entries.first { $0.id == pending.id }?.reimbursementStatus == .refunded) row-order-changed=\(saved.entries.map(\.id) != baseline.entries.map(\.id))")
    continue
   }
   var expected = baseline
   expected.schemaVersion = max(expected.schemaVersion, LedgerDocument.retainedAccountPostingSchemaVersion)
   if baseline.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion { expected.screenshotImportReceipts = [] }
   if batch {
    expected.tags[0].sharedAcrossBooks = true
    expected.tags[2].sharedAcrossBooks = true
   }
   let movingIDs: Set<UUID> = batch ? [plain.id, linked.id, refund.id] : [plain.id]
   for index in expected.entries.indices where movingIDs.contains(expected.entries[index].id) {
    let category = expected.entries[index].kind == .refund ? targetRefund : targetCategory
    let rowID = expected.entries[index].id
    expected.entries[index].bookID = target.id
    expected.entries[index].categoryID = category.id
    expected.entries[index].category = category.name
    expected.entries[index].updatedAt = saved.entries.first { $0.id == rowID }!.updatedAt
    expected.entries[index].retainAccountPostings([cash.id])
   }
   try check(saved == expected, "\(label) persists only related book/category and sharing fields and keeps original object order")
   let stable = try Data(contentsOf: path)
   let reopened = makeStore(path)
   try check(reopened.activeBookID == target.id && reopened.balanceMinor(for: cash.id, in: source.id) == 19_000 &&
      reopened.balanceMinor(for: otherCash.id) == 30_150, "\(label) reopen preserves source and destination balances")
   if batch {
    try check(reopened.entries.first { $0.id == refund.id }?.sourceExpenseID == linked.id &&
       reopened.entries.first { $0.id == linked.id }?.tagIDs == [red.id, blue.id],
       "batch leaves partial refund association and both tag identities intact")
    try check(!reopened.selectableAccounts().contains { $0.id == cash.id } &&
      reopened.makeDraft(kind: .expense).accountID == otherCash.id &&
      reopened.balanceMinor(for: cash.id, in: target.id) == nil,
      "the private origin account cannot become the draft default or be selected in the destination")
    let newDraft = reopened.makeDraft(kind: .expense, defaultAccountID: cash.id)
    newDraft.accountID = cash.id
    newDraft.amountText = "1"
    try check(reopened.save(newDraft) != nil && Data(contentsOf: path) == stable,
      "a submitted draft cannot bypass private account scope")
    let backup = root.appendingPathComponent("private-postings.apollocostbackup")
    try check(reopened.exportBackup(to: backup) == nil &&
      LedgerBackupInspector.preview(backup).warnings.isEmpty, "versioned retained postings pass backup preflight")
    let restored = root.appendingPathComponent("restored-postings", isDirectory: true)
    try LedgerBackupRestore.restoreCopy(from: backup, to: restored)
    let restoredStore = makeStore(restored.appendingPathComponent("ledger.json"))
    try check(restoredStore.balanceMinor(for: cash.id, in: source.id) == 19_000 &&
      restoredStore.balanceMinor(for: cash.id, in: target.id) == nil, "restored ledger retains history without restoring a global grant")
    restoredStore.selectBook(target.id)
    let historicalDraft = restoredStore.makeDraft(kind: .expense, editing: linked.id)
    historicalDraft.note = "虚构迁移历史备注编辑"
    try check(historicalDraft.accountID == cash.id && restoredStore.save(historicalDraft) == nil &&
      restoredStore.entries.first { $0.id == linked.id }?.retainsPosting(to: cash.id) == true,
      "history remains editable with its original payment endpoint")
    let anotherRefund = restoredStore.makeDraft(kind: .refund)
    anotherRefund.sourceExpenseID = linked.id
    anotherRefund.accountID = cash.id
    anotherRefund.amountText = "1"
    anotherRefund.date = date.addingTimeInterval(60)
    try check(restoredStore.save(anotherRefund) == nil &&
      restoredStore.balanceMinor(for: cash.id, in: source.id) == 19_100 &&
      restoredStore.entries.contains { $0.sourceExpenseID == linked.id && $0.amountMinor == 100 && $0.retainsPosting(to: cash.id) },
      "an additional refund inherits only the original expense's posting authority")
    var invalid = saved
    invalid.entries[2].retainedAccountPostingIDs = [UUID()]
    let invalidBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1,
        createdAt: date, ledger: invalid, filters: [])
    try check(!LedgerBackupInspector.preview(invalidBackup).warnings.isEmpty,
      "backup preflight flags a retention marker unrelated to the posting")
   }
   reopened.selectBook(source.id)
   let freshRead = try Data(contentsOf: path)
   try check(reopened.entries.first { $0.id == pending.id }?.reimbursementStatus == .refunded &&
      freshRead == stable, "\(label) reopening and switching back keep the historical projection and exact persisted bytes")
  }

  if probe { return }
  let conflictPath = root.appendingPathComponent("two-sessions.json")
  try LedgerPersistence(fileURL: conflictPath).save(seed)
  let stale = makeStore(conflictPath)
  stale.selectBook(source.id)
  let winner = makeStore(conflictPath)
  try check(winner.batchUpdateNotes(entryIDs: [plain.id], note: "虚构另一窗口先保存") == nil,
     "a second session updates the selected row before a move")
  let winnerBytes = try Data(contentsOf: conflictPath)
  let failedMove = stale.batchMoveRecords(entryIDs: [plain.id, linked.id], to: target.id)
  let afterFailedMove = try Data(contentsOf: conflictPath)
  try check(failedMove != nil && stale.activeBookID == source.id && afterFailedMove == winnerBytes,
     "the stale move preserves the winner's exact bytes and current book")
  print("PASS: \(checks) targeted cross-book move write-scope checks")
 }

 @MainActor private static func checkDraftWriteScope(in root: URL, probe: Bool) throws {
  let date = Date(timeIntervalSince1970: 1_795_482_000)
  let source = LedgerBook(name: "虚构草稿甲", createdAt: date)
  let target = LedgerBook(name: "虚构草稿乙", createdAt: date, sortOrder: 1)
  let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 20_000, bookID: source.id)
  let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 30_000, bookID: target.id)
  let sourceExpense = LedgerCategory(bookID: source.id, name: "虚构餐饮", kind: .expense)
  let targetExpense = LedgerCategory(bookID: target.id, name: sourceExpense.name, kind: .expense)
  let sourceRefund = LedgerCategory(bookID: source.id, name: "虚构退款", kind: .refund)
  let targetRefund = LedgerCategory(bookID: target.id, name: sourceRefund.name, kind: .refund)
  let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 400, accountID: cash.id,
     category: sourceExpense.name, note: "虚构待编辑普通支出", bookID: source.id,
     categoryID: sourceExpense.id, createdAt: date, updatedAt: date)
  func priorClaim(account: LedgerAccount, category: LedgerCategory, refundCategory: LedgerCategory) -> (LedgerEntry, LedgerEntry) {
   let claim = LedgerEntry(date: date, kind: .expense, amountMinor: 150, accountID: account.id,
      category: category.name, note: "虚构未选历史报销", bookID: category.bookID, categoryID: category.id,
      isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
   let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 150, accountID: account.id,
      sourceExpenseID: claim.id, category: refundCategory.name, note: "虚构历史全额退款",
      bookID: category.bookID, categoryID: refundCategory.id, createdAt: date, updatedAt: date)
   return (claim, refund)
  }
  let (firstClaim, firstRefund) = priorClaim(account: cash, category: sourceExpense, refundCategory: sourceRefund)
  let (secondClaim, secondRefund) = priorClaim(account: otherCash, category: targetExpense, refundCategory: targetRefund)
  let seed = LedgerDocument(books: [source, target], accounts: [cash, otherCash],
     categories: [sourceExpense, targetExpense, sourceRefund, targetRefund], tags: [],
     entries: [firstClaim, secondClaim, expense, firstRefund, secondRefund])
  let suite = "ApolloCost.DraftWriteScope." + UUID().uuidString
  let preferences = UserDefaults(suiteName: suite)!
  defer { preferences.removePersistentDomain(forName: suite) }
  func fixture(_ name: String) throws -> (LedgerStore, LedgerPersistence, LedgerDocument, URL) {
   let url = root.appendingPathComponent(name + ".json")
   let disk = LedgerPersistence(fileURL: url)
   try disk.save(seed)
   let original = try disk.loadOrSeed()
   let store = LedgerStore(fileURL: url, preferences: preferences)
   store.selectBook(source.id)
   return (store, disk, original, url)
  }
  var checks = 0
  func check(_ value: Bool, _ label: String) throws {
   guard value else { throw NSError(domain: "DraftWriteScope", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
   checks += 1
   print("PASS \(label)")
  }
  for (label, crossBook, edits) in [("cross-create", true, false), ("cross-edit", true, true), ("same-edit", false, true)] {
   let (store, disk, original, url) = try fixture(label)
   try check(store.entries.first { $0.id == firstClaim.id }?.reimbursementStatus == .refunded,
      "\(label) shows the historical refund projection before saving")
   let draft = store.makeDraft(kind: .expense, editing: edits ? expense.id : nil)
   let postingAccount = crossBook && !edits ? otherCash.id : cash.id
   draft.accountID = postingAccount
   draft.date = date
   draft.amountText = edits ? "5.50" : "2.75"
   let note = "虚构本次保存 " + label
   draft.note = note
   draft.targetBookID = crossBook ? target.id : nil
   draft.selectCategory(crossBook ? targetExpense : sourceExpense)
   let error = crossBook && edits ? store.saveAndPrepareNext(draft) : store.save(draft)
   let destination = crossBook ? target : source
   try check(error == nil && store.activeBookID == destination.id, "\(label) saves and selects the expected book")
   let saved = try disk.loadOrSeed()
   if probe {
    let prior = saved.entries.filter { $0.note != note || edits }.map(\.id)
    print("BEFORE-FIX \(label) unrelated-status-rewritten=\(saved.entries.first { $0.id == firstClaim.id }?.reimbursementStatus == .refunded) prior-row-order-changed=\(prior != original.entries.map(\.id))")
    continue
   }
   guard let updated = saved.entries.first(where: { $0.note == note }) else {
    throw NSError(domain: "DraftWriteScope", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing target draft entry"])
   }
   try check(updated.bookID == destination.id && updated.categoryID == (crossBook ? targetExpense.id : sourceExpense.id) &&
      updated.accountID == postingAccount && updated.amountMinor == (edits ? 550 : 275) &&
      updated.date == date && (edits ? updated.id == expense.id && updated.createdAt == expense.createdAt : updated.id != expense.id),
      "\(label) writes the correct identity, amount, account, date and category")
   var expected = original
   if crossBook {
    expected.schemaVersion = max(expected.schemaVersion, edits ? LedgerDocument.retainedAccountPostingSchemaVersion : 11)
    if edits && original.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion { expected.screenshotImportReceipts = [] }
   }
   if edits { expected.entries[2] = updated } else { expected.entries.append(updated) }
   try check(saved == expected, "\(label) preserves both books' unrelated fields and storage order")
   let visibleClaim = crossBook ? secondClaim : firstClaim
   try check(store.entries.first { $0.id == visibleClaim.id }?.reimbursementStatus == .refunded,
      "\(label) keeps the active-book history correctly projected immediately after save")
   if crossBook && edits {
    try check(draft.editingEntryID == nil && draft.targetBookID == nil && draft.amountText.isEmpty &&
       draft.accountID == otherCash.id && updated.retainsPosting(to: cash.id),
       "save and prepare next clears the moving edit and defaults only to a destination account")
   }
   let stable = try Data(contentsOf: url)
   let reopened = LedgerStore(fileURL: url, preferences: preferences)
   try check(reopened.activeBookID == destination.id &&
      reopened.balanceMinor(for: cash.id, in: source.id) == (edits ? 19_450 : 19_600) &&
      reopened.entries.first { $0.id == visibleClaim.id }?.reimbursementStatus == .refunded,
      "\(label) reopen preserves the balance and projected historic status")
   reopened.selectBook(source.id)
   try check(reopened.entries.first { $0.id == firstClaim.id }?.reimbursementStatus == .refunded &&
      Data(contentsOf: url) == stable, "\(label) reread and book selection leave the committed bytes exact")
  }
  if probe { return }

  // A refund can remove an existing statistical difference while appending
  // the new receipt. Entries from the other book stay between their old peers.
  var settled = expense
  settled.amountMinor = 1_000
  settled.isReimbursable = true
  settled.reimbursementStatus = .completed
  settled.reimbursementAmountMinor = 1_000
  settled.reimbursementSettled = true
  let claimCategory = LedgerCategory(bookID: source.id, name: "报销收入", kind: .income, isReimbursementSystemCategory: true)
  let receipt = LedgerEntry(date: date, kind: .income, amountMinor: 700, accountID: cash.id,
     sourceExpenseID: settled.id, category: claimCategory.name, note: "虚构原报销收据",
     bookID: source.id, categoryID: claimCategory.id, createdAt: date, updatedAt: date)
  var difference = LedgerEntry(date: date.addingTimeInterval(1), kind: .expense, amountMinor: 300,
     accountID: cash.id, category: sourceExpense.name, note: settled.note, bookID: source.id,
     categoryID: sourceExpense.id, createdAt: date, updatedAt: date)
  difference.reimbursementAdjustmentReceiptID = receipt.id
  var refundSeed = seed
  refundSeed.categories.append(claimCategory)
  refundSeed.entries = [firstClaim, receipt, secondClaim, settled, difference, firstRefund, secondRefund]
  let refundPath = root.appendingPathComponent("refund-removes-difference.json")
  let refundDisk = LedgerPersistence(fileURL: refundPath)
  try refundDisk.save(refundSeed)
  let refundStore = LedgerStore(fileURL: refundPath, preferences: preferences)
  refundStore.selectBook(source.id)
  let refundDraft = refundStore.makeDraft(kind: .refund, defaultAccountID: cash.id)
  refundDraft.sourceExpenseID = settled.id
  refundDraft.selectCategory(sourceRefund)
  refundDraft.date = date
  refundDraft.amountText = "3"
  try check(refundStore.save(refundDraft) == nil, "refund saves when it exactly offsets the settled claim difference")
  let refundResult = try refundDisk.loadOrSeed()
  guard let updatedClaim = refundResult.entries.first(where: { $0.id == settled.id }),
        let newRefund = refundResult.entries.last else {
   throw NSError(domain: "DraftWriteScope", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing reconciled claim or refund"])
  }
  refundSeed.entries[3] = updatedClaim
  refundSeed.entries.remove(at: 4)
  refundSeed.entries.append(newRefund)
  try check(updatedClaim.reimbursementAmountMinor == 700 && updatedClaim.reimbursementStatus == .completed &&
     newRefund.kind == .refund && newRefund.sourceExpenseID == settled.id && newRefund.amountMinor == 300 &&
     refundResult == refundSeed && refundStore.balanceMinor(for: cash.id) == 20_000,
     "refund replaces the selected claim in place, removes its difference, appends the receipt and preserves both book histories")

  let (stale, _, _, racePath) = try fixture("stale-cross-draft")
  let staleDraft = stale.makeDraft(kind: .expense, editing: expense.id)
  staleDraft.targetBookID = target.id
  staleDraft.selectCategory(targetExpense)
  staleDraft.amountText = "5.50"
  let winner = LedgerStore(fileURL: racePath, preferences: preferences)
  try check(winner.batchUpdateNotes(entryIDs: [expense.id], note: "虚构另一窗口先保存") == nil,
     "another session updates the edited expense before the cross-book save")
  let winnerBytes = try Data(contentsOf: racePath)
  let staleResult = stale.save(staleDraft)
  try check(staleResult != nil && stale.activeBookID == source.id &&
     staleDraft.targetBookID == target.id && staleDraft.amountText == "5.50" &&
     Data(contentsOf: racePath) == winnerBytes,
     "the stale cross-book save preserves the winner's bytes and leaves the unsaved draft available")

  print("PASS: \(checks) targeted record draft write-scope checks")
 }

 @MainActor private static func checkCrossBookAccountPicker(in root: URL) throws {
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let source = LedgerBook(name: "虚构来源", createdAt: date)
    let destination = LedgerBook(name: "虚构目标", createdAt: date, sortOrder: 1)
    let other = LedgerBook(name: "虚构第三本", createdAt: date, sortOrder: 2)
    let category = LedgerCategory(bookID: source.id, name: "虚构支出", kind: .expense)
    let destinationCategory = LedgerCategory(bookID: destination.id, name: "虚构支出", kind: .expense)
    let sourceCash = LedgerAccount(name: "来源现金", openingBalanceMinor: 5_000, bookID: source.id)
    let destinationCash = LedgerAccount(name: "目标现金", openingBalanceMinor: 2_000, bookID: destination.id)
    let planCash = LedgerAccount(name: "周期现金", openingBalanceMinor: 5_000, bookID: source.id)
    let unrelatedCash = LedgerAccount(name: "第三本私有现金", openingBalanceMinor: 1_000, bookID: other.id)
    var sharedCash = LedgerAccount(name: "第三本共享现金", openingBalanceMinor: 1_000, bookID: other.id)
    sharedCash.sharedAcrossBooks = true
    var hiddenCash = LedgerAccount(name: "目标隐藏现金", openingBalanceMinor: 1_000, bookID: destination.id)
    hiddenCash.isHidden = true
    var disabledCash = LedgerAccount(name: "目标停用账户", openingBalanceMinor: 1_000, bookID: destination.id)
    disabledCash.selectableForRecords = false
    let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 150, accountID: destinationCash.id,
                              category: destinationCategory.name, note: "", bookID: destination.id,
                              categoryID: destinationCategory.id)
    let file = root.appendingPathComponent("ledger.json")
    let document = LedgerDocument(books: [source, destination, other],
                                  accounts: [sourceCash, destinationCash, planCash, unrelatedCash, sharedCash, hiddenCash, disabledCash],
                                  categories: [category, destinationCategory], tags: [], entries: [expense])
    try LedgerPersistence(fileURL: file).save(document)
    let suite = "ApolloCost.BookPicker." + UUID().uuidString
    let preferences = UserDefaults(suiteName: suite)!
    defer { preferences.removePersistentDomain(forName: suite) }
    let store = LedgerStore(fileURL: file, preferences: preferences)
    store.selectBook(source.id)
    let recurring = LedgerRecurringPlanDraft(bookID: source.id, name: "虚构周期", accountID: planCash.id,
                                             categoryID: category.id, amountMinor: 100, note: "", startAt: date,
                                             totalOccurrences: 2, timeZoneIdentifier: "Etc/UTC")
    precondition(store.createRecurringPlan(recurring, now: date) == nil)
    let before = try Data(contentsOf: file)
    let visible = Set(store.crossBookRecordAccounts(in: destination.id, includesHidden: false).map(\.id))
    precondition(visible == Set([destinationCash.id, sharedCash.id]),
                 "target and explicitly shared scope excludes source private, hidden, unavailable and plan accounts")
    let includingHidden = Set(store.crossBookRecordAccounts(in: destination.id, includesHidden: true).map(\.id))
    precondition(includingHidden == visible.union([hiddenCash.id]), "record hidden preference adds only the eligible hidden account")
    precondition(store.displayBalanceMinor(for: destinationCash.id) == 1_850,
                 "target balance includes target-book entries before switching the active book")
    let after = try Data(contentsOf: file)
    precondition(store.activeBookID == source.id && before == after, "account inspection does not switch the book or write")
    print("PASS: 4 cross-book account picker checks")
 }

 @MainActor private static func checkBookPreferenceAfterCommit(in root: URL) throws {
    let source = LedgerBook(name: "虚构保存来源", sortOrder: 0)
    let target = LedgerBook(name: "虚构保存目标", sortOrder: 1)
    let account = LedgerAccount(name: "虚构现金", openingBalanceMinor: 10_000, bookID: source.id)
    let category = LedgerCategory(bookID: source.id, name: "虚构分类", kind: .expense)
    let targetCategory = LedgerCategory(bookID: target.id, name: "虚构分类", kind: .expense)
    let date = Date(timeIntervalSince1970: 1794686400)
    let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 300, accountID: account.id,
        category: category.name, note: "虚构移账", bookID: source.id, categoryID: category.id)
    let document = LedgerDocument(books: [source, target], accounts: [account], categories: [category, targetCategory],
        tags: [], entries: [expense])
    var count = 0
    func check(_ predicate: Bool, _ message: String) {
        precondition(predicate, message)
        count += 1
    }
    for mode in ["batch", "detail", "edit"] {
        let directory = root.appendingPathComponent(mode, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let ledgerURL = directory.appendingPathComponent("ledger.json")
        let prefsURL = directory.appendingPathComponent("ledger.preferences.json")
        try LedgerPersistence(fileURL: ledgerURL).save(document)
        var reject = false
        let preferences = try LedgerFilePreferences(fileURL: prefsURL) { data, staging in
            try data.write(to: staging)
            if reject { throw CocoaError(.fileWriteOutOfSpace) }
        }
        check(preferences.set(source.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey), mode + " seeds active book")
        check(preferences.set(["受保护的虚构搜索"], forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey), mode + " seeds unrelated preference")
        let prefsBefore = try Data(contentsOf: prefsURL)
        let store = LedgerStore(fileURL: ledgerURL, preferences: preferences)
        reject = true
        let error: String?
        switch mode {
        case "batch": error = store.batchMoveRecords(entryIDs: [expense.id], to: target.id)
        case "detail": error = store.moveEntry(expense.id, to: target.id, categoryID: targetCategory.id)
        default:
            let draft = store.makeDraft(kind: .expense, editing: expense.id)
            draft.targetBookID = target.id
            draft.selectCategory(targetCategory)
            error = store.save(draft)
        }
        check(error == nil, mode + " reports a durable transaction as saved")
        check(store.activeBookID == target.id && store.entries.map(\.id) == [expense.id], mode + " target opens in the current process")
        check(store.committedBookSelectionWarning?.contains("「虚构保存目标」") == true, mode + " warns with exact target book")
        check(try Data(contentsOf: prefsURL) == prefsBefore, mode + " preserves original preference bytes after the failed stage")
        let durable = try LedgerPersistence(fileURL: ledgerURL).loadOrSeed()
        check(durable.entries.count == 1 && durable.entries[0].id == expense.id &&
            durable.entries[0].bookID == target.id && durable.entries[0].amountMinor == 300, mode + " keeps exactly one linked expense and amount")
        let postMove = try Data(contentsOf: ledgerURL)
        let reopenedOld = try LedgerStore(fileURL: ledgerURL, preferences: LedgerFilePreferences(fileURL: prefsURL))
        check(reopenedOld.activeBookID == source.id && reopenedOld.entries.isEmpty
            && reopenedOld.searchDocument.entries.contains(where: { $0.id == expense.id && $0.bookID == target.id }), mode + " reopen honors pref and can still find committed record")
        store.selectBook(target.id)
        check(store.committedBookSelectionWarning != nil && store.activeBookID == target.id, mode + " repeated failed preference retry retains warning and destination")
        check(try Data(contentsOf: ledgerURL) == postMove && Data(contentsOf: prefsURL) == prefsBefore, mode + " failed retry touches neither committed ledger nor preferences")
        reject = false
        store.selectBook(target.id)
        check(store.committedBookSelectionWarning == nil && store.activeBookID == target.id, mode + " successful retry clears dedicated warning")
        check(try Data(contentsOf: ledgerURL) == postMove, mode + " retries only preferences")
        let savedPreference = try LedgerFilePreferences(fileURL: prefsURL)
        check(savedPreference.string(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == target.id.uuidString
            && savedPreference.recentSearchQueries == ["受保护的虚构搜索"], mode + " preserves unrelated preference")
        let reopenedNew = LedgerStore(fileURL: ledgerURL, preferences: savedPreference)
        check(reopenedNew.activeBookID == target.id && reopenedNew.entries.map(\.id) == [expense.id], mode + " reopen reads the destination and original identifier")
    }
    print("PASS: \(count) isolated checks for active-book preference failures after durable record commits")
 }

 @MainActor private static func checkCommitBoundary(in root: URL) throws {
    var checks = 0
    func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        guard try condition() else {
            throw NSError(domain: "BookMoveCommitBoundary", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
        }
        checks += 1
        print("PASS: \(label)")
    }

    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let source = LedgerBook(name: "虚构原账本", createdAt: date)
    let target = LedgerBook(name: "虚构目标账本", createdAt: date, sortOrder: 1)
    let outsideBook = LedgerBook(name: "虚构第三账本", createdAt: date, sortOrder: 2)
    let originAccount = LedgerAccount(name: "虚构原账户", openingBalanceMinor: 5_000, bookID: source.id)
    let targetAccount = LedgerAccount(name: "虚构目标账户", openingBalanceMinor: 2_000, bookID: target.id)
    let outsideAccount = LedgerAccount(name: "虚构第三账户", openingBalanceMinor: 3_000, bookID: outsideBook.id)
    let originCategory = LedgerCategory(bookID: source.id, name: "虚构餐饮", kind: .expense)
    let targetCategory = LedgerCategory(bookID: target.id, name: originCategory.name, kind: .expense)
    let origin = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: originAccount.id,
                             category: originCategory.name, note: "虚构原支出", bookID: source.id, categoryID: originCategory.id)
    let sentinel = LedgerEntry(date: date, kind: .expense, amountMinor: 50, accountID: targetAccount.id,
                               category: targetCategory.name, note: "虚构目标账单", bookID: target.id, categoryID: targetCategory.id)
    let seed = LedgerDocument(books: [source, target, outsideBook], accounts: [originAccount, targetAccount, outsideAccount],
                              categories: [originCategory, targetCategory], tags: [], entries: [origin, sentinel])
    let suiteName = "ApolloCost.MoveCommitBoundary." + UUID().uuidString
    let preferences = UserDefaults(suiteName: suiteName)!
    defer { preferences.removePersistentDomain(forName: suiteName) }

    func list(_ file: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).sorted()
    }
    func fixture(_ name: String, document: LedgerDocument? = nil) throws -> (LedgerStore, URL) {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: file).save(document ?? seed)
        let store = LedgerStore(fileURL: file, preferences: preferences)
        store.selectBook(source.id)
        return (store, file)
    }
    func moveDraft(_ store: LedgerStore, amount: String) -> EntryDraft {
        let draft = store.makeDraft(kind: .expense, editing: origin.id)
        draft.targetBookID = target.id
        draft.selectCategory(targetCategory)
        draft.amountText = amount
        draft.note = "虚构迁移备注"
        return draft
    }

    let (store, path) = try fixture("invalid-then-retry")
    let sourceBytes = try Data(contentsOf: path)
    let initialFiles = try list(path)
    let originalEntries = store.entries
    let invalid = moveDraft(store, amount: "-1")
    var bookPublications: [UUID?] = []
    var durableBytesAtBookChange: [Data?] = []
    var modelPublications = 0
    let bookObservation = store.$activeBookID.dropFirst().sink {
        bookPublications.append($0)
        durableBytesAtBookChange.append(try? Data(contentsOf: path))
    }
    let modelObservation = Publishers.Merge3(store.$entries.dropFirst().map { _ in () },
        store.$accounts.dropFirst().map { _ in () }, store.$categories.dropFirst().map { _ in () })
        .sink { _ in modelPublications += 1 }
    defer { bookObservation.cancel(); modelObservation.cancel() }
    try require(store.save(invalid) != nil && invalid.targetBookID == target.id &&
                invalid.amountText == "-1" && invalid.editingEntryID == origin.id,
                "invalid cross-book amount keeps the draft intact for correction")
    try require(bookPublications.isEmpty && modelPublications == 0 && store.entries == originalEntries &&
                store.activeBookID == source.id && (try list(path)) == initialFiles && (try Data(contentsOf: path)) == sourceBytes,
                "invalid draft produces no provisional switch, changes, or upgrade backup")

    invalid.amountText = "1.60"
    invalid.accountID = outsideAccount.id
    try require(store.save(invalid)?.contains("目标账本或已共享") == true &&
                modelPublications == 0 && (try list(path)) == initialFiles && (try Data(contentsOf: path)) == sourceBytes,
                "a third book's private account stays private and cannot be attached through this draft")
    invalid.accountID = originAccount.id
    try require(store.save(invalid) == nil, "the corrected draft commits")
    let committedBytes = try Data(contentsOf: path)
    try require(bookPublications == [target.id] && durableBytesAtBookChange == [committedBytes],
                "the destination book is published once and only after the ledger file changes")
    let moved = try LedgerPersistence(fileURL: path).loadOrSeed()
    try require(moved.entries.count == 2 && moved.entries.contains(sentinel) &&
                moved.entries.contains { $0.id == origin.id && $0.bookID == target.id && $0.categoryID == targetCategory.id &&
                    $0.amountMinor == 160 && $0.note == invalid.note } &&
                store.balanceMinor(for: originAccount.id, in: source.id) == 4_840 && store.balanceMinor(for: targetAccount.id) == 1_950,
                "the original ID, target category, amount, note and balances commit together")
    let backups = try list(path).filter { $0.contains("before-record-book-move") }
    try require(backups.count == 1 &&
                (try Data(contentsOf: path.deletingLastPathComponent().appendingPathComponent(backups[0]))) == sourceBytes,
                "the first successful upgrade preserves exactly one original-byte recovery copy")
    try require(moved.accounts.first { $0.id == outsideAccount.id } == outsideAccount &&
                moved.accounts.first { $0.id == originAccount.id } == originAccount &&
                !store.selectableAccounts().contains { $0.id == originAccount.id },
                "the original historical account never becomes a new-record choice")

    let (stale, stalePath) = try fixture("concurrent-change")
    let staleDraft = moveDraft(stale, amount: "1.25")
    let winner = LedgerStore(fileURL: stalePath, preferences: preferences)
    winner.selectBook(source.id)
    let changed = winner.makeDraft(kind: .expense, editing: origin.id)
    changed.note = "虚构较新修改"
    try require(winner.save(changed) == nil, "another session can commit a legitimate newer change")
    let winnerFiles = try list(stalePath)
    let winnerBytes = try Data(contentsOf: stalePath)
    let staleErrors = [
        stale.save(staleDraft), stale.moveEntry(origin.id, to: target.id, categoryID: targetCategory.id),
        stale.batchMoveRecords(entryIDs: [origin.id], to: target.id)
    ]
    try require(staleErrors.allSatisfy { $0?.contains("账本文件已在其他会话中改变") == true },
                "draft, detail and batch moves all reject the older session")
    try require((try list(stalePath)) == winnerFiles && (try Data(contentsOf: stalePath)) == winnerBytes &&
                stale.activeBookID == source.id && staleDraft.targetBookID == target.id,
                "a stale move leaves no backup or changes to the winner and preserves the pending draft")

    let (deletedStore, deletedPath) = try fixture("missing-edited-bill")
    let deleted = deletedStore.makeDraft(kind: .expense, editing: origin.id)
    deletedStore.pendingDeleteID = origin.id
    deletedStore.deletePendingEntry()
    let afterDeletion = try Data(contentsOf: deletedPath)
    try require(deletedStore.save(deleted) != nil && (try Data(contentsOf: deletedPath)) == afterDeletion &&
                deletedStore.entries.isEmpty && deleted.editingEntryID == origin.id,
                "saving a draft whose original was deleted cannot recreate it as a new bill")

    var reimbursable = seed
    reimbursable.entries[0].isReimbursable = true
    reimbursable.entries[0].reimbursementStatus = .pending
    let (claim, claimPath) = try fixture("refund-reimbursement", document: reimbursable)
    try require(claim.applyReplicaBatchReimbursement(expenseIDs: [origin.id], accountID: originAccount.id,
                date: date, amountText: "0.70") == nil, "the control expense can close with a partial cash receipt")
    let receipt = claim.entries.first { $0.isClaimIncome(for: origin.id) }!
    let refund = claim.makeDraft(kind: .refund)
    refund.sourceExpenseID = origin.id
    refund.accountID = originAccount.id
    refund.date = date.addingTimeInterval(2)
    refund.amountText = "0.40"
    try require(claim.save(refund) == nil && claim.balanceMinor(for: originAccount.id) == 5_010,
                "a regular refund still writes the correct cash posting")
    let afterClaim = try LedgerPersistence(fileURL: claimPath).loadOrSeed()
    try require(afterClaim.entries.first { $0.id == origin.id }?.reimbursementAmountMinor == 60 &&
                afterClaim.entries.first { $0.id == receipt.id }?.amountMinor == 70 &&
                afterClaim.entries.contains { $0.reimbursementAdjustmentReceiptID == receipt.id && $0.kind == .income && $0.amountMinor == 10 },
                "the refund and statistical claim adjustment persist in the same commit")
    print("PASS: \(checks) isolated record commit and cross-book publication checks")
 }
}
