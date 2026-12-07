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


@main @MainActor enum CreditCurrencyChecks {
    static func main() throws {
        let testPrefs = IsolatedRegressionPreferences()
        var count = 0
        func check(_ value: @autoclosure () -> Bool, _ name: String) { precondition(value(), name); count += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-credit-currency-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let date = ISO8601DateFormatter().date(from:"2026-11-15T20:00:00Z")!
        let book = LedgerBook(name:"实验ER信用卡"), other = LedgerBook(name:"实验ER保留本")
        var hkd = LedgerAccount(name:"实验ER港币",openingBalanceMinor:0,bookID:book.id,currencyCode:"HKD")
        hkd.assetValuationRate="0.85225192";hkd.openingBalanceDate=date
        var card = LedgerAccount(name:"实验ER信用卡",openingBalanceMinor:-10000,bookID:book.id,kind:.credit)
        card.typeIdentifier="信用卡";card.bankName="中国银行";card.creditLimitMinor=100000
        card.billingDay=11;card.dueDay=21;card.billingIncludesSameDay=false;card.openingBalanceDate=date
        let untouched = LedgerAccount(name:"实验ER保留账户",openingBalanceMinor:777,bookID:other.id)
        let category = LedgerCategory(bookID:book.id,name:"转账",kind:.transfer)
        let sentinel = LedgerEntry(date:date,kind:.income,amountMinor:123,accountID:untouched.id,category:"实验保留",note:"实验保留",bookID:other.id)
        let seed = LedgerDocument(books:[book,other],accounts:[hkd,card,untouched],categories:[category],tags:[],entries:[sentinel])
        let path=root.appendingPathComponent("credit.json");try LedgerPersistence(fileURL:path).save(seed)
        let baseline=try LedgerPersistence(fileURL:path).loadOrSeed(),initialBytes=try Data(contentsOf:path)
        let store=LedgerStore(fileURL: path, preferences: testPrefs);store.selectBook(book.id)
        check(store.storageMessage == nil && (try? Data(contentsOf:path)) == initialBytes,"reading a legacy credit fixture is byte preserving")
        func draft(_ note:String, amount:String="2") -> EntryDraft {
            let d=store.makeDraft(kind:.transfer);store.selectTransferSourceAccount(hkd.id,draft:d)
            d.toAccountID=card.id;d.amountText=amount;d.note=note;d.date=date;d.category=category.name
            return d
        }
        let normal=draft("实验ER港币还款")
        check(store.save(normal) == nil,"EQ normal HKD2 repayment saves")
        let first=store.entries.first{$0.note==normal.note}!
        check(first.currencyCode=="HKD" && first.originalAmountMinor==200 && first.amountMinor==170 && first.exchangeRate=="0.85225192","HKD nominal and CNY base remain distinct")
        check(first.foreignTransfer==LedgerForeignTransfer(destinationCurrencyCode:"CNY",destinationAmountMinor:170,destinationRate:"0.85225192"),"nominal-HKD credit repayment retains the legacy destination snapshot shape")
        check(store.balanceMinor(for:hkd.id)==(-200) && store.balanceMinor(for:card.id)==(-9830) && store.estimatedCreditAvailableMinor(for:card.id)==90170,"EQ source/credit/available2 exact")
        check(store.transferDisplayTitle(first)=="还款" && first.relatedLoanAccountID==nil,"ordinary card repayment needs no loan relationship")
        check(store.totalBalanceMinor == -10000,"separate native valuations keep the total debt unchanged")
        let edit=store.makeDraft(kind:.transfer,editing:first.id);edit.amountText="3"
        check(store.save(edit)==nil,"EQ same parent edits2 to3")
        let edited=store.entries.first{$0.id==first.id}!
        check(edited.originalAmountMinor==300 && edited.amountMinor==256 && store.balanceMinor(for:hkd.id)==(-300) && store.balanceMinor(for:card.id)==(-9744) && store.estimatedCreditAvailableMinor(for:card.id)==90256,"EQ edit3 native debt and available credit exact")
        check(store.accountLedgerRows(hkd.id).first?.change == -300 && store.accountLedgerRows(card.id).first?.change==256,"both account flows use their own native amount")
        let stats=store.incomeExpenseStatistics(from:.distantPast,to:.distantFuture)
        check(stats.income==0 && stats.expense==0,"ordinary card repayment creates no income or expense")
        let nominalSaved=try LedgerPersistence(fileURL:path).loadOrSeed(),nominalBytes=try Data(contentsOf:path)
        check(nominalSaved.schemaVersion==9 && !edited.foreignTransfer!.hasSourceSnapshot,"legacy snapshot-only records remain schema9")
        let nominalReload=LedgerStore(fileURL: path, preferences: testPrefs);nominalReload.selectBook(book.id)
        check(nominalReload.storageMessage==nil && nominalReload.balanceMinor(for:hkd.id)==(-300) && nominalReload.balanceMinor(for:card.id)==(-9744) && (try? Data(contentsOf:path))==nominalBytes,"legacy-shaped credit repayment reload exact")
        for (name,mutate) in [("fee",{(d:EntryDraft) in d.feeText="1";d.feeAccountID=hkd.id}),
                              ("discount",{(d:EntryDraft) in d.discountText="1";d.discountAccountID=card.id}),
                              ("tag",{(d:EntryDraft) in d.tagIDs=[UUID()]}),
                              ("zero",{(d:EntryDraft) in d.amountText="0"}),
                              ("currency change",{(d:EntryDraft) in d.currencyCode="CNY";d.exchangeRate=nil}),
                              ("endpoint swap",{(d:EntryDraft) in d.fromAccountID=card.id;d.toAccountID=hkd.id})] {
            let bad=store.makeDraft(kind:.transfer,editing:first.id);mutate(bad)
            check(store.save(bad) != nil && (try? Data(contentsOf:path))==nominalBytes && store.entries.contains(edited),"unsupported nominal-HKD edit is atomic: "+name)
        }
        let oldEdit=store.makeDraft(kind:.transfer,editing:first.id)
        check(oldEdit.applyFullCreditRepayment(amountMinor:9744,currencyCode:"CNY") != nil && oldEdit.currencyCode=="HKD" && oldEdit.exchangeRate=="0.85225192" && oldEdit.amountText=="3","full-repayment helper cannot silently reprice an existing record")
        store.pendingDeleteID=first.id;store.deletePendingEntry()
        check(store.balanceMinor(for:hkd.id)==0 && store.balanceMinor(for:card.id)==(-10000) && store.entries.isEmpty,"only-new normal parent cleanup restores both initial balances")

        let full=draft("实验ER全额还款")
        check(full.currencyCode=="HKD" && full.exchangeRate=="0.85225192","new full-repayment draft starts in source currency")
        check(full.applyFullCreditRepayment(amountMinor:store.repaymentAmountMinor(for:card.id)!,currencyCode:card.currencyCode)==nil && full.amountText=="100" && full.currencyCode=="CNY" && full.exchangeRate==nil && full.fromAccountID==hkd.id && full.toAccountID==card.id,"EQ all-repay switches draft to target CNY100 atomically")
        check(store.save(full)==nil,"EQ full CNY100 from HKDcash saves")
        let parent=store.entries.first{$0.note==full.note}!,leg=parent.foreignTransfer!
        check(parent.currencyCode=="CNY" && parent.originalAmountMinor==nil && parent.exchangeRate==nil && parent.amountMinor==10000,"full repayment keeps CNY principal distinct from native source debit")
        check(leg.destinationCurrencyCode=="CNY" && leg.destinationAmountMinor==10000 && leg.destinationRate=="1.00000000" && leg.sourceCurrencyCode=="HKD" && leg.sourceAmountMinor==11734 && leg.sourceRate=="1.17336198","both snapshots match the observed CNY100 and HKD117.34 legs")
        check(store.balanceMinor(for:hkd.id)==(-11734) && store.balanceMinor(for:card.id)==0 && store.estimatedCreditAvailableMinor(for:card.id)==100000 && store.totalBalanceMinor == -10000,"EQ full repayment native cash, cleared debt, availability and valuation exact")
        check(store.accountLedgerRows(hkd.id).first?.change == -11734 && store.accountLedgerRows(card.id).first?.change==10000,"full repayment native ledger movements are not both10000")
        check(LedgerCurrency.displayConversion(parent,to:"HKD")==LedgerDisplayConversion(amountMinor:11734,currencyCode:"HKD",rate:"1.17336198") && LedgerCurrency.displayConversion(parent,to:"CNY")==nil,"full repayment source detail quote and CNY home visibility match source")
        let version12=try LedgerPersistence(fileURL:path).loadOrSeed()
        check(version12.schemaVersion==12,"using source snapshots explicitly promotes the document to12")
        check((try? FileManager.default.contentsOfDirectory(atPath:root.path).contains{$0.contains("before-native-source-transfer")})==true,"first source snapshot writes a recovery backup")
        check(Dictionary(uniqueKeysWithValues:version12.accounts.map{($0.id,$0)})==Dictionary(uniqueKeysWithValues:baseline.accounts.map{($0.id,$0)}) && version12.books==baseline.books && version12.categories==baseline.categories && version12.tags==baseline.tags && version12.entries.contains(sentinel),"source-snapshot writes preserve all unrelated objects and sentinel")
        let fullBytes=try Data(contentsOf:path),reload=LedgerStore(fileURL: path, preferences: testPrefs);reload.selectBook(book.id)
        check(reload.storageMessage==nil && reload.balanceMinor(for:hkd.id)==(-11734) && reload.balanceMinor(for:card.id)==0 && (try? Data(contentsOf:path))==fullBytes,"v12 reload preserves source snapshot and bytes")
        for (name,mutate) in [("fee",{(d:EntryDraft) in d.feeText="1";d.feeAccountID=hkd.id}),
                              ("discount",{(d:EntryDraft) in d.discountText="1";d.discountAccountID=card.id}),
                              ("tag",{(d:EntryDraft) in d.tagIDs=[UUID()]}),
                              ("currency",{(d:EntryDraft) in d.currencyCode="HKD";d.exchangeRate="0.85225192"}),
                              ("rate",{(d:EntryDraft) in d.exchangeRate="1"}),
                              ("zero",{(d:EntryDraft) in d.amountText="0"})] {
            let bad=store.makeDraft(kind:.transfer,editing:parent.id);mutate(bad)
            check(store.save(bad) != nil && (try? Data(contentsOf:path))==fullBytes && store.entries.contains(parent),"unsupported v12 edit is atomic: "+name)
        }
        for label in ["v11","missing source currency","missing source amount","missing source rate","wrong source currency","bad source amount","bad source rate","nonunit destination rate","destination amount","foreign destination","source bank","loan destination","CNYbank destination","source swap","original amount","linked refund"] {
            var bad=version12;let i=bad.entries.firstIndex{$0.id==parent.id}!
            switch label {
            case "v11":bad.schemaVersion=11
            case "missing source currency":bad.entries[i].foreignTransfer?.sourceCurrencyCode=nil
            case "missing source amount":bad.entries[i].foreignTransfer?.sourceAmountMinor=nil
            case "missing source rate":bad.entries[i].foreignTransfer?.sourceRate=nil
            case "wrong source currency":bad.entries[i].foreignTransfer?.sourceCurrencyCode="USD"
            case "bad source amount":bad.entries[i].foreignTransfer?.sourceAmountMinor=11733
            case "bad source rate":bad.entries[i].foreignTransfer?.sourceRate="0"
            case "nonunit destination rate":bad.entries[i].foreignTransfer?.destinationRate="0.85225192"
            case "destination amount":bad.entries[i].foreignTransfer?.destinationAmountMinor=9999
            case "foreign destination":bad.accounts[bad.accounts.firstIndex{$0.id==card.id}!].currencyCode="USD"
            case "source bank":bad.accounts[bad.accounts.firstIndex{$0.id==hkd.id}!].kind = .bank
            case "loan destination":bad.accounts[bad.accounts.firstIndex{$0.id==card.id}!].typeIdentifier="贷款"
            case "CNYbank destination":let j=bad.accounts.firstIndex{$0.id==card.id}!;bad.accounts[j].kind = .bank;bad.accounts[j].typeIdentifier="储蓄卡"
            case "source swap":bad.entries[i].fromAccountID=untouched.id
            case "original amount":bad.entries[i].originalAmountMinor=10000
            default:bad.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,sourceExpenseID:parent.id,category:"实验退款",note:"实验保护",bookID:other.id))
            }
            let file=root.appendingPathComponent(UUID().uuidString+".json");try LedgerPersistence(fileURL:file).save(bad);let bytes=try Data(contentsOf:file)
            var rejected=false;do{_ = try LedgerPersistence(fileURL:file).loadOrSeed()}catch{rejected=true}
            check(rejected && (try? Data(contentsOf:file))==bytes,"malformed/unknown source snapshot fails without rewriting: "+label)
        }
        let edit99=store.makeDraft(kind:.transfer,editing:parent.id);edit99.amountText="99"
        check(store.save(edit99)==nil && store.balanceMinor(for:hkd.id)==(-11616) && store.balanceMinor(for:card.id)==(-100) && store.estimatedCreditAvailableMinor(for:card.id)==99900,"EQ full record edits to99, native debit116.16 and debt1")
        let restore=store.makeDraft(kind:.transfer,editing:parent.id);restore.amountText="100"
        check(store.save(restore)==nil && store.balanceMinor(for:hkd.id)==(-11734) && store.balanceMinor(for:card.id)==0 && store.entries.first{$0.id==parent.id}?.foreignTransfer==leg,"EQ99 to100 retains original native quote")
        var revalued=version12;revalued.accounts[revalued.accounts.firstIndex{$0.id==hkd.id}!].assetValuationRate="0.8"
        let otherPath=root.appendingPathComponent("revalued.json");try LedgerPersistence(fileURL:otherPath).save(revalued)
        let revaluedStore=LedgerStore(fileURL: otherPath, preferences: testPrefs);revaluedStore.selectBook(book.id)
        check(revaluedStore.storageMessage==nil && revaluedStore.balanceMinor(for:hkd.id)==(-11734),"changing current valuation cannot recalculate the historic source debit")
        let revalueEdit=revaluedStore.makeDraft(kind:.transfer,editing:parent.id);revalueEdit.amountText="99"
        check(revaluedStore.save(revalueEdit)==nil && revaluedStore.balanceMinor(for:hkd.id)==(-11616) && revaluedStore.entries.first{$0.id==parent.id}?.foreignTransfer?.sourceRate=="1.17336198","historic source quote survives edits after current valuation changes")
        store.pendingDeleteID=parent.id;store.deletePendingEntry()
        check(store.balanceMinor(for:hkd.id)==0 && store.balanceMinor(for:card.id)==(-10000) && store.entries.isEmpty,"only-new full parent cleanup restores source cash and original card debt")
        check(store.updateCreditOpeningRecord(card.id,deleting:true)==nil && store.balanceMinor(for:card.id)==0 && store.estimatedCreditAvailableMinor(for:card.id)==100000,"only-new credit opening-record cleanup clears the fictional initial debt")
        let cleaned=try LedgerPersistence(fileURL:path).loadOrSeed()
        check(cleaned.entries==baseline.entries && cleaned.accounts.first{$0.id==untouched.id}==untouched && cleaned.books==baseline.books && cleaned.categories==baseline.categories && cleaned.tags==baseline.tags,"new-record/opening cleanup preserves unrelated collections")
        let legacyWrite=store.createReplicaAccount(name:"实验ER兼容港币",note:"",typeID:"现金钱包",balanceText:"0",currencyCode:"HKD",ownerBookID:book.id,includesInAssets:true,selectableForRecords:true,valuationRate:"0.85225192")
        let afterLegacyWrite=try LedgerPersistence(fileURL:path).loadOrSeed()
        check(legacyWrite==nil && afterLegacyWrite.schemaVersion==12,"legacy foreign-account write never downgrades an existing v12 document")
        let invalidNew=draft("实验不完整全额")
        check(invalidNew.applyFullCreditRepayment(amountMinor:0,currencyCode:"CNY") != nil && invalidNew.currencyCode=="HKD" && invalidNew.amountText=="2","invalid full-repayment amount cannot partially change draft currency")
        print("PASS: \(count) isolated EQ credit-currency and v12 source-snapshot checks")
    }
}
