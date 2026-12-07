import Foundation
@main struct CrossChecks {
 @MainActor static func main() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("ApolloCross-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  var doc = LedgerDocument.starter(); doc.entries = []
  let book = doc.books[0].id
  var card = doc.accounts[0]; card.name="合成信用卡"; card.kind = .credit; card.typeIdentifier="信用卡"; card.creditLimitMinor=50000; card.openingBalanceMinor=0
  var bank = doc.accounts[1]; bank.name="合成储蓄卡"; bank.kind = .bank; bank.bankName="中国银行"; bank.openingBalanceMinor=100000
  doc.accounts=[card,bank]
  let category = doc.categories.first { $0.bookID == book && $0.kind == .expense && $0.name == "服饰" }!
  let prior = LedgerEntry(date: Date(), kind: .expense, amountMinor:10000, accountID:card.id, category:category.name, note:"已入账合成消费",bookID:book,categoryID:category.id)
  doc.entries=[prior]
  let url=root.appendingPathComponent("ledger.json"); try LedgerPersistence(fileURL:url).save(doc)
  let suiteName="ApolloCross."+UUID().uuidString; let prefs=UserDefaults(suiteName:suiteName)!
  defer { prefs.removePersistentDomain(forName:suiteName) }
  prefs.set(book.uuidString,forKey:"ApolloCost.activeBookID")
  let store=LedgerStore(fileURL:url,preferences:prefs)
  let draft=LedgerInstallmentPlanDraft(bookID:book,name:"合成100三期",creditAccountID:card.id,categoryID:category.id,principalMinor:10000,termCount:3,interestMinor:6,roundingMode:"floor-2dp-remainder-last",interestBookingMode:"period",interestCreditOccupancyMode:"period",firstPlannedAt:Date(),note:"交叉检查")
  precondition(store.createInstallmentPlan(draft,now:Date()) == nil)
  let plan=store.currentInstallmentPlans[0]
  precondition(plan.terms.map { $0.principalMinor + $0.interestMinor } == [3335,3335,3336])
  let availableBefore=store.estimatedCreditAvailableMinor(for:card.id)
  precondition(availableBefore == 30000 && store.balanceMinor(for:card.id) == -10000)
  for term in plan.terms { precondition(store.postInstallmentTerms(planID:plan.id,capturedTermIDs:[term.id],now:Date()) == nil) }
  let saved=try LedgerPersistence(fileURL:url).loadOrSeed()
  let new=saved.entries.filter { $0.id != prior.id }
  precondition(new.filter { $0.installmentComponent == .principal }.reduce(Int64(0)) { $0 + $1.amountMinor } == 10000)
  precondition(new.filter { $0.installmentComponent == .interest }.reduce(Int64(0)) { $0 + $1.amountMinor } == 6)
  let stats=store.incomeExpenseStatistics(from:.distantPast,to:.distantFuture)
  precondition(stats.expense == 20006 && store.balanceMinor(for:card.id) == -20006 && store.estimatedCreditAvailableMinor(for:card.id) == 29994)
  let reload=LedgerStore(fileURL:url,preferences:prefs)
  precondition(reload.balanceMinor(for:card.id) == -20006 && reload.estimatedCreditAvailableMinor(for:card.id) == store.estimatedCreditAvailableMinor(for:card.id))
  print("PASS consumption installment: payable 33.35/33.35/33.36; new principal 100.00 + interest 0.06; prior expense retained; total expense 200.06; credit and reopen agree; initial available \(String(describing:availableBefore))")
  let completedBytes = try Data(contentsOf:url)
  _ = store.postInstallmentTerms(planID:plan.id,capturedTermIDs:plan.terms.map(\.id),now:Date())
  let retryBytes = try Data(contentsOf:url)
  precondition(retryBytes == completedBytes)
  print("PASS completed installment retry leaves stored entries byte-exact")
  let transfer=reload.makeDraft(kind:.transfer); reload.selectTransferSourceAccount(bank.id,draft:transfer); transfer.toAccountID=card.id; transfer.amountText="100"; transfer.feeText="1"; transfer.feeAccountID=bank.id; transfer.note="A02 synthetic noncash repayment"
  let bytes=try Data(contentsOf:url);let bankBefore=reload.balanceMinor(for:bank.id);let cardBefore=reload.balanceMinor(for:card.id)
  if let error=reload.save(transfer) {
   let after = try Data(contentsOf:url)
   precondition(after == bytes)
   precondition(reload.balanceMinor(for:bank.id)==bankBefore && reload.balanceMinor(for:card.id)==cardBefore)
   print("OBSERVED noncash fee combination rejected atomically: \(error)")
  } else {
   precondition(reload.balanceMinor(for:bank.id)==bankBefore-10100 && reload.balanceMinor(for:card.id)==cardBefore+10000)
   let reopened=LedgerStore(fileURL:url,preferences:prefs)
   precondition(reopened.balanceMinor(for:bank.id)==bankBefore-10100 && reopened.balanceMinor(for:card.id)==cardBefore+10000)
   let postedBytes = try Data(contentsOf:url)
   let entry = reload.entries.first { $0.note == transfer.note && $0.kind == .transfer }!
   let invalid = reload.makeDraft(kind:.transfer,editing:entry.id)
   invalid.feeAccountID = UUID()
   precondition(reload.save(invalid) != nil)
   let rejectedBytes = try Data(contentsOf:url)
   precondition(postedBytes == rejectedBytes && reload.balanceMinor(for:bank.id)==bankBefore-10100 && reload.balanceMinor(for:card.id)==cardBefore+10000)
   let postedStats = reload.incomeExpenseStatistics(from:.distantPast,to:.distantFuture)
   precondition(postedStats.expense == 20106)
   reload.pendingDeleteID=entry.id; reload.deletePendingEntry()
   let final = LedgerStore(fileURL:url,preferences:prefs)
   precondition(final.balanceMinor(for:bank.id)==bankBefore && final.balanceMinor(for:card.id)==cardBefore)
   precondition(final.incomeExpenseStatistics(from:.distantPast,to:.distantFuture).expense == 20006)
   print("PASS noncash bank-to-credit principal 100 fee 1; failure atomicity; fee-only extra expense; deletion returns balances; reopen")
  }
 }
}
