import Foundation

@main struct CloseDeleteVerification {
 @MainActor static func main() throws {
  let input=URL(fileURLWithPath:CommandLine.arguments[1])
  let root=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
  let fm=FileManager.default
  guard !fm.fileExists(atPath:root.path) else { fatalError("Result directory must be new") }
  try fm.createDirectory(at:root,withIntermediateDirectories:true)
  let baselineBytes=try Data(contentsOf:input)
  let decoder=JSONDecoder();decoder.dateDecodingStrategy = .iso8601
  let baseline=try decoder.decode(LedgerDocument.self,from:baselineBytes)
  let plan=baseline.installmentPlans!.first!
  let cardID=plan.creditAccountID, bookID=plan.bookID
  let cashID=UUID(uuidString:"BABB607F-142D-46F4-B3B4-95F05115A3F1")!
  let otherBook=baseline.books.first { $0.id != bookID }!.id
  let now=Date(timeIntervalSince1970:1795977400)
  let pending=plan.terms.filter { !$0.isPosted }.map(\.id)
  var passed=[String]()
  func check(_ ok: @autoclosure () -> Bool,_ name:String) {
   guard ok() else { fputs("FAIL: \(name)\n",stderr);exit(1) }
   passed.append(name);print("PASS: \(name)")
  }
  func fork(_ name:String,_ bytes:Data) throws -> (LedgerStore,URL,LedgerFilePreferences) {
   let dir=root.appendingPathComponent(name,isDirectory:true)
   try fm.createDirectory(at:dir,withIntermediateDirectories:true)
   let url=dir.appendingPathComponent("ledger.json");try bytes.write(to:url)
   let prefs=try LedgerFilePreferences(fileURL:dir.appendingPathComponent("ledger.preferences.json"))
   let store=LedgerStore(fileURL:url,preferences:prefs);store.selectBook(bookID)
   return (store,url,prefs)
  }
  func disk(_ url:URL) throws -> LedgerDocument { try LedgerPersistence(fileURL:url).loadOrSeed() }
  let (store,url,prefs)=try fork("close-and-keep",baselineBytes)
  check(store.activeBookID==bookID && pending.count==2,"fixture is active B with exactly two pending terms")
  check(store.balanceMinor(for:cardID)==(-4202) && store.estimatedCreditAvailableMinor(for:cardID)==39798,"before close: debt42.02 and available397.98")
  check(store.balanceMinor(for:cashID)==9145,"before close: cash91.45")
  let stale=store.closePendingInstallmentTerms(planID:plan.id,bookID:bookID,capturedTermIDs:[pending[0]],now:now)
  let afterStale=try Data(contentsOf:url)
  check(stale != nil && afterStale==baselineBytes && store.currentInstallmentPlans[0]==plan,"stale subset confirmation rejected without disk or memory writes")
  let wrong=store.closePendingInstallmentTerms(planID:plan.id,bookID:otherBook,capturedTermIDs:pending,now:now)
  let afterWrong=try Data(contentsOf:url)
  check(wrong != nil && afterWrong==baselineBytes,"wrong book close rejected atomically")
  let closed=store.closePendingInstallmentTerms(planID:plan.id,bookID:bookID,capturedTermIDs:pending,now:now)
  check(closed==nil,"direct close succeeds for exact pending tail")
  let completed=try disk(url);let completedBytes=try Data(contentsOf:url)
  check(completed.entries==baseline.entries,"direct close retains all18 entries exactly")
  check(completed.installmentPlans![0].terms[0]==plan.terms[0],"actual first term remains identical")
  check(completed.installmentPlans![0].terms.filter { $0.closedWithoutPostingAt != nil }.count==2,"only pending two terms receive close markers")
  check(completed.installmentPlans![0].terms.dropFirst().allSatisfy { $0.postedPrincipalEntryID==nil && $0.postedInterestEntryID==nil },"closed periods have no invented owner entry IDs")
  check(store.balanceMinor(for:cardID)==(-4202) && store.balanceMinor(for:cashID)==9145,"direct close changes neither credit balance nor cash")
  check(store.estimatedCreditAvailableMinor(for:cardID)==45798,"direct close releases60 reserved principal: available457.98")
  let repeatClose=store.closePendingInstallmentTerms(planID:plan.id,bookID:bookID,capturedTermIDs:pending,now:now)
  let afterRepeat=try Data(contentsOf:url)
  check(repeatClose != nil && afterRepeat==completedBytes,"repeated old confirmation rejected with bytes unchanged")
  let repost=store.postInstallmentTerms(planID:plan.id,capturedTermIDs:[pending[0]],now:now)
  let afterRepost=try Data(contentsOf:url)
  check(repost != nil && afterRepost==completedBytes,"closed period cannot be posted later")
  let reopen=LedgerStore(fileURL:url,preferences:prefs);reopen.selectBook(bookID)
  check(reopen.currentInstallmentPlans[0]==completed.installmentPlans![0] && reopen.estimatedCreditAvailableMinor(for:cardID)==45798,"reopened Store retains closed markers and released credit")
  let premature=store.deleteArchivedInstallmentPlanKeepingBills(planID:plan.id,bookID:bookID)
  let afterPremature=try Data(contentsOf:url)
  check(premature != nil && afterPremature==completedBytes,"keep-bills deletion refuses unarchived plan")
  check(store.setInstallmentPlanArchived(planID:plan.id,bookID:bookID,archived:true,now:now)==nil,"directly closed plan can be archived")
  let archived=try disk(url);let archivedBytes=try Data(contentsOf:url)
  check(archived.entries==baseline.entries,"archive retains all18 entries")
  let keepError=store.deleteArchivedInstallmentPlanKeepingBills(planID:plan.id,bookID:bookID)
  check(keepError==nil,"archived plan can be removed while keeping bills")
  let kept=try disk(url)
  check(kept.installmentPlans?.isEmpty != false && kept.entries.count==18,"keep-bills removal deletes only plan, retains18 IDs")
  let ownerIDs=Set(baseline.entries.filter { $0.installmentPlanID==plan.id }.map(\.id))
  check(ownerIDs.count==2,"fixture has only two actual owner bills")
  check(kept.entries.filter { !ownerIDs.contains($0.id) }==baseline.entries.filter { !ownerIDs.contains($0.id) },"other16 entries remain exactly unchanged")
  for old in baseline.entries where ownerIDs.contains(old.id) {
   let actual=kept.entries.first { $0.id==old.id }!
   var expected=old
   expected.installmentPlanID=nil;expected.installmentTermID=nil;expected.installmentComponent=nil
   expected.retainedInstallmentContext=actual.retainedInstallmentContext
   check(actual==expected && actual.retainedInstallmentContext != nil,"retained bill preserves all fields except detach/context: \(old.id)")
   let expectedContext=LedgerInstallmentRetainedContext(planName:"合成消费分期90-编辑后三期",sequence:1,termCount:3,component:old.installmentComponent!)
   check(actual.retainedInstallmentContext==expectedContext,"retained context preserves plan name, first of three and component: \(old.id)")
   check(actual.isInstallmentInterest==(old.installmentComponent == .interest),"detached interest classification stays correct: \(old.id)")
  }
  check(store.balanceMinor(for:cardID)==(-4202) && store.estimatedCreditAvailableMinor(for:cardID)==45798,"keep-bills deletion retains debt and available credit")
  let keptReopen=LedgerStore(fileURL:url,preferences:prefs);keptReopen.selectBook(bookID)
  check(keptReopen.currentInstallmentPlans.isEmpty && keptReopen.balanceMinor(for:cardID)==(-4202),"keep-bills deletion survives Store reopen")
  let (cascade,cascadeURL,cascadePrefs)=try fork("delete-plan-and-bills",archivedBytes)
  check(cascade.deleteInstallmentPlan(plan.id)==nil,"cascade deletion succeeds from archived closed plan")
  let removed=try disk(cascadeURL)
  check(removed.installmentPlans?.isEmpty != false && removed.entries.count==16,"cascade removes plan and only two actual owner bills")
  check(removed.entries==baseline.entries.filter { !ownerIDs.contains($0.id) },"cascade leaves all unrelated16 fields unchanged")
  check(cascade.balanceMinor(for:cardID)==(-1200) && cascade.estimatedCreditAvailableMinor(for:cardID)==48800 && cascade.balanceMinor(for:cashID)==9145,"cascade rolls back30.02 actual debt, available488, cash91.45")
  let cascadeReopen=LedgerStore(fileURL:cascadeURL,preferences:cascadePrefs);cascadeReopen.selectBook(bookID)
  check(cascadeReopen.currentInstallmentPlans.isEmpty && cascadeReopen.balanceMinor(for:cardID)==(-1200),"cascade deletion survives Store reopen")
  let (failing,failureURL,_)=try fork("failure-parent",baselineBytes)
  let beforeFailurePlans=failing.currentInstallmentPlans;let beforeFailureEntries=failing.entries
  let parent=failureURL.deletingLastPathComponent();let retained=root.appendingPathComponent("failure-parent-retained",isDirectory:true)
  try fm.moveItem(at:parent,to:retained);try Data("synthetic path obstruction".utf8).write(to:parent)
  let failedClose=failing.closePendingInstallmentTerms(planID:plan.id,bookID:bookID,capturedTermIDs:pending,now:now)
  let savedOriginal=try Data(contentsOf:retained.appendingPathComponent("ledger.json"))
  check(failedClose != nil && failing.currentInstallmentPlans==beforeFailurePlans && failing.entries==beforeFailureEntries,"failed publication leaves in-memory plan and entries unchanged")
  check(savedOriginal==baselineBytes,"failed publication preserves original disk bytes in retained synthetic directory")
  let sourceAfter=try Data(contentsOf:input)
  check(sourceAfter==baselineBytes,"read-only source fixture stays byte identical")
  let result:[String:Any] = ["passed":passed.count,"checks":passed,"scope":"Store-only synthetic direct-close/delete/reopen, not native UI","directCloseAvailableMinor":45798,"keepBillEntries":18,"cascadeEntries":16]
  try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("results.json"))
  print("PASS: \(passed.count) direct-close/delete Store assertions")
 }
}
