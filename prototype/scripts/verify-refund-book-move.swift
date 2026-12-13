import Foundation
@main struct RefundBookMoveChecks {
 @MainActor static func main() throws {
  var count=0
  func check(_ ok:Bool,_ label:String){precondition(ok,label);count += 1}
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-refund-move-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  if CommandLine.arguments.dropFirst() == ["--aggregation-limits"] {
   try verifyAggregationLimits(in: root)
   return
  }
  if CommandLine.arguments.dropFirst() == ["--book-read-scope"] {
   verifyBookReadScope()
   return
  }
  if CommandLine.arguments.dropFirst() == ["--claim-read-scope"] {
   verifyClaimReadScope()
   return
  }
  if CommandLine.arguments.dropFirst() == ["--refund-removal-write-scope"] {
   try verifyRefundRemovalWriteScope(in: root)
   return
  }
  var doc=LedgerDocument.starter();doc.entries=[];doc.accounts=Array(doc.accounts.prefix(2))
  let source=doc.books[0].id,target=LedgerBook(name:"实验关联目标",sortOrder:1);doc.books.append(target)
  let category=doc.categories.first{$0.kind == .expense}!, refundCategory=LedgerCategory(bookID:source,name:"实验退款类别",kind:.refund)
  doc.categories.append(refundCategory)
  let a=doc.accounts[0].id,b=doc.accounts[1].id,date=ISO8601DateFormatter().date(from:"2026-11-13T20:00:00Z")!
  doc.accounts[0].openingBalanceMinor=10000;doc.accounts[1].openingBalanceMinor=10000
  let expense=LedgerEntry(date:date,kind:.expense,amountMinor:200,accountID:a,category:category.name,note:"实验父支出查询",bookID:source,categoryID:category.id,createdAt:date,updatedAt:date)
  let refund=LedgerEntry(date:date,kind:.refund,amountMinor:100,accountID:a,sourceExpenseID:expense.id,category:refundCategory.name,note:"实验关联退款一",bookID:source,categoryID:refundCategory.id,createdAt:date,updatedAt:date)
  var peer=refund;peer.id=UUID();peer.amountMinor=50;peer.accountID=b;peer.note="实验关联退款二"
  doc.entries=[expense,refund,peer]
  let path=root.appendingPathComponent("ledger.json");try LedgerPersistence(fileURL:path).save(doc)
  let store=LedgerStore(fileURL:path);store.selectBook(source)
  let startA=store.balanceMinor(for:a),startB=store.balanceMinor(for:b)
  check(startA == 9900 && startB == 10050,"source cash and bank balances include the exact expense and separate refunds")
  var filter=LedgerSearchFilter();filter.bookIDs=[source];filter.query=expense.note
  let matches=LedgerSearchEngine.filter(doc,using:filter,asOf:date)
  check(Set(matches.map(\.id))==Set([expense.id,refund.id,peer.id]),"source AO original-note search also finds its two projected refund receipts")
  check(matches.filter(LedgerSearchEngine.isBatchSelectable).map(\.id)==[expense.id],"refund receipts are not independent mutating batch selections")
  let beforeSummary=LedgerSearchEngine.summary(matches,document:doc)!
  check(beforeSummary.expense==50 && beforeSummary.refund==150 && beforeSummary.refundTransfer==150,"source nominal2 refund1.5 net0.5 statistics")
  let before=try Data(contentsOf:path)
  check(store.batchMoveRecords(entryIDs:[refund.id],to:target.id) != nil && (try? Data(contentsOf:path))==before,"directly selecting a dependent receipt writes nothing")
  check(store.batchMoveRecords(entryIDs:[expense.id],to:target.id)==nil,"selecting only expense moves its two ordinary refunds atomically")
  let moved=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(moved.entries.count==3 && moved.entries.allSatisfy{$0.bookID==target.id},"same three identities now belong to target")
  check(Set(moved.entries.filter{$0.kind == .refund}.compactMap(\.sourceExpenseID))==[expense.id],"source-expense links retain same original identity")
  check(moved.entries.allSatisfy { entry in let old=doc.entries.first{$0.id==entry.id}!;return entry.amountMinor==old.amountMinor && entry.note==old.note && entry.accountID==old.accountID && entry.createdAt==old.createdAt && entry.date==old.date },"migration preserves money all endpoints notes and date order")
  check(store.balanceMinor(for:a,in:source)==startA && store.balanceMinor(for:b,in:source)==startB,"both source accounts retain aggregate balance without double posting")
  check(moved.accounts == doc.accounts && store.balanceMinor(for:a,in:target.id)==nil && store.balanceMinor(for:b,in:target.id)==nil,"source private accounts remain unchanged and unavailable in target")
  check(store.accountForHistoricalDisplay(a)?.name == doc.accounts[0].name && store.accountForHistoricalDisplay(b)?.name == doc.accounts[1].name,"moved entries can resolve both source accounts for historical display")
  let targetRefund=moved.categories.first{$0.bookID==target.id && $0.kind == .refund && $0.name==refundCategory.name}!
  check(moved.entries.filter{$0.kind == .refund}.allSatisfy{$0.categoryID==targetRefund.id},"dependent receipt category references remain local and kind-correct")
  check(moved.categories.filter{$0.bookID==source}==doc.categories.filter{$0.bookID==source},"source classification objects unchanged")
  check(try LedgerBackupInspector.preview(LedgerBackupDocument(format:"ApolloCostBackup",schemaVersion:1,createdAt:date,ledger:moved,filters:[])).warnings.isEmpty,"cross-book closure has no dangling or cross-owned category/source references")
  let loaded=LedgerStore(fileURL:path);loaded.selectBook(target.id)
  check(loaded.entries.count==3 && loaded.refundedMinor(for:expense.id)==150 && loaded.balanceMinor(for:a,in:source)==startA && loaded.balanceMinor(for:b,in:source)==startB,"loader retains complete refund closure and source balances")
  filter.bookIDs=[target.id]
  let targetMatches=LedgerSearchEngine.filter(moved,using:filter,asOf:date)
  check(targetMatches.count==3 && LedgerSearchEngine.summary(targetMatches,document:moved)?.expense==50,"target original-note query and net total remain source equivalent")
  let targetStats=loaded.incomeExpenseStatistics(from:.distantPast,to:.distantFuture)
  check(targetStats.expense==50 && targetStats.income==0,"base statistics preserve net expense rather than treating refund as ordinary income")
  check(loaded.batchMoveRecords(entryIDs:[expense.id],to:source)==nil,"one-parent reverse batch carries both receipts home")
  let returned=try LedgerPersistence(fileURL:path).loadOrSeed()
  check(returned.entries.allSatisfy{$0.bookID==source} && returned.entries.filter{$0.kind == .refund}.allSatisfy{$0.categoryID==refundCategory.id},"roundtrip reuses original refund category identity")
  check(loaded.balanceMinor(for:a)==startA && loaded.balanceMinor(for:b)==startB && loaded.refundedMinor(for:expense.id)==150,"roundtrip preserves money and combined refund amount")
  // A separate CNY credit endpoint receives the second refund; moving the
  // linked records must not change the debt or make the private account selectable.
  var creditDoc = doc
  creditDoc.accounts[1].kind = .credit
  creditDoc.accounts[1].name = "虚构信用账户"
  creditDoc.accounts[1].openingBalanceMinor = -10_000
  let creditPath = root.appendingPathComponent("credit-endpoint.json")
  try LedgerPersistence(fileURL: creditPath).save(creditDoc)
  let creditStore = LedgerStore(fileURL: creditPath); creditStore.selectBook(source)
  check(creditStore.balanceMinor(for:a) == 9900 && creditStore.balanceMinor(for:b) == -9950,"credit endpoint fixture posts the refund against debt")
  check(creditStore.batchMoveRecords(entryIDs:[expense.id],to:target.id)==nil,"parent move carries a refund to a CNY credit endpoint")
  let creditMoved = try LedgerPersistence(fileURL:creditPath).loadOrSeed()
  check(creditMoved.entries.count == 3 && creditMoved.entries.allSatisfy { $0.bookID == target.id } && creditMoved.entries.first { $0.id == peer.id }?.accountID == b,"credit receipt follows its parent without changing its account")
  check(creditStore.balanceMinor(for:a,in:source)==9900 && creditStore.balanceMinor(for:b,in:source)==(-9950),"cash and credit balances survive the move")
  check(creditStore.balanceMinor(for:b,in:target.id)==nil && creditStore.accountForHistoricalDisplay(b)?.kind == .credit,"credit endpoint stays private but remains available for historical display")
  let creditReload = LedgerStore(fileURL:creditPath); creditReload.selectBook(target.id)
  check(creditReload.refundedMinor(for:expense.id)==150 && creditReload.balanceMinor(for:b,in:source)==(-9950),"reopening preserves the refund relationship and credit balance")
  let creditBeforeFailure = try Data(contentsOf:creditPath)
  let creditBacking = root.appendingPathComponent("credit-endpoint-preserved.json")
  try FileManager.default.moveItem(at:creditPath,to:creditBacking)
  try FileManager.default.createDirectory(at:creditPath,withIntermediateDirectories:false)
  check(creditReload.cancelReplicaRefunds(expenseID:expense.id) != nil,"cancellation reports an unavailable ledger file")
  check(creditReload.refundedMinor(for:expense.id)==150 && creditReload.balanceMinor(for:a,in:source)==9900 && creditReload.balanceMinor(for:b,in:source)==(-9950),"failed cancellation retains both refunds and endpoint balances in memory")
  check((try Data(contentsOf:creditBacking))==creditBeforeFailure,"failed cancellation leaves the preserved ledger bytes unchanged")
  try FileManager.default.removeItem(at:creditPath)
  try FileManager.default.moveItem(at:creditBacking,to:creditPath)
  check(creditReload.cancelReplicaRefunds(expenseID:expense.id)==nil,"moved parent can cancel its two linked refunds")
  let creditCancelled = try LedgerPersistence(fileURL:creditPath).loadOrSeed()
  check(creditCancelled.entries.count==1 && creditCancelled.entries[0].id==expense.id && creditCancelled.entries[0].bookID==target.id,"cancellation removes both receipts without moving or deleting the parent")
  check(creditReload.balanceMinor(for:a,in:source)==9800 && creditReload.balanceMinor(for:b,in:source)==(-10000),"cancellation reverses each refund against its original cash or credit endpoint")
  let creditCancelledReload = LedgerStore(fileURL:creditPath); creditCancelledReload.selectBook(target.id)
  check(creditCancelledReload.refundedMinor(for:expense.id)==0 && creditCancelledReload.balanceMinor(for:a,in:source)==9800 && creditCancelledReload.balanceMinor(for:b,in:source)==(-10000),"reopening preserves the cancelled refunds and endpoint balances")
  let stalePath = root.appendingPathComponent("credit-endpoint-stale.json")
  try LedgerPersistence(fileURL:stalePath).save(creditMoved)
  let staleCredit = LedgerStore(fileURL:stalePath); staleCredit.selectBook(target.id)
  let winningCredit = LedgerStore(fileURL:stalePath); winningCredit.selectBook(target.id)
  check(winningCredit.setMonthlyBudget(amountText:"42") == nil,"second session saves an unrelated target-book budget")
  let winnerBytes = try Data(contentsOf:stalePath)
  check(staleCredit.cancelReplicaRefunds(expenseID:expense.id)?.contains("其他会话") == true,"stale session rejects cancellation after another writer")
  check((try Data(contentsOf:stalePath)) == winnerBytes && staleCredit.refundedMinor(for:expense.id)==150 && staleCredit.balanceMinor(for:b,in:source)==(-9950),"stale rejection preserves winner bytes and the stale session's prior financial state")
  let freshCredit = LedgerStore(fileURL:stalePath); freshCredit.selectBook(target.id)
  check(freshCredit.activeBook?.monthlyBudgetMinor==4200 && freshCredit.cancelReplicaRefunds(expenseID:expense.id)==nil,"fresh session retains the budget and can cancel both receipts")
  let finalCredit = LedgerStore(fileURL:stalePath); finalCredit.selectBook(target.id)
  check(finalCredit.activeBook?.monthlyBudgetMinor==4200 && finalCredit.refundedMinor(for:expense.id)==0 && finalCredit.balanceMinor(for:a,in:source)==9800 && finalCredit.balanceMinor(for:b,in:source)==(-10000),"reopen retains winner budget, cancellation and both endpoint balances")
  // AQ: excess is a view of the same refund, never a third persisted cash movement.
  var excessDoc=doc;excessDoc.entries=[expense,refund];excessDoc.entries[1].amountMinor=300
  let excessPath=root.appendingPathComponent("excess.json");try LedgerPersistence(fileURL:excessPath).save(excessDoc)
  let excessStore=LedgerStore(fileURL:excessPath);excessStore.selectBook(source)
  let excessBalance=excessStore.balanceMinor(for:a)
  filter.bookIDs=[source];filter.query=expense.note
  let rows=LedgerSearchEngine.resultRows(excessDoc,using:filter,asOf:date)
  check(rows.count==3 && Set(rows.map(\.id)).count==3,"AQ search has three unique presentation identities from two real entries")
  let refundRows=rows.filter{$0.entry.id==refund.id}
  check(refundRows.count==2 && refundRows[0].refundIncomeAmount==100 && refundRows[1].refundIncomeAmount==nil,"same-date refund income precedes its own nominal receipt independent of unrelated UUID ties")
  let rowTotals=LedgerSearchEngine.summary(rows:rows,document:excessDoc)!
  check(rowTotals.expense==0 && rowTotals.income==100 && rowTotals.refund==300 && rowTotals.refundIncome==100 && rowTotals.refundTransfer==300,"AQ summary expense0 income1 refund3 without double count")
  check(rows.filter { LedgerSearchEngine.isBatchSelectable($0.entry) }.count==1,"both refund display components are independently unselectable")
  filter.query="仅收入"
  let onlyIncome=LedgerSearchEngine.resultRows(excessDoc,using:filter,asOf:date)
  check(onlyIncome.count==1 && onlyIncome[0].refundIncomeAmount==100,"income-only query finds derived excess without nominal receipt")
  check(LedgerSearchEngine.summary(rows:onlyIncome,document:excessDoc)?.income==100 && LedgerSearchEngine.summary(rows:onlyIncome,document:excessDoc)?.refundTransfer==0,"income-only summary excludes nominal refund receipt")
  filter.query=expense.note;filter.minimumMinor=100;filter.maximumMinor=100
  check(LedgerSearchEngine.resultRows(excessDoc,using:filter,asOf:date).map(\.refundIncomeAmount)==[100],"amount range evaluates derived visible amount independently")
  filter.minimumMinor=nil;filter.maximumMinor=nil;filter.kinds=[.income]
  check(LedgerSearchEngine.resultRows(excessDoc,using:filter,asOf:date).count==1,"income kind filter includes derived income")
  filter.kinds=[];filter.sort = .largest
  check(LedgerSearchEngine.resultRows(excessDoc,using:filter,asOf:date).map { $0.refundIncomeAmount ?? $0.entry.amountMinor } == [300,200,100],"amount sort globally orders both projected and raw rows")
  filter.sort = .smallest
  check(LedgerSearchEngine.resultRows(excessDoc,using:filter,asOf:date).map { $0.refundIncomeAmount ?? $0.entry.amountMinor } == [100,200,300],"ascending amount sort keeps component identity")
  filter.sort = .standard
  var excludedDoc=excessDoc;excludedDoc.entries[1].refundIncomeExcluded=true
  let excludedRows=LedgerSearchEngine.resultRows(excludedDoc,using:filter,asOf:date)
  check(excludedRows.count==3,"excluded derived income remains visible")
  let excludedTotals=LedgerSearchEngine.summary(rows:excludedRows,document:excludedDoc)!
  check(excludedTotals.income==0 && excludedTotals.excludedIncome==100 && excludedTotals.refundIncome==0,"excluded component affects only its income statistics")
  let beforeExcessBytes=try Data(contentsOf:excessPath)
  check(excessStore.batchMoveRecords(entryIDs:[refund.id],to:target.id) != nil && (try? Data(contentsOf:excessPath))==beforeExcessBytes,"derived income cannot independently move the cash receipt")
  check(excessStore.batchMoveRecords(entryIDs:[expense.id],to:target.id)==nil,"AQ parent-only batch carries over-refund closure")
  let excessMoved=try LedgerPersistence(fileURL:excessPath).loadOrSeed()
  check(excessMoved.entries.count==2 && excessMoved.entries.allSatisfy{$0.bookID==target.id},"over-refund migration persists only two original financial identities")
  check(excessStore.balanceMinor(for:a,in:source)==excessBalance,"excess migration never posts additional income into source balance")
  filter.bookIDs=[target.id]
  check(LedgerSearchEngine.resultRows(excessMoved,using:filter,asOf:date).count==3,"derived income follows parent and receipt into target")
  let excessRestart=LedgerStore(fileURL:excessPath);excessRestart.selectBook(target.id)
  check(excessRestart.balanceMinor(for:a,in:source)==excessBalance && excessRestart.refundedMinor(for:expense.id)==300,"restart retains source cash balance and nominal refund")
  check(excessRestart.batchMoveRecords(entryIDs:[expense.id],to:source)==nil,"AQ one-parent reverse move succeeds")
  let excessReturned=try LedgerPersistence(fileURL:excessPath).loadOrSeed()
  check(Set(excessReturned.entries.map(\.id))==[expense.id,refund.id] && excessReturned.entries.allSatisfy{$0.bookID==source},"roundtrip preserves both stored IDs and source ownership")
  check(excessRestart.cancelReplicaRefunds(expenseID:expense.id)==nil && excessRestart.balanceMinor(for:a)==9800,"cancel over-refund reverses exactly the three-unit receipt")
  excessRestart.pendingDeleteID=expense.id;excessRestart.deletePendingEntry()
  check(excessRestart.entries.isEmpty && excessRestart.balanceMinor(for:a)==10000,"complete isolated excess cleanup restores account")
  for mode in ["overflow","foreign","other-book","missing-account","split","tag","fee","claim","missing-category"] {
   var guarded=doc
   switch mode {
   case "overflow":guarded.entries[1].amountMinor=Int64.max;guarded.entries[2].amountMinor=Int64.max
   case "foreign":guarded.entries[1].currencyCode="USD";guarded.entries[1].originalAmountMinor=100
   case "other-book":guarded.entries[1].bookID=target.id
   case "missing-account":guarded.entries[1].accountID=UUID()
   case "split":
    guarded.entries[1].splitGroupID = UUID()
    guarded.entries[1].splitLineIndex = 0
    check((try? LedgerPersistence(fileURL:root.appendingPathComponent("invalid-group.json")).save(guarded)) == nil, "refund cannot be a payment group member")
    continue
   case "tag":guarded.entries[1].tagIDs=[UUID()]
   case "fee":guarded.entries[1].feeMinor=1;guarded.entries[1].feeAccountID=a
   case "claim":guarded.entries[0].isReimbursable=true;guarded.entries[0].reimbursementStatus = .partial
   default:guarded.entries[1].categoryID=UUID();guarded.entries[1].category="实验失配退款分类"
   }
   let file=root.appendingPathComponent(mode+".json");try LedgerPersistence(fileURL:file).save(guarded)
   let rejected=LedgerStore(fileURL:file);rejected.selectBook(source);let bytes=try Data(contentsOf:file)
   check(rejected.batchMoveRecords(entryIDs:[expense.id],to:target.id) != nil && (try? Data(contentsOf:file))==bytes,"unverified dependent branch rejects complete migration: "+mode)
  }
  check(loaded.cancelReplicaRefunds(expenseID:expense.id)==nil && loaded.refundedMinor(for:expense.id)==0,"cancel refunds removes all new dependent receipts after roundtrip")
  loaded.pendingDeleteID=expense.id;loaded.deletePendingEntry()
  check(loaded.entries.isEmpty && loaded.balanceMinor(for:a)==10000 && loaded.balanceMinor(for:b)==10000,"deleting new source after cancellation restores both opening balances")
  print("PASS: \(count) isolated refund-linked batch-move checks")
 }

