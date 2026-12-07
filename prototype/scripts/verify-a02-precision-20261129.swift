import Foundation
@main @MainActor struct A02PrecisionChecks {
 static func main() throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("A02Precision-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer { try? FileManager.default.removeItem(at:root) }
  let book=LedgerBook(name:"合成A02")
  var bank=LedgerAccount(name:"合成储蓄卡",openingBalanceMinor:100000,bookID:book.id,kind:.bank)
  bank.bankName="中国银行"
  var hkd=LedgerAccount(name:"合成港币现金",openingBalanceMinor:100000,bookID:book.id,currencyCode:"HKD")
  hkd.assetValuationRate="0.85225192"
  var loan=LedgerAccount(name:"合成贷款",openingBalanceMinor:0,bookID:book.id,kind:.credit,creditLimitMinor:100000)
  loan.typeIdentifier="贷款"
  let category=LedgerCategory(bookID:book.id,name:"转账",kind:.transfer)
  let seed=LedgerDocument(books:[book],accounts:[bank,hkd,loan],categories:[category],tags:[],entries:[])
  var checks=0
  func check(_ value:Bool,_ label:String) { precondition(value,label);checks += 1 }
  for reverse in [false,true] {
   for (index,amount) in ["0.01","0.03","1.01","123.45"].enumerated() {
    let source=reverse ? hkd : bank, destination=reverse ? bank : hkd
    let input:Int64=[1,3,101,12345][index]
    let output:Int64=(reverse ? [1,3,86,10521] : [1,4,119,14485])[index]
    let url=root.appendingPathComponent("\(reverse)-\(index).json")
    try LedgerPersistence(fileURL:url).save(seed)
    let suiteName="A02Precision."+UUID().uuidString; let prefs=UserDefaults(suiteName:suiteName)!
    defer { prefs.removePersistentDomain(forName:suiteName) }
    prefs.set(book.id.uuidString,forKey:"ApolloCost.activeBookID")
    let store=LedgerStore(fileURL:url,preferences:prefs)
    let d=store.makeDraft(kind:.transfer);store.selectTransferSourceAccount(source.id,draft:d);d.toAccountID=destination.id;d.amountText=amount;d.note="合成反向精度"
    check(store.save(d)==nil,"supported noncash transfer saves")
    let e=store.entries.first { $0.kind == .transfer }!
    check(e.foreignTransfer?.destinationAmountMinor==output,"hardcoded independent decimal expected destination")
    check(store.balanceMinor(for:source.id)==100000-input && store.balanceMinor(for:destination.id)==100000+output,"native balances exact")
    let bytes=try Data(contentsOf:url)
    let bad=store.makeDraft(kind:.transfer,editing:e.id);bad.feeText="0.01";bad.feeAccountID=bank.id
    check(store.save(bad) != nil,"foreign noncash fee remains unsupported")
    let afterFee=try Data(contentsOf:url)
    check(afterFee==bytes && store.balanceMinor(for:source.id)==100000-input && store.balanceMinor(for:destination.id)==100000+output,"fee rejection preserves bytes and balances")
    let loanDraft=store.makeDraft(kind:.transfer);store.selectTransferSourceAccount(loan.id,draft:loanDraft);loanDraft.toAccountID=hkd.id;loanDraft.amountText="1"
    check(store.save(loanDraft) != nil,"loan endpoint draft remains unsupported")
    let afterLoan=try Data(contentsOf:url)
    check(afterLoan==bytes,"loan rejection leaves successful transfer untouched")
    let reload=LedgerStore(fileURL:url,preferences:prefs)
    check(reload.balanceMinor(for:source.id)==100000-input && reload.balanceMinor(for:destination.id)==100000+output,"reopen preserves rounded native balances")
   }
  }
  print("PASS: \(checks) new A02 precision and unsupported endpoint atomicity checks")
 }
}
