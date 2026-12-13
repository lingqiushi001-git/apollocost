import Foundation

@main @MainActor enum BatchCurrencyChecks {
    private static let testBitmap = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAJAAAABgCAIAAAB9tmz2AAABUUlEQVR4nO3asQ2AMBAEQZdDQn/0Rwc0hDsgcsBaI10B89r0x3ufS3Zcz5LxfG/8DcQj2FYewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWIewWKesethu3oEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3kEi3k8ksY8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8gsU8HkljHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFiHsFingkBs0BW9BkAhwAAAABJRU5ErkJggg==")!

    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { precondition(value(), label); checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-batch-currency-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--expense-metadata") {
            try checkExpenseMetadata(in: root)
            return
        }
        if CommandLine.arguments.contains("--fee-transfer-batch") {
            try checkFeeTransferBatch(in: root)
            return
        }
        if CommandLine.arguments.contains("--remove-foreign-transfer-fee") {
            try checkForeignTransferFeeRemoval(in: root)
            return
        }
        if CommandLine.arguments.contains("--edit-foreign-transfer-fee") {
            try checkForeignTransferFeeEditing(in: root)
            return
        }
        if CommandLine.arguments.contains("--destination-transfer-fee") {
            try checkDestinationTransferFee(in: root)
            return
        }
        if CommandLine.arguments.contains("--transfer-fee-write-scope") {
            try checkTransferFeeWriteScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--currency-confirmation-revision") {
            try checkCurrencyConfirmationRevision(in: root)
            return
        }
        let book = LedgerBook(name: "实验批改货币"), other = LedgerBook(name: "实验隔离本")
        let account = LedgerAccount(name: "实验现金", openingBalanceMinor: 100000, bookID: book.id)
        let category = LedgerCategory(bookID: book.id, name: "实验餐饮", kind: .expense)
        let date = Date(timeIntervalSince1970: 1794646800)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: account.id, category: category.name, note: "实验一元支出", bookID: book.id, categoryID: category.id, createdAt: date, updatedAt: date)
        let sentinel = LedgerEntry(date: date, kind: .income, amountMinor: 777, category: "实验保留收入", note: "不修改", bookID: other.id, createdAt: date, updatedAt: date)
        let seed = LedgerDocument(books: [book,other], accounts: [account], categories: [category], tags: [], entries: [expense,sentinel])
        let path = root.appendingPathComponent("normal.json"); try LedgerPersistence(fileURL: path).save(seed)
        let store = LedgerStore(fileURL: path); store.selectBook(book.id)
        let initialBytes = try Data(contentsOf: path)
        let persistedSeed = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(store.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "CNY", rate: "bad") == nil && (try? Data(contentsOf: path)) == initialBytes, "same currency is a byte-preserving no-op")
        check(store.batchUpdateCurrency(entryIDs: [], currencyCode: "USD", rate: "6.68254338") != nil && (try? Data(contentsOf: path)) == initialBytes, "empty selection changes nothing")
        check(store.batchUpdateCurrency(entryIDs: [UUID()], currencyCode: "USD", rate: "6.68254338") != nil && (try? Data(contentsOf: path)) == initialBytes, "missing selection changes nothing")
        check(store.batchUpdateCurrency(entryIDs: [expense.id,sentinel.id], currencyCode: "USD", rate: "6.68254338") != nil && (try? Data(contentsOf: path)) == initialBytes, "mixed-book selection changes nothing")
        check(store.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "USD", rate: "6.68254338") == nil, "BX ordinary1CNY changes to nominal1USD")
        let usd = store.entries.first { $0.id == expense.id }!
        check(usd.amountMinor == 668 && usd.originalAmountMinor == 100 && usd.currencyCode == "USD" && usd.exchangeRate == "6.68254338", "USD exact nominal base rate triple")
        var comparable = usd; comparable.amountMinor=expense.amountMinor;comparable.originalAmountMinor=nil;comparable.exchangeRate=nil;comparable.currencyCode="CNY";comparable.updatedAt=expense.updatedAt
        check(comparable == expense, "every unrelated expense field remains exact")
        check(store.balanceMinor(for: account.id) == 99332, "cash debited base668 once")
        let saved = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(saved.accounts == persistedSeed.accounts && saved.books == persistedSeed.books && saved.categories == persistedSeed.categories && saved.tags == persistedSeed.tags && saved.entries.first { $0.id == sentinel.id } == sentinel, "other entries and all metadata collections unchanged")
        check(LedgerSearchEngine.summary(saved.entries.filter { $0.bookID == book.id }, document: saved)?.expense == 668, "summary uses converted base amount")
        let usdBytes = try Data(contentsOf: path)
        check(store.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "USD", rate: "9") == nil && (try? Data(contentsOf: path)) == usdBytes, "same USD does not reprice or rewrite")
        let restart = LedgerStore(fileURL: path);restart.selectBook(book.id)
        check(restart.entries == saved.entries.filter { $0.bookID == book.id } && restart.balanceMinor(for: account.id) == 99332, "restart preserves all USD fields and cash")
        check(restart.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "CNY", rate: "ignored") == nil, "BX reverse retains nominal number")
        var returned = restart.entries.first { $0.id == expense.id }!; returned.updatedAt = expense.updatedAt
        check(returned == expense && restart.balanceMinor(for: account.id) == 99900, "roundtrip restores exact entry and balance without rounding drift")
        for rate in ["", "0", "-1", "NaN", "1e2", "1.12345678901", "0.0000000001", "99999999999999999999999999999999999999"] {
            let before = try Data(contentsOf: path), rows = restart.entries
            check(restart.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "USD", rate: rate) != nil && (try? Data(contentsOf: path)) == before && restart.entries == rows, "invalid zero-rounded or overflow rate rejects atomically: " + rate)
        }
        func addSibling(_ document: inout LedgerDocument) {
            let other = LedgerAccount(name: "组合账户", openingBalanceMinor: 0, bookID: book.id)
            document.accounts.append(other)
            document.entries[0].splitGroupID = UUID()
            document.entries[0].splitLineIndex = 0
            var sibling = document.entries[0]
            sibling.id = UUID(); sibling.splitLineIndex = 1; sibling.accountID = other.id
            sibling.discountMinor = 0; sibling.discountAccountID = nil; sibling.attachmentPaths = []
            document.entries.append(sibling)
        }
        let mutations: [(String,(inout LedgerDocument)->Void)] = [
            ("wrong category kind",{$0.entries[0].kind = .income}), ("transfer",{$0.entries[0].kind = .transfer}),
            ("no account",{$0.entries[0].accountID=nil}), ("bank",{$0.accounts[0].kind = .bank}),
            ("archived account",{$0.accounts[0].isArchived=true}), ("hidden account",{$0.accounts[0].isHidden=true}),
            ("unselectable account",{$0.accounts[0].selectableForRecords=false}), ("foreign account",{$0.accounts[0].currencyCode="USD"}),
            ("foreign book",{$0.books[0].currencyCode="USD"}),
            ("cash overflow",{$0.accounts[0].openingBalanceMinor = -Int64.max + 200}),
            ("synthetic location",{$0.entries[0].location=LedgerLocation(latitude:"0",longitude:"0",label:"实验位置")}),
            ("fee",{$0.entries[0].feeMinor=1}), ("fee endpoint",{$0.entries[0].feeAccountID=account.id}),
            ("discount",{$0.entries[0].discountMinor=1}), ("discount endpoint",{$0.entries[0].discountAccountID=account.id}),
            ("tag",{$0.entries[0].tagIDs=[UUID()]}), ("image",{$0.entries[0].attachmentPaths=["experimental.png"]}),
            ("split", addSibling),
            ("pending",{$0.entries[0].isReimbursable=true;$0.entries[0].reimbursementStatus = .pending}),
            ("settled metadata",{$0.entries[0].reimbursementSettled=true}), ("allocation",{$0.entries[0].reimbursementAllocations=[:]}),
            ("batch",{$0.entries[0].reimbursementBatchID=UUID()}), ("source link",{$0.entries[0].sourceExpenseID=UUID()}),
            ("loan",{$0.entries[0].relatedLoanAccountID=UUID()}), ("excluded spending",{$0.entries[0].excludeFromIncomeExpense=true}),
            ("excluded budget",{$0.entries[0].excludeFromBudget=true}), ("archived category",{$0.categories[0].isArchived=true}),
            ("orphan category",{$0.entries[0].categoryID=UUID()}), ("zero amount",{$0.entries[0].amountMinor=0}),
            ("CNY conversion metadata",{$0.entries[0].exchangeRate="1"}),
            ("USD without original",{$0.entries[0].currencyCode="USD";$0.entries[0].exchangeRate="6.68254338"}),
            ("USD wrong base",{$0.entries[0].currencyCode="USD";$0.entries[0].originalAmountMinor=100;$0.entries[0].exchangeRate="6.68254338"}),
            ("refund linked to selected expense",{d in d.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,sourceExpenseID:expense.id,category:"实验退款",note:"实验",bookID:book.id))})
        ]
        for (name, mutate) in mutations {
            var invalid=seed;mutate(&invalid)
            let invalidPath=root.appendingPathComponent(UUID().uuidString+".json");try LedgerPersistence(fileURL:invalidPath).save(invalid)
            let guarded=LedgerStore(fileURL:invalidPath);guarded.selectBook(book.id)
            let before=try Data(contentsOf:invalidPath),rows=guarded.entries,categories=guarded.categories,beforeBook=guarded.activeBookID
            let selection: Set<UUID> = [expense.id]
            check(guarded.batchUpdateCurrency(entryIDs:selection,currencyCode:"USD",rate:"6.68254338") != nil, "unobserved combination rejects: "+name)
            check((try? Data(contentsOf:invalidPath)) == before && guarded.entries == rows && guarded.categories == categories && guarded.activeBookID == beforeBook, "rejection leaves disk and published state exact: "+name)
        }
        for code in ["XYZ"] {
            let before=try Data(contentsOf:path)
            check(restart.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:code,rate:"1") != nil && (try? Data(contentsOf:path)) == before,"unobserved currency remains guarded: "+code)
        }
        let failPath=root.appendingPathComponent("persist-failure.json");try LedgerPersistence(fileURL:failPath).save(seed)
        let failure=LedgerStore(fileURL:failPath);failure.selectBook(book.id);let beforeRows=failure.entries,beforeAccounts=failure.accounts
        try FileManager.default.removeItem(at:failPath);try FileManager.default.createDirectory(at:failPath,withIntermediateDirectories:false)
        check(failure.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68254338") != nil,"persistence failure is reported")
        check(failure.entries == beforeRows && failure.accounts == beforeAccounts && failure.activeBookID == book.id,"failed persist publishes no partial conversion or cash change")
        // CA: two ordinary rows, unlike amounts and accounts, full-batch rollback.
        let cashB = LedgerAccount(name: "实验收入现金", openingBalanceMinor: 50300, bookID: book.id)
        let incomeCategory = LedgerCategory(bookID: book.id, name: "实验工资", kind: .income)
        var expense2 = expense; expense2.amountMinor = 200; expense2.note = "实验支出2"
        let income3 = LedgerEntry(date: date, kind: .income, amountMinor: 300, accountID: cashB.id, category: incomeCategory.name, note: "实验收入3", bookID: book.id, categoryID: incomeCategory.id, createdAt: date, updatedAt: date)
        var mixedSeed = seed; mixedSeed.accounts.append(cashB); mixedSeed.categories.append(incomeCategory); mixedSeed.entries = [expense2,income3,sentinel]
        mixedSeed.accounts[0].openingBalanceMinor = 99800
        let mixedPath = root.appendingPathComponent("mixed.json");try LedgerPersistence(fileURL:mixedPath).save(mixedSeed)
        let mixed = LedgerStore(fileURL:mixedPath);mixed.selectBook(book.id)
        let selected: Set<UUID> = [expense2.id,income3.id]
        check(mixed.batchUpdateCurrency(entryIDs:selected,currencyCode:"USD",rate:"6.68254338") == nil,"CA mixed batch succeeds")
        let expUSD=mixed.entries.first{$0.id==expense2.id}!,incUSD=mixed.entries.first{$0.id==income3.id}!
        check(expUSD.amountMinor==1337 && expUSD.originalAmountMinor==200 && incUSD.amountMinor==2005 && incUSD.originalAmountMinor==300,"CA independently rounds each nominal amount")
        check(mixed.balanceMinor(for:account.id)==98463 && mixed.balanceMinor(for:cashB.id)==52305,"CA two cash balances match source")
        for (row,baseline) in [(expUSD,expense2),(incUSD,income3)] {
            var comparable=row;comparable.amountMinor=baseline.amountMinor;comparable.originalAmountMinor=nil;comparable.exchangeRate=nil;comparable.currencyCode="CNY";comparable.updatedAt=baseline.updatedAt
            check(comparable==baseline,"CA every unrelated row field preserved")
        }
        let mixedUSDBytes=try Data(contentsOf:mixedPath)
        check(mixed.batchUpdateCurrency(entryIDs:selected,currencyCode:"USD",rate:"bad")==nil && (try? Data(contentsOf:mixedPath))==mixedUSDBytes,"CA whole same-currency selection byte no-op")
        let mixedRestart=LedgerStore(fileURL:mixedPath);mixedRestart.selectBook(book.id)
        check((try? Data(contentsOf:mixedPath))==mixedUSDBytes && mixedRestart.entries == (try? LedgerPersistence(fileURL:mixedPath).loadOrSeed())?.entries.filter{$0.bookID==book.id} && mixedRestart.balanceMinor(for:cashB.id)==52305,"CA restart retains all records and cash")
        check(mixedRestart.batchUpdateCurrency(entryIDs:selected,currencyCode:"CNY",rate:"")==nil,"CA mixed reverse succeeds")
        check(mixedRestart.balanceMinor(for:account.id)==99600 && mixedRestart.balanceMinor(for:cashB.id)==50600,"CA reverse restores both balances")
        for baseline in [expense2,income3] { var row=mixedRestart.entries.first{$0.id==baseline.id}!;row.updatedAt=baseline.updatedAt;check(row==baseline,"CA reverse clears conversion metadata and preserves all other fields") }
        let corruptions: [(String,(inout LedgerDocument)->Void)] = [
            ("second row attachment",{$0.entries[1].attachmentPaths=["experimental.png"]}),
            ("second row wrong category",{$0.entries[1].categoryID=category.id}),
            ("second row foreign account",{$0.accounts[1].currencyCode="USD"}),
            ("second row overflow",{$0.entries[1].amountMinor=Int64.max}),
            ("second cash balance overflow",{$0.accounts[1].openingBalanceMinor=Int64.max-300}),
            ("mixed malformed original currencies",{$0.entries[1].currencyCode="USD";$0.entries[1].originalAmountMinor=300;$0.entries[1].amountMinor=2005;$0.entries[1].exchangeRate="bad"})
        ]
        for (name, mutate) in corruptions {
            var invalid=mixedSeed;mutate(&invalid)
            let testPath=root.appendingPathComponent(UUID().uuidString+".json");try LedgerPersistence(fileURL:testPath).save(invalid)
            let guarded=LedgerStore(fileURL:testPath);guarded.selectBook(book.id)
            let before=try Data(contentsOf:testPath),rows=guarded.entries
            check(guarded.batchUpdateCurrency(entryIDs:selected,currencyCode:"USD",rate:"6.68254338") != nil,"CA invalid whole batch rejects: "+name)
            check((try? Data(contentsOf:testPath))==before && guarded.entries==rows,"CA no first-row partial mutation: "+name)
        }
        var sameAccount=mixedSeed;sameAccount.entries[1].accountID=account.id
        let sharedPath=root.appendingPathComponent("shared-cash.json");try LedgerPersistence(fileURL:sharedPath).save(sameAccount)
        let shared=LedgerStore(fileURL:sharedPath);shared.selectBook(book.id)
        check(shared.batchUpdateCurrency(entryIDs:selected,currencyCode:"USD",rate:"6.68254338")==nil && shared.balanceMinor(for:account.id)==100468,"mixed shared endpoint posts each row once")
        var twoExpenses=mixedSeed;twoExpenses.entries[1].kind = .expense;twoExpenses.entries[1].categoryID=category.id;twoExpenses.entries[1].category=category.name
        let twoPath=root.appendingPathComponent("two-expenses.json");try LedgerPersistence(fileURL:twoPath).save(twoExpenses)
        let two=LedgerStore(fileURL:twoPath);two.selectBook(book.id)
        check(two.batchUpdateCurrency(entryIDs:selected,currencyCode:"USD",rate:"6.68254338")==nil && two.balanceMinor(for:cashB.id)==48295,"multiple ordinary expenses use same validated path")
        let mixedFailPath=root.appendingPathComponent("mixed-failure.json");try LedgerPersistence(fileURL:mixedFailPath).save(mixedSeed)
        let mixedFail=LedgerStore(fileURL:mixedFailPath);mixedFail.selectBook(book.id);let oldRows=mixedFail.entries
        try FileManager.default.removeItem(at:mixedFailPath);try FileManager.default.createDirectory(at:mixedFailPath,withIntermediateDirectories:false)
        check(mixedFail.batchUpdateCurrency(entryIDs:selected,currencyCode:"USD",rate:"6.68254338") != nil && mixedFail.entries==oldRows,"CA failed persistence publishes neither changed row")
        // CC observed CNY→HKD→GBP→CNY: use displayed numbers, never the prior base.
        let ccPath=root.appendingPathComponent("other-currencies.json");try LedgerPersistence(fileURL:ccPath).save(mixedSeed)
        let cc=LedgerStore(fileURL:ccPath);cc.selectBook(book.id)
        for (code,rate,expenseBase,incomeBase,expectedCashA,expectedCashB) in [
            ("HKD","0.85171409",Int64(170),Int64(256),Int64(99630),Int64(50556)),
            ("GBP","8.83461401",1767,2650,98033,52950),
            ("USD","6.68254338",1337,2005,98463,52305),
            ("CNY","ignored",200,300,99600,50600)
        ] {
            check(cc.batchUpdateCurrency(entryIDs:selected,currencyCode:code,rate:rate)==nil,"CC switches whole batch to "+code)
            let rows=cc.entries,exp=rows.first{$0.id==expense2.id}!,inc=rows.first{$0.id==income3.id}!
            check(exp.amountMinor==expenseBase && inc.amountMinor==incomeBase && exp.currencyCode==code && inc.currencyCode==code,"CC each independently rounded base matches "+code)
            check(cc.balanceMinor(for:account.id)==expectedCashA && cc.balanceMinor(for:cashB.id)==expectedCashB,"CC independent cash postings match "+code)
            check(exp.originalAmountMinor==(code=="CNY" ? nil:200) && inc.originalAmountMinor==(code=="CNY" ? nil:300) && exp.exchangeRate==(code=="CNY" ? nil:rate) && inc.exchangeRate==(code=="CNY" ? nil:rate),"CC displayed-number and quote triples preserved "+code)
            let before=try Data(contentsOf:ccPath)
            check(cc.batchUpdateCurrency(entryIDs:selected,currencyCode:code,rate:"bad")==nil && (try? Data(contentsOf:ccPath))==before,"CC same-currency never rewrites "+code)
            let reopened=LedgerStore(fileURL:ccPath);reopened.selectBook(book.id)
            check(reopened.entries==(try? LedgerPersistence(fileURL:ccPath).loadOrSeed())?.entries.filter{$0.bookID==book.id} && reopened.balanceMinor(for:cashB.id)==expectedCashB,"CC persists each intermediate "+code)
        }
        for baseline in [expense2,income3] { var row=cc.entries.first{$0.id==baseline.id}!;row.updatedAt=baseline.updatedAt;check(row==baseline,"CC multicurrency roundtrip every unrelated field exact") }
        var mixedCurrencies=mixedSeed;mixedCurrencies.entries[0].currencyCode="USD";mixedCurrencies.entries[0].originalAmountMinor=200;mixedCurrencies.entries[0].amountMinor=1337;mixedCurrencies.entries[0].exchangeRate="6.68254338"
        let cePath=root.appendingPathComponent("mixed-original-currencies.json");try LedgerPersistence(fileURL:cePath).save(mixedCurrencies)
        let ce=LedgerStore(fileURL:cePath);ce.selectBook(book.id)
        check(ce.batchUpdateCurrency(entryIDs:selected,currencyCode:"HKD",rate:"0.85171409")==nil,"CE mixed USDexpense and CNYincome change together")
        check(ce.entries.first{$0.id==expense2.id}?.amountMinor==170 && ce.entries.first{$0.id==income3.id}?.amountMinor==256,"CE uses per-row nominal not old CNYbase")
        check(ce.balanceMinor(for:account.id)==99630 && ce.balanceMinor(for:cashB.id)==50556,"CE removes old postings and posts new bases once")
        check(ce.batchUpdateCurrency(entryIDs:selected,currencyCode:"CNY",rate:"")==nil && ce.balanceMinor(for:account.id)==99600 && ce.balanceMinor(for:cashB.id)==50600,"CE CNYreturn nominal2/3 and both endpoints exact")
        for baseline in [expense2,income3] { var row=ce.entries.first{$0.id==baseline.id}!;row.updatedAt=baseline.updatedAt;check(row==baseline,"CE CNYreturn all unrelatedfields unchanged") }
        let partialPath=root.appendingPathComponent("partial-same-currency.json");try LedgerPersistence(fileURL:partialPath).save(mixedCurrencies)
        let partial=LedgerStore(fileURL:partialPath);partial.selectBook(book.id);let unchanged=partial.entries.first{$0.id==expense2.id}!
        check(partial.batchUpdateCurrency(entryIDs:selected,currencyCode:"USD",rate:"6.68254338")==nil,"mixed batch accepts one already-target row")
        check(partial.entries.first{$0.id==expense2.id}==unchanged,"already-target row retains saved quote and timestamp exactly")
        check(partial.entries.first{$0.id==income3.id}?.amountMinor==2005 && partial.balanceMinor(for:account.id)==98463 && partial.balanceMinor(for:cashB.id)==52305,"only other row changes in partial-same batch")
        var invalidMixed=mixedCurrencies;invalidMixed.entries[1].tagIDs=[UUID()]
        let invalidMixedPath=root.appendingPathComponent("mixed-invalid-second.json");try LedgerPersistence(fileURL:invalidMixedPath).save(invalidMixed)
        let invalidMixedStore=LedgerStore(fileURL:invalidMixedPath);invalidMixedStore.selectBook(book.id);let invalidMixedBytes=try Data(contentsOf:invalidMixedPath),invalidMixedRows=invalidMixedStore.entries
        check(invalidMixedStore.batchUpdateCurrency(entryIDs:selected,currencyCode:"HKD",rate:"0.85171409") != nil && (try? Data(contentsOf:invalidMixedPath))==invalidMixedBytes && invalidMixedStore.entries==invalidMixedRows,"CE one invalid row leaves whole mixed-original batch exact")
        var discountSeed = seed
        discountSeed.entries[0].amountMinor = 200
        discountSeed.entries[0].discountMinor = 100
        discountSeed.entries[0].discountAccountID = account.id
        let discountPath = root.appendingPathComponent("CN-discount.json")
        try LedgerPersistence(fileURL:discountPath).save(discountSeed)
        let discountBaseline = try LedgerPersistence(fileURL:discountPath).loadOrSeed()
        let discounted = LedgerStore(fileURL:discountPath);discounted.selectBook(book.id)
        check(discounted.balanceMinor(for:account.id) == 99900,"CN CNY2 less1 posts1")
        check(discounted.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68748012") == nil,"CN discount currency change accepted")
        let discountUSD = discounted.entries[0]
        check(discountUSD.amountMinor == 1337 && discountUSD.originalAmountMinor == 200 && discountUSD.originalDiscountMinor == 100 && discountUSD.discountMinor == 669,"CN original gross and discount plus separately rounded base components retained")
        check(discountUSD.expensePaidMinor == 669 && discounted.balanceMinor(for:account.id) == 99331,"CN net converts once; avoids erroneous668 debit")
        let discountSaved = try LedgerPersistence(fileURL:discountPath).loadOrSeed()
        check(discountSaved.schemaVersion >= 10 && LedgerAccountValuation.validationError(in:discountSaved) == nil,"new discount semantics versioned and validated")
        check(LedgerSearchEngine.summary([discountUSD],document:discountSaved)?.expense == 669 && LedgerSearchEngine.summary([discountUSD],document:discountSaved)?.discount == 669,"search net and discount use separate observed rounding")
        check(discounted.accountLedgerRows(account.id).first?.change == -669,"account timeline posts net only once")
        check(discountSaved.books == discountBaseline.books && discountSaved.accounts == discountBaseline.accounts && discountSaved.categories == discountBaseline.categories && discountSaved.entries.first(where:{$0.id==sentinel.id}) == sentinel,"CN preserves metadata and other book entry")
        let discountBytes = try Data(contentsOf:discountPath)
        let protectedDraft = discounted.makeDraft(kind:.expense,editing:discountUSD.id)
        check(protectedDraft.discountText == "1", "CN edit draft retains nominal discount rather than base cents")
        check(discounted.save(protectedDraft) != nil && (try? Data(contentsOf:discountPath)) == discountBytes,"unverified single discount edit is byte-preserving and explicitly blocked")
        check(discounted.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"9") == nil && (try? Data(contentsOf:discountPath)) == discountBytes,"same USD discount no repricing")
        let discountRestart = LedgerStore(fileURL:discountPath);discountRestart.selectBook(book.id)
        check(discountRestart.entries[0] == discountSaved.entries.first(where:{$0.id==expense.id}) && discountRestart.balanceMinor(for:account.id) == 99331,"discount snapshot and net survive reload")
        check(discountRestart.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"HKD",rate:"0.85") != nil && (try? Data(contentsOf:discountPath)) == discountBytes,"unobserved discount currency remains blocked without writes")
        check(discountRestart.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"CNY",rate:"ignored") == nil,"CN CNY return succeeds")
        var discountReturned = discountRestart.entries[0];discountReturned.updatedAt=discountBaseline.entries[0].updatedAt
        check(discountReturned == discountBaseline.entries[0] && discountRestart.balanceMinor(for:account.id) == 99900,"CN entire original record restored on return")
        let discountCorruptions: [(String,(inout LedgerDocument)->Void)] = [
            ("bad nominal discount",{$0.entries[0].originalDiscountMinor=201}),
            ("wrong base discount",{$0.entries[0].discountMinor=668}),
            ("wrong endpoint",{$0.entries[0].discountAccountID=nil}),
            ("linked receipt",{$0.entries[0].sourceExpenseID=sentinel.id}),
            ("old schema",{$0.schemaVersion=9}),
            ("noncash",{$0.accounts[0].kind = .bank})
        ]
        for (name,mutate) in discountCorruptions {
            var invalid=discountSaved
            invalid.entries.swapAt(0,invalid.entries.firstIndex(where:{$0.id==expense.id})!)
            mutate(&invalid)
            check(LedgerAccountValuation.validationError(in:invalid) != nil,"CN corrupt snapshot rejected: "+name)
        }
        let cpTag = LedgerTag(bookID:book.id,name:"实验CP标签",sortOrder:0)
        var cpSeed = seed;cpSeed.tags=[cpTag];cpSeed.entries[0].amountMinor=200;cpSeed.entries[0].tagIDs=[cpTag.id]
        let cpPath=root.appendingPathComponent("CP-tag.json");try LedgerPersistence(fileURL:cpPath).save(cpSeed)
        let cpBefore=try LedgerPersistence(fileURL:cpPath).loadOrSeed()
        let cpStore=LedgerStore(fileURL:cpPath);cpStore.selectBook(book.id)
        check(cpStore.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68748012") == nil,"CP single existing tag permits observed CNY/USD expense change")
        let cpSaved=try LedgerPersistence(fileURL:cpPath).loadOrSeed(),cpUSD=cpStore.entries[0]
        check(cpUSD.tagIDs == [cpTag.id] && cpUSD.amountMinor == 1337 && cpUSD.originalAmountMinor == 200 && cpStore.balanceMinor(for:account.id) == 98663,"CP retains tag identity with converted amount and cash")
        check(cpSaved.tags == cpBefore.tags && cpSaved.accounts == cpBefore.accounts && cpSaved.categories == cpBefore.categories && cpSaved.entries.first(where:{$0.id==sentinel.id}) == sentinel,"CP never edits tag definitions or unrelated objects")
        let cpRestart=LedgerStore(fileURL:cpPath);cpRestart.selectBook(book.id)
        check(cpRestart.entries[0] == cpSaved.entries.first(where:{$0.id==expense.id}) && cpRestart.entries[0].tagIDs == [cpTag.id],"CP snapshot tag survives restart")
        let cpBytes=try Data(contentsOf:cpPath)
        check(cpRestart.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"HKD",rate:"0.85") != nil && (try? Data(contentsOf:cpPath)) == cpBytes,"CP other tagged currency remains guarded")
        check(cpRestart.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"CNY",rate:"ignored") == nil,"CP original CNY restored")
        var cpReturned=cpRestart.entries[0];cpReturned.updatedAt=cpBefore.entries[0].updatedAt
        check(cpReturned == cpBefore.entries[0] && cpRestart.balanceMinor(for:account.id) == 99800,"CP entire tagged entry roundtrip exact")
        for mode in ["archived-tag","unavailable-tag","duplicate-tag","discount-other-account"] {
            var cpInvalid=cpSeed
            switch mode {
            case "archived-tag":cpInvalid.tags[0].isArchived=true
            case "unavailable-tag":cpInvalid.tags[0].bookID=other.id
            case "duplicate-tag":cpInvalid.entries[0].tagIDs=[cpTag.id,cpTag.id]
            default:cpInvalid.entries[0].discountMinor=100;cpInvalid.entries[0].discountAccountID=UUID()
            }
            let cpBadPath=root.appendingPathComponent("CP-"+mode+".json");try LedgerPersistence(fileURL:cpBadPath).save(cpInvalid)
            let cpBad=LedgerStore(fileURL:cpBadPath);cpBad.selectBook(book.id);let cpBadBytes=try Data(contentsOf:cpBadPath)
            check(cpBad.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68748012") != nil && (try? Data(contentsOf:cpBadPath)) == cpBadBytes,"CP rejects whole unobserved tag combination: "+mode)
        }
        // CR original runtime: transfer2 + source-paid fee1 -> USD2 + USD1.
        var crCashA=account; crCashA.openingBalanceMinor=99800
        var crCashB=cashB; crCashB.openingBalanceMinor=50300
        let crEntry=LedgerEntry(date:date,kind:.transfer,amountMinor:200,fromAccountID:account.id,toAccountID:cashB.id,feeMinor:100,feeAccountID:account.id,category:"转账",note:"实验费用CR",bookID:book.id,createdAt:date,updatedAt:date)
        let crSeed=LedgerDocument(books:[book,other],accounts:[crCashA,crCashB],categories:[category],tags:[],entries:[crEntry,sentinel])
        let crPath=root.appendingPathComponent("CR-fee.json");try LedgerPersistence(fileURL:crPath).save(crSeed)
        let crBefore=try LedgerPersistence(fileURL:crPath).loadOrSeed()
        let crStore=LedgerStore(fileURL:crPath);crStore.selectBook(book.id)
        check(crStore.balanceMinor(for:account.id)==99500 && crStore.balanceMinor(for:cashB.id)==50500,"CR CNY principal and source fee posted once")
        check(crStore.batchUpdateCurrency(entryIDs:[crEntry.id],currencyCode:"USD",rate:"6.68748012")==nil,"CR USD accepted")
        let crUSD=crStore.entries.first{$0.id==crEntry.id}!
        check(crUSD.amountMinor==1337 && crUSD.feeMinor==669 && crUSD.originalAmountMinor==200 && crUSD.originalFeeMinor==100 && crUSD.exchangeRate=="6.68748012" && crUSD.currencyCode=="USD","CR nominal and base principal and fee retained")
        check(crStore.balanceMinor(for:account.id)==97794 && crStore.balanceMinor(for:cashB.id)==51637,"CR exact observed A977.94 B516.37")
        check(LedgerCurrency.displayEntryAmount(crUSD)=="$2.00" && LedgerCurrency.displayEntryFee(crUSD)=="$1.00","CR frontend native amount labels")
        let crSaved=try LedgerPersistence(fileURL:crPath).loadOrSeed()
        check(crSaved.schemaVersion>=11 && LedgerAccountValuation.validationError(in:crSaved)==nil,"CR snapshot version and validation")
        check(LedgerSearchEngine.summary([crUSD],document:crSaved)?.expense==0 && LedgerSearchEngine.summary([crUSD],document:crSaved)?.fee==669 && LedgerSearchEngine.summary([crUSD],document:crSaved)?.transfer==1337,"CR search keeps fee and transfer in their separate summary fields")
        check(crSaved.books==crBefore.books && crSaved.accounts==crBefore.accounts && crSaved.categories==crBefore.categories && crSaved.tags==crBefore.tags && crSaved.entries.first{$0.id==sentinel.id}==sentinel,"CR all metadata and other book preserved")
        let crBytes=try Data(contentsOf:crPath),crDraft=crStore.makeDraft(kind:.transfer,editing:crEntry.id)
        check(crDraft.amountText=="2" && crDraft.feeText=="1" && crStore.save(crDraft) != nil && (try? Data(contentsOf:crPath))==crBytes,"CR nominal draft and unverified single save remains byte-preserving")
        check(crStore.batchUpdateCurrency(entryIDs:[crEntry.id],currencyCode:"USD",rate:"9")==nil && (try? Data(contentsOf:crPath))==crBytes,"CR same currency never reprices")
        let crRestart=LedgerStore(fileURL:crPath);crRestart.selectBook(book.id)
        check(crRestart.entries.first{$0.id==crEntry.id}==crSaved.entries.first{$0.id==crEntry.id} && crRestart.balanceMinor(for:account.id)==97794,"CR actual persistence reload")
        check(crRestart.batchUpdateCurrency(entryIDs:[crEntry.id],currencyCode:"HKD",rate:"0.85") != nil && (try? Data(contentsOf:crPath))==crBytes,"CR other currency guarded")
        check(crRestart.batchUpdateCurrency(entryIDs:[crEntry.id],currencyCode:"CNY",rate:"ignored")==nil,"CR CNY return")
        var crReturned=crRestart.entries.first{$0.id==crEntry.id}!;crReturned.updatedAt=crBefore.entries.first{$0.id==crEntry.id}!.updatedAt
        check(crReturned==crBefore.entries.first{$0.id==crEntry.id} && crRestart.balanceMinor(for:account.id)==99500 && crRestart.balanceMinor(for:cashB.id)==50500,"CR exact return with original IDs and fields")
        let crMutations:[(String,(inout LedgerDocument)->Void)]=[
            ("wrong fee endpoint",{$0.entries[0].feeAccountID=UUID()}),
            ("same endpoints",{$0.entries[0].toAccountID=account.id}),
            ("bank endpoint",{$0.accounts[0].kind = .bank}),
            ("hidden endpoint",{$0.accounts[0].isHidden=true}),
            ("foreign endpoint",{$0.accounts[1].currencyCode="USD"}),
            ("discount",{$0.entries[0].discountMinor=1;$0.entries[0].discountAccountID=account.id}),
            ("tag",{$0.entries[0].tagIDs=[UUID()]}),
            ("image",{$0.entries[0].attachmentPaths=["fictional.png"]}),
            ("nil fee",{$0.entries[0].feeMinor=0}),
            ("linked source",{$0.entries[0].sourceExpenseID=sentinel.id}),
            ("unrelated category",{$0.entries[0].categoryID=category.id}),
            ("overflow",{$0.accounts[0].openingBalanceMinor = -Int64.max+400})
        ]
        for (name,mutate) in crMutations {
            var invalid=crSeed;mutate(&invalid)
            let path=root.appendingPathComponent(UUID().uuidString+".json");try LedgerPersistence(fileURL:path).save(invalid)
            let guarded=LedgerStore(fileURL:path);guarded.selectBook(book.id);let bytes=try Data(contentsOf:path),rows=guarded.entries
            check(guarded.batchUpdateCurrency(entryIDs:[crEntry.id],currencyCode:"USD",rate:"6.68748012") != nil && (try? Data(contentsOf:path))==bytes && guarded.entries==rows,"CR rejects unobserved combination atomically: "+name)
        }
        for mode in ["wrong-fee","missing-fee","old-schema","wrong-original","wrong-rate"] {
            var bad=crSaved;let index=bad.entries.firstIndex{$0.id==crEntry.id}!
            switch mode {case "wrong-fee":bad.entries[index].feeMinor=668;case "missing-fee":bad.entries[index].originalFeeMinor=nil;case "old-schema":bad.schemaVersion=10;case "wrong-original":bad.entries[index].originalFeeMinor=200;default:bad.entries[index].exchangeRate="0"}
            // Missing fee snapshot is rejected when conversion is requested; all present snapshots validate on load/save.
            check(LedgerAccountValuation.validationError(in:bad) != nil,"CR invalid snapshot rejected: "+mode)
        }
        var crMixed=crSeed;crMixed.entries.append(expense)
        let crMixedPath=root.appendingPathComponent("CR-mixed.json");try LedgerPersistence(fileURL:crMixedPath).save(crMixed)
        let crMixedStore=LedgerStore(fileURL:crMixedPath);crMixedStore.selectBook(book.id);let crMixedBytes=try Data(contentsOf:crMixedPath)
        check(crMixedStore.batchUpdateCurrency(entryIDs:[crEntry.id,expense.id],currencyCode:"USD",rate:"6.68748012") == nil &&
              (try? Data(contentsOf:crMixedPath)) != crMixedBytes && crMixedStore.entries.allSatisfy { $0.currencyCode == "USD" },
              "Eligible fee transfer and ordinary expense convert in a single write")
        let crFailPath=root.appendingPathComponent("CR-fail.json");try LedgerPersistence(fileURL:crFailPath).save(crSeed)
        let crFail=LedgerStore(fileURL:crFailPath);crFail.selectBook(book.id);let crRows=crFail.entries
        try FileManager.default.removeItem(at:crFailPath);try FileManager.default.createDirectory(at:crFailPath,withIntermediateDirectories:false)
        check(crFail.batchUpdateCurrency(entryIDs:[crEntry.id],currencyCode:"USD",rate:"6.68748012") != nil && crFail.entries==crRows,"CR persistence failure publishes no partial result")
        // CT: one valid owned bitmap on a single ordinary CNY cash expense.
        let ctImage = testBitmap
        let ctRelative="attachments/CT-grid.png",ctURL=root.appendingPathComponent("attachments/CT-grid.png")
        try FileManager.default.createDirectory(at:ctURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        try ctImage.write(to:ctURL)
        var ctSeed=seed;ctSeed.entries[0].amountMinor=200;ctSeed.entries[0].attachmentPaths=[ctRelative]
        let ctPath=root.appendingPathComponent("CT-image.json");try LedgerPersistence(fileURL:ctPath).save(ctSeed)
        let ctBefore=try LedgerPersistence(fileURL:ctPath).loadOrSeed()
        let ctStore=LedgerStore(fileURL:ctPath);ctStore.selectBook(book.id)
        check(ctStore.imageStorage.thumbnail(.existing(ctRelative)) != nil,"CT synthetic source bitmap decodes")
        check(ctStore.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68675952")==nil,"CT one image ordinary cash expense accepted")
        let ctUSD=ctStore.entries.first{$0.id==expense.id}!,ctSaved=try LedgerPersistence(fileURL:ctPath).loadOrSeed()
        check(ctUSD.originalAmountMinor==200 && ctUSD.amountMinor==1337 && ctUSD.attachmentPaths==[ctRelative] && ctStore.balanceMinor(for:account.id)==98663,"CT USD2/base13.37 keeps exact image path and base posting")
        check((try? Data(contentsOf:ctURL))==ctImage,"CT currency conversion does not rewrite image bytes")
        let ctBytes=try Data(contentsOf:ctPath)
        check(ctStore.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"9")==nil && (try? Data(contentsOf:ctPath))==ctBytes,"CT same USD no repricing")
        let ctRestart=LedgerStore(fileURL:ctPath);ctRestart.selectBook(book.id)
        check(ctRestart.entries.first{$0.id==expense.id}==ctSaved.entries.first{$0.id==expense.id} && ctRestart.imageStorage.thumbnail(.existing(ctRelative)) != nil && (try? Data(contentsOf:ctURL))==ctImage,"CT reload keeps entire stored row and renderable exact file")
        check(ctRestart.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"CNY",rate:"ignored")==nil,"CT CNY return accepted")
        var ctReturned=ctRestart.entries.first{$0.id==expense.id}!;ctReturned.updatedAt=ctBefore.entries.first{$0.id==expense.id}!.updatedAt
        check(ctReturned==ctBefore.entries.first{$0.id==expense.id} && (try? Data(contentsOf:ctURL))==ctImage,"CT full original fields and bitmap bytes restored unchanged")
        let ctCorrupt=root.appendingPathComponent("attachments/CT-corrupt.png");try Data("invalid".utf8).write(to:ctCorrupt)
        let ctOutside=root.appendingPathComponent("CT-outside.png");try ctImage.write(to:ctOutside)
        let ctLink=root.appendingPathComponent("attachments/CT-link.png");try FileManager.default.createSymbolicLink(at:ctLink,withDestinationURL:ctOutside)
        for mode in ["missing","corrupt","escape","symlink","one-of-two-missing","discount-other-account","archived-tag","income","invalid-mixed-selection","HKD"] {
            var bad=ctSeed;var target="USD";var ids:Set<UUID>=[expense.id]
            switch mode {
            case "missing":bad.entries[0].attachmentPaths=["attachments/missing.png"]
            case "corrupt":bad.entries[0].attachmentPaths=["attachments/CT-corrupt.png"]
            case "escape":bad.entries[0].attachmentPaths=["../CT-outside.png"]
            case "symlink":bad.entries[0].attachmentPaths=["attachments/CT-link.png"]
            case "one-of-two-missing":bad.entries[0].attachmentPaths=[ctRelative,"attachments/another.png"]
            case "discount-other-account":bad.entries[0].discountMinor=100;bad.entries[0].discountAccountID=UUID()
            case "archived-tag":bad.tags=[cpTag];bad.tags[0].isArchived=true;bad.entries[0].tagIDs=[cpTag.id]
            case "income":bad.entries[0].kind = .income
            case "invalid-mixed-selection":var second=expense;second.id=UUID();second.categoryID=nil;bad.entries.append(second);ids.insert(second.id)
            default:target="HKD"
            }
            let path=root.appendingPathComponent("CT-"+mode+".json");try LedgerPersistence(fileURL:path).save(bad)
            let guarded=LedgerStore(fileURL:path);guarded.selectBook(book.id);let bytes=try Data(contentsOf:path),rows=guarded.entries
            check(guarded.batchUpdateCurrency(entryIDs:ids,currencyCode:target,rate:"6.68675952") != nil && (try? Data(contentsOf:path))==bytes && guarded.entries==rows && (try? Data(contentsOf:ctURL))==ctImage,"CT unobserved or invalid image branch rejects without ledger/media writes: "+mode)
        }
        let ctFailPath=root.appendingPathComponent("CT-fail.json");try LedgerPersistence(fileURL:ctFailPath).save(ctSeed)
        let ctFail=LedgerStore(fileURL:ctFailPath);ctFail.selectBook(book.id);let ctFailRows=ctFail.entries
        try FileManager.default.removeItem(at:ctFailPath);try FileManager.default.createDirectory(at:ctFailPath,withIntermediateDirectories:false)
        check(ctFail.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68675952") != nil && ctFail.entries==ctFailRows && (try? Data(contentsOf:ctURL))==ctImage,"CT persist failure leaves published rows and media unchanged")
        // DG: source-backed single expense with discount + existing tag + owned image.
        var dgSeed=ctSeed;dgSeed.tags=[cpTag];dgSeed.entries[0].tagIDs=[cpTag.id]
        dgSeed.entries[0].discountMinor=100;dgSeed.entries[0].discountAccountID=account.id
        let dgPath=root.appendingPathComponent("DG-combined.json");try LedgerPersistence(fileURL:dgPath).save(dgSeed)
        let dgBefore=try LedgerPersistence(fileURL:dgPath).loadOrSeed()
        let dgStore=LedgerStore(fileURL:dgPath);dgStore.selectBook(book.id)
        check(dgStore.balanceMinor(for:account.id)==99900,"DG initial expense2-discount1 debits once")
        check(dgStore.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68675952")==nil,"DG single combined discount/tag/image expense accepts USD")
        let dgUSD=dgStore.entries.first{$0.id==expense.id}!,dgSaved=try LedgerPersistence(fileURL:dgPath).loadOrSeed()
        check(dgUSD.amountMinor==1337 && dgUSD.originalAmountMinor==200 && dgUSD.originalDiscountMinor==100 && dgUSD.foreignExpensePaidMinor==669 && dgStore.balanceMinor(for:account.id)==99331,"DG displayed USD2/discount1 pays base6.69, not separately rounded6.68")
        check(dgUSD.tagIDs==[cpTag.id] && dgUSD.attachmentPaths==[ctRelative] && (try? Data(contentsOf:ctURL))==ctImage && dgStore.imageStorage.thumbnail(.existing(ctRelative)) != nil,"DG exact tag identity, path, bitmap bytes and renderability retained")
        check(dgSaved.books==dgBefore.books && dgSaved.accounts==dgBefore.accounts && dgSaved.categories==dgBefore.categories && dgSaved.tags==dgBefore.tags && dgSaved.entries.first{$0.id==sentinel.id}==sentinel,"DG all metadata and unselected other-book row exact")
        check(LedgerCurrency.displayEntryAmount(dgUSD)=="$2.00" && LedgerCurrency.displayEntryDiscount(dgUSD)=="$1.00" && LedgerCurrency.displayEntryExpensePaid(dgUSD)=="$1.00", "DG display separates nominal gross/discount/paid from rounded base amounts")
        let dgBytes=try Data(contentsOf:dgPath)
        check(dgStore.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"9")==nil && (try? Data(contentsOf:dgPath))==dgBytes,"DG same USD is exact no-op")
        let dgReload=LedgerStore(fileURL:dgPath);dgReload.selectBook(book.id)
        check(dgReload.entries.first{$0.id==expense.id}==dgSaved.entries.first{$0.id==expense.id} && dgReload.balanceMinor(for:account.id)==99331 && (try? Data(contentsOf:ctURL))==ctImage,"DG complete combined row, cash and bitmap survive reload")
        check(dgReload.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"CNY",rate:"ignored")==nil,"DG CNY return accepted")
        var dgReturned=dgReload.entries.first{$0.id==expense.id}!;dgReturned.updatedAt=dgBefore.entries[0].updatedAt
        check(dgReturned==dgBefore.entries[0] && dgReload.balanceMinor(for:account.id)==99900 && (try? Data(contentsOf:ctURL))==ctImage,"DG all original fields and media restored without rounding drift")
        check(LedgerCurrency.displayEntryExpensePaid(dgReturned)=="¥1.00", "DG CNY display returns actual paid amount")
        for mode in ["missing-tag","archived-tag","unavailable-tag","duplicate-tag","duplicate-image","missing-image","corrupt-image","symlink","discount-account","excess-discount","income","bank","location","split","linked","HKD","invalid-mixed-selection"] {
            var bad=dgSeed;var code="USD";var ids:Set<UUID>=[expense.id]
            switch mode {
            case "missing-tag":bad.tags=[]
            case "archived-tag":bad.tags[0].isArchived=true
            case "unavailable-tag":bad.tags[0].bookID=other.id
            case "duplicate-tag":bad.entries[0].tagIDs.append(cpTag.id)
            case "duplicate-image":bad.entries[0].attachmentPaths.append(ctRelative)
            case "missing-image":bad.entries[0].attachmentPaths=["attachments/missing.png"]
            case "corrupt-image":bad.entries[0].attachmentPaths=["attachments/CT-corrupt.png"]
            case "symlink":bad.entries[0].attachmentPaths=["attachments/CT-link.png"]
            case "discount-account":bad.entries[0].discountAccountID=UUID()
            case "excess-discount":bad.entries[0].discountMinor=201
            case "income":bad.entries[0].kind = .income
            case "bank":bad.accounts[0].kind = .bank
            case "location":bad.entries[0].location=LedgerLocation(latitude:"0",longitude:"0",label:"实验位置")
            case "split": addSibling(&bad)
            case "linked":bad.entries.append(LedgerEntry(date:date,kind:.refund,amountMinor:1,sourceExpenseID:expense.id,category:"实验退款",note:"实验",bookID:book.id))
            case "HKD":code="HKD"
            default:var row=expense;row.id=UUID();row.categoryID=nil;bad.entries.append(row);ids.insert(row.id)
            }
            let file=root.appendingPathComponent("DG-"+mode+".json");try LedgerPersistence(fileURL:file).save(bad)
            let guarded=LedgerStore(fileURL:file);guarded.selectBook(book.id);let bytes=try Data(contentsOf:file),rows=guarded.entries
            check(guarded.batchUpdateCurrency(entryIDs:ids,currencyCode:code,rate:"6.68675952") != nil && (try? Data(contentsOf:file))==bytes && guarded.entries==rows && (try? Data(contentsOf:ctURL))==ctImage,"DG invalid/unobserved combination rejects atomically: "+mode)
        }
        let dgFailPath=root.appendingPathComponent("DG-fail.json");try LedgerPersistence(fileURL:dgFailPath).save(dgSeed)
        let dgFail=LedgerStore(fileURL:dgFailPath);dgFail.selectBook(book.id);let dgRows=dgFail.entries,dgAccounts=dgFail.accounts
        try FileManager.default.removeItem(at:dgFailPath);try FileManager.default.createDirectory(at:dgFailPath,withIntermediateDirectories:false)
        check(dgFail.batchUpdateCurrency(entryIDs:[expense.id],currencyCode:"USD",rate:"6.68675952") != nil && dgFail.entries==dgRows && dgFail.accounts==dgAccounts && (try? Data(contentsOf:ctURL))==ctImage,"DG persistence failure publishes no partial conversion or media change")
        print("PASS: \(checks) isolated BX CA CC CE CN CP CR CT DG batch-currency checks")
    }

    private static func checkExpenseMetadata(in root: URL) throws {
        var count = 0
        func require(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else {
                throw NSError(domain: "BatchExpenseMetadata", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            count += 1
        }

        let a = LedgerBook(name: "虚构多附件批量"), b = LedgerBook(name: "虚构其他账本", sortOrder: 1)
        let account = LedgerAccount(name: "虚构现金", openingBalanceMinor: 10_000, bookID: a.id)
        let expense = LedgerCategory(bookID: a.id, name: "虚构餐饮", kind: .expense)
        let income = LedgerCategory(bookID: a.id, name: "虚构收入", kind: .income)
        let localTag = LedgerTag(bookID: a.id, name: "虚构本账标签")
        var sharedTag = LedgerTag(bookID: b.id, name: "虚构共享标签")
        sharedTag.sharedAcrossBooks = true
        let note = "虚构带优惠和三图"
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let files = ["attachments/virtual1.png", "attachments/virtual2.png", "attachments/virtual3.png"]
        let urls = files.map { root.appendingPathComponent($0) }
        try FileManager.default.createDirectory(at: urls[0].deletingLastPathComponent(), withIntermediateDirectories: true)
        for url in urls { try testBitmap.write(to: url) }
        let first = LedgerEntry(date: date, kind: .expense, amountMinor: 200, accountID: account.id,
            category: expense.name, note: note, bookID: a.id, categoryID: expense.id,
            tagIDs: [localTag.id, sharedTag.id], discountMinor: 50, discountAccountID: account.id,
            attachmentPaths: files, createdAt: date, updatedAt: date)
        let second = LedgerEntry(date: date, kind: .expense, amountMinor: 325, accountID: account.id,
            category: expense.name, note: "虚构共享图", bookID: a.id, categoryID: expense.id,
            tagIDs: [sharedTag.id, localTag.id], attachmentPaths: [files[1]], createdAt: date, updatedAt: date)
        let third = LedgerEntry(date: date, kind: .income, amountMinor: 400, accountID: account.id,
            category: income.name, note: "虚构混批收入", bookID: a.id, categoryID: income.id, createdAt: date, updatedAt: date)
        let peer = LedgerEntry(date: date, kind: .income, amountMinor: 33,
            category: "虚构外本", note: "虚构隔离", bookID: b.id, createdAt: date, updatedAt: date)
        let doc = LedgerDocument(books: [a, b], accounts: [account], categories: [expense, income],
            tags: [localTag, sharedTag], entries: [third, second, first, peer])
        let prefsName = "ApolloCost.BatchExpenseMetadata." + UUID().uuidString
        let prefs = UserDefaults(suiteName: prefsName)!
        defer { prefs.removePersistentDomain(forName: prefsName) }
        prefs.set(a.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let file = root.appendingPathComponent("batch-metadata.json")
        try LedgerPersistence(fileURL: file).save(doc)
        let store = LedgerStore(fileURL: file, preferences: prefs)
        let selection: Set<UUID> = [first.id, second.id, third.id]
        let initial = try Data(contentsOf: file)
        let baseline = store.entries
        let effectiveRate = "7.20"
        try require(store.balanceMinor(for: account.id) == 9_925, "Fictional opening balance")

        try Data("invalid synthetic image".utf8).write(to: urls[2])
        try require(store.batchUpdateCurrency(entryIDs: selection, currencyCode: "USD", rate: effectiveRate)?.contains("图片") == true &&
                    (try Data(contentsOf: file)) == initial && store.entries == baseline,
                    "One corrupted attachment stops all selected rows")
        try testBitmap.write(to: urls[2])
        try require(store.batchUpdateCurrency(entryIDs: selection, currencyCode: "USD", rate: "0.009")?.contains("优惠折算") == true &&
                    (try Data(contentsOf: file)) == initial && store.entries == baseline,
                    "A positive discount rounded to zero cannot create a nonreversible record")
        try require(store.batchUpdateCurrency(entryIDs: selection, currencyCode: "USD", rate: effectiveRate) == nil,
                    "Two expenses with multiple tags and shared images plus an income convert atomically")
        let converted = store.entries
        let firstUSD = converted.first { $0.id == first.id }
        try require(firstUSD?.originalAmountMinor == 200 && firstUSD?.amountMinor == 1_440 &&
                    firstUSD?.originalDiscountMinor == 50 && firstUSD?.discountMinor == 360 &&
                    firstUSD?.foreignExpensePaidMinor == 1_080, "Gross, discount, and exact net remain consistent")
        try require(firstUSD?.tagIDs == first.tagIDs && firstUSD?.attachmentPaths == files &&
                    converted.first { $0.id == second.id }?.tagIDs == second.tagIDs &&
                    converted.first { $0.id == second.id }?.attachmentPaths == second.attachmentPaths,
                    "Metadata order and shared image references are preserved")
        try require(store.balanceMinor(for: account.id) == 9_460 && store.searchDocument.entries.contains(peer),
                    "Balance reflects each converted row exactly once and leaves the other book")
        try require(try urls.allSatisfy { try Data(contentsOf: $0) == testBitmap }, "All image bytes are exact")
        let savedEntries = try LedgerPersistence(fileURL: file).loadOrSeed().entries.filter { $0.bookID == a.id }
        let reopened = LedgerStore(fileURL: file, preferences: prefs)
        try require(reopened.entries == savedEntries && reopened.balanceMinor(for: account.id) == 9_460,
                    "Restart preserves the whole batch")
        try require(reopened.setTagArchived(localTag.id, archived: true) == nil, "Archiving a tag preserves converted history")
        let withArchivedTag = LedgerStore(fileURL: file, preferences: prefs)
        try require(withArchivedTag.entries == savedEntries, "Reopening keeps the original association to an archived tag")
        try require(withArchivedTag.batchUpdateCurrency(entryIDs: selection, currencyCode: "CNY", rate: "") == nil &&
                    withArchivedTag.balanceMinor(for: account.id) == 9_925, "Return to CNY restores the original balance")
        let originals = Dictionary(uniqueKeysWithValues: baseline.map { ($0.id, $0) })
        try require(withArchivedTag.entries.count == baseline.count && withArchivedTag.entries.allSatisfy { row in
            var restored = row
            restored.updatedAt = originals[row.id]?.updatedAt ?? row.updatedAt
            return restored == originals[row.id]
        }, "Return preserves all original fields except modification time")
        print("PASS: \(count) isolated batch expense metadata checks")
    }

    private static func checkForeignTransferFeeEditing(in root: URL) throws {
        var count = 0
        func require(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else {
                throw NSError(domain: "ForeignTransferFeeEditing", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            count += 1
        }
        let book = LedgerBook(name: "虚构手续费编辑")
        let other = LedgerBook(name: "虚构独立账本", sortOrder: 1)
        let source = LedgerAccount(name: "虚构转出", openingBalanceMinor: 10_000, bookID: book.id)
        let destination = LedgerAccount(name: "虚构转入", openingBalanceMinor: 8_000, bookID: book.id)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let transfer = LedgerEntry(date: date, kind: .transfer, amountMinor: 200, fromAccountID: source.id,
            toAccountID: destination.id, feeMinor: 50, feeAccountID: source.id, category: "转账", note: "保留备注",
            bookID: book.id, createdAt: date, updatedAt: date)
        let peer = LedgerEntry(id: transfer.id, date: date, kind: .income, amountMinor: 900, category: "虚构收入",
            note: "虚构同号", bookID: other.id, createdAt: date, updatedAt: date)
        let file = root.appendingPathComponent("edit-fee.json")
        try LedgerPersistence(fileURL: file).save(LedgerDocument(books: [book, other], accounts: [source, destination],
            categories: [], tags: [], entries: [transfer, peer]))
        let prefsName = "ApolloCost.ForeignTransferFeeEditing." + UUID().uuidString
        let prefs = UserDefaults(suiteName: prefsName)!
        defer { prefs.removePersistentDomain(forName: prefsName) }
        prefs.set(book.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: file, preferences: prefs)
        func row(in model: LedgerStore) throws -> LedgerEntry {
            guard let value = model.entries.first(where: { $0.id == transfer.id && $0.bookID == book.id }) else {
                throw NSError(domain: "ForeignTransferFeeEditing", code: 2)
            }
            return value
        }
        try require(store.batchUpdateCurrency(entryIDs: [transfer.id], currencyCode: "USD", rate: "7.25") == nil,
                    "Prepare a converted transfer with the normal action")
        let before = try row(in: store)
        let baseline = try Data(contentsOf: file)
        try require(store.setForeignTransferFee("0.50", confirming: before) == nil &&
                    (try Data(contentsOf: file)) == baseline, "Unchanged fee is a byte-preserving no-op")
        try require(store.setForeignTransferFee("-0.75", confirming: before) != nil &&
                    store.setForeignTransferFee("0.756", confirming: before) != nil &&
                    store.setForeignTransferFee("92233720368547758.07", confirming: before) != nil &&
                    (try Data(contentsOf: file)) == baseline, "Invalid and overflowing fees do not write")
        try require(store.setForeignTransferFee("0.75", confirming: before) == nil,
                    "Changing the USD fee succeeds")
        let edited = try row(in: store)
        var expected = before
        expected.feeMinor = 544
        expected.originalFeeMinor = 75
        expected.updatedAt = edited.updatedAt
        try require(edited == expected, "Only the USD fee, rounded base fee and edit time change")
        try require(store.balanceMinor(for: source.id) == 8_006 &&
                    store.balanceMinor(for: destination.id) == 9_450 &&
                    store.searchDocument.entries.filter { $0.bookID == other.id } == [peer],
                    "Fee affects its source only and leaves other book intact")
        let editedBytes = try Data(contentsOf: file)
        try require(store.setForeignTransferFee("0.25", confirming: before) != nil &&
                    (try Data(contentsOf: file)) == editedBytes, "Old fee panel cannot overwrite a newer edit")
        let reopened = LedgerStore(fileURL: file, preferences: prefs)
        try require((try row(in: reopened)).originalFeeMinor == 75 && reopened.balanceMinor(for: source.id) == 8_006,
                    "Reopening preserves the modified fee and balance")
        let saved = try row(in: reopened)
        try require(reopened.setForeignTransferFee("0", confirming: saved) == nil, "Setting zero clears the fee")
        let empty = try row(in: reopened)
        try require(empty.originalFeeMinor == nil && empty.feeAccountID == nil &&
                    reopened.balanceMinor(for: source.id) == 8_550, "Zero clears the charge and posting endpoint")
        try require(reopened.setForeignTransferFee("0.25", confirming: empty) == nil, "A cleared fee can be re-added")
        let restoredFee = try row(in: reopened)
        try require(restoredFee.feeAccountID == source.id && restoredFee.feeMinor == 181 &&
                    restoredFee.originalFeeMinor == 25 && restoredFee.amountMinor == before.amountMinor &&
                    reopened.balanceMinor(for: source.id) == 8_369, "Re-adding uses the same original quote and source")
        print("PASS: \(count) isolated foreign transfer fee editing checks")
    }

    private static func checkTransferFeeWriteScope(in root: URL) throws {
        var checks = 0
        var failures: [String] = []
        func check(_ value: Bool, _ label: String) {
            checks += 1
            if !value { failures.append(label) }
        }
        let day = Date(timeIntervalSince1970: 1_795_482_000)
        let cutoff = day.addingTimeInterval(86_400)
        let book = LedgerBook(name: "虚构手续费甲本", createdAt: day)
        let otherBook = LedgerBook(name: "虚构手续费乙本", createdAt: day, sortOrder: 1)
        let source = LedgerAccount(name: "虚构转出", openingBalanceMinor: 10_000, bookID: book.id)
        let destination = LedgerAccount(name: "虚构转入", openingBalanceMinor: 20_000, bookID: book.id)
        let third = LedgerAccount(name: "虚构第三扣费", openingBalanceMinor: 30_000, bookID: book.id)
        let isolated = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 40_000, bookID: otherBook.id)
        let category = LedgerCategory(bookID: book.id, name: "虚构分类", kind: .expense)
        let old = LedgerEntry(date: day, kind: .expense, amountMinor: 100, accountID: source.id,
            category: category.name, note: "虚构旧报销", bookID: book.id, categoryID: category.id,
            isReimbursable: true, reimbursementStatus: .pending, createdAt: day, updatedAt: day)
        let refund = LedgerEntry(date: day, kind: .refund, amountMinor: 100, accountID: source.id,
            sourceExpenseID: old.id, category: "退款", note: "虚构已全退", bookID: book.id, createdAt: day, updatedAt: day)
        let domestic = LedgerEntry(date: day, kind: .transfer, amountMinor: 200, fromAccountID: source.id,
            toAccountID: destination.id, feeMinor: 50, feeAccountID: third.id, category: "转账",
            note: "虚构人民币手续费", bookID: book.id, discountMinor: 100, discountAccountID: destination.id,
            createdAt: day, updatedAt: day)
        let peer = LedgerEntry(id: domestic.id, date: day, kind: .income, amountMinor: 55, accountID: isolated.id,
            category: "收入", note: "虚构另本同号", bookID: otherBook.id, createdAt: day, updatedAt: day)
        var foreign = LedgerEntry(date: day, kind: .transfer, amountMinor: 1_440, fromAccountID: source.id,
            toAccountID: destination.id, feeMinor: 360, feeAccountID: destination.id, category: "转账",
            note: "虚构美元手续费", bookID: book.id, currencyCode: "USD", exchangeRate: "7.20",
            originalAmountMinor: 200, createdAt: day, updatedAt: day)
        foreign.originalFeeMinor = 50
        let seed = LedgerDocument(schemaVersion: 11, books: [book, otherBook], accounts: [source, destination, third, isolated],
                                  categories: [category], tags: [], entries: [old, peer, domestic, refund, foreign])
        let file = root.appendingPathComponent("fee-scope.json")
        try LedgerPersistence(fileURL: file).save(seed)
        let prefs = try LedgerFilePreferences(fileURL: root.appendingPathComponent("ledger.preferences.json"))
        let store = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        func persisted() throws -> LedgerDocument { try LedgerPersistence(fileURL: file).loadOrSeed(allowSeeding: false) }
        func entry(_ id: UUID, in document: LedgerDocument) -> LedgerEntry {
            document.entries.first { $0.id == id && $0.bookID == book.id }!
        }
        var expected = seed
        check(store.entries.first?.reimbursementStatus == .refunded, "unrelated historical reimbursement is derived live")
        check(store.removeTransferFee(confirming: domestic) == nil, "remove the fee of the CNY transfer")
        let domesticSaved = try persisted()
        expected.entries[2].feeMinor = 0
        expected.entries[2].feeAccountID = nil
        expected.entries[2].updatedAt = entry(domestic.id, in: domesticSaved).updatedAt
        check(domesticSaved == expected, "CNY removal saves only the fee and leaves the original ordering")
        check(store.balanceMinor(for: third.id, asOf: cutoff) == 30_000 &&
              entry(domestic.id, in: domesticSaved).discountMinor == 100, "remove only the third payer's charge while retaining the discount")
        check(store.setForeignTransferFee("0.75", confirming: foreign) == nil, "edit the original USD fee")
        let edited = try persisted()
        expected.entries[4].feeMinor = 540
        expected.entries[4].originalFeeMinor = 75
        expected.entries[4].updatedAt = entry(foreign.id, in: edited).updatedAt
        check(edited == expected, "USD editing saves only the fee and preserves unrelated storage")
        let editedBytes = try Data(contentsOf: file)
        check(store.setForeignTransferFee("1.00", confirming: foreign) != nil, "stale in-window fee edits are rejected")
        check((try Data(contentsOf: file)) == editedBytes, "stale confirmation does not write")
        let snapshot = store.entries.first { $0.id == foreign.id }!
        let staleStore = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        let staleSnapshot = staleStore.entries.first { $0.id == foreign.id }!
        check(store.removeTransferFee(confirming: snapshot) == nil, "remove both values of the USD fee")
        let removed = try persisted()
        expected.entries[4].feeMinor = 0
        expected.entries[4].originalFeeMinor = nil
        expected.entries[4].feeAccountID = nil
        expected.entries[4].updatedAt = entry(foreign.id, in: removed).updatedAt
        check(removed == expected && store.entries.first?.reimbursementStatus == .refunded,
              "USD removal preserves ledger order, untouched stored values and the derived display")
        let removedBytes = try Data(contentsOf: file)
        check(staleStore.removeTransferFee(confirming: staleSnapshot) != nil, "stale independent save is rejected")
        check((try Data(contentsOf: file)) == removedBytes, "stale independent caller preserves the winning bytes")
        let reopened = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        check(reopened.balanceMinor(for: source.id, asOf: cutoff) == 8_360 &&
              reopened.balanceMinor(for: destination.id, asOf: cutoff) == 21_740 &&
              reopened.balanceMinor(for: third.id, asOf: cutoff) == 30_000, "reopen retains two principals and the independent CNY discount")
        reopened.selectBook(otherBook.id)
        check(reopened.entries == [peer] && reopened.balanceMinor(for: isolated.id, asOf: cutoff) == 40_055,
              "the same-ID entry and balance in the other book stay intact")
        guard failures.isEmpty else {
            throw NSError(domain: "FeeWriteScope", code: 1, userInfo: [NSLocalizedDescriptionKey: failures.joined(separator: "\n")])
        }
        print("PASS: \(checks) targeted transfer fee write scope checks")
    }

    private static func checkCurrencyConfirmationRevision(in root: URL) throws {
        var checks = 0
        var failures: [String] = []
        func check(_ condition: Bool, _ label: String) {
            checks += 1
            if !condition { failures.append(label) }
        }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let book = LedgerBook(name: "虚构金额确认甲本")
        let other = LedgerBook(name: "虚构金额确认乙本", sortOrder: 1)
        let source = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 10_000, bookID: book.id)
        let destination = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 20_000, bookID: book.id)
        let category = LedgerCategory(bookID: book.id, name: "虚构餐饮", kind: .expense)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: source.id,
            category: category.name, note: "虚构待换币支出", bookID: book.id, categoryID: category.id,
            createdAt: date, updatedAt: date)
        let peer = LedgerEntry(id: expense.id, date: date, kind: .income, amountMinor: 123,
            category: "虚构收入", note: "虚构外账同号", bookID: other.id, createdAt: date, updatedAt: date)
        var transfer = LedgerEntry(date: date, kind: .transfer, amountMinor: 1_440, fromAccountID: source.id,
            toAccountID: destination.id, feeMinor: 360, feeAccountID: destination.id, category: "转账",
            note: "虚构美元手续费", bookID: book.id, currencyCode: "USD", exchangeRate: "7.20",
            originalAmountMinor: 200, createdAt: date, updatedAt: date)
        transfer.originalFeeMinor = 50
        let file = root.appendingPathComponent("amount-confirmation.json")
        try LedgerPersistence(fileURL: file).save(LedgerDocument(schemaVersion: 11, books: [book, other],
            accounts: [source, destination], categories: [category], tags: [], entries: [peer, transfer, expense]))
        let preferences = try LedgerFilePreferences(fileURL: root.appendingPathComponent("ledger.preferences.json"))
        let winner = LedgerStore(fileURL: file, preferences: preferences, allowSeeding: false)
        let older = LedgerStore(fileURL: file, preferences: preferences, allowSeeding: false)
        let seedBytes = try Data(contentsOf: file)
        check(older.setForeignTransferFee("0.50", confirming: transfer) == nil, "An unchanged confirmed USD fee succeeds")
        check(older.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "CNY", rate: "unused") == nil,
              "An unchanged batch currency succeeds without a rate")
        check(try Data(contentsOf: file) == seedBytes, "Current unchanged confirmations are byte-preserving")
        check(winner.setForeignTransferFee("0.75", confirming: transfer) == nil, "A newer session changes the fee")
        check(winner.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "USD", rate: "7.20") == nil,
              "A newer session changes the expense currency")
        let winnerBytes = try Data(contentsOf: file)
        let revisionMessage = "账本文件已在其他会话中改变"
        check(older.setForeignTransferFee("0.50", confirming: transfer)?.contains(revisionMessage) == true,
              "An unchanged USD fee in an older session reports the new ledger revision")
        check(older.batchUpdateCurrency(entryIDs: [expense.id], currencyCode: "CNY", rate: "unused")?.contains(revisionMessage) == true,
              "An unchanged batch currency in an older session reports the new ledger revision")
        check(try Data(contentsOf: file) == winnerBytes, "Rejected confirmations leave the winning bytes intact")
        let reopened = LedgerStore(fileURL: file, preferences: preferences, allowSeeding: false)
        check(reopened.entries.first { $0.id == transfer.id }?.originalFeeMinor == 75 &&
              reopened.entries.first { $0.id == expense.id }?.originalAmountMinor == 100 &&
              reopened.entries.first { $0.id == expense.id }?.amountMinor == 720,
              "Reopen retains the winning fee and converted expense")
        check(reopened.balanceMinor(for: source.id) == 7_840 && reopened.balanceMinor(for: destination.id) == 20_900,
              "Both account balances retain only the winning changes")
        check(reopened.searchDocument.entries.first { $0.bookID == other.id } == peer,
              "The other book's same-number record stays intact")
        check(reopened.batchUpdateCurrency(entryIDs: [transfer.id, expense.id], currencyCode: "USD", rate: "unused") == nil,
              "After reopening, an unchanged mixed selection succeeds without a rate")
        check(try Data(contentsOf: file) == winnerBytes, "Reopened no-op does not republish or save the ledger")
        guard failures.isEmpty else {
            throw NSError(domain: "CurrencyConfirmationRevision", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: failures.joined(separator: "\n")])
        }
        print("PASS: \(checks) targeted currency confirmation revision checks")
    }

    private static func checkForeignTransferFeeRemoval(in root: URL) throws {
        var count = 0
        func require(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else {
                throw NSError(domain: "ForeignTransferFeeRemoval", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            count += 1
        }
        let book = LedgerBook(name: "虚构手续费验证")
        let other = LedgerBook(name: "虚构对照账本", sortOrder: 1)
        let source = LedgerAccount(name: "虚构转出", openingBalanceMinor: 10_000, bookID: book.id)
        let destination = LedgerAccount(name: "虚构转入", openingBalanceMinor: 8_000, bookID: book.id)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let transfer = LedgerEntry(date: date, kind: .transfer, amountMinor: 200, fromAccountID: source.id,
            toAccountID: destination.id, feeMinor: 50, feeAccountID: source.id, category: "转账", note: "虚构实验",
            bookID: book.id, createdAt: date, updatedAt: date)
        let peer = LedgerEntry(id: transfer.id, date: date, kind: .income, amountMinor: 900, category: "虚构收入",
            note: "虚构同号", bookID: other.id, createdAt: date, updatedAt: date)
        let file = root.appendingPathComponent("remove-fee.json")
        try LedgerPersistence(fileURL: file).save(LedgerDocument(books: [book, other], accounts: [source, destination],
            categories: [], tags: [], entries: [transfer, peer]))
        let prefsName = "ApolloCost.ForeignTransferFeeRemoval." + UUID().uuidString
        let prefs = UserDefaults(suiteName: prefsName)!
        defer { prefs.removePersistentDomain(forName: prefsName) }
        prefs.set(book.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: file, preferences: prefs)
        try require(store.batchUpdateCurrency(entryIDs: [transfer.id], currencyCode: "USD", rate: "7.20") == nil,
                    "Fixture uses the normal batch conversion")
        guard let foreign = store.entries.first(where: { $0.id == transfer.id }) else {
            throw NSError(domain: "ForeignTransferFeeRemoval", code: 2)
        }
        let before = try Data(contentsOf: file)
        try require(store.balanceMinor(for: source.id) == 8_200 && store.balanceMinor(for: destination.id) == 9_440,
                    "Principal and fee post at the saved exchange rate")
        try require(store.removeTransferFee(confirming: transfer) != nil && (try Data(contentsOf: file)) == before,
                    "A changed fee confirmation is rejected without a write")
        let staleWindow = LedgerStore(fileURL: file, preferences: prefs)
        try require(store.removeTransferFee(confirming: foreign) == nil, "Remove fee without editing the transfer")
        var unchanged = store.entries.first { $0.id == transfer.id }
        try require(unchanged?.feeMinor == 0 && unchanged?.feeAccountID == nil && unchanged?.originalFeeMinor == nil,
                    "Both fee values and its posting endpoint are cleared")
        unchanged?.feeMinor = foreign.feeMinor
        unchanged?.feeAccountID = foreign.feeAccountID
        unchanged?.originalFeeMinor = foreign.originalFeeMinor
        unchanged?.updatedAt = foreign.updatedAt
        try require(unchanged == foreign, "No other fields of the transfer change")
        try require(store.balanceMinor(for: source.id) == 8_560 && store.balanceMinor(for: destination.id) == 9_440 &&
                    store.searchDocument.entries.filter { $0.bookID == other.id } == [peer],
                    "Only the source fee posting is reversed and the other book is untouched")
        let removed = try Data(contentsOf: file)
        try require(staleWindow.removeTransferFee(confirming: foreign) != nil && (try Data(contentsOf: file)) == removed,
                    "Another window cannot overwrite the newer disk revision")
        let restarted = LedgerStore(fileURL: file, preferences: prefs)
        try require(restarted.entries.first(where: { $0.id == transfer.id })?.currencyCode == "USD" &&
                    restarted.balanceMinor(for: source.id) == 8_560, "Reopen keeps the USD transfer and resulting balance")
        try require(restarted.batchUpdateCurrency(entryIDs: [transfer.id], currencyCode: "CNY", rate: "") == nil &&
                    restarted.balanceMinor(for: source.id) == 9_800 && restarted.balanceMinor(for: destination.id) == 8_200,
                    "Return to CNY retains the principal without recreating the fee")
        print("PASS: \(count) isolated foreign transfer fee removal checks")
    }

    private static func checkDestinationTransferFee(in root: URL) throws {
        var count = 0
        func require(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else {
                throw NSError(domain: "DestinationTransferFee", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            count += 1
        }
        let book = LedgerBook(name: "虚构转入扣费")
        let source = LedgerAccount(name: "虚构转出", openingBalanceMinor: 10_000, bookID: book.id)
        let destination = LedgerAccount(name: "虚构转入", openingBalanceMinor: 8_000, bookID: book.id)
        let third = LedgerAccount(name: "虚构第三账户", openingBalanceMinor: 12_000, bookID: book.id)
        let category = LedgerCategory(bookID: book.id, name: "虚构餐饮", kind: .expense)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func transfer(feeAccount: LedgerAccount, note: String) -> LedgerEntry {
            LedgerEntry(date: date, kind: .transfer, amountMinor: 200, fromAccountID: source.id,
                toAccountID: destination.id, feeMinor: 50, feeAccountID: feeAccount.id, category: "转账",
                note: note, bookID: book.id, createdAt: date, updatedAt: date)
        }
        let receiving = transfer(feeAccount: destination, note: "虚构转入扣费")
        let external = transfer(feeAccount: third, note: "虚构第三账户扣费")
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: source.id,
            category: category.name, note: "虚构日常支出", bookID: book.id, categoryID: category.id,
            createdAt: date, updatedAt: date)
        let file = root.appendingPathComponent("destination-fee.json")
        try LedgerPersistence(fileURL: file).save(LedgerDocument(books: [book], accounts: [source, destination, third],
            categories: [category], tags: [], entries: [receiving, external, expense]))
        let prefsName = "ApolloCost.DestinationTransferFee." + UUID().uuidString
        let prefs = UserDefaults(suiteName: prefsName)!
        defer { prefs.removePersistentDomain(forName: prefsName) }
        prefs.set(book.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: file, preferences: prefs)
        func row(in model: LedgerStore) throws -> LedgerEntry {
            guard let value = model.entries.first(where: { $0.id == receiving.id }) else {
                throw NSError(domain: "DestinationTransferFee", code: 2)
            }
            return value
        }
        let baseline = try Data(contentsOf: file)
        let selected: Set<UUID> = [receiving.id, expense.id]
        try require(store.batchUpdateCurrency(entryIDs: selected.union([external.id]), currencyCode: "USD", rate: "7.20") != nil &&
                    (try Data(contentsOf: file)) == baseline, "Third-account fee rejects the entire batch")
        try require(store.batchUpdateCurrency(entryIDs: selected, currencyCode: "USD", rate: "7.20") == nil,
                    "A destination-paid transfer and a cash expense convert together")
        let converted = try row(in: store)
        try require(converted.feeAccountID == destination.id && converted.originalFeeMinor == 50 && converted.feeMinor == 360 &&
                    converted.originalAmountMinor == 200 && converted.amountMinor == 1_440,
                    "Fee retains its payer with separate original and base amounts")
        try require(store.balanceMinor(for: source.id) == 7_640 && store.balanceMinor(for: destination.id) == 9_280 &&
                    store.balanceMinor(for: third.id) == 11_950,
                    "Source posts both principals and the expense while destination alone pays the converted fee")
        let reopened = LedgerStore(fileURL: file, preferences: prefs)
        try require((try row(in: reopened)).feeAccountID == destination.id &&
                    reopened.balanceMinor(for: destination.id) == 9_280,
                    "Valid destination fee reopens with its balance")
        let loaded = try row(in: reopened)
        try require(reopened.setForeignTransferFee("0.75", confirming: loaded) == nil, "Destination fee is editable")
        let edited = try row(in: reopened)
        try require(edited.feeAccountID == destination.id && edited.originalFeeMinor == 75 && edited.feeMinor == 540 &&
                    reopened.balanceMinor(for: source.id) == 7_640 && reopened.balanceMinor(for: destination.id) == 9_100,
                    "Edit changes only the receiving account balance")
        try require(reopened.batchUpdateCurrency(entryIDs: [receiving.id], currencyCode: "CNY", rate: "") == nil,
                    "Return to CNY is supported for the edited fee")
        let returned = try row(in: reopened)
        try require(returned.amountMinor == 200 && returned.feeMinor == 75 && returned.feeAccountID == destination.id &&
                    returned.originalFeeMinor == nil && returned.exchangeRate == nil &&
                    reopened.balanceMinor(for: source.id) == 8_880 && reopened.balanceMinor(for: destination.id) == 8_325,
                    "Return preserves the edited nominal fee, payer and correct balances")
        try require(reopened.batchUpdateCurrency(entryIDs: [receiving.id], currencyCode: "USD", rate: "7.20") == nil,
                    "Prepare a new USD record before fee-only removal")
        let forRemoval = try row(in: reopened)
        try require(reopened.removeTransferFee(confirming: forRemoval) == nil &&
                    reopened.balanceMinor(for: source.id) == 7_640 && reopened.balanceMinor(for: destination.id) == 9_640 &&
                    reopened.balanceMinor(for: third.id) == 11_950,
                    "Fee removal restores the destination balance only")
        let final = try row(in: reopened)
        try require(final.amountMinor == 1_440 && final.originalAmountMinor == 200 && final.exchangeRate == "7.20" &&
                    final.feeAccountID == nil && final.originalFeeMinor == nil &&
                    reopened.entries.first(where: { $0.id == external.id }) == external,
                    "Removal keeps the transfer and the out-of-scope entry")
        print("PASS: \(count) isolated destination-paid transfer fee checks")
    }

    private static func checkFeeTransferBatch(in root: URL) throws {
        var count = 0
        func require(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try value() else {
                throw NSError(domain: "BatchFeeTransfers", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            count += 1
        }

        let a = LedgerBook(name: "虚构转账混批"), b = LedgerBook(name: "虚构同号外账", sortOrder: 1)
        let cashA = LedgerAccount(name: "虚构现金甲", openingBalanceMinor: 10_000, bookID: a.id)
        let cashB = LedgerAccount(name: "虚构现金乙", openingBalanceMinor: 8_000, bookID: a.id)
        let cashC = LedgerAccount(name: "虚构第三账户", openingBalanceMinor: 0, bookID: a.id)
        let category = LedgerCategory(bookID: a.id, name: "虚构支出", kind: .expense)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func transfer(_ amount: Int64, fee: Int64, from: LedgerAccount, to: LedgerAccount,
                      feeAccount: LedgerAccount, note: String) -> LedgerEntry {
            LedgerEntry(date: date, kind: .transfer, amountMinor: amount, fromAccountID: from.id,
                toAccountID: to.id, feeMinor: fee, feeAccountID: feeAccount.id, category: "转账", note: note,
                bookID: a.id, createdAt: date, updatedAt: date)
        }
        let first = transfer(200, fee: 50, from: cashA, to: cashB, feeAccount: cashA, note: "虚构正向")
        let second = transfer(300, fee: 25, from: cashB, to: cashA, feeAccount: cashB, note: "虚构反向")
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 125, accountID: cashA.id,
            category: category.name, note: "虚构普通支出", bookID: a.id, categoryID: category.id, createdAt: date, updatedAt: date)
        let unsupported = transfer(450, fee: 10, from: cashA, to: cashB, feeAccount: cashC, note: "虚构由第三账户付费")
        let peer = LedgerEntry(id: first.id, date: date, kind: .expense, amountMinor: 400, category: "虚构外账",
            note: "虚构外账同号支出", bookID: b.id, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 100, sourceExpenseID: peer.id, category: "虚构退款",
            note: "虚构外账退款", bookID: b.id, createdAt: date, updatedAt: date)
        let seed = LedgerDocument(books: [a, b], accounts: [cashA, cashB, cashC], categories: [category], tags: [],
            entries: [first, second, expense, unsupported, peer, refund])
        let file = root.appendingPathComponent("batch-fees.json")
        try LedgerPersistence(fileURL: file).save(seed)
        let prefsName = "ApolloCost.BatchFeeTransfers." + UUID().uuidString
        let prefs = UserDefaults(suiteName: prefsName)!
        defer { prefs.removePersistentDomain(forName: prefsName) }
        prefs.set(a.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: file, preferences: prefs)
        let wanted: Set<UUID> = [first.id, second.id, expense.id]
        let bytes = try Data(contentsOf: file)
        let before = store.entries
        try require(store.balanceMinor(for: cashA.id) == 9_475 && store.balanceMinor(for: cashB.id) == 8_325,
                    "Both original balances are exact")
        try require(store.batchUpdateCurrency(entryIDs: wanted.union([unsupported.id]), currencyCode: "USD", rate: "7.20")?.contains("转出或转入账户支付") == true &&
                    (try Data(contentsOf: file)) == bytes && store.entries == before, "Invalid final row rejects the whole batch")
        try require(store.batchUpdateCurrency(entryIDs: wanted, currencyCode: "HKD", rate: "0.85") != nil &&
                    (try Data(contentsOf: file)) == bytes, "Unsupported target currency is rejected without writes")
        try require(store.batchUpdateCurrency(entryIDs: wanted, currencyCode: "USD", rate: "0.009")?.contains("手续费折算") == true &&
                    (try Data(contentsOf: file)) == bytes, "A source fee rounded to zero cannot be saved")
        try require(store.batchUpdateCurrency(entryIDs: wanted, currencyCode: "USD", rate: "7.20") == nil,
                    "Two eligible transfers and the expense are converted together")
        let firstUSD = store.entries.first { $0.id == first.id }
        let secondUSD = store.entries.first { $0.id == second.id }
        try require(firstUSD?.originalAmountMinor == 200 && firstUSD?.amountMinor == 1_440 &&
                    firstUSD?.originalFeeMinor == 50 && firstUSD?.feeMinor == 360 && firstUSD?.feeAccountID == cashA.id,
                    "First principal and fee retain their own amounts and source")
        try require(secondUSD?.originalAmountMinor == 300 && secondUSD?.amountMinor == 2_160 &&
                    secondUSD?.originalFeeMinor == 25 && secondUSD?.feeMinor == 180 && secondUSD?.feeAccountID == cashB.id,
                    "Reverse transfer keeps the separate source and fee")
        try require(store.entries.first { $0.id == expense.id }?.amountMinor == 900 &&
                    store.balanceMinor(for: cashA.id) == 9_010 && store.balanceMinor(for: cashB.id) == 7_550,
                    "Neither account double counts principal or fees")
        try require(store.searchDocument.entries.filter { $0.bookID == b.id } == [peer, refund],
                    "The other book's same-number expense and refund are exact")
        let convertedBytes = try Data(contentsOf: file)
        try require(store.batchUpdateCurrency(entryIDs: wanted, currencyCode: "USD", rate: "invalid") == nil &&
                    (try Data(contentsOf: file)) == convertedBytes, "A same-currency batch cannot reprice history")
        store.setAccountArchived(cashB.id, archived: true)
        let archived = LedgerStore(fileURL: file, preferences: prefs)
        try require(archived.accounts.first { $0.id == cashB.id }?.isArchived == true &&
                    archived.entries.first { $0.id == second.id }?.originalFeeMinor == 25 &&
                    archived.balanceMinor(for: cashB.id) == 7_550,
                    "Archive and restart preserve historical fee postings")
        let archiveBytes = try Data(contentsOf: file)
        try require(archived.batchUpdateCurrency(entryIDs: wanted, currencyCode: "CNY", rate: "") != nil &&
                    (try Data(contentsOf: file)) == archiveBytes, "Archived account stays unavailable for new batch writes")
        archived.setAccountArchived(cashB.id, archived: false)
        try require(archived.batchUpdateCurrency(entryIDs: wanted, currencyCode: "CNY", rate: "") == nil &&
                    archived.balanceMinor(for: cashA.id) == 9_475 && archived.balanceMinor(for: cashB.id) == 8_325,
                    "After restoring the account, the round trip restores both balances")
        let originals = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        try require(archived.entries.count == before.count && archived.entries.allSatisfy { row in
            var restored = row
            if wanted.contains(row.id) { restored.updatedAt = originals[row.id]?.updatedAt ?? row.updatedAt }
            return restored == originals[row.id]
        }, "Round trip preserves records and clears original-currency snapshots")
        print("PASS: \(count) isolated mixed fee-transfer batch checks")
    }
}