 static func verifyClaimReadScope() {
    let primary = LedgerBook(name: "虚构报销甲")
    let secondary = LedgerBook(name: "虚构报销乙")
    let date = Date(timeIntervalSince1970: 1_790_000_000)
    let first = LedgerEntry(date: date, kind: .expense, amountMinor: 1000, category: "餐饮",
        note: "本账第一笔", bookID: primary.id)
    let second = LedgerEntry(date: date, kind: .expense, amountMinor: 500, category: "交通",
        note: "本账第二笔", bookID: primary.id)
    var externalExpense = first
    externalExpense.bookID = secondary.id
    externalExpense.note = "外账同号支出"
    externalExpense.amountMinor = 2000
    var receipt = LedgerEntry(date: date, kind: .income, amountMinor: 1500, sourceExpenseID: first.id,
        category: "报销收入", note: "", bookID: primary.id)
    receipt.reimbursementAllocations = [first.id.uuidString: 1000, second.id.uuidString: 500]
    var foreignReceipt = receipt
    foreignReceipt.bookID = secondary.id
    var adjustment = LedgerEntry(date: date, kind: .expense, amountMinor: 100,
        category: "报销支出", note: "", bookID: primary.id)
    adjustment.reimbursementAdjustmentReceiptID = receipt.id
    let document = LedgerDocument(books: [primary, secondary], accounts: [], categories: [],
        tags: [], entries: [externalExpense, foreignReceipt, first, second, receipt, adjustment])

    let filter = LedgerSearchFilter.reimbursementSources(of: receipt)
    let rows = LedgerSearchEngine.resultRows(document, using: filter, asOf: date)
    precondition(rows.count == 2, "Grouped drilldown shows only the receipt's two expense rows")
    precondition(Set(rows.map(\.identity)) == Set([first, second].map(LedgerSearchEntryIdentity.init)),
        "Each shown source has the receipt's ledger identity")
    precondition(rows.map(\.entry.amountMinor).reduce(0, +) == 1500, "Same-id rows cannot inflate the source amounts")
    var query = filter
    query.query = externalExpense.note
    precondition(LedgerSearchEngine.resultRows(document, using: query, asOf: date).isEmpty,
        "Keyword search inside the drilldown must stay scoped")
    precondition(adjustment.groupedReimbursementReceipt(in: document.entries) == receipt,
        "Adjustment resolves its own receipt even when an external receipt with the same ID is first")
    precondition(adjustment.groupedReimbursementReceipt(in: [foreignReceipt]) == nil,
        "An orphaned adjustment cannot use a foreign receipt")
    print("PASS: 6 isolated reimbursement book attribution checks")
 }

