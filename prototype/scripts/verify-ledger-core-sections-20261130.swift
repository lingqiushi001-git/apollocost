import Foundation

@main struct CoreSectionVerification {
 static func main() throws {
  let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
  let fm=FileManager.default
  guard !fm.fileExists(atPath:root.path) else { fatalError("Use a new result directory") }
  try fm.createDirectory(at:root,withIntermediateDirectories:true)
  let encoder=JSONEncoder();encoder.dateEncodingStrategy = .iso8601;encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
  let now=Date(timeIntervalSince1970:1795978100)
  let book=LedgerBook(name:"合成格式兼容账本")
  let cash=LedgerAccount(name:"现金",openingBalanceMinor:10000,bookID:book.id,kind:.cash)
  let category=LedgerDocument.defaultCategories(bookID:book.id).first { $0.name=="餐饮" && $0.kind == .expense }!
  let entry=LedgerEntry(date:now,kind:.expense,amountMinor:123,accountID:cash.id,category:category.name,note:"合成旧版保留1.23",bookID:book.id,categoryID:category.id,createdAt:now,updatedAt:now)
  func fixture(_ version:Int) -> LedgerDocument {
   var document=LedgerDocument(schemaVersion:version,books:[book],accounts:[cash],categories:[category],tags:[],entries:[entry])
   if version>=29 { document.screenshotImportReceipts=[LedgerScreenshotImportReceipt(imageHash:String(repeating:"a",count:64),recognitionHash:String(repeating:"b",count:64),bookID:book.id,rowCount:1,confirmedRows:[0])] }
   return document
  }
  let decoder=JSONDecoder();decoder.dateDecodingStrategy = .iso8601
  var passed=[String](),failed=[String]()
  func check(_ ok:Bool,_ name:String) {
   print("\(ok ? "PASS" : "FAIL"): \(name)");fflush(stdout)
   if ok { passed.append(name) } else { failed.append(name) }
  }
  func write(_ label:String,_ bytes:Data) throws -> URL {
   let dir=root.appendingPathComponent(label,isDirectory:true);try fm.createDirectory(at:dir,withIntermediateDirectories:true)
   let url=dir.appendingPathComponent("ledger.json");try bytes.write(to:url);return url
  }
  for version in 5...43 {
   let doc=fixture(version);let bytes=try encoder.encode(doc);let url=try write("valid-v\(version)",bytes)
   let loaded=try LedgerPersistence(fileURL:url).loadOrSeed()
   let expected=try decoder.decode(LedgerDocument.self,from:bytes)
   check(loaded==expected && loaded.entries[0].id==entry.id && loaded.entries[0].amountMinor==123,"complete v\(version) base ledger preserves version, IDs and1.23 entry")
   check(try Data(contentsOf:url)==bytes,"complete v\(version) read does not rewrite bytes")
  }
  for version in 1...4 {
   var object=try JSONSerialization.jsonObject(with:encoder.encode(fixture(version))) as! [String:Any]
   object.removeValue(forKey:"tags")
   let bytes=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]);let url=try write("legacy-v\(version)-no-tags",bytes)
   let loaded=try LedgerPersistence(fileURL:url).loadOrSeed()
   let expected=try decoder.decode(LedgerDocument.self,from:bytes)
   check(loaded.schemaVersion==5 && loaded.entries==expected.entries && loaded.accounts==expected.accounts && loaded.entries[0].amountMinor==123,"legacy v\(version) optional-section compatibility migrates without changing amount or IDs")
   let backupFiles=try fm.contentsOfDirectory(at:url.deletingLastPathComponent(),includingPropertiesForKeys:nil).filter { $0.lastPathComponent.contains(".pre-v\(version)-") }
   let backupBytes=try backupFiles.first.map { try Data(contentsOf:$0) }
   check(backupFiles.count==1 && backupBytes==bytes,"legacy v\(version) migration keeps exact original backup")
   let migrated=try Data(contentsOf:url);let again=try LedgerPersistence(fileURL:url).loadOrSeed()
   let reopenedBytes=try Data(contentsOf:url)
   check(again==loaded && reopenedBytes==migrated,"legacy v\(version) reopen does not remigrate")
  }
  let validObject=try JSONSerialization.jsonObject(with:encoder.encode(fixture(43))) as! [String:Any]
  for key in ["books","accounts","categories","tags","entries"] {
   for mode in ["missing","null","wrong-type"] {
    var object=validObject
    if mode=="missing" { object.removeValue(forKey:key) }
    else if mode=="null" { object[key]=NSNull() }
    else { object[key]=["unexpected":"dictionary"] }
    let bytes=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]);let url=try write("invalid-v43-\(key)-\(mode)",bytes)
    var rejected=false
    do { let accepted=try LedgerPersistence(fileURL:url).loadOrSeed(); print("OBSERVED accepted \(key)/\(mode), entries=\(accepted.entries.count)") } catch { rejected=true }
    check(rejected,"v43 \(key) \(mode) is rejected instead of defaulting to empty data")
    let items=try fm.contentsOfDirectory(at:url.deletingLastPathComponent(),includingPropertiesForKeys:nil)
    check((try Data(contentsOf:url))==bytes && items.count==1,"v43 \(key) \(mode) leaves original bytes and directory unchanged")
   }
  }
  for version in [0,44] {
   let bytes=try encoder.encode(fixture(version));let url=try write("unsupported-v\(version)",bytes)
   var rejected=false
   do { _ = try LedgerPersistence(fileURL:url).loadOrSeed() } catch { rejected=true }
   let rejectedBytes=try Data(contentsOf:url)
   check(rejected && rejectedBytes==bytes,"unsupported v\(version) is rejected without rewrite")
  }
  let result:[String:Any] = ["passed":passed.count,"failed":failed.count,"passLabels":passed,"failLabels":failed,"scope":"base ledger core-section compatibility across1...43; no claim of all historical feature combinations"]
  try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("results.json"))
  print("SUMMARY passed=\(passed.count) failed=\(failed.count)")
  if !failed.isEmpty { exit(1) }
 }
}
