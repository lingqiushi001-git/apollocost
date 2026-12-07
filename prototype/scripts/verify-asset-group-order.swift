import Foundation

@main @MainActor enum AssetGroupOrderChecks {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ name: String) { precondition(value(), name); checks += 1 }
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-group-order-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let path=root.appendingPathComponent("fiction.json"), prefs=root.appendingPathComponent("fiction.asset-groups.json")
        let b=LedgerBook(name:"实验EV排序"), other=LedgerBook(name:"实验EV另一账本")
        let g1=LedgerAssetGroup(name:"实验EV空组一",sortOrder:0),g2=LedgerAssetGroup(name:"实验EV空组二",sortOrder:1)
        let cash=LedgerAccount(name:"实验EV现金",openingBalanceMinor:10000,bookID:b.id,sortOrder:0)
        let card=LedgerAccount(name:"实验EV信用",openingBalanceMinor:-1000,bookID:b.id,kind:.credit,sortOrder:1)
        let sentinel=LedgerAccount(name:"实验EV保留",openingBalanceMinor:777,bookID:other.id)
        var doc=LedgerDocument(books:[b,other],accounts:[cash,card,sentinel],categories:[],tags:[],entries:[])
        doc.assetGroups=[g1,g2];try LedgerPersistence(fileURL:path).save(doc)
        let original=try Data(contentsOf:path), store=LedgerStore(fileURL:path);store.selectBook(b.id)
        let initial=["资金账户","信用账户",g1.id.uuidString,g2.id.uuidString]
        check(store.assetGroupKeys==initial,"unconfigured groups preserve existing account encounter order and empty custom groups")
        check(!FileManager.default.fileExists(atPath:prefs.path) && (try? Data(contentsOf:path))==original,"opening group management creates no preference or ledger write")
        check(store.reorderAssetGroups(initial)==nil && !FileManager.default.fileExists(atPath:prefs.path),"no-op sort never creates a preference file")
        let reordered=[g2.id.uuidString,"信用账户",g1.id.uuidString,"资金账户"]
        check(store.reorderAssetGroups(reordered)==nil && store.assetGroupKeys==reordered,"all group identities, including empty custom groups, reorder together")
        check((try? Data(contentsOf:path))==original && store.balanceMinor(for:cash.id)==10000 && store.balanceMinor(for:card.id)==(-1000),"group sorting never rewrites financial document or balances")
        let saved=try Data(contentsOf:prefs)
        for invalid in [["资金账户"],reordered+["资金账户"],["资金账户","信用账户",g1.id.uuidString,UUID().uuidString],[]] {
            check(store.reorderAssetGroups(invalid) != nil && (try? Data(contentsOf:prefs))==saved && store.assetGroupKeys==reordered,"missing, duplicate, unknown and empty partial permutations fail atomically")
        }
        check(store.orderedAssetGroupKeys(["资金账户",g1.id.uuidString])==[g1.id.uuidString,"资金账户"],"home list filters order to visible group identities")
        let reload=LedgerStore(fileURL:path);reload.selectBook(b.id)
        check(reload.assetGroupKeys==reordered && (try? Data(contentsOf:prefs))==saved && (try? Data(contentsOf:path))==original,"relaunch loads exact independent preferences without touching either file")
        reload.selectBook(other.id)
        let otherInitial=reload.assetGroupKeys
        check(otherInitial==["资金账户",g1.id.uuidString,g2.id.uuidString],"another book retains its own default order")
        check(reload.reorderAssetGroups(Array(otherInitial.reversed()))==nil,"another book may save its own order")
        reload.selectBook(b.id)
        check(reload.assetGroupKeys==reordered && reload.accounts.map(\.id)==[cash.id,card.id],"per-book preferences neither leak order nor account ownership")
        check(reload.saveAssetGroup(id:g1.id,name:"实验EV重命名") == nil && reload.assetGroupKeys==reordered && reload.assetGroupName(for:g1.id.uuidString)=="实验EV重命名","group order survives display-name changes by stable identity")
        check(reload.deleteAssetGroup(g1.id)==nil && !reload.assetGroupKeys.contains(g1.id.uuidString) && reload.assetGroupKeys==[g2.id.uuidString,"信用账户","资金账户"],"deleted group identities do not reappear from stored preferences")
        check(reload.saveAssetGroup(name:"实验EV新增组")==nil && reload.assetGroupKeys.prefix(3)==[g2.id.uuidString,"信用账户","资金账户"],"new groups append while the order of surviving groups stays stable")
        for (name,object) in [("version",["version":2,"byBook":[:]] as [String:Any]),("duplicate",["version":1,"byBook":[b.id.uuidString:["资金账户","资金账户"]]]),("badBook",["version":1,"byBook":["not-a-book":["资金账户"]]]),("badGroup",["version":1,"byBook":[b.id.uuidString:["not-a-group"]]])] {
            let f=root.appendingPathComponent(name+".json"),p=f.deletingPathExtension().appendingPathExtension("asset-groups.json")
            try LedgerPersistence(fileURL:f).save(doc);let bytes=try JSONSerialization.data(withJSONObject:object);try bytes.write(to:p)
            let bad=LedgerStore(fileURL:f);bad.selectBook(b.id)
            check(bad.assetGroupOrderMessage != nil && bad.reorderAssetGroups(reordered) != nil && (try? Data(contentsOf:p))==bytes,"unknown or malformed preferences are preserved and sorting fails closed: "+name)
            check(bad.storageMessage==nil && bad.balanceMinor(for:cash.id)==10000,"preference failure does not disable valid finance data: "+name)
        }
        let failPath=root.appendingPathComponent("failure.json");try LedgerPersistence(fileURL:failPath).save(doc)
        let fail=LedgerStore(fileURL:failPath);fail.selectBook(b.id)
        let failPref=failPath.deletingPathExtension().appendingPathExtension("asset-groups.json");try FileManager.default.createDirectory(at:failPref,withIntermediateDirectories:true)
        let beforeFail=try Data(contentsOf:failPath)
        check(fail.reorderAssetGroups(reordered) != nil && fail.assetGroupKeys==initial && (try? Data(contentsOf:failPath))==beforeFail,"failed atomic preference save publishes no new order or finance changes")
        let linkPath=root.appendingPathComponent("link.json");try LedgerPersistence(fileURL:linkPath).save(doc)
        let outside=root.appendingPathComponent("sentinel.txt");try Data("sentinel".utf8).write(to:outside)
        try FileManager.default.createSymbolicLink(at:linkPath.deletingPathExtension().appendingPathExtension("asset-groups.json"),withDestinationURL:outside)
        let linked=LedgerStore(fileURL:linkPath);linked.selectBook(b.id)
        check(linked.assetGroupOrderMessage != nil && linked.reorderAssetGroups(reordered) != nil && (try? Data(contentsOf:outside))==Data("sentinel".utf8),"preference symlink cannot read or overwrite an unrelated file")
        print("PASS: \(checks) isolated asset group order, book scope and persistence checks")
    }
}