 private static func verifyBookReadScope() {
    let firstBook = LedgerBook(name: "虚构退款甲")
    let secondBook = LedgerBook(name: "虚构退款乙")
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let refundDate = date.addingTimeInterval(86_400)
    let firstExpense = LedgerEntry(date: date, kind: .expense, amountMinor: 400,
                                   category: "虚构餐饮甲", note: "甲的原支出", bookID: firstBook.id)
    let secondExpense = LedgerEntry(id: firstExpense.id, date: date, kind: .expense, amountMinor: 2_000,
                                    category: "虚构餐饮乙", note: "乙的原支出", bookID: secondBook.id)
    let firstRefund = LedgerEntry(date: refundDate, kind: .refund, amountMinor: 700, sourceExpenseID: firstExpense.id,
                                  category: "退款", note: "甲的原退款", bookID: firstBook.id)
    let secondRefund = LedgerEntry(id: firstRefund.id, date: refundDate, kind: .refund, amountMinor: 600, sourceExpenseID: secondExpense.id,
                                   category: "退款", note: "乙的原退款", bookID: secondBook.id)
    let document = LedgerDocument(books: [firstBook, secondBook], accounts: [], categories: [], tags: [],
                                  entries: [secondExpense, firstExpense, secondRefund, firstRefund])
    let period = DateInterval(start: date, end: refundDate.addingTimeInterval(1))
    precondition(LedgerRefundIncome.sourceExpense(for: firstRefund, in: document.entries) == firstExpense &&
                 LedgerRefundIncome.sourceExpense(for: secondRefund, in: document.entries) == secondExpense)
    precondition(LedgerRefundIncome.portion(forRefund: firstRefund, in: document.entries)?.amount == 300 &&
                 LedgerRefundIncome.portion(forRefund: secondRefund, in: document.entries) == nil)
    let firstSearch = LedgerSearchEngine.resultRows(document, using: LedgerSearchFilter(query: firstExpense.note), asOf: refundDate)
    let secondSearch = LedgerSearchEngine.resultRows(document, using: LedgerSearchFilter(query: secondExpense.note), asOf: refundDate)
    precondition(firstSearch.count == 3 && firstSearch.allSatisfy { $0.entry.bookID == firstBook.id })
    precondition(secondSearch.count == 2 && secondSearch.allSatisfy { $0.entry.bookID == secondBook.id })
    let secondSummary = LedgerSearchEngine.summary(rows: secondSearch, document: document)
    precondition(secondSummary?.expense == 1_400 && secondSummary?.refundTransfer == 600 && secondSummary?.refundIncome == 0)
    let projected = LedgerSearchResultRow(entry: firstRefund, refundIncomeAmount: 300)
    precondition(LedgerSearchEngine.summary(rows: [projected, LedgerSearchResultRow(entry: secondRefund, refundIncomeAmount: nil)],
                                           document: document)?.refundIncome == 300)
    let joint = LedgerStatisticsEngine.snapshot(document: document, scope: LedgerSearchFilter(), period: period, groupsParents: false)!
    precondition(joint.expense == 1_400 && joint.refund == 1_300 && joint.income == 300)
    let scoped = LedgerStatisticsEngine.snapshot(document: document, scope: LedgerSearchFilter(bookIDs: [secondBook.id]),
                                                  period: period, groupsParents: false)!
    precondition(scoped.expense == 1_400 && scoped.refund == 600 && scoped.income == 0)
    let refundKey = LedgerSearchEntryIdentity(firstRefund)
    precondition(joint.sourceIdentities["refundIncome"] == [refundKey] &&
                 joint.incomeCategories.first { $0.id == "refund-excess" }?.entryIdentities == [refundKey])
    let drilldown = LedgerSearchEngine.filter(document, using: LedgerSearchFilter(entryIdentities: [refundKey]), asOf: refundDate)
    precondition(drilldown == [firstRefund])
    precondition(LedgerRefundIncome.sourceExpense(for: firstRefund, in: [secondExpense, firstRefund]) == nil)
    var ambiguous = firstExpense
    ambiguous.note = "同本重复的不同支出"
    precondition(LedgerRefundIncome.portion(forRefund: firstRefund, in: document.entries + [ambiguous]) == nil &&
                 LedgerRefundIncome.linkedRefunds(for: firstExpense, in: document.entries + [ambiguous]).isEmpty)
    print("PASS: 12 isolated refund book attribution checks")
 }

