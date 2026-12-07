import Foundation

final class IsolatedRegressionPreferences: LedgerPreferenceStorage {
    var values: [String: Any] = [:]
    var lastErrorMessage: String? { nil }
    func object(forKey key: String) -> Any? { values[key] }
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        for key in removing { values.removeValue(forKey: key) }
        for (key, value) in updates { values[key] = value }
        return true
    }
}


@main @MainActor enum ForeignTransferChecks {
    static func main() throws {
        let testPrefs = IsolatedRegressionPreferences()
        var count = 0
        func check(_ value: @autoclosure () -> Bool, _ name: String) { precondition(value(), name); count += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-foreign-transfer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = LedgerBook(name: "实验跨币种"), other = LedgerBook(name: "实验保留本")
        var cash = LedgerAccount(name: "实验人民币A", openingBalanceMinor: 99800, bookID: book.id)
        cash.includesInAssets = false
        var untouched = LedgerAccount(name: "实验人民币B", openingBalanceMinor: 50300, bookID: book.id)
        untouched.includesInAssets = false
        var usd = LedgerAccount(name: "实验美元现金", openingBalanceMinor: 0, bookID: book.id, currencyCode: "USD")
        usd.assetValuationRate = "6.68254338"
        let category = LedgerCategory(bookID: book.id, name: "转账", kind: .transfer)
        let date = Date(timeIntervalSince1970: 1794596400)
        let sentinel = LedgerEntry(date: date, kind: .income, amountMinor: 777, category: "实验保留收入", note: "实验保留", bookID: other.id)
        let seed = LedgerDocument(books: [book,other], accounts: [cash,untouched,usd], categories: [category], tags: [], entries: [sentinel])
        let path = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: path).save(seed)
        let initial = try Data(contentsOf: path), persistedSeed = try LedgerPersistence(fileURL: path).loadOrSeed()
        let store = LedgerStore(fileURL: path, preferences: testPrefs); store.selectBook(book.id)
        check(store.storageMessage == nil && (try? Data(contentsOf:path)) == initial, "reading legacy v5 never migrates or mutates")
        check(LedgerCurrency.reciprocalRate("6.68254338") == "0.14964362", "CG inverse quote exact eight decimals")
        for bad in ["", "0", "-1", "nan", "1e2", "1.12345678901"] {
            check(LedgerCurrency.reciprocalRate(bad) == nil, "inverse rejects malformed quote " + bad)
        }
        func draft(_ target: LedgerStore, amount: String = "2") -> EntryDraft {
            let result = target.makeDraft(kind: .transfer)
            result.fromAccountID = cash.id; result.toAccountID = usd.id
            result.amountText = amount; result.date = date; result.category = category.name
            result.note = "实验跨币种CG"
            return result
        }
        check(store.save(draft(store)) == nil, "CG CNY2 to USD saves")
        let entry = store.entries.first { $0.note == "实验跨币种CG" }!
        check(entry.amountMinor == 200 && entry.currencyCode == "CNY" && entry.originalAmountMinor == nil && entry.exchangeRate == nil, "base principal remains CNY2, distinct from foreign leg")
        check(entry.foreignTransfer == LedgerForeignTransfer(destinationCurrencyCode:"USD",destinationAmountMinor:30,destinationRate:"0.14964362"), "rounded USD0.30 leg and quote preserved")
        check(store.balanceMinor(for:cash.id) == 99600 && store.balanceMinor(for:usd.id) == 30 && store.balanceMinor(for:untouched.id) == 50300, "both cash legs post once; sentinel cash untouched")
        check(store.assetBalanceMinor(for:usd.id) == 200 && store.totalBalanceMinor == 200, "CG native thirty cents valued at CNY2")
        let summary = LedgerSearchEngine.summary(store.entries, document: try LedgerPersistence(fileURL:path).loadOrSeed())!
        check(summary.expense == 0 && summary.income == 0, "transfer does not manufacture income or expense")
        let first = try LedgerPersistence(fileURL:path).loadOrSeed()
        check(first.schemaVersion == 9, "only writing foreign transfer promotes document to v9")
        check(first.accounts == persistedSeed.accounts && first.books == persistedSeed.books && first.categories == persistedSeed.categories && first.tags == persistedSeed.tags && first.entries.contains(sentinel), "all metadata and unrelated record fields exact")
        check((try? FileManager.default.contentsOfDirectory(atPath:root.path).contains{$0.contains("before-foreign-transfer")}) == true, "promotion creates recovery backup")
        let edit = store.makeDraft(kind:.transfer, editing:entry.id); edit.amountText="3"
        check(store.save(edit) == nil, "CG inline principal edit2 to3")
        let edited = store.entries.first{$0.id==entry.id}!
        check(edited.amountMinor == 300 && edited.foreignTransfer?.destinationAmountMinor == 45 && edited.foreignTransfer?.destinationRate == "0.14964362", "CNY3 credits USD0.45 using saved quote")
        check(store.balanceMinor(for:cash.id) == 99500 && store.balanceMinor(for:usd.id) == 45, "editing replaces old legs without double posting")
        check(store.assetBalanceMinor(for:usd.id) == 301 && store.totalBalanceMinor == 301, "CG one-cent valuation difference preserved CNY3.01")
        check(store.accountLedgerRows(usd.id).first?.change == 45 && store.accountLedgerRows(usd.id).first?.balance == 45 && store.accountFlowTotal(store.accountLedgerRows(usd.id),incoming:true) == 45, "native account day and total flow uses USD0.45")
        check(store.accountLedgerRows(cash.id).first?.change == -300, "source account flow uses CNY3")
        let note = store.makeDraft(kind:.transfer,editing:entry.id);note.note="实验独立转账备注"
        check(store.save(note) == nil && store.entries.first{$0.id==entry.id}?.foreignTransfer == edited.foreignTransfer, "note edit preserves native quote and legs")
        let saved = try LedgerPersistence(fileURL:path).loadOrSeed(), bytes = try Data(contentsOf:path)
        let restart = LedgerStore(fileURL: path, preferences: testPrefs);restart.selectBook(book.id)
        check(restart.storageMessage == nil && restart.entries == saved.entries.filter{$0.bookID==book.id} && restart.balanceMinor(for:usd.id)==45 && (try? Data(contentsOf:path))==bytes, "restart byte-preserving with valid v9 transfer")
        check(restart.batchUpdateCurrency(entryIDs:[entry.id],currencyCode:"USD",rate:"6.68254338") != nil && (try? Data(contentsOf:path))==bytes, "unobserved batch mutation of foreign transfer protected")
        let changeKind=restart.makeDraft(kind:.transfer,editing:entry.id);changeKind.kind = .income
        check(restart.save(changeKind) != nil && (try? Data(contentsOf:path))==bytes, "foreign transfer cannot silently become income")
        let invalidDrafts: [(String,(EntryDraft)->Void)] = [
            ("fee",{$0.feeText="1";$0.feeAccountID=cash.id}),
            ("discount",{$0.discountText="1";$0.discountAccountID=cash.id}),
            ("tags",{$0.tagIDs=[UUID()]}), ("images",{$0.imageSelection=[.file(URL(fileURLWithPath:"/tmp/fictional-unsupported.png"))]}),
            ("income exclusion",{$0.excludeFromIncomeExpense=true}), ("budget exclusion",{$0.excludeFromBudget=true}),
            ("reverse direction",{$0.fromAccountID=usd.id;$0.toAccountID=cash.id}),
            ("foreign principal",{$0.currencyCode="USD";$0.exchangeRate="6.68254338"}),
            ("zero native rounding",{$0.amountText="0.01"}), ("zero principal",{$0.amountText="0"}),
            ("overflow",{$0.amountText="92233720368547758.08"})
        ]
        for (name, mutate) in invalidDrafts {
            let candidate=draft(restart);mutate(candidate)
            let before=try Data(contentsOf:path), rows=restart.entries, cats=restart.categories
            check(restart.save(candidate) != nil, "unobserved or invalid draft rejects "+name)
            check((try? Data(contentsOf:path))==before && restart.entries==rows && restart.categories==cats, "failed draft leaves all rows and categories exact "+name)
        }
        check(restart.batchMoveRecords(entryIDs:[entry.id],to:other.id) != nil && (try? Data(contentsOf:path))==bytes,"unobserved cross-book move stays protected")
        let corruptions: [(String,(inout LedgerDocument,Int)->Void)] = [
            ("legacy schema",{d,_ in d.schemaVersion=8}),
            ("wrong native amount",{d,i in d.entries[i].foreignTransfer?.destinationAmountMinor=46}),
            ("zero native",{d,i in d.entries[i].foreignTransfer?.destinationAmountMinor=0}),
            ("bad quote",{d,i in d.entries[i].foreignTransfer?.destinationRate="bad"}),
            ("wrong currency",{d,i in d.entries[i].foreignTransfer?.destinationCurrencyCode="HKD"}),
            ("HKD destination cannot use USD marker",{d,_ in d.accounts[2].currencyCode="HKD"}),
            ("wrong kind",{d,i in d.entries[i].kind = .income}),
            ("missing source",{d,i in d.entries[i].fromAccountID=UUID()}),
            ("missing destination",{d,i in d.entries[i].toAccountID=UUID()}),
            ("loan source",{d,_ in d.accounts[0].kind = .loan}),
            ("crossbook source",{d,_ in d.accounts[0].bookID = other.id}),
            ("crossbook destination",{d,_ in d.accounts[2].bookID = other.id}),
            ("fee metadata",{d,i in d.entries[i].feeMinor=1}),
            ("foreign original",{d,i in d.entries[i].originalAmountMinor=300}),
            ("synthetic location",{d,i in d.entries[i].location=LedgerLocation(latitude:"0",longitude:"0",label:"实验位置")}),
            ("cross-book refund",{d,i in d.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,sourceExpenseID:d.entries[i].id,category:"实验退款",note:"实验",bookID:other.id))})
        ]
        for (name, mutate) in corruptions {
            var broken=saved;let index=broken.entries.firstIndex{$0.id==entry.id}!;mutate(&broken,index)
            let badPath=root.appendingPathComponent(UUID().uuidString+".json");try LedgerPersistence(fileURL:badPath).save(broken);let before=try Data(contentsOf:badPath)
            var rejected=false;do { _ = try LedgerPersistence(fileURL:badPath).loadOrSeed() } catch { rejected=true }
            check(rejected && (try? Data(contentsOf:badPath))==before,"malformed stored foreign transfer fails without rewriting "+name)
        }
        var overflowSeed=seed;overflowSeed.accounts[0].openingBalanceMinor = -Int64.max + 100
        let overflowPath=root.appendingPathComponent("cash-overflow.json");try LedgerPersistence(fileURL:overflowPath).save(overflowSeed)
        let overflowStore=LedgerStore(fileURL: overflowPath, preferences: testPrefs);overflowStore.selectBook(book.id);let overflowBytes=try Data(contentsOf:overflowPath)
        check(overflowStore.save(draft(overflowStore)) != nil && (try? Data(contentsOf:overflowPath))==overflowBytes && overflowStore.balanceMinor(for:usd.id)==0,"actual source cash overflow rejects before posting foreign credit")
        var failureSeed=seed;failureSeed.schemaVersion=9
        let failPath=root.appendingPathComponent("failure.json");try LedgerPersistence(fileURL:failPath).save(failureSeed)
        let failing=LedgerStore(fileURL: failPath, preferences: testPrefs);failing.selectBook(book.id);let oldRows=failing.entries,oldCategories=failing.categories
        try FileManager.default.removeItem(at:failPath);try FileManager.default.createDirectory(at:failPath,withIntermediateDirectories:false)
        check(failing.save(draft(failing)) != nil && failing.entries==oldRows && failing.categories==oldCategories && failing.balanceMinor(for:cash.id)==99800 && failing.balanceMinor(for:usd.id)==0,"failed persistence rolls back both legs and metadata")
        restart.pendingDeleteID=entry.id;restart.deletePendingEntry()
        check(restart.balanceMinor(for:cash.id)==99800 && restart.balanceMinor(for:usd.id)==0 && restart.entries.isEmpty,"deleting own transfer restores both endpoints")
        let clean=try LedgerPersistence(fileURL:path).loadOrSeed()
        check(clean.schemaVersion==9 && clean.accounts==persistedSeed.accounts && clean.categories==persistedSeed.categories && clean.entries==[sentinel],"cleanup preserves schema and all original objects")
        // CX reverse direction: USD original debit and CNY destination/base credit.
        var reverseSeed = seed;reverseSeed.accounts[2].assetValuationRate = "6.68675952"
        let reversePath = root.appendingPathComponent("CX-reverse.json")
        try LedgerPersistence(fileURL:reversePath).save(reverseSeed)
        let reverseBaseline = try LedgerPersistence(fileURL:reversePath).loadOrSeed()
        let reverseStore = LedgerStore(fileURL: reversePath, preferences: testPrefs);reverseStore.selectBook(book.id)
        func reverseDraft(_ target: LedgerStore, amount: String = "2") -> EntryDraft {
            let d = target.makeDraft(kind:.transfer);target.selectTransferSourceAccount(usd.id,draft:d)
            d.toAccountID = untouched.id;d.amountText = amount;d.date = date;d.category = category.name;d.note = "实验反向外币CX"
            return d
        }
        let reverse = reverseDraft(reverseStore)
        check(reverse.currencyCode == "USD" && reverse.exchangeRate == "6.68675952", "CX selecting USD source selects nominal currency and snapshot")
        check(reverseStore.save(reverse) == nil, "CX USD2 to CNY saves")
        let reverseEntry = reverseStore.entries.first { $0.note == reverse.note }!
        check(reverseEntry.currencyCode == "USD" && reverseEntry.originalAmountMinor == 200 && reverseEntry.amountMinor == 1337 && reverseEntry.exchangeRate == "6.68675952", "CX exact original/base/rate triple")
        check(reverseEntry.foreignTransfer == LedgerForeignTransfer(destinationCurrencyCode:"CNY",destinationAmountMinor:1337,destinationRate:"6.68675952"), "CX explicit foreign endpoint marker retains destination snapshot")
        check(reverseStore.balanceMinor(for:usd.id) == -200 && reverseStore.balanceMinor(for:untouched.id) == 51637 && reverseStore.balanceMinor(for:cash.id) == 99800 && reverseStore.totalBalanceMinor == -1337, "CX both legs and independent USD valuation match source")
        check(reverseStore.accountLedgerRows(usd.id).first?.change == -200 && reverseStore.accountFlowTotal(reverseStore.accountLedgerRows(usd.id),incoming:false) == 200, "CX source native row and total USD2")
        check(reverseStore.accountLedgerRows(untouched.id).first?.change == 1337, "CX CNY destination row13.37")
        let reverseEdit = reverseStore.makeDraft(kind:.transfer,editing:reverseEntry.id);reverseEdit.amountText = "3"
        check(reverseEdit.currencyCode == "USD" && reverseEdit.exchangeRate == "6.68675952" && reverseStore.save(reverseEdit) == nil, "CX edit retains nominal USD and saved quote")
        let reverseSaved = try LedgerPersistence(fileURL:reversePath).loadOrSeed()
        check(reverseSaved.entries.first { $0.id == reverseEntry.id }?.foreignTransfer?.showsBaseReference == nil && reverseSaved.entries.first { $0.id == reverseEntry.id }?.exchangeRate == "6.68675952", "CX edit preserves quote without inventing a global presentation flag")
        check(reverseStore.balanceMinor(for:usd.id) == -300 && reverseStore.balanceMinor(for:untouched.id) == 52306 && reverseStore.totalBalanceMinor == -2006, "CX replaces legs with USD3/CNY20.06 once")
        check(reverseSaved.accounts == reverseBaseline.accounts && reverseSaved.categories == reverseBaseline.categories && reverseSaved.books == reverseBaseline.books && reverseSaved.entries.contains(sentinel), "CX all unrelated fields exact")
        let reverseBytes = try Data(contentsOf:reversePath)
        let reverseReload = LedgerStore(fileURL: reversePath, preferences: testPrefs);reverseReload.selectBook(book.id)
        check(reverseReload.storageMessage == nil && reverseReload.balanceMinor(for:usd.id) == -300 && (try? Data(contentsOf:reversePath)) == reverseBytes, "CX valid restart preserves bytes and both currencies")
        check(reverseReload.batchUpdateCurrency(entryIDs:[reverseEntry.id],currencyCode:"CNY",rate:"1") != nil && reverseReload.batchMoveRecords(entryIDs:[reverseEntry.id],to:other.id) != nil && (try? Data(contentsOf:reversePath)) == reverseBytes, "CX unobserved batch currency/book mutations remain protected")
        for (name, mutate) in [("fee",{(d:EntryDraft) in d.feeText="1";d.feeAccountID=usd.id}),
                               ("discount",{(d:EntryDraft) in d.discountText="1";d.discountAccountID=usd.id}),
                               ("wrong nominal",{(d:EntryDraft) in d.currencyCode="CNY";d.exchangeRate=nil}),
                               ("invalid rate",{(d:EntryDraft) in d.exchangeRate="0"}),
                               ("tag",{(d:EntryDraft) in d.tagIDs=[UUID()]}),
                               ("zero",{(d:EntryDraft) in d.amountText="0"}),
                               ("foreign rounding zero",{(d:EntryDraft) in d.amountText="0.01";d.exchangeRate="0.01"}),
                               ("overflow",{(d:EntryDraft) in d.amountText="92233720368547758.08"})] {
            let bad = reverseDraft(reverseReload);mutate(bad)
            check(reverseReload.save(bad) != nil && (try? Data(contentsOf:reversePath)) == reverseBytes, "CX invalid \(name) leaves both legs exact")
        }
        for variant in ["rate", "destination", "source-kind", "missing-original", "base-mismatch", "missing-marker"] {
            var bad = reverseSaved;let i = bad.entries.firstIndex { $0.id == reverseEntry.id }!
            switch variant {
            case "rate": bad.entries[i].exchangeRate = "1"
            case "destination": bad.accounts[1].currencyCode = "USD"
            case "source-kind": bad.accounts[2].kind = .credit
            case "missing-original": bad.entries[i].originalAmountMinor = nil
            case "base-mismatch": bad.entries[i].foreignTransfer?.destinationAmountMinor = 2005
            default: bad.entries[i].foreignTransfer = nil
            }
            let f = root.appendingPathComponent("CX-bad-\(variant).json");try LedgerPersistence(fileURL:f).save(bad);let before=try Data(contentsOf:f)
            var rejected=false;do { _ = try LedgerPersistence(fileURL:f).loadOrSeed() } catch { rejected=true }
            check(rejected && (try? Data(contentsOf:f)) == before, "CX malformed persisted \(variant) rejected without rewrite")
        }
        let changed = reverseDraft(reverseReload);reverseReload.selectTransferSourceAccount(cash.id,draft:changed)
        check(changed.currencyCode == "CNY" && changed.exchangeRate == nil, "CX selecting CNY source resets nominal currency")
        reverseReload.pendingDeleteID=reverseEntry.id;reverseReload.deletePendingEntry()
        check(reverseReload.balanceMinor(for:usd.id) == 0 && reverseReload.balanceMinor(for:untouched.id) == 50300 && reverseReload.entries.isEmpty, "CX deleting only own row restores both endpoints")
        // DW: independent source-observed HKD cash debit into a CNY destination.
        var hkdSeed = seed
        hkdSeed.accounts[2].currencyCode = "HKD"
        hkdSeed.accounts[2].assetValuationRate = "0.85225192"
        let hkdPath = root.appendingPathComponent("DW-HKD.json")
        try LedgerPersistence(fileURL:hkdPath).save(hkdSeed)
        let hkdBaseline = try LedgerPersistence(fileURL:hkdPath).loadOrSeed()
        let hkdStore = LedgerStore(fileURL: hkdPath, preferences: testPrefs);hkdStore.selectBook(book.id)
        func hkdDraft(_ target: LedgerStore) -> EntryDraft {
            let d=reverseDraft(target);d.note="实验港币DW";return d
        }
        let hd=hkdDraft(hkdStore)
        check(hd.currencyCode == "HKD" && hd.exchangeRate == "0.85225192", "DW source selects HKD and account snapshot")
        let hkdSaveError=hkdStore.save(hd)
        check(hkdSaveError == nil, "DW HKD2 into CNY saves: \(hkdSaveError ?? "")")
        let he=hkdStore.entries.first{$0.note==hd.note}!
        check(he.originalAmountMinor == 200 && he.amountMinor == 170 && he.exchangeRate == "0.85225192", "DW rounded original/base/rate triple")
        check(he.foreignTransfer == LedgerForeignTransfer(destinationCurrencyCode:"CNY",destinationAmountMinor:170,destinationRate:"0.85225192"), "DW explicit destination leg")
        check(hkdStore.balanceMinor(for:usd.id) == -200 && hkdStore.balanceMinor(for:untouched.id) == 50470 && hkdStore.balanceMinor(for:cash.id) == 99800 && hkdStore.totalBalanceMinor == -170, "DW nativeHKD-2 and destinationCNY504.70 valuation")
        let hd3=hkdStore.makeDraft(kind:.transfer,editing:he.id);hd3.amountText="3"
        check(hkdStore.save(hd3) == nil, "DW original amount2 to3")
        let hkdSaved=try LedgerPersistence(fileURL:hkdPath).loadOrSeed()
        let editedHKD=hkdSaved.entries.first{$0.id==he.id}!
        check(editedHKD.originalAmountMinor == 300 && editedHKD.amountMinor == 256 && editedHKD.foreignTransfer?.destinationAmountMinor == 256 && editedHKD.foreignTransfer?.showsBaseReference == nil, "DW3 roundsCNY2.56 without coupling stored quote to detail context")
        check(hkdStore.balanceMinor(for:usd.id) == -300 && hkdStore.balanceMinor(for:untouched.id) == 50556 && hkdStore.totalBalanceMinor == -256, "DW edit replaces both legs once")
        check(hkdStore.accountFlowTotal(hkdStore.accountLedgerRows(usd.id),incoming:false) == 300 && hkdStore.accountLedgerRows(usd.id).first?.change == -300, "DW native HKD3 row and monthly outflow")
        check(hkdSaved.accounts == hkdBaseline.accounts && hkdSaved.categories == hkdBaseline.categories && hkdSaved.books == hkdBaseline.books && hkdSaved.tags == hkdBaseline.tags && hkdSaved.entries.contains(sentinel), "DW all unrelated objects exact")
        let hkdBytes=try Data(contentsOf:hkdPath),hkdReload=LedgerStore(fileURL: hkdPath, preferences: testPrefs);hkdReload.selectBook(book.id)
        check(hkdReload.storageMessage == nil && hkdReload.balanceMinor(for:usd.id) == -300 && (try? Data(contentsOf:hkdPath)) == hkdBytes, "DW restart byte preserving")
        for (name,mutate) in [("fee",{(d:EntryDraft) in d.feeText="1";d.feeAccountID=usd.id}),
                              ("discount",{(d:EntryDraft) in d.discountText="1";d.discountAccountID=usd.id}),
                              ("tag",{(d:EntryDraft) in d.tagIDs=[UUID()]}),
                              ("wrong nominal",{(d:EntryDraft) in d.currencyCode="USD"}),
                              ("zero",{(d:EntryDraft) in d.amountText="0"}),
                              ("bad rate",{(d:EntryDraft) in d.exchangeRate="0"}),
                              ("endpoint edit",{(d:EntryDraft) in d.toAccountID=cash.id}),
                              ("overflow",{(d:EntryDraft) in d.amountText="92233720368547758.08"})] {
            let d=hkdReload.makeDraft(kind:.transfer,editing:he.id);mutate(d)
            check(hkdReload.save(d) != nil && (try? Data(contentsOf:hkdPath)) == hkdBytes, "DW invalid \(name) rejects atomically")
        }
        check(hkdReload.batchUpdateCurrency(entryIDs:[he.id],currencyCode:"CNY",rate:"1") != nil && hkdReload.batchMoveRecords(entryIDs:[he.id],to:other.id) != nil && (try? Data(contentsOf:hkdPath)) == hkdBytes, "DW unobserved batch paths protected")
        for variant in ["nominal", "account-currency", "source-kind", "base", "original", "marker"] {
            var broken=hkdSaved;let i=broken.entries.firstIndex{$0.id==he.id}!
            switch variant {
            case "nominal":broken.entries[i].currencyCode="USD"
            case "account-currency":broken.accounts[2].currencyCode="GBP"
            case "source-kind":broken.accounts[2].kind = .credit
            case "base":broken.entries[i].foreignTransfer?.destinationAmountMinor=255
            case "original":broken.entries[i].originalAmountMinor=nil
            default:broken.entries[i].foreignTransfer=nil
            }
            let f=root.appendingPathComponent("DW-bad-\(variant).json");try LedgerPersistence(fileURL:f).save(broken);let b=try Data(contentsOf:f)
            var rejected=false;do{_ = try LedgerPersistence(fileURL:f).loadOrSeed()}catch{rejected=true}
            check(rejected && (try? Data(contentsOf:f)) == b, "DW malformed persisted \(variant) fails without rewrite")
        }
        let toHKD=hkdReload.makeDraft(kind:.transfer);toHKD.fromAccountID=cash.id;toHKD.toAccountID=usd.id;toHKD.amountText="2";toHKD.currencyCode="GBP";toHKD.exchangeRate="8.84039398";toHKD.note="实验不匹配原币"
        check(hkdReload.save(toHKD) != nil && (try? Data(contentsOf:hkdPath)) == hkdBytes, "DW CNYsource cannot post mismatched GBP nominal into HKD account")
        hkdReload.pendingDeleteID=he.id;hkdReload.deletePendingEntry()
        let hkdClean=try LedgerPersistence(fileURL:hkdPath).loadOrSeed()
        check(hkdReload.balanceMinor(for:usd.id) == 0 && hkdReload.balanceMinor(for:untouched.id) == 50300 && hkdClean.entries == [sentinel] && hkdClean.accounts == hkdBaseline.accounts, "DW only-new cleanup restores both legs and unrelated objects")
        // DZ: all three newly observed directions, with independent valuation.
        for (code, isReverse, baseQuote, native2, native3, asset2, asset3) in [
            ("HKD", false, "0.85225192", Int64(235), Int64(352), Int64(200), Int64(300)),
            ("GBP", false, "8.84039398", Int64(23), Int64(34), Int64(203), Int64(301)),
            ("GBP", true, "8.84039398", Int64(1768), Int64(2652), Int64(-1768), Int64(-2652))
        ] {
            var nativeSeed=seed;nativeSeed.accounts[2].currencyCode=code;nativeSeed.accounts[2].assetValuationRate=baseQuote
            let f=root.appendingPathComponent("DZ-\(code)-\(isReverse).json");try LedgerPersistence(fileURL:f).save(nativeSeed)
            let baseline=try LedgerPersistence(fileURL:f).loadOrSeed();let target=LedgerStore(fileURL: f, preferences: testPrefs);target.selectBook(book.id)
            let d=target.makeDraft(kind:.transfer)
            target.selectTransferSourceAccount(isReverse ? usd.id : cash.id,draft:d)
            d.toAccountID=isReverse ? untouched.id : usd.id;d.amountText="2";d.note="实验DZ\(code)\(isReverse)";d.date=date;d.category=category.name
            check(target.save(d) == nil, "DZ \(code) reverse\(isReverse) save2")
            let e=target.entries.first{$0.note==d.note}!
            check(e.foreignTransfer?.destinationAmountMinor == native2 && e.foreignTransfer?.destinationCurrencyCode == (isReverse ? "CNY" : code), "DZ explicit native2 destination snapshot")
            check(target.totalBalanceMinor == asset2 && target.balanceMinor(for:usd.id) == (isReverse ? -200 : native2), "DZ independent native2 valuation")
            check(target.balanceMinor(for:cash.id) == (isReverse ? 99800 : 99600) && target.balanceMinor(for:untouched.id) == (isReverse ? 50300+native2 : 50300), "DZ CNY2 endpoint amounts")
            let edit=target.makeDraft(kind:.transfer,editing:e.id);edit.amountText="3"
            check(target.save(edit) == nil, "DZ edits nominal2 to3")
            let saved=try LedgerPersistence(fileURL:f).loadOrSeed(),edited=saved.entries.first{$0.id==e.id}!
            check(edited.foreignTransfer?.destinationAmountMinor == native3 && target.balanceMinor(for:usd.id) == (isReverse ? -300 : native3) && target.totalBalanceMinor == asset3, "DZ replace with native3 and separately rounded assets")
            check(saved.accounts == baseline.accounts && saved.books == baseline.books && saved.categories == baseline.categories && saved.tags == baseline.tags && saved.entries.contains(sentinel), "DZ unrelated objects exact")
            let comparison=isReverse ? "CNY" : code
            let conversion=LedgerCurrency.displayConversion(edited,to:comparison)
            check(conversion?.amountMinor == native3 && conversion?.currencyCode == comparison && conversion?.rate == edited.foreignTransfer?.destinationRate, "DZ opposite-currency context shows snapshot quote and amount")
            check(LedgerCurrency.displayConversion(edited,to:edited.currencyCode) == nil, "DZ matching original/account currency hides only comparison row")
            check(isReverse || LedgerCurrency.displayConversion(edited,to:"CNY") == nil, "DZ CNY home/search does not show foreign destination quotation")
            var legacy=edited;legacy.foreignTransfer?.showsBaseReference=false
            check(LedgerCurrency.displayConversion(legacy,to:comparison) == conversion, "DZ legacy flag cannot suppress a valid comparison context")
            let bytes=try Data(contentsOf:f),reloaded=LedgerStore(fileURL: f, preferences: testPrefs);reloaded.selectBook(book.id)
            check(reloaded.storageMessage == nil && (try? Data(contentsOf:f)) == bytes && reloaded.totalBalanceMinor == asset3, "DZ real-store reload exact")
            let invalid=target.makeDraft(kind:.transfer,editing:e.id);invalid.feeText="1";invalid.feeAccountID=cash.id
            check(target.save(invalid) != nil && (try? Data(contentsOf:f)) == bytes, "DZ native fee remains protected atomically")
            target.pendingDeleteID=e.id;target.deletePendingEntry()
            check(target.balanceMinor(for:usd.id) == 0 && target.balanceMinor(for:cash.id) == 99800 && target.balanceMinor(for:untouched.id) == 50300 && target.entries.isEmpty, "DZ only-new cleanup restores both endpoints")
        }
        // EE: source-backed HKD↔GBP only, with direct endpoint rounding.
        check(LedgerCurrency.crossRate(sourceBaseRate:"0.85225192",destinationBaseRate:"8.84039398") == "0.09640429", "EE HKDGBP eight-place quote matches source")
        check(LedgerCurrency.crossRate(sourceBaseRate:"8.84039398",destinationBaseRate:"0.85225192") == "10.37298218", "EE GBPHKD quote derived from rounded local base inputs; original visible .15 remains a precision gap")
        for bad in ["", "0", "-1", "nan", "1e2", "1.12345678901"] {
            check(LedgerCurrency.crossRate(sourceBaseRate:bad,destinationBaseRate:"1") == nil && LedgerCurrency.crossRate(sourceBaseRate:"1",destinationBaseRate:bad) == nil, "EE invalid quote rejects atomically "+bad)
        }
        for reverse in [false,true] {
            var hkd = usd; hkd.id=UUID();hkd.currencyCode="HKD";hkd.assetValuationRate="0.85225192"
            var gbp = usd; gbp.id=UUID();gbp.currencyCode="GBP";gbp.assetValuationRate="8.84039398";gbp.name="实验EE英镑"
            let from = reverse ? gbp : hkd, to = reverse ? hkd : gbp
            let n2:Int64 = reverse ? 2075 : 19, n3:Int64 = reverse ? 3112 : 29
            let b2:Int64 = reverse ? 1768 : 170, b3:Int64 = reverse ? 2652 : 256
            let rate = reverse ? "10.37298218" : "0.09640429"
            var doc=seed;doc.accounts=[cash,untouched,usd,hkd,gbp]
            let f=root.appendingPathComponent("EE-\(reverse).json");try LedgerPersistence(fileURL:f).save(doc)
            let baseline=try LedgerPersistence(fileURL:f).loadOrSeed(),target=LedgerStore(fileURL: f, preferences: testPrefs);target.selectBook(book.id)
            let d=target.makeDraft(kind:.transfer);target.selectTransferSourceAccount(from.id,draft:d)
            d.toAccountID=to.id;d.amountText="2";d.note="实验EE互转\(reverse)";d.category=category.name;d.date=date
            check(target.save(d) == nil, "EE observed direction saves2")
            let e=target.entries.first{$0.note==d.note}!
            check(e.currencyCode == from.currencyCode && e.originalAmountMinor == 200 && e.amountMinor == b2 && e.exchangeRate == from.assetValuationRate, "EE base and original amounts independently retained")
            check(e.foreignTransfer == LedgerForeignTransfer(destinationCurrencyCode:to.currencyCode,destinationAmountMinor:n2,destinationRate:rate), "EE destination leg and original quote match source")
            check(target.balanceMinor(for:from.id) == -200 && target.balanceMinor(for:to.id) == n2, "EE endpoint balances match2")
            check(target.totalBalanceMinor == (reverse ? 0 : -2), "EE total independently rounds endpoint valuations")
            let edit=target.makeDraft(kind:.transfer,editing:e.id);edit.amountText="3"
            check(target.save(edit) == nil && target.balanceMinor(for:from.id) == -300 && target.balanceMinor(for:to.id) == n3 && target.totalBalanceMinor == 0, "EE edit replaces both native legs and matches3")
            let edited=target.entries.first{$0.id==e.id}!
            check(edited.amountMinor == b3 && edited.originalAmountMinor == 300 && edited.foreignTransfer?.destinationRate == rate, "EE amount edit keeps both quotes")
            check(target.accountLedgerRows(from.id).first?.change == -300 && target.accountLedgerRows(to.id).first?.change == n3, "EE ledger flow uses each endpoint native amount")
            let baseDisplay=LedgerCurrency.displayConversion(edited,to:"CNY"),destDisplay=LedgerCurrency.displayConversion(edited,to:to.currencyCode)
            check(baseDisplay?.amountMinor == b3 && baseDisplay?.rate == from.assetValuationRate && destDisplay?.amountMinor == n3 && destDisplay?.rate == rate && LedgerCurrency.displayConversion(edited,to:from.currencyCode) == nil, "EE home and destination contexts use distinct quotes")
            let stats=target.incomeExpenseStatistics(from:.distantPast,to:.distantFuture)
            check(stats.income == 0 && stats.expense == 0, "EE transfer creates no income or expense")
            let saved=try LedgerPersistence(fileURL:f).loadOrSeed(),bytes=try Data(contentsOf:f)
            let reload=LedgerStore(fileURL: f, preferences: testPrefs);reload.selectBook(book.id)
            check(reload.storageMessage == nil && reload.balanceMinor(for:from.id) == -300 && reload.balanceMinor(for:to.id) == n3 && (try? Data(contentsOf:f)) == bytes, "EE durable reload preserves native balances and bytes")
            for (label,mutate) in [("fee",{(d:EntryDraft) in d.feeText="1";d.feeAccountID=from.id}),
                                   ("discount",{(d:EntryDraft) in d.discountText="1";d.discountAccountID=to.id}),
                                   ("tag",{(d:EntryDraft) in d.tagIDs=[UUID()]}),
                                   ("zero",{(d:EntryDraft) in d.amountText="0"}),
                                   ("changed base quote",{(d:EntryDraft) in d.exchangeRate="2"}),
                                   ("changed endpoint",{(d:EntryDraft) in d.toAccountID=cash.id})] {
                let invalid=target.makeDraft(kind:.transfer,editing:e.id);mutate(invalid)
                check(target.save(invalid) != nil && (try? Data(contentsOf:f)) == bytes, "EE unsupported edit is atomic "+label)
            }
            for label in ["destination minor","base minor","destination currency","source bank","missing base rate","location"] {
                var bad=saved;let i=bad.entries.firstIndex{$0.id==e.id}!
                switch label {
                case "destination minor":bad.entries[i].foreignTransfer?.destinationAmountMinor += 1
                case "base minor":bad.entries[i].amountMinor += 1
                case "destination currency":bad.entries[i].foreignTransfer?.destinationCurrencyCode="USD"
                case "source bank":bad.accounts[bad.accounts.firstIndex{$0.id==from.id}!].kind = .bank
                case "missing base rate":bad.entries[i].exchangeRate=nil
                default:bad.entries[i].location=LedgerLocation(latitude:"0",longitude:"0",label:"实验EE位置")
                }
                let badFile=root.appendingPathComponent(UUID().uuidString+".json");try LedgerPersistence(fileURL:badFile).save(bad);let badBytes=try Data(contentsOf:badFile)
                var rejected=false;do{_ = try LedgerPersistence(fileURL:badFile).loadOrSeed()}catch{rejected=true}
                check(rejected && (try? Data(contentsOf:badFile)) == badBytes, "EE inconsistent persisted graph fails without rewrite "+label)
            }
            let wrongPair=target.makeDraft(kind:.transfer);wrongPair.fromAccountID=usd.id;wrongPair.toAccountID=gbp.id;wrongPair.amountText="2";wrongPair.currencyCode="USD";wrongPair.exchangeRate="6.68254338"
            check(target.save(wrongPair) != nil && (try? Data(contentsOf:f)) == bytes, "EE unobserved USD foreign-to-foreign remains guarded")
            target.pendingDeleteID=e.id;target.deletePendingEntry()
            let cleaned=try LedgerPersistence(fileURL:f).loadOrSeed()
            check(target.balanceMinor(for:from.id) == 0 && target.balanceMinor(for:to.id) == 0 && cleaned.accounts == baseline.accounts && cleaned.books == baseline.books && cleaned.categories == baseline.categories && cleaned.tags == baseline.tags && cleaned.entries == baseline.entries, "EE only-new cleanup restores all prior objects")
        }
        // EI: ordinary CNY savings card with HKD cash, two observed directions.
        for reverse in [false,true] {
            var bank=cash;bank.kind = .bank;bank.bankName="中国银行";bank.openingBalanceMinor=0;bank.includesInAssets=true
            var hkd=usd;hkd.currencyCode="HKD";hkd.assetValuationRate="0.85225192"
            let from=reverse ? hkd : bank,to=reverse ? bank : hkd
            var doc=seed;doc.accounts=[bank,untouched,hkd]
            let f=root.appendingPathComponent("EI-bankHKD-\(reverse).json");try LedgerPersistence(fileURL:f).save(doc)
            let baseline=try LedgerPersistence(fileURL:f).loadOrSeed(),target=LedgerStore(fileURL: f, preferences: testPrefs);target.selectBook(book.id)
            let d=target.makeDraft(kind:.transfer);target.selectTransferSourceAccount(from.id,draft:d);d.toAccountID=to.id;d.amountText="2";d.note="实验EI银行\(reverse)";d.category=category.name;d.date=date
            check(target.save(d) == nil, "EI savingscard/HKD direction saves2")
            let e=target.entries.first{$0.note==d.note}!,n2:Int64=reverse ? 170 : 235,n3:Int64=reverse ? 256 : 352
            check(e.foreignTransfer?.destinationAmountMinor == n2 && e.foreignTransfer?.destinationCurrencyCode == to.currencyCode && e.currencyCode == from.currencyCode && e.amountMinor == (reverse ? 170 : 200), "EI original/base/destination2 snapshots match source")
            check(target.balanceMinor(for:from.id) == -200 && target.balanceMinor(for:to.id) == n2 && target.totalBalanceMinor == 0, "EI both native2 legs and independent valuations")
            let edit=target.makeDraft(kind:.transfer,editing:e.id);edit.amountText="3"
            check(target.save(edit) == nil && target.balanceMinor(for:from.id) == -300 && target.balanceMinor(for:to.id) == n3 && target.totalBalanceMinor == 0, "EI amount edit replaces both native3 legs")
            let edited=target.entries.first{$0.id==e.id}!
            check(edited.foreignTransfer?.destinationRate == (reverse ? "0.85225192" : "1.17336198") && edited.createdAt == e.createdAt && edited.note == e.note, "EI edit preserves source quote and parent identity")
            check(target.accountLedgerRows(from.id).first?.change == -300 && target.accountLedgerRows(to.id).first?.change == n3, "EI account flow stays in each account currency")
            check(target.transferDisplayTitle(edited) == "转账", "EI ordinary savingscard transfer is not a credit repayment")
            let conversion=LedgerCurrency.displayConversion(edited,to:to.currencyCode)
            check(conversion?.amountMinor == n3 && conversion?.rate == edited.foreignTransfer?.destinationRate, "EI destination detail context uses matched quote")
            let bytes=try Data(contentsOf:f),reload=LedgerStore(fileURL: f, preferences: testPrefs);reload.selectBook(book.id)
            check(reload.storageMessage == nil && reload.balanceMinor(for:from.id) == -300 && reload.balanceMinor(for:to.id) == n3 && (try? Data(contentsOf:f)) == bytes, "EI stored bank transfer loads without mutation")
            for (label,mutate) in [("fee",{(d:EntryDraft) in d.feeText="1";d.feeAccountID=bank.id}),
                                   ("discount",{(d:EntryDraft) in d.discountText="1";d.discountAccountID=bank.id}),
                                   ("tag",{(d:EntryDraft) in d.tagIDs=[UUID()]}),
                                   ("account swap",{(d:EntryDraft) in d.fromAccountID=to.id;d.toAccountID=from.id})] {
                let invalid=target.makeDraft(kind:.transfer,editing:e.id);mutate(invalid)
                check(target.save(invalid) != nil && (try? Data(contentsOf:f)) == bytes, "EI unsupported draft is atomic "+label)
            }
            let saved=try LedgerPersistence(fileURL:f).loadOrSeed()
            for label in ["loan credit endpoint","other bank type","foreign bank","native amount","book"] {
                var bad=saved;let i=bad.entries.firstIndex{$0.id==e.id}!,bi=bad.accounts.firstIndex{$0.id==bank.id}!
                switch label {
                case "loan credit endpoint":bad.accounts[bi].kind = .credit;bad.accounts[bi].typeIdentifier="贷款"
                case "other bank type":bad.accounts[bi].typeIdentifier=LedgerAccountType.all.first{$0.title=="存折"}!.id
                case "foreign bank":bad.accounts[bi].currencyCode="GBP"
                case "native amount":bad.entries[i].foreignTransfer?.destinationAmountMinor += 1
                default:bad.accounts[bi].bookID=other.id
                }
                let bf=root.appendingPathComponent(UUID().uuidString+".json");try LedgerPersistence(fileURL:bf).save(bad);let bb=try Data(contentsOf:bf)
                var rejected=false;do{_ = try LedgerPersistence(fileURL:bf).loadOrSeed()}catch{rejected=true}
                check(rejected && (try? Data(contentsOf:bf)) == bb, "EI unknown or malformed persisted endpoint fails without rewrite "+label)
            }
            target.pendingDeleteID=e.id;target.deletePendingEntry();let cleaned=try LedgerPersistence(fileURL:f).loadOrSeed()
            check(target.balanceMinor(for:bank.id) == 0 && target.balanceMinor(for:hkd.id) == 0 && cleaned.accounts == baseline.accounts && cleaned.entries == baseline.entries && cleaned.categories == baseline.categories && cleaned.books == baseline.books && cleaned.tags == baseline.tags, "EI only-new cleanup restores both accounts and prior objects")
        }
        print("PASS: \(count) isolated CG/CX/DW/DZ/EE/EI transfer and comparison-context checks")
    }
}
