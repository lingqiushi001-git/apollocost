import Foundation
@main @MainActor enum UnderpaidClaimMoveChecks {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { precondition(value(),label);checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-underpaid-move-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let source=LedgerBook(name:"实验差额源"),target=LedgerBook(name:"实验差额目标"),other=LedgerBook(name:"实验不可变本")
        let a=LedgerAccount(name:"实验垫付",openingBalanceMinor:10000,bookID:source.id),b=LedgerAccount(name:"实验到账",openingBalanceMinor:0,bookID:source.id)
        let category=LedgerCategory(bookID:source.id,name:"餐饮",kind:.expense),otherCategory=LedgerCategory(bookID:other.id,name:"实验隔离",kind:.income)
        let date=Date(timeIntervalSinceNow:-3600)
        let expense=LedgerEntry(date:date,kind:.expense,amountMinor:1000,accountID:a.id,category:category.name,note:"实验BF支出",bookID:source.id,categoryID:category.id,isReimbursable:true,reimbursementStatus:.pending)
        let untouched=LedgerEntry(date:date,kind:.income,amountMinor:777,category:otherCategory.name,note:"实验不能改",bookID:other.id,categoryID:otherCategory.id)
        let seed=LedgerDocument(books:[source,target,other],accounts:[a,b],categories:[category,otherCategory],tags:[],entries:[expense,untouched])
        for sameAccount in [true,false] {
            let path=root.appendingPathComponent(sameAccount ? "same.json":"different.json")
            try LedgerPersistence(fileURL:path).save(seed)
            let store=LedgerStore(fileURL:path);store.selectBook(source.id)
            let endpoint=sameAccount ? a.id:b.id
            check(store.applyReimbursement(expenseID:expense.id,amountText:"10",date:Date(timeIntervalSinceNow:-1800),accountID:endpoint,remainderPolicy:.closeRemainder,note:"实验BF入账",splitsPendingRemainder:true)==nil,"make real full receipt")
            let initial=store.entries.first { $0.isClaimIncome(for:expense.id) }!
            check(store.updateReplicaReimbursementReceipt(receiptID:initial.id,amountText:"8",accountID:endpoint,date:initial.date,note:initial.note)==nil,"BD generates settled10 receipt8 difference2")
            let before=try LedgerPersistence(fileURL:path).loadOrSeed()
            let parent=before.entries.first { $0.id==expense.id }!,receipt=before.entries.first { $0.id==initial.id }!,difference=before.entries.first { $0.reimbursementAdjustmentReceiptID==receipt.id }!
            let ids:Set<UUID>=[parent.id,receipt.id,difference.id]
            check(difference.kind == .expense && difference.amountMinor==200 && difference.accountID==a.id,"single underpayment uses source endpoint difference")
            check(store.batchMoveRecords(entryIDs:[parent.id],to:target.id)==nil,"BF parent-only forward closure")
            let moved=try LedgerPersistence(fileURL:path).loadOrSeed()
            let moving=moved.entries.filter { ids.contains($0.id) }
            check(moving.count==3 && moving.allSatisfy { $0.bookID==target.id } && moved.entries.count==before.entries.count,"exact three IDs migrate without duplication")
            for original in [parent,receipt,difference] {
                let actual=moving.first { $0.id==original.id }!
                var expected=original;expected.bookID=target.id;expected.categoryID=actual.categoryID;expected.category=actual.category;expected.updatedAt=actual.updatedAt
                expected.retainAccountPostings(original.referencedAccountIDs.intersection(Set([a.id,b.id])))
                check(actual==expected,"all financial, relationship, and source-account fields preserved for "+original.kind.rawValue)
            }
            let targetParent=moving.first { $0.id==parent.id }!,targetDifference=moving.first { $0.id==difference.id }!
            check(targetParent.categoryID==targetDifference.categoryID,"parent and underpaid difference share one mapped expense category")
            check(moved.categories.filter { $0.bookID==target.id && $0.kind == .expense && $0.name==category.name }.count==1,"one missing target expense classification copied")
            check(moved.entries.first { $0.id==untouched.id }==before.entries.first { $0.id==untouched.id } && moved.books==before.books && moved.tags==before.tags,"other book entry books tags untouched")
            check(store.balanceMinor(for:a.id,in:source.id)==(sameAccount ? 9800:9000) && store.balanceMinor(for:b.id,in:source.id)==(sameAccount ? 0:800),"book move does not replay cash or count difference twice")
            let summary=LedgerSearchEngine.summary(moving,document:moved)!
            check(summary.expense==200 && summary.income==0 && summary.reimbursed==1000 && summary.reimbursementIncome==800,"source BF target summary expense2 settled10 receipt8")
            let reopened=LedgerStore(fileURL:path);reopened.selectBook(target.id)
            check(reopened.entries.filter { ids.contains($0.id) }.count==3 && reopened.reimbursementOverviewTotals.reimbursed==1000 && reopened.reimbursementOverviewTotals.income==800,"restart retains full closure and totals")
            check(reopened.batchMoveRecords(entryIDs:[parent.id],to:source.id)==nil,"BF parent-only reverse carries three linked rows")
            let returned=try LedgerPersistence(fileURL:path).loadOrSeed()
            for original in [parent,receipt,difference] {
                let actual=returned.entries.first { $0.id==original.id }!
                var expected=original;expected.updatedAt=actual.updatedAt
                check(actual==expected,"roundtrip restores source categories and exact financial record")
            }
            check(reopened.cancelReplicaReimbursement(expenseIDs:[parent.id])==nil && !reopened.entries.contains { $0.id==receipt.id || $0.id==difference.id } && reopened.balanceMinor(for:a.id)==9000 && reopened.balanceMinor(for:b.id)==0,"cancel after roundtrip removes receipt/difference once and restores pending cash")
            if sameAccount {
                for mode in ["missing-difference","duplicate-difference","wrong-difference-amount","wrong-difference-kind","wrong-difference-account","cross-book-difference","foreign-difference","difference-child","grouped-receipt","refund","receipt-only","difference-only","overpaid-with-underpaid-category"] {
                    var bad=before
                    let r=bad.entries.firstIndex { $0.id==receipt.id }!,d=bad.entries.firstIndex { $0.id==difference.id }!
                    switch mode {
                    case "missing-difference":bad.entries.remove(at:d)
                    case "duplicate-difference":var copy=difference;copy.id=UUID();bad.entries.append(copy)
                    case "wrong-difference-amount":bad.entries[d].amountMinor=201
                    case "wrong-difference-kind":bad.entries[d].kind = .income
                    case "wrong-difference-account":bad.entries[d].accountID=b.id
                    case "cross-book-difference":bad.entries[d].bookID=other.id
                    case "foreign-difference":bad.entries[d].currencyCode="USD";bad.entries[d].originalAmountMinor=20;bad.entries[d].exchangeRate="10"
                    case "difference-child":bad.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,accountID:a.id,sourceExpenseID:difference.id,category:"退款",note:"实验关联",bookID:source.id))
                    case "grouped-receipt":bad.entries[r].reimbursementBatchID=UUID();bad.entries[r].reimbursementAllocations=[parent.id.uuidString:800]
                    case "refund":bad.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,accountID:a.id,sourceExpenseID:parent.id,category:"退款",note:"实验退款",bookID:source.id))
                    case "overpaid-with-underpaid-category":bad.entries[r].amountMinor=1200;bad.entries[d].kind = .income;bad.entries[d].accountID=receipt.accountID
                    default:break
                    }
                    let f=root.appendingPathComponent(mode+".json")
                    if ["grouped-receipt", "overpaid-with-underpaid-category"].contains(mode) {
                        do { try LedgerPersistence(fileURL: f).save(bad); preconditionFailure(mode) }
                        catch CocoaError.fileReadCorruptFile {
                            check(!FileManager.default.fileExists(atPath: f.path), "reject invalid v45 receipt: " + mode)
                        }
                        continue
                    }
                    try LedgerPersistence(fileURL: f).save(bad)
                    let blocked=LedgerStore(fileURL:f);blocked.selectBook(source.id);let bytes=try Data(contentsOf:f)
                    let selected:Set<UUID>=[mode=="receipt-only" ? receipt.id:mode=="difference-only" ? difference.id:parent.id]
                    check(blocked.batchMoveRecords(entryIDs:selected,to:target.id) != nil && (try? Data(contentsOf:f))==bytes,"unsupported closure leaves bytes exact: "+mode)
                }
                let f=root.appendingPathComponent("save-failure.json");try LedgerPersistence(fileURL:f).save(before)
                let failing=LedgerStore(fileURL:f);failing.selectBook(source.id);let prior=failing.searchDocument
                try FileManager.default.removeItem(at:f);try FileManager.default.createDirectory(at:f,withIntermediateDirectories:false)
                check(failing.batchMoveRecords(entryIDs:[parent.id],to:target.id) != nil && failing.searchDocument.entries==prior.entries && failing.searchDocument.categories==prior.categories && failing.searchDocument.accounts==prior.accounts,"failed persistence never publishes partial closure or generated target categories")
            }
        }
        print("PASS: \(checks) isolated underpaid-claim closure migration checks")
    }
}