 @MainActor private static func verifyRefundRemovalWriteScope(in root: URL) throws {
    var checks = 0
    func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        guard try condition() else {
            throw NSError(domain: "RefundRemovalWriteScope", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
        }
        checks += 1
        print("PASS: \(label)")
    }

    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let refundDate = date.addingTimeInterval(400 * 86_400)
    let book = LedgerBook(name: "虚构甲退款", createdAt: date)
    let other = LedgerBook(name: "虚构乙退款", createdAt: date, sortOrder: 1)
    let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 1_000, bookID: book.id)
    let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 2_000, bookID: other.id)
    let category = LedgerCategory(bookID: book.id, name: "虚构购物", kind: .expense)
    let otherCategory = LedgerCategory(bookID: other.id, name: "虚构乙收入", kind: .income)
    let tag = LedgerTag(bookID: book.id, name: "虚构退款保留标签")
    let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 800, accountID: cash.id,
                              category: category.name, note: "虚构所选原支出", bookID: book.id,
                              categoryID: category.id, tagIDs: [tag.id], createdAt: date, updatedAt: date)
    let partial = LedgerEntry(date: refundDate, kind: .refund, amountMinor: 200, accountID: cash.id,
                              sourceExpenseID: expense.id, category: "退款", note: "虚构跨年退款", bookID: book.id,
                              createdAt: date, updatedAt: date)
    let second = LedgerEntry(date: refundDate, kind: .refund, amountMinor: 100, accountID: cash.id,
                             sourceExpenseID: expense.id, category: "退款", note: "虚构另笔退款", bookID: book.id,
                             createdAt: date, updatedAt: date)
    let history = LedgerEntry(date: date, kind: .expense, amountMinor: 150, accountID: cash.id,
                              category: category.name, note: "虚构未选历史报销", bookID: book.id, categoryID: category.id,
                              isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
    let historyRefund = LedgerEntry(date: date, kind: .refund, amountMinor: 150, accountID: cash.id,
                                    sourceExpenseID: history.id, category: "退款", note: "虚构历史退款", bookID: book.id,
                                    createdAt: date, updatedAt: date)
    let sameID = LedgerEntry(id: partial.id, date: date, kind: .income, amountMinor: 250, accountID: otherCash.id,
                             category: otherCategory.name, note: "虚构乙账同号流水", bookID: other.id,
                             categoryID: otherCategory.id, createdAt: date, updatedAt: date)
    let original = LedgerDocument(books: [book, other], accounts: [cash, otherCash], categories: [category, otherCategory],
                                  tags: [tag], entries: [expense, sameID, history, partial, historyRefund, second])
    let suite = "ApolloCost.RefundRemovalScope." + UUID().uuidString
    let preferences = UserDefaults(suiteName: suite)!
    defer { preferences.removePersistentDomain(forName: suite) }

    func fixture(_ name: String, document: LedgerDocument = original) throws -> (LedgerStore, LedgerPersistence, URL) {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        let url = directory.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: url)
        try persistence.save(document)
        return (LedgerStore(fileURL: url, preferences: preferences), persistence, url)
    }
    func displaysDerivedHistory(_ store: LedgerStore) -> Bool {
        store.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded
    }
    func without(_ ids: Set<UUID>) -> LedgerDocument {
        var expected = original
        expected.entries.removeAll { $0.bookID == book.id && ids.contains($0.id) }
        return expected
    }

    let (cancelStore, cancelDisk, cancelURL) = try fixture("cancel-all")
    try require(displaysDerivedHistory(cancelStore), "fixture projects history as refunded but keeps the raw pending state")
    try require(cancelStore.cancelReplicaRefunds(expenseID: expense.id) == nil, "cancel the selected expense's two refunds")
    try require(try cancelDisk.loadOrSeed() == without([partial.id, second.id]),
                "cancel must retain all other original rows, order and document data")
    try require(displaysDerivedHistory(cancelStore) && cancelStore.balanceMinor(for: cash.id) == 200,
                "cancel refreshes cash and preserves the derived history")
    let afterCancel = try Data(contentsOf: cancelURL)
    try require(cancelStore.cancelReplicaRefunds(expenseID: expense.id) == nil &&
                (try Data(contentsOf: cancelURL)) == afterCancel, "repeating an already completed cancel does not write")
    let reopened = LedgerStore(fileURL: cancelURL, preferences: preferences)
    try require(displaysDerivedHistory(reopened) && reopened.refundedMinor(for: expense.id) == 0 &&
                reopened.balanceMinor(for: cash.id) == 200, "reopen preserves the cancellation and current balance")

    let (deleteStore, deleteDisk, _) = try fixture("delete-one")
    deleteStore.pendingDeleteID = partial.id
    deleteStore.deletePendingEntry()
    try require(deleteStore.storageMessage == nil && deleteStore.pendingDeleteID == nil, "delete a single dated refund")
    try require(try deleteDisk.loadOrSeed() == without([partial.id]),
                "single refund deletion preserves another refund and the other book's same-ID row")
    try require(deleteStore.refundedMinor(for: expense.id) == 100 && deleteStore.balanceMinor(for: cash.id) == 300,
                "only the chosen refund's cash receipt is reversed")
    deleteStore.pendingDeleteID = expense.id
    deleteStore.deletePendingEntry()
    try require(try deleteDisk.loadOrSeed() == without([expense.id, partial.id, second.id]) &&
                deleteStore.balanceMinor(for: cash.id) == 1_000,
                "deleting the parent removes only its remaining dependent refund and restores cash")

    let (stale, _, staleURL) = try fixture("stale")
    let current = LedgerStore(fileURL: staleURL, preferences: preferences)
    let draft = current.makeDraft(kind: .expense)
    draft.amountText = "0.10"
    try require(current.save(draft) == nil, "a newer session adds an independent fictional expense")
    let winnerBytes = try Data(contentsOf: staleURL)
    try require(stale.cancelReplicaRefunds(expenseID: expense.id)?.contains("其他会话") == true &&
                (try Data(contentsOf: staleURL)) == winnerBytes && stale.refundedMinor(for: expense.id) == 300,
                "stale cancel is rejected without changing disk or the published draft")
    stale.pendingDeleteID = partial.id
    stale.deletePendingEntry()
    try require(stale.storageMessage?.contains("其他会话") == true &&
                (try Data(contentsOf: staleURL)) == winnerBytes && stale.refundedMinor(for: expense.id) == 300,
                "stale deletion is rejected without changing disk or the published draft")

    var duplicate = original
    duplicate.entries.append(expense)
    let (ambiguous, _, duplicateURL) = try fixture("ambiguous", document: duplicate)
    let duplicateBytes = try Data(contentsOf: duplicateURL)
    try require(ambiguous.cancelReplicaRefunds(expenseID: expense.id) != nil &&
                (try Data(contentsOf: duplicateURL)) == duplicateBytes,
                "cancel cannot select an ambiguous parent in the current book")
    ambiguous.pendingDeleteID = partial.id
    ambiguous.deletePendingEntry()
    try require(ambiguous.storageMessage != nil && (try Data(contentsOf: duplicateURL)) == duplicateBytes,
                "ambiguous refund parent blocks single-refund deletion without writing")
    print("PASS: \(checks) targeted refund removal checks")
 }

 @MainActor private static func verifyAggregationLimits(in root: URL) throws {
     var checks = 0
     func check(_ condition: Bool, _ label: String) {
         precondition(condition, label)
         checks += 1
     }

     let suite = "apollocost-refund-aggregation-" + UUID().uuidString
     let preferences = UserDefaults(suiteName: suite)!
     defer { preferences.removePersistentDomain(forName: suite) }
     var document = LedgerDocument.starter()
     document.accounts = Array(document.accounts.prefix(2))
     for index in document.accounts.indices {
         document.accounts[index].openingBalanceMinor = 0
         document.accounts[index].includesInAssets = false
     }
     let book = document.books[0].id
     let category = document.categories.first { $0.kind == .expense }!
     let refundCategory = LedgerCategory(bookID: book, name: "实验退款", kind: .refund)
     document.categories.append(refundCategory)
     let first = document.accounts[0].id, second = document.accounts[1].id
     let day = ISO8601DateFormatter().date(from: "2026-11-13T20:00:00Z")!
     let nextDay = day.addingTimeInterval(86_400)
     let end = nextDay.addingTimeInterval(86_400)
     let maxAmount = Int64.max
     let expense = LedgerEntry(date: day, kind: .expense, amountMinor: 100, accountID: first,
                               category: category.name, note: "实验原支出", bookID: book,
                               categoryID: category.id, createdAt: day, updatedAt: day)
     let refund = LedgerEntry(date: day, kind: .refund, amountMinor: maxAmount - 20, accountID: first,
                              sourceExpenseID: expense.id, category: refundCategory.name, note: "", bookID: book,
                              categoryID: refundCategory.id, createdAt: day, updatedAt: day)
     document.entries = [expense, refund]
     let path = root.appendingPathComponent("aggregation.json")
     try LedgerPersistence(fileURL: path).save(document)
     let store = LedgerStore(fileURL: path, preferences: preferences)
     store.selectBook(book)

     func saveRefund(_ amount: String, for source: UUID, in store: LedgerStore) -> String? {
         let draft = store.makeDraft(kind: .refund)
         draft.sourceExpenseID = source
         draft.accountID = second
         draft.date = nextDay
         draft.amountText = amount
         return store.save(draft)
     }

     let firstError = saveRefund("0.50", for: expense.id, in: store)
     check(firstError == nil, firstError ?? "Valid refund exceeds the linked group limit")
     check(store.exactRefundedMinor(for: expense.id) == Decimal(maxAmount) + 30, "Exact linked total")
     check(store.refundedMinor(for: expense.id) == maxAmount, "Bounded legacy projection")
     check(store.remainingRefundMinor(for: expense.id) == 0, "Fully refunded")
     check(store.remainingRefundMinor(for: expense.id, excluding: refund.id) == 50, "Editing excludes its own refund")
     let lastTotals = store.exactIncomeExpenseStatistics(from: nextDay, to: end)
     check(lastTotals.income == 50 && lastTotals.expense == 0, "Excess is attributed on refund date")
     check(store.budgetSpentMinor(for: day) == 0, "Refunds reduce budget spending to zero")
     let secondError = saveRefund("1.00", for: expense.id, in: store)
     check(secondError == nil, secondError ?? "Save refund creating excess above display integer range")
     let totals = store.exactIncomeExpenseStatistics(from: day, to: end)
     check(totals.income == Decimal(maxAmount) + 30 && totals.expense == 0, "Exact net and over-refund income")
     check(LedgerMoneyDisplayOptions().aggregateAmount(totals.income) == "¥92,233,720,368,547,758.37", "Exact aggregate text")
     check(LedgerMoneyDisplayOptions().aggregateAmount(-1) == "-¥0.01", "Signed minor amount text")
     check(store.balanceMinor(for: first) == maxAmount - 120 && store.balanceMinor(for: second) == 150, "Both cash balances remain exact")
     let persisted = try LedgerPersistence(fileURL: path).loadOrSeed()
     check(persisted.entries.count == 4 && persisted.entries.filter { $0.sourceExpenseID == expense.id }.count == 3, "No derived cash entries written")
     check(LedgerSearchEngine.summary(persisted.entries, document: persisted) == nil, "Search aggregate handles out-of-range amounts")
     check(LedgerStatisticsEngine.snapshot(document: persisted, scope: LedgerSearchFilter(),
                                           period: DateInterval(start: day, end: end), groupsParents: false) == nil,
           "Statistics aggregate handles out-of-range amounts")

     let claimPath = root.appendingPathComponent("claim.json")
     document.entries[0].isReimbursable = true
     document.entries[0].reimbursementStatus = .pending
     try LedgerPersistence(fileURL: claimPath).save(document)
     let claim = LedgerStore(fileURL: claimPath, preferences: preferences)
     claim.selectBook(book)
     let claimError = saveRefund("0.50", for: expense.id, in: claim)
     check(claimError == nil, claimError ?? "Save linked claim refund")
     let reloaded = LedgerStore(fileURL: claimPath, preferences: preferences)
     reloaded.selectBook(book)
     let settled = reloaded.entries.first { $0.id == expense.id }
     check(settled?.reimbursementStatus == .refunded && settled?.reimbursementAmountMinor == 0, "Reopened claim remains refunded")
     check(reloaded.exactRefundedMinor(for: expense.id) == Decimal(maxAmount) + 30, "Reopened linked sum remains exact")

     let grossPath = root.appendingPathComponent("gross.json")
     var largeExpense = expense
     largeExpense.amountMinor = maxAmount - 20
     let smallExpense = LedgerEntry(date: day, kind: .expense, amountMinor: 50, accountID: second,
                                    category: category.name, note: "", bookID: book, categoryID: category.id,
                                    createdAt: day, updatedAt: day)
     document.entries = [largeExpense, refund, smallExpense]
     try LedgerPersistence(fileURL: grossPath).save(document)
     let gross = LedgerStore(fileURL: grossPath, preferences: preferences)
     gross.selectBook(book)
     check(gross.exactIncomeExpenseStatistics(from: day, to: end).expense == 50, "Gross above limit nets down to 50 cents")
     check(gross.budgetSpentMinor(for: day) == 50, "Budget uses net spending before projecting")
     print("PASS: \(checks) isolated refund aggregation checks")
 }
}
