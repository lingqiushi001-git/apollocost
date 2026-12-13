import Foundation

@main struct CSVImportCheck {
    @MainActor static func main() async throws {
        if CommandLine.arguments.count == 5 && CommandLine.arguments[1] == "--fictional-hold-lock" {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            let ready = URL(fileURLWithPath: CommandLine.arguments[3])
            let release = URL(fileURLWithPath: CommandLine.arguments[4])
            try LedgerDirectoryLock.withLock(at: directory, exclusive: true) {
                try Data("ready".utf8).write(to: ready)
                let deadline = Date().addingTimeInterval(15)
                while !FileManager.default.fileExists(atPath: release.path) && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.02)
                }
                guard FileManager.default.fileExists(atPath: release.path) else { throw CocoaError(.fileReadUnknown) }
            }
            return
        }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--fictional-set-rate" {
            let file = URL(fileURLWithPath: CommandLine.arguments[2])
            let prefs = try LedgerFilePreferences(fileURL: file)
            var settings = LedgerLocalPreferenceSnapshot.RecordValues()
            settings.customCurrencyRates = ["USD": "8.00"]
            guard prefs.set(try JSONEncoder().encode(settings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return
        }
        if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--fictional-edit-refund" {
            let url = URL(fileURLWithPath: CommandLine.arguments[2])
            guard let id = UUID(uuidString: CommandLine.arguments[3]) else { throw CocoaError(.fileReadCorruptFile) }
            let prefs = try LedgerFilePreferences(fileURL: url.deletingPathExtension().appendingPathExtension("preferences.json"))
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let draft = store.makeDraft(kind: .refund, editing: id)
            draft.note = "跨进程胜出备注"
            guard store.save(draft) == nil else { throw CocoaError(.fileWriteUnknown) }
            return
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostCSVImport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ name: String) {
            guard value() else { fputs("FAIL: \(name)\n", stderr); exit(1) }
            checks += 1
        }

        let header = ["日期", "类型", "金额", "一级分类", "二级分类", "账户1", "账户2", "备注", "货币", "标签"]
        func csvField(_ field: String) -> String {
            guard field.contains(",") || field.contains("\"") || field.contains("\r") || field.contains("\n") else { return field }
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func csvLine(_ fields: [String]) -> String { fields.map(csvField).joined(separator: ",") }
        func csv(_ rows: [[String]], bom: Bool = true, customHeader: [String]? = nil) -> Data {
            let allRows = [csvLine(customHeader ?? header)] + rows.map(csvLine)
            let body = Data((allRows.joined(separator: "\r\n") + "\r\n").utf8)
            return bom ? Data([0xEF, 0xBB, 0xBF]) + body : body
        }
        func row(date: String = "2026年11月15日 12:00:00", type: String = "支出", amount: String = "1",
                 category: String = "服饰", secondaryCategory: String = "", account: String = "实验导入账户FQ",
                 secondaryAccount: String = "", note: String = "实验导入FQ-20261115",
                 currency: String = "CNY", tags: String = "") -> [String] {
            [date, type, amount, category, secondaryCategory, account, secondaryAccount, note, currency, tags]
        }
        func fixtureDocument() -> (document: LedgerDocument, bookID: UUID, accountA: UUID, accountB: UUID, originalEntries: [LedgerEntry]) {
            var document = LedgerDocument.starter()
            let bookID = document.books[0].id
            let accountA = document.accounts[0].id
            let accountB = document.accounts[1].id
            document.accounts[0].openingBalanceMinor = 100_000
            document.accounts[1].openingBalanceMinor = 50_000
            let clothes = document.categories.first { $0.bookID == bookID && $0.kind == .expense && $0.name == "服饰" }!
            let wage = document.categories.first { $0.bookID == bookID && $0.kind == .income && $0.name == "工资" }!
            let oldDate = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12))!
            let oldExpense = LedgerEntry(date: oldDate, kind: .expense, amountMinor: 100, accountID: accountA,
                                         category: clothes.name, note: "旧虚构支出", bookID: bookID, categoryID: clothes.id)
            let oldTransfer = LedgerEntry(date: oldDate.addingTimeInterval(60), kind: .transfer, amountMinor: 100,
                                          fromAccountID: accountA, toAccountID: accountB, category: "账户互转",
                                          note: "旧虚构转账", bookID: bookID)
            let oldIncome = LedgerEntry(date: oldDate.addingTimeInterval(120), kind: .income, amountMinor: 200,
                                        accountID: accountB, category: wage.name, note: "旧虚构收入",
                                        bookID: bookID, categoryID: wage.id)
            document.entries = [oldExpense, oldTransfer, oldIncome]
            return (document, bookID, accountA, accountB, document.entries)
        }
        func fixture(_ name: String, _ document: LedgerDocument) throws -> (LedgerStore, URL) {
            let url = root.appendingPathComponent(name + ".json")
            try LedgerPersistence(fileURL: url).save(document)
            let preferences = try LedgerFilePreferences(fileURL: url.deletingPathExtension().appendingPathExtension("preferences.json"))
            guard preferences.set(document.books.first!.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return (LedgerStore(fileURL: url, preferences: preferences), url)
        }
        func preview(_ store: LedgerStore, _ data: Data, _ name: String = "fixture.csv") async -> LedgerCSVImportPreview {
            await store.previewCSVImport(data: data, fileName: name)
        }

        let sampleData = csv([row()])
        let base = fixtureDocument()
        let (store, ledgerURL) = try fixture("successful-import", base.document)
        let ledgerBefore = try Data(contentsOf: ledgerURL)
        let wechatText = "说明\r\n交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,服饰,虚构店铺,商品,支出,¥12.34,\(base.document.accounts[0].name),支付成功,FICTIONAL-1\r\n"
        let wechatBytes = Data(wechatText.utf8)
        let wechatPreview = await store.previewWechatImport(data: wechatBytes, fileName: "虚构微信.csv")
        let largeWechatHeader = "交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n"
        let largeWechatRows = (0..<8000).map { "2026-11-15 12:00:00,服饰,虚构店,商品,支出,¥1.00,\(base.document.accounts[0].name),支付成功,LARGE-\($0)\r\n" }.joined()
        let largeWechatPreview = await store.previewWechatImport(data: Data((largeWechatHeader + largeWechatRows).utf8), fileName: "虚构大账单.csv")
        expect(largeWechatPreview.rows.count == 8000 && !largeWechatPreview.canCommit && largeWechatPreview.stagedEntries.isEmpty && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview accepts 8000 fictional rows without committing or writing")
        let extraWechatRow = "2026-11-15 12:00:00,服饰,虚构店,商品,支出,¥1.00,\(base.document.accounts[0].name),支付成功,LARGE-EXTRA\r\n"
        let oversizedWechatPreview = await store.previewWechatImport(data: Data((largeWechatHeader + largeWechatRows + extraWechatRow).utf8), fileName: "虚构超限.csv")
        expect(oversizedWechatPreview.rows.isEmpty && !oversizedWechatPreview.canCommit && oversizedWechatPreview.errors.contains { $0.contains("8000") } && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview rejects 8001 fictional rows without writes")
        let compactWechatDate = Data(wechatText.replacingOccurrences(of: "2026-11-15 12:00:00", with: "20261115").utf8)
        let compactDatePreview = await store.previewWechatImport(data: compactWechatDate, fileName: "虚构紧凑日期.csv")
        expect(compactDatePreview.rows.count == 1 && compactDatePreview.rows[0].date != nil && !compactDatePreview.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview recognizes fictional compact date without writing")
        let americanWechatDate = Data(wechatText.replacingOccurrences(of: "2026-11-15 12:00:00", with: "11/15/2026 12:00").utf8)
        let americanDatePreview = await store.previewWechatImport(data: americanWechatDate, fileName: "虚构月日年.csv")
        expect(americanDatePreview.rows.count == 1 && americanDatePreview.rows[0].date != nil && !americanDatePreview.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview recognizes fictional month day year date without writing")
        for candidateDate in ["2026-11-15 12:00", "2026/11/15 12:00", "2026-11-15", "2026/11/15"] {
            let data = Data(wechatText.replacingOccurrences(of: "2026-11-15 12:00:00", with: candidateDate).utf8)
            let result = await store.previewWechatImport(data: data, fileName: "虚构日期边界.csv")
            expect(result.rows.count == 1 && result.rows[0].date != nil && !result.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview recognizes fictional date \(candidateDate) without writing")
        }
        let invalidDateData = Data(wechatText.replacingOccurrences(of: "2026-11-15 12:00:00", with: "2026-02-30").utf8)
        let invalidDatePreview = await store.previewWechatImport(data: invalidDateData, fileName: "虚构无效日期.csv")
        expect(invalidDatePreview.rows.count == 1 && invalidDatePreview.rows[0].date == nil && !invalidDatePreview.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview rejects impossible date without writing")
        let excelWechatDate = Data(wechatText.replacingOccurrences(of: "2026-11-15 12:00:00", with: "46341.5").utf8)
        let excelDatePreview = await store.previewWechatImport(data: excelWechatDate, fileName: "虚构数值日期.csv")
        let excelExpectedFormatter = LedgerCSVImport.ordinaryDateFormatter(timeZoneID: TimeZone.current.identifier)
        excelExpectedFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let excelExpectedDate = excelExpectedFormatter.date(from: "2026-11-15 12:00:00")!
        expect(excelDatePreview.rows.count == 1 && excelDatePreview.rows[0].date == excelExpectedDate && !excelDatePreview.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview maps fictional spreadsheet serial to expected local date and time without writing")
        let (wechatCommitStore, wechatCommitURL) = try fixture("wechat-ordinary-commit", base.document)
        let wechatBalanceBefore = wechatCommitStore.balanceMinor(for: base.accountA)
        let readyWechat = await wechatCommitStore.previewWechatImportForCommit(data: wechatBytes, fileName: "合成微信.csv")
        expect(readyWechat.canCommit, "validated ordinary wechat enters shared confirmation path")
        expect(wechatCommitStore.commitCSVImport(readyWechat) == nil, "validated ordinary wechat commits")
        let wechatSaved = try LedgerPersistence(fileURL: wechatCommitURL).loadOrSeed()
        expect(wechatSaved.entries.count == base.originalEntries.count + 1 && wechatSaved.entries.last?.amountMinor == 1234, "wechat commit persists exactly one expected amount")
        let wechatReopened = LedgerStore(fileURL: wechatCommitURL, preferences: try LedgerFilePreferences(fileURL: wechatCommitURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(wechatReopened.balanceMinor(for: base.accountA) == wechatBalanceBefore - 1234, "wechat balance is reduced by exact expense after reopening")
        let changedIdentity = await wechatReopened.previewWechatImportForCommit(data: Data(wechatText.replacingOccurrences(of: "¥12.34", with: "¥99.99").utf8), fileName: "同编号不同金额.csv")
        expect(!changedIdentity.canCommit, "wechat same source identity with changed amount is blocked after reopening")
        let repeatWechat = await wechatCommitStore.previewWechatImportForCommit(data: wechatBytes, fileName: "再导入.csv")
        expect(!repeatWechat.canCommit && wechatCommitStore.commitCSVImport(repeatWechat) != nil, "wechat source identity blocks repeat import")
        for unsafe in [wechatText.replacingOccurrences(of: "支付成功", with: "支付失败"), wechatText.replacingOccurrences(of: "服饰", with: "服饰-退款"), wechatText.replacingOccurrences(of: "服饰", with: "零钱充值")] {
            let blocked = await store.previewWechatImportForCommit(data: Data(unsafe.utf8), fileName: "合成待核对.csv")
            expect(!blocked.canCommit && store.commitCSVImport(blocked) != nil && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "unsupported wechat status refund or transfer leaves ledger unchanged")
        }
        expect(wechatCommitStore.commitCSVImport(readyWechat) == nil && wechatCommitStore.importHistory.count == 1, "wechat stale successful preview cannot commit twice")
        let (wechatRangeStore, wechatRangeURL) = try fixture("wechat-overlapping-exports", base.document)
        let paymentLine = wechatText.components(separatedBy: "\r\n")[2]
        let firstRange = Data((largeWechatHeader + paymentLine + "\r\n" + paymentLine.replacingOccurrences(of: "FICTIONAL-1", with: "FICTIONAL-2") + "\r\n").utf8)
        let firstRangePreview = await wechatRangeStore.previewWechatImportForCommit(data: firstRange, fileName: "日期范围甲.csv")
        expect(firstRangePreview.canCommit && wechatRangeStore.commitCSVImport(firstRangePreview) == nil, "wechat distinct transaction IDs preserve same date merchant and amount payments")
        let afterFirstRange = try Data(contentsOf: wechatRangeURL)
        let rangeBalance = wechatRangeStore.balanceMinor(for: base.accountA)
        let secondRange = Data((largeWechatHeader + paymentLine + "\r\n" + paymentLine.replacingOccurrences(of: "FICTIONAL-1", with: "FICTIONAL-3").replacingOccurrences(of: "2026-11-15", with: "2026-11-16") + "\r\n").utf8)
        let wechatRangePreview = await wechatRangeStore.previewWechatImportForCommit(data: secondRange, fileName: "日期范围乙.csv")
        expect(wechatRangePreview.rows.count == 2 && wechatRangePreview.canSubmitReview && wechatRangePreview.duplicateRowCount == 1 && wechatRangePreview.rows[0].duplicateCandidate != nil && wechatRangePreview.rows[1].errors.isEmpty && wechatRangePreview.rows[1].date != wechatRangePreview.rows[0].date, "wechat overlap identifies conflicting row and leaves new row discernible")
        expect(!wechatRangePreview.canCommit && wechatRangeStore.commitCSVImport(wechatRangePreview) != nil && (try? Data(contentsOf: wechatRangeURL)) == afterFirstRange && wechatRangeStore.balanceMinor(for: base.accountA) == rangeBalance, "wechat overlapping batch is rejected atomically without changing balance or records")
        let noSourceID = await store.previewWechatImportForCommit(data: Data(wechatText.replacingOccurrences(of: "FICTIONAL-1", with: "").utf8), fileName: "无交易号.csv")
        expect(!noSourceID.canCommit && noSourceID.rows.first?.errors.contains { $0.contains("交易编号为空") } == true && store.commitCSVImport(noSourceID) != nil && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat missing transaction ID remains review-only and refuses writes")
        let (wechatTransferStore, wechatTransferURL) = try fixture("wechat-supported-transfer", base.document)
        let transferSourceBefore = wechatTransferStore.balanceMinor(for: base.accountA)
        let transferTargetBefore = wechatTransferStore.balanceMinor(for: base.accountB)
        let transferStatsBefore = wechatTransferStore.incomeExpenseStatistics(from: .distantPast, to: .distantFuture)
        let wechatTransferText = "交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,转出\(base.document.accounts[0].name)-\(base.document.accounts[1].name),合成账户,合成转账,/,¥12.34,\(base.document.accounts[0].name),转账成功,SYNTHETIC-TRANSFER-1\r\n"
        let wechatTransferReady = await wechatTransferStore.previewWechatImportForCommit(data: Data(wechatTransferText.utf8), fileName: "合成微信转账.csv")
        expect(wechatTransferReady.canCommit && wechatTransferStore.commitCSVImport(wechatTransferReady) == nil, "wechat confirmed CNY transfer with existing endpoints enters commit")
        let transferReload = LedgerStore(fileURL: wechatTransferURL, preferences: try LedgerFilePreferences(fileURL: wechatTransferURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        let transferStatsAfter = transferReload.incomeExpenseStatistics(from: .distantPast, to: .distantFuture)
        expect(transferReload.balanceMinor(for: base.accountA) == transferSourceBefore - 1234 && transferReload.balanceMinor(for: base.accountB) == transferTargetBefore + 1234 && transferStatsAfter.income == transferStatsBefore.income && transferStatsAfter.expense == transferStatsBefore.expense, "wechat transfer reload balances exact without new income expense")
        let transferBytesAfter = try Data(contentsOf: wechatTransferURL)
        let repeatedTransfer = await transferReload.previewWechatImportForCommit(data: Data(wechatTransferText.utf8), fileName: "重复转账.csv")
        expect(!repeatedTransfer.canCommit && transferReload.commitCSVImport(repeatedTransfer) != nil && (try? Data(contentsOf: wechatTransferURL)) == transferBytesAfter, "wechat transfer source identity refuses replay after reopening")
        let disabledTransfer = await store.previewWechatImportForCommit(data: Data(wechatTransferText.utf8), fileName: "不识别转账.csv", handleTransfers: false)
        expect(!disabledTransfer.canCommit && store.commitCSVImport(disabledTransfer) != nil && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat transfer toggle off leaves ledger unchanged")
        for blockedText in [wechatTransferText.replacingOccurrences(of: "转账成功", with: "处理中"), wechatTransferText.replacingOccurrences(of: base.document.accounts[1].name, with: "合成未建账户")] {
            let blocked = await store.previewWechatImportForCommit(data: Data(blockedText.utf8), fileName: "未确认转账.csv")
            expect(!blocked.canCommit && store.commitCSVImport(blocked) != nil && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat unknown status or new endpoint blocks whole batch")
        }
        let transferHistory = transferReload.importHistory.first!
        expect(transferHistory.entryIDs.count == 1 && transferHistory.entryIDs.first == LedgerWechatFile.candidateEntryID("SYNTHETIC-TRANSFER-1"), "wechat transfer history keeps source-derived record identity")
        expect(transferReload.deleteImportHistory(transferHistory, deleteBills: true) == nil, "wechat imported transfer can use existing explicit linked history deletion")
        let transferUndoReload = LedgerStore(fileURL: wechatTransferURL, preferences: try LedgerFilePreferences(fileURL: wechatTransferURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        let transferUndoDocument = try LedgerPersistence(fileURL: wechatTransferURL).loadOrSeed()
        expect(transferUndoDocument.entries == base.originalEntries && transferUndoReload.balanceMinor(for: base.accountA) == transferSourceBefore && transferUndoReload.balanceMinor(for: base.accountB) == transferTargetBefore && transferUndoReload.importHistory.isEmpty, "wechat transfer linked deletion reopens with exact old bills and both balances restored")
        let oldExpenseHistory = wechatReopened.importHistory.first!
        expect(wechatReopened.deleteImportHistory(oldExpenseHistory, deleteBills: true) == nil, "wechat expense supports existing explicit history-linked deletion")
        let expenseUndo = try LedgerPersistence(fileURL: wechatCommitURL).loadOrSeed()
        expect(expenseUndo.entries == base.originalEntries, "wechat expense linked deletion preserves all pre-import entries")
        let wechatInspection = try LedgerWechatFile.inspect(wechatBytes)
        expect(wechatPreview.rows.count == 1 && wechatPreview.rows[0].rowNumber == 3 && wechatPreview.rows[0].kind == .expense && wechatPreview.rows[0].amountMinor == 1234, "wechat financial preview maps expense and retains original physical row")
        expect(wechatPreview.sourceHash == wechatInspection.sourceHash && !wechatPreview.canCommit && wechatPreview.stagedEntries.isEmpty && store.commitCSVImport(wechatPreview) != nil, "unverified wechat preview preserves original hash and cannot commit")
        expect((try? Data(contentsOf: ledgerURL)) == ledgerBefore && store.entries == base.originalEntries, "wechat preview leaves the isolated ledger byte-exact")
        var numberedDocument = base.document
        numberedDocument.accounts[0].name = "虚构银行 12-34"
        let (numberedStore, numberedURL) = try fixture("wechat-numbered-account", numberedDocument)
        let numberedBefore = try Data(contentsOf: numberedURL)
        let numberedBytes = Data(wechatText.replacingOccurrences(of: base.document.accounts[0].name, with: "虚构银行(1234)").utf8)
        let numberedPreview = await numberedStore.previewWechatImport(data: numberedBytes, fileName: "编号微信.csv")
        expect(numberedPreview.rows.count == 1 && numberedPreview.rows[0].errors.contains { $0.contains("编号相同") } && !numberedPreview.canCommit && (try? Data(contentsOf: numberedURL)) == numberedBefore, "wechat similar account numbers require review without auto merge or writes")
        let containedBytes = Data(wechatText.replacingOccurrences(of: base.document.accounts[0].name, with: "虚构支付卡 1234 99").utf8)
        let containedPreview = await numberedStore.previewWechatImport(data: containedBytes, fileName: "包含编号.csv")
        expect(containedPreview.rows.count == 1 && containedPreview.rows[0].errors.contains { $0.contains("包含已有账户编号") } && !containedPreview.canCommit && (try? Data(contentsOf: numberedURL)) == numberedBefore, "wechat input containing existing four digit account number requires review without writes")
        var shortNumberDocument = base.document
        shortNumberDocument.accounts[0].name = "虚构卡 123"
        let (shortNumberStore, shortNumberURL) = try fixture("wechat-short-account-number", shortNumberDocument)
        let shortNumberBefore = try Data(contentsOf: shortNumberURL)
        let shortNumberBytes = Data(wechatText.replacingOccurrences(of: base.document.accounts[0].name, with: "虚构支付卡 1239").utf8)
        let shortNumberPreview = await shortNumberStore.previewWechatImport(data: shortNumberBytes, fileName: "短编号.csv")
        expect(shortNumberPreview.rows.count == 1 && !shortNumberPreview.rows[0].errors.contains { $0.contains("包含已有账户编号") } && (try? Data(contentsOf: shortNumberURL)) == shortNumberBefore, "wechat three digit existing account substring does not trigger the four digit warning")
        var longerNumberDocument = base.document
        longerNumberDocument.accounts[0].name = "虚构卡 123499"
        let (longerNumberStore, longerNumberURL) = try fixture("wechat-reversed-account-number", longerNumberDocument)
        let longerNumberBefore = try Data(contentsOf: longerNumberURL)
        let reversedNumberBytes = Data(wechatText.replacingOccurrences(of: base.document.accounts[0].name, with: "虚构支付卡 1234").utf8)
        let reversedNumberPreview = await longerNumberStore.previewWechatImport(data: reversedNumberBytes, fileName: "反向包含.csv")
        expect(reversedNumberPreview.rows.count == 1 && !reversedNumberPreview.rows[0].errors.contains { $0.contains("包含已有账户编号") } && (try? Data(contentsOf: longerNumberURL)) == longerNumberBefore, "wechat account number containment is directional")
        let twoNames = Data("交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,服饰,虚构店甲,商品,支出,¥1.00,虚构银行 12-34,成功,ACCOUNT-A\r\n2026-11-15 12:01:00,服饰,虚构店乙,商品,支出,¥2.00,虚构银行(1234),成功,ACCOUNT-B\r\n".utf8)
        let twoNamesPreview = await store.previewWechatImport(data: twoNames, fileName: "文件内编号.csv")
        expect(twoNamesPreview.rows.count == 2 && twoNamesPreview.rows.allSatisfy { $0.errors.contains { $0.contains("编号相同") } } && !twoNamesPreview.canCommit && twoNamesPreview.stagedAccounts.isEmpty && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat same digits in different new account names require review without writes")
        let misleadingHeader = Data("交易时间,交易类型,交易对方,商品,状态,金额,支付方式,收支,交易单号\r\n2026-11-15 12:00:00,服饰,虚构店铺,商品,支出,¥12.34,零钱,成功,FICTIONAL-X\r\n".utf8)
        let misleadingPreview = await store.previewWechatImport(data: misleadingHeader, fileName: "错列表头.csv")
        let misleadingInspection = try LedgerWechatFile.inspect(misleadingHeader)
        expect(misleadingPreview.rows.isEmpty && misleadingPreview.errors.contains { $0.contains("表头") } && !misleadingPreview.canCommit && misleadingInspection.candidates.count == 1 && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat mismatched header blocks financial inference but retains raw inspection")
        let separatedAmount = Data(wechatText.replacingOccurrences(of: "¥12.34", with: "\"¥1,234.50\"").utf8)
        let separatedPreview = await store.previewWechatImport(data: separatedAmount, fileName: "金额微信.csv")
        expect(separatedPreview.rows.count == 1 && separatedPreview.rows[0].amountMinor == 123450 && separatedPreview.rows[0].errors.contains { $0.contains("符号或分隔符") } && !separatedPreview.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat amount cleanup remains flagged and noncommittable")
        var identityDocument = base.document
        var existingIdentity = identityDocument.entries[0]
        existingIdentity.id = LedgerWechatFile.candidateEntryID("FICTIONAL-1")!
        existingIdentity.note = "既有来源身份"
        identityDocument.entries.append(existingIdentity)
        let (identityStore, identityURL) = try fixture("wechat-existing-identity", identityDocument)
        let identityBefore = try Data(contentsOf: identityURL)
        let identityPreview = await identityStore.previewWechatImport(data: wechatBytes, fileName: "虚构微信.csv")
        expect(identityPreview.rows.count == 1 && identityPreview.rows[0].errors.contains { $0.contains("编号已存在") } && !identityPreview.canCommit && (try? Data(contentsOf: identityURL)) == identityBefore, "wechat candidate identity collision is flagged without writes")
        var unicodeIdentityDocument = base.document
        var unicodeExisting = unicodeIdentityDocument.entries[0]
        unicodeExisting.id = LedgerWechatFile.candidateEntryID("\u{00e9}")!
        unicodeExisting.note = "既有 Unicode 身份"
        unicodeIdentityDocument.entries.append(unicodeExisting)
        let (unicodeStore, unicodeURL) = try fixture("wechat-unicode-identity", unicodeIdentityDocument)
        let unicodeBefore = try Data(contentsOf: unicodeURL)
        let unicodeBytes = Data(wechatText.replacingOccurrences(of: "FICTIONAL-1", with: "e\u{0301}").utf8)
        let unicodePreview = await unicodeStore.previewWechatImport(data: unicodeBytes, fileName: "Unicode微信.csv")
        expect(unicodePreview.rows.count == 1 && unicodePreview.rows[0].errors.contains { $0.contains("编号已存在") } && !unicodePreview.canCommit && (try? Data(contentsOf: unicodeURL)) == unicodeBefore, "unicode equivalent wechat identity flags existing entry without writes")
        let emptyIdentity = Data(wechatText.replacingOccurrences(of: "FICTIONAL-1", with: "  ").utf8)
        let emptyIdentityPreview = await store.previewWechatImport(data: emptyIdentity, fileName: "无编号微信.csv")
        expect(emptyIdentityPreview.rows.count == 1 && emptyIdentityPreview.rows[0].errors.contains { $0.contains("编号为空") } && !emptyIdentityPreview.canCommit, "wechat missing source identity remains blocked")
        let alternateWechat = Data("交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026/11/15 12:00:00,服饰,虚构店甲,商品,支出,¥2.00,零钱,成功,DATE-A\r\n2026年11月15日 12:00:00,服饰,虚构店乙,商品,支出,¥3.00,零钱,成功,DATE-B\r\n2026/02/30 12:00:00,服饰,虚构店丙,商品,支出,¥4.00,零钱,成功,DATE-C\r\n".utf8)
        let alternatePreview = await store.previewWechatImport(data: alternateWechat, fileName: "日期微信.csv")
        expect(alternatePreview.rows.count == 3 && alternatePreview.rows[0].date != nil && alternatePreview.rows[1].date != nil && alternatePreview.rows[2].date == nil && !alternatePreview.canCommit, "wechat preview accepts observed slash and Chinese dates and rejects invalid calendar dates")
        let oldWechat = Data(wechatText.replacingOccurrences(of: "2026-11-15 12:00:00", with: "1960-01-01 12:00:00").utf8)
        let oldWechatPreview = await store.previewWechatImport(data: oldWechat, fileName: "早期微信.csv")
        expect(oldWechatPreview.rows.count == 1 && oldWechatPreview.rows[0].errors.contains { $0.contains("1970") } && !oldWechatPreview.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat preview flags nonpositive timestamps without writes")
        let specialWechat = Data("交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,消费-退款,虚构店铺,商品,收入,¥1.00,零钱,退款成功,REFUND\r\n2026-11-15 12:00:00,零钱充值,虚构个人,商品,支出,¥1.00,零钱,支付成功,TRANSFER\r\n".utf8)
        let specialProjection = await store.previewWechatImport(data: specialWechat, fileName: "特殊微信.csv")
        expect(specialProjection.rows.count == 2 && specialProjection.rows[0].kind == .income && specialProjection.rows[1].kind == nil && specialProjection.rows.allSatisfy { !$0.errors.isEmpty } && !specialProjection.canCommit && specialProjection.stagedEntries.isEmpty, "wechat refund direction is provisional and special transfer remains blocked")
        expect(specialProjection.rows[0].sourceHint == "疑似退款（待确认）" && specialProjection.rows[0].sourceRowNumber == nil && specialProjection.rows[1].sourceHint == nil, "wechat refund hint does not fabricate a source expense link")
        let refundPriority = Data("交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,消费-退款,虚构店甲,商品,收入,¥1.00,零钱,退款成功,REF-1\r\n2026-11-15 12:00:00,微信红包-退款,虚构个人,红包,收入,¥2.00,零钱,退款成功,REF-2\r\n".utf8)
        let refundPriorityPreview = await store.previewWechatImport(data: refundPriority, fileName: "退款微信.csv")
        expect(refundPriorityPreview.rows.count == 2 && refundPriorityPreview.rows[0].categoryName.isEmpty && refundPriorityPreview.rows[1].categoryName == "微信红包" && refundPriorityPreview.rows.allSatisfy { $0.sourceHint == "疑似退款（待确认）" && $0.sourceRowNumber == nil } && !refundPriorityPreview.canCommit && refundPriorityPreview.stagedEntries.isEmpty && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat refund category priority retains ambiguity and cannot write")
        let candidateTransfer = Data("交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,转出虚构现金-虚构银行卡,虚构个人,商品,/,¥8.00,零钱,成功,TRANSFER-2\r\n".utf8)
        let transferProjection = await store.previewWechatImport(data: candidateTransfer, fileName: "候选转账.csv")
        expect(transferProjection.rows.count == 1 && transferProjection.rows[0].kind == .transfer && transferProjection.rows[0].accountName == "虚构现金 → 虚构银行卡" && !transferProjection.rows[0].errors.isEmpty && !transferProjection.canCommit && transferProjection.stagedEntries.isEmpty, "wechat observed transfer split produces only a noncommittable candidate")
        let transferDisabled = await store.previewWechatImport(data: candidateTransfer, fileName: "候选转账.csv", handleTransfers: false)
        expect(transferDisabled.rows.count == 1 && transferDisabled.rows[0].kind == nil && !transferDisabled.canCommit && transferDisabled.stagedEntries.isEmpty && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "disabled wechat transfer recognition remains unresolved and does not write")
        let ambiguousText = String(decoding: candidateTransfer, as: UTF8.self).replacingOccurrences(of: ",/,", with: ",支出收入,")
        let ambiguousProjection = await store.previewWechatImport(data: Data(ambiguousText.utf8), fileName: "歧义转账.csv")
        expect(ambiguousProjection.rows.count == 1 && ambiguousProjection.rows[0].kind == nil && !ambiguousProjection.rows[0].errors.isEmpty && !ambiguousProjection.canCommit, "ambiguous income and expense is not proposed as a wechat transfer")
        let duplicateWechat = Data("说明\r\n交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,服饰,虚构店铺,\"商品\n说明\",支出,¥12.34,\(base.document.accounts[0].name),成功,ID-A\r\n2026-11-15 12:00:00,服饰,虚构店铺,\"商品\n说明\",支出,¥12.34,\(base.document.accounts[0].name),成功,ID-B\r\n".utf8)
        let duplicateWechatPreview = await store.previewWechatImport(data: duplicateWechat, fileName: "重复微信.csv")
        expect(duplicateWechatPreview.rows.map(\.rowNumber) == [3, 5] && duplicateWechatPreview.rows.map(\.endLine) == [4, 6] && duplicateWechatPreview.duplicateRowCount == 0, "wechat duplicate references use original physical lines across multiline fields")
        let multilineNote = Data("交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号\r\n2026-11-15 12:00:00,服饰,\"虚构\n店铺\",商品,支出,¥12.34,零钱,成功,ID-C\r\n".utf8)
        let multilineNotePreview = await store.previewWechatImport(data: multilineNote, fileName: "多行微信.csv")
        expect(multilineNotePreview.rows.count == 1 && multilineNotePreview.rows[0].note == "虚构\n店铺" && multilineNotePreview.rows[0].rowNumber == 2 && !multilineNotePreview.canCommit && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "wechat projection preserves multiline note and source line without changing ledger")
        let importPreview = await preview(store, sampleData, "fictional-import-FQ.csv")
        expect(importPreview.canCommit && importPreview.rows.count == 1 && importPreview.newExpenseCount == 1 && importPreview.newIncomeCount == 0, "shipped-template CSV with UTF-8 BOM previews one expense")
        expect(importPreview.bookID == base.bookID && importPreview.bookName == store.activeBook?.name && importPreview.newAccountNames == ["实验导入账户FQ"], "preview pins its selected book and reports the new account")
        expect(importPreview.rows[0].amountMinor == 100 && importPreview.rows[0].kind == .expense && importPreview.rows[0].categoryName == "服饰" && importPreview.rows[0].isNewAccount, "preview resolves the amount, kind, category, and unknown-account creation")
        expect(importPreview.dateTimePolicy.contains("本机时区") && importPreview.dateTimePolicy.contains("重复本地时刻"), "preview documents local-time and daylight-saving ambiguity")
        expect(importPreview.errors.isEmpty && (try? Data(contentsOf: ledgerURL)) == ledgerBefore && store.entries == base.originalEntries, "preview is read-only and leaves the ledger untouched")
        expect(store.commitCSVImport(importPreview) == nil, "valid import commits successfully")
        let initialHistoryBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("successful-import.before-wave2-rules-") }
        expect(initialHistoryBackup.flatMap { try? Data(contentsOf: $0) } == ledgerBefore, "history schema upgrade preserves exact pre-import bytes")
        let historyDocument = try LedgerPersistence(fileURL: ledgerURL).loadOrSeed(allowSeeding: false)
        let firstHistory = historyDocument.importHistory?.first
        expect(historyDocument.schemaVersion >= LedgerDocument.importHistorySchemaVersion && historyDocument.importHistory?.count == 1, "file import persists one versioned history")
        expect(firstHistory?.fileName == "fictional-import-FQ.csv" && firstHistory?.bookID == base.bookID && firstHistory?.entryIDs == importPreview.stagedEntries.map(\.id), "history records source and imported entry identities")
        let historyBeforeReplay = historyDocument.importHistory
        expect(store.commitCSVImport(importPreview) == nil && (try? LedgerPersistence(fileURL: ledgerURL).loadOrSeed(allowSeeding: false).importHistory) == historyBeforeReplay, "idempotent replay leaves durable history unchanged")
        var malformedHistory = try JSONSerialization.jsonObject(with: Data(contentsOf: ledgerURL)) as! [String: Any]
        malformedHistory.removeValue(forKey: "importHistory")
        let malformedHistoryURL = root.appendingPathComponent("missing-import-history.json")
        let malformedHistoryData = try JSONSerialization.data(withJSONObject: malformedHistory)
        try malformedHistoryData.write(to: malformedHistoryURL)
        expect((try? LedgerPersistence(fileURL: malformedHistoryURL).loadOrSeed(allowSeeding: false)) == nil && (try? Data(contentsOf: malformedHistoryURL)) == malformedHistoryData, "new-schema file with missing history is rejected without rewriting")
        let importedAccount = store.accounts.first { $0.name == "实验导入账户FQ" }
        expect(importedAccount?.displayType.id == "其他资产" && importedAccount?.openingBalanceMinor == 0 && importedAccount?.currencyCode == "CNY", "unknown account is created as zero-opening CNY other asset")
        expect(importedAccount.map { store.balanceMinor(for: $0.id) } == -100, "imported expense leaves the new account at negative CNY 1.00")
        expect(store.balanceMinor(for: base.accountA) == 99_800 && store.balanceMinor(for: base.accountB) == 50_300, "the existing A998/B503 balances remain unchanged")
        expect(store.entries.count == base.originalEntries.count + 1 && base.originalEntries.allSatisfy(store.entries.contains), "the three baseline bills remain byte-for-value unchanged")
        expect(store.commitCSVImport(importPreview) == nil && store.entries.count == base.originalEntries.count + 1, "the same preview cannot be committed twice")
        let repeated = await preview(store, sampleData, "fictional-import-FQ.csv")
        expect(!repeated.canCommit && repeated.canSubmitReview && repeated.duplicateRowCount == 1 && store.submitImport(repeated, decision: .skipDuplicates) == "没有新记录", "re-parsing after success detects the existing duplicate and prevents a second import")

        let headerError = await preview(store, csv([row()], customHeader: ["date", "type"]), "wrong-header.csv")
        expect(!headerError.canCommit && headerError.errors.first?.contains("表头") == true, "non-template headers are rejected")
        let invalidUTF8 = await preview(store, Data([0xFF, 0xFE, 0x00]), "invalid.csv")
        expect(!invalidUTF8.canCommit && invalidUTF8.errors.first?.contains("UTF-8") == true, "invalid UTF-8 is rejected")
        let unterminated = await preview(store, Data((csvLine(header) + "\r\n\"2026年11月15日 12:00:00,支出,1").utf8), "unterminated.csv")
        expect(!unterminated.canCommit && unterminated.errors.first?.contains("未闭合") == true, "unterminated quoted fields are rejected")
        let bareLineFeed = await preview(store, Data((csvLine(header) + "\n" + csvLine(row(note: "LF与无结尾换行虚构样本"))).utf8), "lf.csv")
        expect(bareLineFeed.canCommit && bareLineFeed.rows.count == 1, "LF and unterminated last record accepted")

        let multiline = csv([row(note: "第一行\r\n第二行\"引号\"")])
        let multilinePreview = await preview(store, multiline)
        expect(multilinePreview.canCommit && multilinePreview.rows[0].note == "第一行\n第二行\"引号\"", "quoted newlines and escaped quotes are preserved")
        let emptyCurrency = await preview(store, csv([row(note: "空币种虚构样本", currency: "")]))
        let lowercaseCurrency = await preview(store, csv([row(note: "小写币种虚构样本", currency: "cny")]))
        expect(emptyCurrency.canCommit && emptyCurrency.stagedEntries.first?.currencyCode == "CNY" &&
               lowercaseCurrency.canCommit && lowercaseCurrency.stagedEntries.first?.currencyCode == "CNY",
               "blank and lowercase CNY currency normalize to CNY without losing data")
        let lowercaseForeign = await preview(store, csv([row(note: "小写外币虚构样本", currency: "usd")]))
        expect(!lowercaseForeign.canCommit && lowercaseForeign.errors.contains(where: { $0.contains("外币") }),
               "normalizing case never converts an unsupported foreign currency to CNY")

        let foreignBase = fixtureDocument()
        let foreignURL = root.appendingPathComponent("foreign-import.json")
        try LedgerPersistence(fileURL: foreignURL).save(foreignBase.document)
        let foreignPrefs = try LedgerFilePreferences(fileURL: foreignURL.deletingPathExtension().appendingPathExtension("preferences.json"))
        _ = foreignPrefs.set(foreignBase.bookID.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        var foreignSettings = LedgerLocalPreferenceSnapshot.RecordValues()
        foreignSettings.customCurrencyRates = ["USD": "7.20"]
        _ = foreignPrefs.set(try JSONEncoder().encode(foreignSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let foreignStore = LedgerStore(fileURL: foreignURL, preferences: foreignPrefs)
        let foreignBefore = try Data(contentsOf: foreignURL)
        let foreignData = csv([row(amount: "2.00", account: "现金", note: "虚构美元导入", currency: "USD")])
        let foreignPreview = await preview(foreignStore, foreignData)
        expect(foreignPreview.canCommit && foreignPreview.stagedEntries.first?.originalAmountMinor == 200 &&
               foreignPreview.stagedEntries.first?.amountMinor == 1440 && foreignPreview.stagedEntries.first?.exchangeRate == "7.20" &&
               (try? Data(contentsOf: foreignURL)) == foreignBefore, "foreign ordinary import previews original amount and locked local rate without writing")
        expect(foreignStore.commitCSVImport(foreignPreview) == nil && foreignStore.balanceMinor(for: foreignBase.accountA) == 98360,
               "foreign ordinary import commits converted base amount to the CNY account")
        let savedForeign = foreignStore.entries.first { $0.note == "虚构美元导入" }
        expect(savedForeign?.currencyCode == "USD" && savedForeign?.originalAmountMinor == 200 && savedForeign?.amountMinor == 1440 && savedForeign?.exchangeRate == "7.20",
               "original, converted amount and quote survive commit")
        foreignSettings.customCurrencyRates = ["USD": "8.00"]
        _ = foreignPrefs.set(try JSONEncoder().encode(foreignSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let foreignReplay = await preview(foreignStore, foreignData)
        expect(!foreignReplay.canCommit && foreignReplay.duplicateRowCount == 1, "changing the quote cannot hide a duplicate foreign transaction")
        let staleForeign = await preview(foreignStore, csv([row(amount: "3.00", account: "现金", note: "汇率变化后", currency: "USD")]))
        expect(staleForeign.canCommit && staleForeign.stagedEntries.first?.exchangeRate == "8.00", "new preview captures the updated rate")
        let beforeRateChangeCommit = try Data(contentsOf: foreignURL)
        foreignSettings.customCurrencyRates = ["USD": "9.00"]
        _ = foreignPrefs.set(try JSONEncoder().encode(foreignSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        expect(foreignStore.commitCSVImport(staleForeign) != nil && (try? Data(contentsOf: foreignURL)) == beforeRateChangeCommit,
               "a changed rate invalidates the preview without writing")
        let foreignReloaded = LedgerStore(fileURL: foreignURL, preferences: foreignPrefs)
        expect(foreignReloaded.entries.contains { $0.id == savedForeign?.id && $0.originalAmountMinor == 200 && $0.exchangeRate == "7.20" },
               "foreign amount and saved rate survive reload")

        var nativeBase = fixtureDocument().document
        let nativeBook = nativeBase.books[0].id
        var nativeAccount = LedgerAccount(name: "虚构美元钱包", openingBalanceMinor: 1_000, bookID: nativeBook,
                                          kind: .cash, currencyCode: "USD", sortOrder: 3)
        nativeAccount.assetValuationRate = "7.20"
        nativeBase.accounts.append(nativeAccount)
        let (nativeStore, nativeURL) = try fixture("native-account-import", nativeBase)
        let nativeBefore = try Data(contentsOf: nativeURL)
        let nativeData = csv([row(amount: "2.00", account: nativeAccount.name, note: "外币账户导入", currency: "USD")])
        let nativePreview = await preview(nativeStore, nativeData)
        expect(nativePreview.canCommit && nativePreview.stagedEntries.first?.originalAmountMinor == 200 &&
               nativePreview.stagedEntries.first?.amountMinor == 1440 && (try? Data(contentsOf: nativeURL)) == nativeBefore,
               "same-currency foreign account previews original and base amounts without writing")
        expect(nativeStore.commitCSVImport(nativePreview) == nil && nativeStore.balanceMinor(for: nativeAccount.id) == 800,
               "foreign account posts original currency and not converted CNY amount")
        let nativeReload = LedgerStore(fileURL: nativeURL, preferences: try LedgerFilePreferences(fileURL: nativeURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(nativeReload.balanceMinor(for: nativeAccount.id) == 800 && nativeReload.entries.contains { $0.note == "外币账户导入" && $0.amountMinor == 1440 },
               "foreign native balance and converted entry survive reload")
        let nativeIncome = await preview(nativeReload, csv([row(type: "收入", amount: "1.25", category: "工资", account: nativeAccount.name, note: "外币账户收入", currency: "USD")]))
        expect(nativeIncome.canCommit && nativeIncome.stagedEntries.first?.amountMinor == 900 &&
               nativeReload.commitCSVImport(nativeIncome) == nil && nativeReload.balanceMinor(for: nativeAccount.id) == 925,
               "foreign-account income adds original currency and records the converted base amount")
        let wrongAccountCurrency = await preview(nativeStore, csv([row(account: nativeAccount.name, note: "币种不符", currency: "CNY")]))
        expect(!wrongAccountCurrency.canCommit, "a CNY entry cannot post directly to a USD account")
        var badValuationDocument = fixtureDocument().document
        var unvaluedAccount = LedgerAccount(name: "虚构无估值钱包", openingBalanceMinor: 0, bookID: badValuationDocument.books[0].id,
                                            kind: .cash, currencyCode: "USD", sortOrder: 3)
        unvaluedAccount.assetValuationRate = nil
        badValuationDocument.accounts.append(unvaluedAccount)
        let (unvaluedStore, _) = try fixture("native-account-unvalued", badValuationDocument)
        let unvaluedPreview = await preview(unvaluedStore, csv([row(account: unvaluedAccount.name, currency: "USD")]))
        expect(!unvaluedPreview.canCommit, "a native account without a valid valuation is not silently imported")

        let transferBase = fixtureDocument()
        let (transferStore, transferURL) = try fixture("transfer-import", transferBase.document)
        let transferBefore = try Data(contentsOf: transferURL)
        let transferData = csv([row(type: "转账", amount: "12.34", category: "转账", account: "现金", secondaryAccount: "银行卡", note: "虚构导入转账")])
        let transferPreview = await preview(transferStore, transferData)
        expect(transferPreview.canCommit && (try? Data(contentsOf: transferURL)) == transferBefore, "CNY transfer with two local accounts previews without writing")
        expect(transferStore.commitCSVImport(transferPreview) == nil, "CNY transfer commits")
        let transferEntry = transferStore.entries.first { $0.note == "虚构导入转账" }
        expect(transferEntry?.kind == .transfer && transferEntry?.fromAccountID == transferBase.accountA && transferEntry?.toAccountID == transferBase.accountB && transferEntry?.amountMinor == 1234, "transfer retains both directed account references")
        expect(transferStore.balanceMinor(for: transferBase.accountA) == 98566 && transferStore.balanceMinor(for: transferBase.accountB) == 51534, "transfer changes both account balances once")
        let transferAgain = await preview(transferStore, transferData)
        expect(!transferAgain.canCommit && transferAgain.duplicateRowCount == 1, "reimported transfer is detected")
        let reverseTransfer = await preview(transferStore, csv([row(type: "转账", amount: "12.34", category: "转账", account: "银行卡", secondaryAccount: "现金", note: "虚构导入转账")]))
        expect(reverseTransfer.canCommit && reverseTransfer.duplicateRowCount == 0, "reversing the endpoints is not treated as the same transfer")
        let sameTransferData = csv([row(type: "转账", category: "转账", account: "现金", secondaryAccount: "现金", note: "虚构同账户转账")])
        let sameTransfer = await preview(transferStore, sameTransferData)
        let sameBefore = transferStore.balanceMinor(for: transferBase.accountA)
        expect(!sameTransfer.canCommit && transferStore.commitCSVImport(sameTransfer) != nil && transferStore.balanceMinor(for: transferBase.accountA) == sameBefore,
               "same-account transfer import rejected without movement")
        let sameReloaded = LedgerStore(fileURL: transferURL, preferences: try LedgerFilePreferences(fileURL: transferURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(sameReloaded.balanceMinor(for: transferBase.accountA) == sameBefore && !sameReloaded.entries.contains { $0.note == "虚构同账户转账" && $0.fromAccountID == transferBase.accountA && $0.toAccountID == transferBase.accountA },
               "rejected transfer absent and unchanged balance survives reload")
        let sameReplay = await preview(sameReloaded, sameTransferData)
        expect(!sameReplay.canCommit && sameReplay.duplicateRowCount == 0, "rejected transfer never recorded as a duplicate")
        let (newTransferStore, newTransferURL) = try fixture("transfer-new-accounts", transferBase.document)
        let newTransferData = csv([row(type: "转账", category: "转账", account: "虚构新来源", secondaryAccount: "虚构新目标", note: "新账户转账")])
        let newTransferPreview = await preview(newTransferStore, newTransferData)
        expect(newTransferPreview.canCommit && Set(newTransferPreview.newAccountNames) == Set(["虚构新来源", "虚构新目标"]), "both newly created transfer endpoints are disclosed")
        expect(newTransferStore.commitCSVImport(newTransferPreview) == nil, "transfer with two new accounts commits")
        let newSource = newTransferStore.accounts.first { $0.name == "虚构新来源" }
        let newDestination = newTransferStore.accounts.first { $0.name == "虚构新目标" }
        expect(newSource.map { newTransferStore.balanceMinor(for: $0.id) } == -100 && newDestination.map { newTransferStore.balanceMinor(for: $0.id) } == 100, "new endpoints retain opposite balance movements")
        let reopenedTransfer = LedgerStore(fileURL: newTransferURL, preferences: try LedgerFilePreferences(fileURL: newTransferURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(reopenedTransfer.entries.contains { $0.note == "新账户转账" && $0.fromAccountID == newSource?.id && $0.toAccountID == newDestination?.id }, "new transfer endpoints survive reload")
        let (failedTransferStore, failedTransferURL) = try fixture("transfer-failure", transferBase.document)
        let failedTransferBefore = try Data(contentsOf: failedTransferURL)
        let failedTransfer = await preview(failedTransferStore, csv([row(type: "转账", category: "转账", account: "虚构待创建甲", secondaryAccount: "虚构待创建乙"), row(type: "未知类型")]))
        expect(!failedTransfer.canCommit && failedTransferStore.commitCSVImport(failedTransfer) != nil && (try? Data(contentsOf: failedTransferURL)) == failedTransferBefore, "invalid mixed batch writes neither transfer nor staged accounts")
        let externalBase = fixtureDocument()
        let (externalStore, externalURL) = try fixture("external-transfer-import", externalBase.document)
        let externalBefore = try Data(contentsOf: externalURL)
        let externalData = csv([row(type: "转账", amount: "1.00", category: "转账", account: "现金", secondaryAccount: "", note: "虚构转出外部"),
                                row(type: "转账", amount: "2.00", category: "转账", account: "", secondaryAccount: "银行卡", note: "虚构外部转入")])
        let externalPreview = await preview(externalStore, externalData)
        expect(externalPreview.canCommit && (try? Data(contentsOf: externalURL)) == externalBefore,
               "single external transfer endpoints preview without writing")
        expect(externalStore.commitCSVImport(externalPreview) == nil &&
               externalStore.balanceMinor(for: externalBase.accountA) == 99700 && externalStore.balanceMinor(for: externalBase.accountB) == 50500,
               "external outgoing and incoming transfers update only their local endpoint")
        expect(externalStore.entries.contains { $0.note == "虚构转出外部" && $0.fromAccountID == externalBase.accountA && $0.toAccountID == nil } &&
               externalStore.entries.contains { $0.note == "虚构外部转入" && $0.fromAccountID == nil && $0.toAccountID == externalBase.accountB },
               "both external directions retain the intended endpoint")
        let externalReopened = LedgerStore(fileURL: externalURL, preferences: try LedgerFilePreferences(fileURL: externalURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(externalReopened.balanceMinor(for: externalBase.accountA) == 99700 && externalReopened.balanceMinor(for: externalBase.accountB) == 50500 &&
               externalReopened.entries.contains { $0.note == "虚构转出外部" && $0.toAccountID == nil } &&
               externalReopened.entries.contains { $0.note == "虚构外部转入" && $0.fromAccountID == nil },
               "both external endpoints and their balances survive reload")
        let externalReplay = await preview(externalReopened, externalData)
        expect(!externalReplay.canCommit && externalReplay.duplicateRowCount == 2, "replaying both external transfers is blocked")
        let bothExternal = await preview(externalStore, csv([row(type: "转账", category: "转账", account: "", secondaryAccount: "")]))
        expect(!bothExternal.canCommit, "a transfer without any local account is rejected")

        var crossDocument = fixtureDocument().document
        let crossBook = crossDocument.books[0].id
        let crossCNY = crossDocument.accounts[0].id
        var crossUSD = LedgerAccount(name: "跨币种虚构钱包", openingBalanceMinor: 1000, bookID: crossBook,
                                     kind: .cash, currencyCode: "USD", sortOrder: 3)
        crossUSD.assetValuationRate = "7.20"
        crossDocument.accounts.append(crossUSD)
        let (crossStore, crossURL) = try fixture("cross-currency-transfer-import", crossDocument)
        let crossBefore = try Data(contentsOf: crossURL)
        let crossData = csv([row(type: "转账", amount: "2.00", category: "转账", account: crossUSD.name, secondaryAccount: "现金", note: "虚构美元转人民币", currency: "USD"),
                             row(type: "转账", amount: "7.20", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "虚构人民币转美元", currency: "CNY")])
        let crossPreview = await preview(crossStore, crossData)
        expect(crossPreview.canCommit && (try? Data(contentsOf: crossURL)) == crossBefore,
               "both supported currency directions preview without writing")
        expect(crossStore.commitCSVImport(crossPreview) == nil && crossStore.balanceMinor(for: crossUSD.id) == 900 &&
               crossStore.balanceMinor(for: crossCNY) == 100520, "cross-currency transfers post correct native balances")
        let crossBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("cross-currency-transfer-import.before-wave2-rules-") }
        expect(crossBackup.flatMap { try? Data(contentsOf: $0) } == crossBefore, "schema upgrade preserves the exact pre-import ledger backup")
        expect(crossStore.entries.contains { $0.note == "虚构美元转人民币" && $0.originalAmountMinor == 200 && $0.amountMinor == 1440 && $0.foreignTransfer?.destinationAmountMinor == 1440 } &&
               crossStore.entries.contains { $0.note == "虚构人民币转美元" && $0.amountMinor == 720 && $0.foreignTransfer?.destinationAmountMinor == 100 },
               "cross-currency transfer keeps original and destination snapshots")
        let crossReload = LedgerStore(fileURL: crossURL, preferences: try LedgerFilePreferences(fileURL: crossURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(crossReload.balanceMinor(for: crossUSD.id) == 900 && crossReload.balanceMinor(for: crossCNY) == 100520 &&
               crossReload.entries.filter { $0.note.hasPrefix("虚构美元转人民币") || $0.note.hasPrefix("虚构人民币转美元") }.count == 2,
               "cross-currency endpoints and balances survive reload")
        let crossReplay = await preview(crossReload, crossData)
        expect(!crossReplay.canCommit && crossReplay.duplicateRowCount == 2, "both cross-currency transactions are protected from replay")
        let mismatchCross = await preview(crossReload, csv([row(type: "转账", category: "转账", account: crossUSD.name, secondaryAccount: "现金", note: "错误计价币种", currency: "CNY")]))
        expect(!mismatchCross.canCommit, "cross-currency transfer with mismatched source pricing is rejected")
        let crossTagged = await preview(crossReload, csv([row(type: "转账", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "跨币种标签测试", tags: "#虚构标签甲#虚构标签乙")]))
        expect(crossTagged.canCommit && crossReload.commitCSVImport(crossTagged) == nil, "cross-currency transfer can import its tags")
        let taggedTransfer = crossReload.entries.first { $0.note == "跨币种标签测试" }
        expect(taggedTransfer?.tagIDs.count == 2 && Set(crossReload.tags.filter { taggedTransfer?.tagIDs.contains($0.id) == true }.map(\.name)) == Set(["虚构标签甲", "虚构标签乙"]) &&
               crossReload.balanceMinor(for: crossUSD.id) == 914 && crossReload.balanceMinor(for: crossCNY) == 100420,
               "tagged transfer retains both tags and the correct two balances")
        let taggedReload = LedgerStore(fileURL: crossURL, preferences: try LedgerFilePreferences(fileURL: crossURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(taggedReload.entries.contains { $0.id == taggedTransfer?.id && $0.tagIDs == taggedTransfer?.tagIDs } && taggedReload.balanceMinor(for: crossUSD.id) == 914,
               "tagged cross-currency transfer survives reload")
        let reusedTagPreview = await preview(taggedReload, csv([row(type: "转账", amount: "2", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "已有标签预览", tags: "#虚构标签乙#虚构标签甲")]))
        expect(reusedTagPreview.canCommit && reusedTagPreview.stagedTags.isEmpty && reusedTagPreview.rows.first?.tagNames == ["虚构标签乙", "虚构标签甲"],
               "each preview row exposes reused tag names in source order")
        let taggedDraft = taggedReload.makeDraft(kind: .transfer, editing: taggedTransfer!.id)
        taggedDraft.note = "标签转账编辑后"
        expect(taggedReload.save(taggedDraft) == nil && Set(taggedReload.entries.first { $0.id == taggedTransfer?.id }?.tagIDs ?? []) == Set(taggedTransfer?.tagIDs ?? []),
               "editing the note preserves imported cross-currency transfer tags")
        let invalidTagDraft = taggedReload.makeDraft(kind: .transfer, editing: taggedTransfer!.id)
        invalidTagDraft.tagIDs.insert(UUID())
        let taggedBeforeInvalid = try Data(contentsOf: crossURL)
        expect(taggedReload.save(invalidTagDraft) != nil && (try? Data(contentsOf: crossURL)) == taggedBeforeInvalid,
               "editing rejects an unknown tag without changing the ledger")
        var corruptTagDoc = try LedgerPersistence(fileURL: crossURL).loadOrSeed(allowSeeding: false)
        let taggedIndex = corruptTagDoc.entries.firstIndex { $0.id == taggedTransfer?.id }!
        corruptTagDoc.entries[taggedIndex].tagIDs.append(UUID())
        expect(LedgerAccountValuation.validationError(in: corruptTagDoc) != nil,
               "persistence validation rejects a cross-currency transfer with a missing tag")
        let staleCrossURL = root.appendingPathComponent("cross-rate-change.json")
        try LedgerPersistence(fileURL: staleCrossURL).save(crossDocument)
        let staleCrossPrefs = try LedgerFilePreferences(fileURL: staleCrossURL.deletingPathExtension().appendingPathExtension("preferences.json"))
        _ = staleCrossPrefs.set(crossBook.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        var crossSettings = LedgerLocalPreferenceSnapshot.RecordValues()
        crossSettings.customCurrencyRates = ["USD": "7.20"]
        _ = staleCrossPrefs.set(try JSONEncoder().encode(crossSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let staleCrossStore = LedgerStore(fileURL: staleCrossURL, preferences: staleCrossPrefs)
        let staleCrossPreview = await preview(staleCrossStore, csv([row(type: "转账", amount: "7.20", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "汇率待变", currency: "CNY")]))
        expect(staleCrossPreview.canCommit, "cross-currency preview locks the target rate")
        let staleCrossBefore = try Data(contentsOf: staleCrossURL)
        crossSettings.customCurrencyRates = ["USD": "8.00"]
        _ = staleCrossPrefs.set(try JSONEncoder().encode(crossSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        expect(staleCrossStore.commitCSVImport(staleCrossPreview) != nil && (try? Data(contentsOf: staleCrossURL)) == staleCrossBefore,
               "changed destination exchange rate invalidates preview without writing")
        let crossPreferenceURL = root.appendingPathComponent("cross-other-preferences.json")
        try LedgerPersistence(fileURL: crossPreferenceURL).save(crossDocument)
        let crossPreferenceFile = crossPreferenceURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let originalPreferences = try LedgerFilePreferences(fileURL: crossPreferenceFile)
        _ = originalPreferences.set(crossBook.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        var otherRate = LedgerLocalPreferenceSnapshot.RecordValues()
        otherRate.customCurrencyRates = ["USD": "7.20"]
        _ = originalPreferences.set(try JSONEncoder().encode(otherRate), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let crossPreferenceStore = LedgerStore(fileURL: crossPreferenceURL, preferences: originalPreferences)
        let preferencePreview = await preview(crossPreferenceStore, csv([row(type: "转账", amount: "7.20", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "另一窗口汇率变更", currency: "CNY")]))
        expect(preferencePreview.canCommit, "preview is valid before a separate preferences session changes the rate")
        let capturedPreferenceRevision = try originalPreferences.checkedRevisionToken()
        let externalPreferences = try LedgerFilePreferences(fileURL: crossPreferenceFile)
        otherRate.customCurrencyRates = ["USD": "8.00"]
        let externalRateData = try JSONEncoder().encode(otherRate)
        expect(externalPreferences.set(externalRateData, forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey), "a separate preferences instance changes the rate")
        let preferenceConflictBefore = try Data(contentsOf: crossPreferenceURL)
        expect(crossPreferenceStore.commitCSVImport(preferencePreview) != nil && (try? Data(contentsOf: crossPreferenceURL)) == preferenceConflictBefore &&
               crossPreferenceStore.entries == crossDocument.entries,
               "a stale preferences session must not commit a cross-currency transfer with an old quote")
        let guardedPersistence = LedgerPersistence(fileURL: crossPreferenceURL)
        _ = try guardedPersistence.loadOrSeed(allowSeeding: false)
        var companionGuardRejected = false
        do {
            try guardedPersistence.save(crossDocument, backupLabel: "should-not-write", validatingCompanion: {
                try originalPreferences.verifyRevisionTokenUnderDirectoryLock(capturedPreferenceRevision)
            })
        } catch { companionGuardRejected = true }
        let companionBackups = try FileManager.default.contentsOfDirectory(atPath: root.path)
        expect(companionGuardRejected && (try? Data(contentsOf: crossPreferenceURL)) == preferenceConflictBefore &&
               !companionBackups.contains(where: { $0.contains("cross-other-preferences.should-not-write") }),
               "directory-locked companion revision check rejects a late change before backup or publication")
        let freshPreferenceStore = LedgerStore(fileURL: crossPreferenceURL, preferences: try LedgerFilePreferences(fileURL: crossPreferenceFile))
        let freshPreferencePreview = await preview(freshPreferenceStore, csv([row(type: "转账", amount: "7.20", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "另一窗口汇率变更", currency: "CNY")]))
        expect(freshPreferencePreview.canCommit && freshPreferencePreview.stagedEntries.first?.foreignTransfer?.destinationAmountMinor == 90 &&
               freshPreferenceStore.commitCSVImport(freshPreferencePreview) == nil,
               "reopening and re-previewing uses the new quote and permits a safe retry")
        let processURL = root.appendingPathComponent("cross-process-rate.json")
        try LedgerPersistence(fileURL: processURL).save(crossDocument)
        let processPreferenceFile = processURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let processPreferences = try LedgerFilePreferences(fileURL: processPreferenceFile)
        _ = processPreferences.set(crossBook.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        var processRate = LedgerLocalPreferenceSnapshot.RecordValues()
        processRate.customCurrencyRates = ["USD": "7.20"]
        _ = processPreferences.set(try JSONEncoder().encode(processRate), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let processStore = LedgerStore(fileURL: processURL, preferences: processPreferences)
        let processData = csv([row(type: "转账", amount: "7.20", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "子进程修改汇率", currency: "CNY")])
        let processPreview = await preview(processStore, processData)
        expect(processPreview.canCommit, "separate-process scenario starts from a valid quote preview")
        let processBefore = try Data(contentsOf: processURL)
        let rateChild = Process()
        rateChild.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        rateChild.arguments = ["--fictional-set-rate", processPreferenceFile.path]
        try rateChild.run()
        rateChild.waitUntilExit()
        expect(rateChild.terminationStatus == 0, "a separate process updates the isolated preference file")
        expect(processStore.commitCSVImport(processPreview) != nil && (try? Data(contentsOf: processURL)) == processBefore &&
               processStore.entries == crossDocument.entries && processStore.balanceMinor(for: crossUSD.id) == 1000,
               "stale cross-process quote is rejected without writing or publishing entries")
        let processReopened = LedgerStore(fileURL: processURL, preferences: try LedgerFilePreferences(fileURL: processPreferenceFile))
        let processRetried = await preview(processReopened, processData)
        expect(processRetried.canCommit && processRetried.stagedEntries.first?.foreignTransfer?.destinationAmountMinor == 90 &&
               processReopened.commitCSVImport(processRetried) == nil,
               "reopened process re-previews and commits using the new rate")
        let (lockStore, lockURL) = try fixture("cross-process-lock", crossDocument)
        let lockPreview = await preview(lockStore, processData)
        let lockBefore = try Data(contentsOf: lockURL)
        let lockReady = root.appendingPathComponent("process-lock-ready")
        let lockRelease = root.appendingPathComponent("process-lock-release")
        let lockChild = Process()
        lockChild.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        lockChild.arguments = ["--fictional-hold-lock", root.path, lockReady.path, lockRelease.path]
        try lockChild.run()
        let lockDeadline = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: lockReady.path) && lockChild.isRunning && Date() < lockDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        expect(FileManager.default.fileExists(atPath: lockReady.path), "independent process acquires the ledger directory lock")
        expect(lockStore.commitCSVImport(lockPreview) != nil && (try? Data(contentsOf: lockURL)) == lockBefore &&
               lockStore.entries == crossDocument.entries, "busy cross-process lock rejects import without publishing")
        try Data("release".utf8).write(to: lockRelease)
        lockChild.waitUntilExit()
        expect(lockChild.terminationStatus == 0, "independent process releases the lock cleanly")
        expect(lockStore.commitCSVImport(lockPreview) == nil && lockStore.balanceMinor(for: crossUSD.id) == 1100,
               "same preview commits once the unchanged directory lock is released")
        let detachedURL = root.appendingPathComponent("unscoped-rate.json")
        try LedgerPersistence(fileURL: detachedURL).save(crossDocument)
        let isolatedSuite = "local.apollo.csv-import-test." + UUID().uuidString
        let detachedPreferences = UserDefaults(suiteName: isolatedSuite)!
        defer { detachedPreferences.removePersistentDomain(forName: isolatedSuite) }
        detachedPreferences.set(crossBook.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        detachedPreferences.set(externalRateData, forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let detachedStore = LedgerStore(fileURL: detachedURL, preferences: detachedPreferences)
        let detachedPreview = await preview(detachedStore, csv([row(type: "转账", amount: "7.20", category: "转账", account: "现金", secondaryAccount: crossUSD.name, note: "独立偏好验证", currency: "CNY")]))
        let detachedBefore = try Data(contentsOf: detachedURL)
        expect(!detachedPreview.canCommit && detachedPreview.errors.contains(where: { $0.contains("汇率设置") }) &&
               detachedStore.commitCSVImport(detachedPreview) != nil && (try? Data(contentsOf: detachedURL)) == detachedBefore,
               "foreign import preview explains when quote preferences cannot share the ledger lock")
        var pairDoc = fixtureDocument().document
        let pairBookID = pairDoc.books[0].id
        var hkd = LedgerAccount(name: "虚构港币钱包", openingBalanceMinor: 10000, bookID: pairBookID, kind: .cash, currencyCode: "HKD", sortOrder: 3)
        var gbp = LedgerAccount(name: "虚构英镑钱包", openingBalanceMinor: 1000, bookID: pairBookID, kind: .cash, currencyCode: "GBP", sortOrder: 4)
        hkd.assetValuationRate = "0.90"; gbp.assetValuationRate = "9.00"
        pairDoc.accounts.append(contentsOf: [hkd, gbp])
        let (pairStore, _) = try fixture("cross-foreign-pair", pairDoc)
        let pairPreview = await preview(pairStore, csv([
            row(type: "转账", amount: "10.00", category: "转账", account: hkd.name, secondaryAccount: gbp.name, note: "港币转英镑", currency: "HKD"),
            row(type: "转账", amount: "2.00", category: "转账", account: gbp.name, secondaryAccount: hkd.name, note: "英镑转港币", currency: "GBP")
        ]))
        expect(pairPreview.canCommit && pairStore.commitCSVImport(pairPreview) == nil && pairStore.balanceMinor(for: hkd.id) == 11000 && pairStore.balanceMinor(for: gbp.id) == 900,
               "observed HKD and GBP cash pair transfers preserve both native balances")
        var creditDoc = fixtureDocument().document
        let creditBook = creditDoc.books[0].id
        var creditSource = LedgerAccount(name: "虚构港币还款钱包", openingBalanceMinor: 1000, bookID: creditBook, kind: .cash, currencyCode: "HKD", sortOrder: 3)
        creditSource.assetValuationRate = "0.80"
        var creditCard = LedgerAccount(name: "虚构人民币信用卡", openingBalanceMinor: -10000, bookID: creditBook, kind: .credit, sortOrder: 4)
        creditCard.typeIdentifier = "信用卡"; creditCard.creditLimitMinor = 100000
        creditDoc.accounts.append(contentsOf: [creditSource, creditCard])
        let (creditImportStore, creditImportURL) = try fixture("cny-priced-credit-import", creditDoc)
        let creditImportBefore = try Data(contentsOf: creditImportURL)
        let creditImportData = csv([row(type: "转账", amount: "8.00", category: "转账", account: creditSource.name, secondaryAccount: creditCard.name, note: "虚构人民币计价还款", currency: "CNY")])
        let creditImportPreview = await preview(creditImportStore, creditImportData)
        expect(creditImportPreview.canCommit && (try? Data(contentsOf: creditImportURL)) == creditImportBefore,
               "CNY-priced HKD-to-credit repayment previews without writing")
        expect(creditImportPreview.rows.first?.sourceCurrencyCode == "HKD" && creditImportPreview.rows.first?.sourceAmountMinor == 1000 &&
               creditImportPreview.rows.first?.sourceRate == "1.25000000", "preview exposes native source debit and quote")
        expect(creditImportStore.commitCSVImport(creditImportPreview) == nil && creditImportStore.balanceMinor(for: creditSource.id) == 0 &&
               creditImportStore.balanceMinor(for: creditCard.id) == -9200,
               "CNY-priced repayment posts HKD source and CNY credit amounts")
        let creditImported = creditImportStore.entries.first { $0.note == "虚构人民币计价还款" }
        expect(creditImported?.amountMinor == 800 && creditImported?.foreignTransfer?.sourceAmountMinor == 1000 &&
               creditImported?.foreignTransfer?.sourceRate == "1.25000000" && creditImported?.foreignTransfer?.destinationAmountMinor == 800,
               "repayment records both independently denominated legs")
        let creditBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("cny-priced-credit-import.before-wave2-rules-") }
        let creditSaved = try LedgerPersistence(fileURL: creditImportURL).loadOrSeed(allowSeeding: false)
        expect(creditSaved.schemaVersion >= 12 && creditBackup.flatMap { try? Data(contentsOf: $0) } == creditImportBefore,
               "source snapshot schema promotion preserves the exact old ledger")
        let creditReopenedPrefs = try LedgerFilePreferences(fileURL: creditImportURL.deletingPathExtension().appendingPathExtension("preferences.json"))
        let creditReopened = LedgerStore(fileURL: creditImportURL, preferences: creditReopenedPrefs)
        expect(creditReopened.balanceMinor(for: creditSource.id) == 0 && creditReopened.balanceMinor(for: creditCard.id) == -9200 &&
               creditReopened.entries.contains { $0.id == creditImported?.id && $0.foreignTransfer?.sourceAmountMinor == 1000 },
               "repayment balances and source snapshot survive reload")
        let creditReplay = await preview(creditReopened, creditImportData)
        expect(!creditReplay.canCommit && creditReplay.duplicateRowCount == 1, "CNY-priced repayment cannot be imported twice")
        var changedCreditRate = LedgerLocalPreferenceSnapshot.RecordValues()
        changedCreditRate.customCurrencyRates = ["HKD": "0.90"]
        _ = creditReopenedPrefs.set(try JSONEncoder().encode(changedCreditRate), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let creditNoteEdit = creditReopened.makeDraft(kind: .transfer, editing: creditImported!.id)
        creditNoteEdit.note = "虚构还款修改备注"
        expect(creditReopened.save(creditNoteEdit) == nil && creditReopened.entries.first { $0.id == creditImported?.id }?.foreignTransfer?.sourceRate == "1.25000000" &&
               creditReopened.balanceMinor(for: creditSource.id) == 0 && creditReopened.balanceMinor(for: creditCard.id) == -9200,
               "editing an imported repayment preserves its historical source quote after a rate change")
        creditReopened.pendingDeleteID = creditImported!.id
        creditReopened.deletePendingEntry()
        expect(!creditReopened.entries.contains { $0.id == creditImported?.id } && creditReopened.balanceMinor(for: creditSource.id) == 1000 &&
               creditReopened.balanceMinor(for: creditCard.id) == -10000,
               "deleting the imported repayment reverses both native account balances")
        let creditAfterDelete = LedgerStore(fileURL: creditImportURL, preferences: try LedgerFilePreferences(fileURL: creditImportURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(!creditAfterDelete.entries.contains { $0.id == creditImported?.id } && creditAfterDelete.balanceMinor(for: creditSource.id) == 1000 &&
               creditAfterDelete.balanceMinor(for: creditCard.id) == -10000, "repayment deletion and reversed balances survive reload")
        let (hkdCreditStore, hkdCreditURL) = try fixture("hkd-priced-credit-import", creditDoc)
        let hkdCreditData = csv([row(type: "转账", amount: "2.00", category: "转账", account: creditSource.name, secondaryAccount: creditCard.name,
                                     note: "虚构港币计价还款", currency: "HKD", tags: "#虚构还款标签")])
        let hkdCreditPreview = await preview(hkdCreditStore, hkdCreditData)
        expect(hkdCreditPreview.canCommit && hkdCreditStore.commitCSVImport(hkdCreditPreview) == nil &&
               hkdCreditStore.balanceMinor(for: creditSource.id) == 800 && hkdCreditStore.balanceMinor(for: creditCard.id) == -9840,
               "HKD-priced repayment imports with original source and converted credit balances")
        let hkdCreditEntry = hkdCreditStore.entries.first { $0.note == "虚构港币计价还款" }
        expect(hkdCreditEntry?.originalAmountMinor == 200 && hkdCreditEntry?.amountMinor == 160 && hkdCreditEntry?.tagIDs.count == 1,
               "HKD-priced repayment retains original amount, converted amount and tag")
        let hkdCreditReopened = LedgerStore(fileURL: hkdCreditURL, preferences: try LedgerFilePreferences(fileURL: hkdCreditURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(hkdCreditReopened.balanceMinor(for: creditSource.id) == 800 && hkdCreditReopened.balanceMinor(for: creditCard.id) == -9840 &&
               hkdCreditReopened.entries.contains { $0.id == hkdCreditEntry?.id && $0.tagIDs == hkdCreditEntry?.tagIDs },
               "HKD-priced repayment, tag and balances survive reload")
        let creditStaleURL = root.appendingPathComponent("credit-source-rate-change.json")
        try LedgerPersistence(fileURL: creditStaleURL).save(creditDoc)
        let creditStalePrefs = try LedgerFilePreferences(fileURL: creditStaleURL.deletingPathExtension().appendingPathExtension("preferences.json"))
        _ = creditStalePrefs.set(creditBook.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        var creditRateSettings = LedgerLocalPreferenceSnapshot.RecordValues()
        creditRateSettings.customCurrencyRates = ["HKD": "0.80"]
        _ = creditStalePrefs.set(try JSONEncoder().encode(creditRateSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let creditStaleStore = LedgerStore(fileURL: creditStaleURL, preferences: creditStalePrefs)
        let creditStalePreview = await preview(creditStaleStore, creditImportData)
        let creditStaleBefore = try Data(contentsOf: creditStaleURL)
        creditRateSettings.customCurrencyRates = ["HKD": "0.90"]
        _ = creditStalePrefs.set(try JSONEncoder().encode(creditRateSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        expect(creditStalePreview.canCommit && creditStaleStore.commitCSVImport(creditStalePreview) != nil &&
               (try? Data(contentsOf: creditStaleURL)) == creditStaleBefore && creditStaleStore.balanceMinor(for: creditSource.id) == 1000,
               "changing the source valuation invalidates a CNY-priced repayment preview without writing")
        let (crossFailureStore, crossFailureURL) = try fixture("cross-failure-recovery", crossDocument)
        let crossFailurePreview = await preview(crossFailureStore, crossData)
        let crossFailureBefore = try Data(contentsOf: crossFailureURL)
        let preservedCrossURL = root.appendingPathComponent("cross-failure-preserved.json")
        try FileManager.default.moveItem(at: crossFailureURL, to: preservedCrossURL)
        try FileManager.default.createDirectory(at: crossFailureURL, withIntermediateDirectories: false)
        expect(crossFailureStore.commitCSVImport(crossFailurePreview) != nil &&
               crossFailureStore.entries == crossDocument.entries && crossFailureStore.balanceMinor(for: crossUSD.id) == 1000 &&
               crossFailureStore.balanceMinor(for: crossCNY) == 99800 && (try? Data(contentsOf: preservedCrossURL)) == crossFailureBefore,
               "cross-currency write failure preserves the old file and publishes no balance changes")
        try FileManager.default.removeItem(at: crossFailureURL)
        try FileManager.default.moveItem(at: preservedCrossURL, to: crossFailureURL)
        expect(crossFailureStore.commitCSVImport(crossFailurePreview) == nil && crossFailureStore.balanceMinor(for: crossUSD.id) == 900 &&
               crossFailureStore.balanceMinor(for: crossCNY) == 100520,
               "restoring the unchanged file permits the same cross-currency preview to commit once")
        let recoveredCrossStore = LedgerStore(fileURL: crossFailureURL, preferences: try LedgerFilePreferences(fileURL: crossFailureURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(recoveredCrossStore.balanceMinor(for: crossUSD.id) == 900 && recoveredCrossStore.balanceMinor(for: crossCNY) == 100520,
               "cross-currency recovery balances survive reopening")
        let (crossLoser, crossConflictURL) = try fixture("cross-concurrent", crossDocument)
        let crossConflictPreview = await preview(crossLoser, crossData)
        let crossWinner = LedgerStore(fileURL: crossConflictURL, preferences: try LedgerFilePreferences(fileURL: crossConflictURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        let winnerDraft = crossWinner.makeDraft(kind: .expense)
        winnerDraft.accountID = crossCNY; winnerDraft.category = "服饰"; winnerDraft.amountText = "1"; winnerDraft.note = "虚构并发修改"
        expect(crossWinner.save(winnerDraft) == nil, "independent session updates the ledger after cross-currency preview")
        let crossWinnerBytes = try Data(contentsOf: crossConflictURL)
        expect(crossLoser.commitCSVImport(crossConflictPreview) != nil && (try? Data(contentsOf: crossConflictURL)) == crossWinnerBytes &&
               crossLoser.entries == crossDocument.entries && crossLoser.balanceMinor(for: crossUSD.id) == 1000,
               "stale cross-currency preview cannot overwrite another session or publish tentative entries")

        let unsupported = await preview(store, csv([row(type: "转账", secondaryCategory: "三餐", account: "现金", secondaryAccount: "银行卡", currency: "USD", tags: "#标签")]))
        expect(!unsupported.canCommit && unsupported.rows[0].errors.contains(where: { $0.contains("外币") }), "foreign currency is explicitly reported")
        let blankAccount = await preview(store, csv([row(account: "")]))
        expect(!blankAccount.canCommit && blankAccount.errors.contains(where: { $0.contains("账户1不能为空") }), "blank account does not guess an external-account meaning")
        let unknownCategory = await preview(store, csv([row(category: "不存在的分类")]))
        expect(unknownCategory.canCommit && unknownCategory.stagedCategories.contains(where: { $0.name == "不存在的分类" }), "unknown category is staged for creation")

        var hierarchyFixture = fixtureDocument().document
        let hierarchyBookID = hierarchyFixture.books[0].id
        let parent = hierarchyFixture.categories.first { $0.bookID == hierarchyBookID && $0.name == "服饰" && $0.kind == .expense }!
        hierarchyFixture.categories.append(LedgerCategory(bookID: hierarchyBookID, name: "虚构子类", kind: .expense, parentID: parent.id))
        let (hierarchyStore, _) = try fixture("hierarchy", hierarchyFixture)
        let childAsRoot = await preview(hierarchyStore, csv([row(category: "虚构子类")]))
        expect(!childAsRoot.canCommit && childAsRoot.stagedEntries.isEmpty && childAsRoot.errors.contains(where: { $0.contains("一级分类") }),
               "a child category cannot be silently imported as a root category")

        let taxonomyFixture = fixtureDocument().document
        let (taxonomyStore, taxonomyURL) = try fixture("taxonomy", taxonomyFixture)
        let taxonomyBefore = try Data(contentsOf: taxonomyURL)
        let taxonomyCSV = csv([row(category: "虚构一级", secondaryCategory: "虚构二级", note: "分类标签导入", tags: "#虚构甲#虚构乙")])
        let taxonomyPreview = await preview(taxonomyStore, taxonomyCSV)
        expect(taxonomyPreview.canCommit && (try? Data(contentsOf: taxonomyURL)) == taxonomyBefore,
               "preview stages unknown parent, child and tags without writing")
        expect(taxonomyStore.commitCSVImport(taxonomyPreview) == nil, "taxonomy import commits")
        let imported = taxonomyStore.entries.first { $0.note == "分类标签导入" }
        let child = taxonomyStore.categories.first { $0.id == imported?.categoryID }
        let parentCategory = taxonomyStore.categories.first { $0.id == child?.parentID }
        expect(child?.name == "虚构二级" && parentCategory?.name == "虚构一级" &&
               Set(taxonomyStore.tags.filter { imported?.tagIDs.contains($0.id) == true }.map(\.name)) == Set(["虚构甲", "虚构乙"]),
               "committed entry retains child-parent relationship and both tags")
        let reloadedTaxonomy = LedgerStore(fileURL: taxonomyURL, preferences: try LedgerFilePreferences(fileURL: taxonomyURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        expect(reloadedTaxonomy.entries.contains { $0.id == imported?.id && $0.categoryID == child?.id && $0.tagIDs == imported?.tagIDs },
               "taxonomy references survive reload")
        let taxonomyRepeated = await preview(reloadedTaxonomy, taxonomyCSV)
        expect(!taxonomyRepeated.canCommit && taxonomyRepeated.duplicateRowCount == 1 && taxonomyRepeated.stagedCategories.isEmpty && taxonomyRepeated.stagedTags.isEmpty,
               "reimport reuses persisted taxonomy and detects the existing bill")
        let (taxonomyFailureStore, taxonomyFailureURL) = try fixture("taxonomy-failure", taxonomyFixture)
        let taxonomyFailureBefore = try Data(contentsOf: taxonomyFailureURL)
        let taxonomyFailure = await preview(taxonomyFailureStore, csv([row(category: "虚构待创建", secondaryCategory: "虚构子项", tags: "#虚构待创建标签"), row(type: "未知类型")]))
        expect(!taxonomyFailure.canCommit && taxonomyFailureStore.commitCSVImport(taxonomyFailure) != nil && (try? Data(contentsOf: taxonomyFailureURL)) == taxonomyFailureBefore,
               "invalid batch writes neither newly staged categories nor tags")

        let precision = await preview(store, csv([row(amount: "1.001")]))
        expect(!precision.canCommit && precision.errors.contains(where: { $0.contains("两位小数") }), "amounts with more than two decimals are rejected")
        let numericOverflow = await preview(store, csv([row(amount: "999999999999999999999999999999")]))
        expect(!numericOverflow.canCommit && numericOverflow.rows[0].errors.contains(where: { $0.contains("可用范围") }), "numeric overflow is reported per row")
        let invalidType = await preview(store, csv([row(type: "未知类型")]))
        expect(!invalidType.canCommit && invalidType.rows.first?.errors.contains(where: { $0.contains("支出") && $0.contains("收入") && $0.contains("转账") && $0.contains("退款") && !$0.contains("单独处理") }) == true,
               "invalid type guidance lists supported transfer alongside income and expense")

        let zeroAmount = await preview(store, csv([row(amount: "0")]))
        expect(!zeroAmount.canCommit && zeroAmount.rows[0].errors.contains(where: { $0.contains("大于 0") }), "zero-value import rows are rejected")

        let duplicateFile = await preview(store, csv([row(note: "同一行"), row(note: "同一行")]))
        expect(!duplicateFile.canCommit && duplicateFile.duplicateRowCount == 1 &&
               duplicateFile.rows.map { $0.duplicateCandidate?.firstOtherFileRow } == [nil, 2] &&
               duplicateFile.stagedEntries.count == 2 && duplicateFile.canSubmitReview, "full candidates retained, first valid representative kept")
        let existingDate = DateFormatter()
        existingDate.locale = Locale(identifier: "en_US_POSIX"); existingDate.calendar = Calendar(identifier: .gregorian)
        existingDate.timeZone = TimeZone.current; existingDate.dateFormat = "yyyy年MM月dd日 HH:mm:ss"
        let existingDuplicate = await preview(store, csv([row(date: existingDate.string(from: base.originalEntries[0].date), amount: "1", account: "现金", note: "旧虚构支出")]))
        expect(!existingDuplicate.canCommit && existingDuplicate.duplicateRowCount == 1 &&
               existingDuplicate.rows.first?.duplicateCandidate?.existingBillCount == 1 &&
               existingDuplicate.stagedEntries.count == 1 && existingDuplicate.canSubmitReview, "exact matches with existing entries are blocked conservatively")

        let invalidBatchBase = fixtureDocument()
        let (invalidBatchStore, invalidBatchURL) = try fixture("invalid-multirow", invalidBatchBase.document)
        let invalidBatchBefore = try Data(contentsOf: invalidBatchURL)
        let invalidBatch = await preview(invalidBatchStore, csv([row(note: "有效行"), row(type: "未知类型", note: "无效行")]))
        expect(invalidBatch.rows.count == 2 && invalidBatch.errors.count >= 1 && !invalidBatch.canCommit, "preview reports errors with their source row while retaining all rows")
        expect(invalidBatchStore.commitCSVImport(invalidBatch) != nil && (try? Data(contentsOf: invalidBatchURL)) == invalidBatchBefore && invalidBatchStore.entries == invalidBatchBase.originalEntries && invalidBatchStore.accounts.count == 2, "one bad row prevents every transaction and planned-account write")

        // Exercise the saved fictional reverse-engineering fixtures without touching a real ledger.
        let refundFixtureDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let linkedBase = fixtureDocument()
        let (linkedStore, linkedURL) = try fixture("linked-refund-import", linkedBase.document)
        let linkedData = try Data(contentsOf: refundFixtureDirectory.appendingPathComponent("02_关联多次超额.csv"))
        let linkedPreview = await preview(linkedStore, linkedData, "02_关联多次超额.csv")
        let linkedExpense = linkedPreview.stagedEntries.first { $0.note == "虚构支出" }
        let linkedRefunds = linkedPreview.stagedEntries.filter { $0.kind == .refund }
        expect(linkedPreview.canCommit && linkedExpense?.kind == .expense && linkedRefunds.count == 2 && linkedRefunds.allSatisfy { $0.sourceExpenseID == linkedExpense?.id }, "file ID connects two refunds to the staged expense")
        expect(linkedPreview.newRefundCount == 2 && linkedPreview.rows.filter { $0.kind == .refund }.allSatisfy { $0.sourceRowNumber == 2 }, "refund previews identify their original expense row")
        let linkedCommitError = linkedStore.commitCSVImport(linkedPreview)
        if let linkedCommitError { fputs("linked commit error: \(linkedCommitError)\n", stderr) }
        expect(linkedCommitError == nil, "linked refund batch commits")
        let linkedReload = LedgerStore(fileURL: linkedURL)
        let persistedExpense = linkedReload.entries.first { $0.note == "虚构支出" }
        let persistedRefunds = linkedReload.entries.filter { $0.kind == .refund && $0.sourceExpenseID == persistedExpense?.id }
        expect(persistedRefunds.count == 2 && persistedExpense?.accountID.map { linkedReload.balanceMinor(for: $0) } == 100, "linked refund batch, account balance and links survive reload")
        expect(persistedExpense.map { LedgerRefundIncome.portions(for: $0, in: linkedReload.entries).map(\.amount) } == [100], "over-refund income portion is 1 yuan")
        let linkedReplay = await preview(linkedReload, linkedData, "02_关联多次超额.csv")
        expect(!linkedReplay.canCommit, "linked refund batch cannot be replayed")
        let linkedHistory = linkedReload.importHistory.first!
        expect(linkedReload.deleteImportHistory(linkedHistory, deleteBills: true) == nil, "history and its linked refund group delete together")
        let afterLinkedDelete = try LedgerPersistence(fileURL: linkedURL).loadOrSeed(allowSeeding: false)
        expect(afterLinkedDelete.importHistory?.isEmpty == true && afterLinkedDelete.entries.count == linkedBase.originalEntries.count, "history deletion atomically removes the imported group and preserves prior bills")
        let historyOnlyBase = fixtureDocument()
        let (historyOnlyStore, historyOnlyURL) = try fixture("history-only-delete", historyOnlyBase.document)
        let historyOnlyPreview = await preview(historyOnlyStore, sampleData, "fictional-import-FQ.csv")
        expect(historyOnlyStore.commitCSVImport(historyOnlyPreview) == nil, "history-only setup import commits")
        let historyOnly = historyOnlyStore.importHistory.first!
        let historyGuardPersistence = LedgerPersistence(fileURL: historyOnlyURL)
        var historyTamper = try historyGuardPersistence.loadOrSeed(allowSeeding: false)
        let historyGuardBefore = try Data(contentsOf: historyOnlyURL)
        historyTamper.importHistory = []
        var rejectedHistoryTamper = false
        do { try historyGuardPersistence.save(historyTamper) } catch { rejectedHistoryTamper = true }
        expect(rejectedHistoryTamper && (try? Data(contentsOf: historyOnlyURL)) == historyGuardBefore,
               "ordinary ledger writes cannot silently erase file import history")
        historyTamper = try historyGuardPersistence.loadOrSeed(allowSeeding: false)
        historyTamper.importHistory = [LedgerImportHistory(id: historyOnly.id, bookID: historyOnly.bookID,
            fileName: "changed.csv", sourceType: historyOnly.sourceType, createdAt: historyOnly.createdAt, entryIDs: historyOnly.entryIDs)]
        var rejectedHistoryRewrite = false
        do { try historyGuardPersistence.save(historyTamper) } catch { rejectedHistoryRewrite = true }
        expect(rejectedHistoryRewrite && (try? Data(contentsOf: historyOnlyURL)) == historyGuardBefore,
               "ordinary ledger writes cannot silently rewrite a history item")
        historyTamper = try historyGuardPersistence.loadOrSeed(allowSeeding: false)
        let forgedHistoryID = UUID()
        historyTamper.importHistory!.append(LedgerImportHistory(id: forgedHistoryID, bookID: historyOnly.bookID,
            fileName: "forged.csv", sourceType: "csv", createdAt: historyOnly.createdAt, entryIDs: historyOnly.entryIDs))
        var rejectedForgedHistory = false
        do { try historyGuardPersistence.save(historyTamper, historyAction: .append(forgedHistoryID)) } catch { rejectedForgedHistory = true }
        expect(rejectedForgedHistory && (try? Data(contentsOf: historyOnlyURL)) == historyGuardBefore,
               "append action cannot claim existing bills as a new import")
        let historyOnlyBytes = try Data(contentsOf: historyOnlyURL)
        let parkedHistoryURL = root.appendingPathComponent("history-only-parked.json")
        try FileManager.default.moveItem(at: historyOnlyURL, to: parkedHistoryURL)
        try FileManager.default.createDirectory(at: historyOnlyURL, withIntermediateDirectories: false)
        expect(historyOnlyStore.deleteImportHistory(historyOnly, deleteBills: true) != nil &&
               historyOnlyStore.importHistory == [historyOnly] &&
               historyOnlyStore.entries.count == historyOnlyBase.originalEntries.count + 1 &&
               (try? Data(contentsOf: parkedHistoryURL)) == historyOnlyBytes,
               "write failure preserves in-memory history and bills and parked ledger bytes")
        try FileManager.default.removeItem(at: historyOnlyURL)
        try FileManager.default.moveItem(at: parkedHistoryURL, to: historyOnlyURL)
        expect(historyOnlyStore.deleteImportHistory(historyOnly, deleteBills: false) == nil, "history-only deletion succeeds")
        let afterHistoryOnly = try LedgerPersistence(fileURL: historyOnlyURL).loadOrSeed(allowSeeding: false)
        expect(afterHistoryOnly.importHistory?.isEmpty == true && afterHistoryOnly.entries.count == historyOnlyBase.originalEntries.count + 1, "history-only deletion retains imported bills after reload")
        expect(historyOnlyStore.deleteImportHistory(historyOnly, deleteBills: true) != nil, "stale history cannot delete bills")
        let overlapBase = fixtureDocument()
        let (overlapStore, overlapURL) = try fixture("overlapping-history", overlapBase.document)
        let overlapPreview = await preview(overlapStore, sampleData, "fictional-import-FQ.csv")
        expect(overlapStore.commitCSVImport(overlapPreview) == nil, "overlap fixture import commits")
        let overlapPersistence = LedgerPersistence(fileURL: overlapURL)
        var overlapDocument = try overlapPersistence.loadOrSeed(allowSeeding: false)
        let originalHistory = overlapDocument.importHistory!.first!
        overlapDocument.importHistory!.append(LedgerImportHistory(id: UUID(), bookID: originalHistory.bookID,
            fileName: "second.csv", sourceType: "csv", createdAt: originalHistory.createdAt, entryIDs: originalHistory.entryIDs))
        let overlapEncoder = JSONEncoder()
        overlapEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        overlapEncoder.dateEncodingStrategy = .iso8601
        try overlapEncoder.encode(overlapDocument).write(to: overlapURL, options: .atomic)
        let overlapReload = LedgerStore(fileURL: overlapURL)
        let overlapBefore = try Data(contentsOf: overlapURL)
        expect(overlapReload.deleteImportHistory(originalHistory, deleteBills: true) != nil && (try? Data(contentsOf: overlapURL)) == overlapBefore, "overlapping history blocks linked deletion without modifying data")
        expect((try? LedgerPersistence(fileURL: overlapURL).loadOrSeed(allowSeeding: false)) == nil, "overlap rejected on load")
        overlapDocument.importHistory = [originalHistory]
        try overlapEncoder.encode(overlapDocument).write(to: overlapURL, options: .atomic)
        let externalPersistence = LedgerPersistence(fileURL: overlapURL)
        var externalDocument = try externalPersistence.loadOrSeed(allowSeeding: false)
        externalDocument.importHistory!.removeAll { $0.id != originalHistory.id }
        let importedSource = externalDocument.entries.first { $0.id == originalHistory.entryIDs[0] }!
        externalDocument.entries.append(LedgerEntry(date: importedSource.date, kind: .refund, amountMinor: 1,
            accountID: importedSource.accountID, sourceExpenseID: importedSource.id, category: importedSource.category,
            note: "批次外退款", bookID: importedSource.bookID, categoryID: importedSource.categoryID))
        try externalPersistence.save(externalDocument)
        let externalReload = LedgerStore(fileURL: overlapURL)
        let linkedExternalBefore = try Data(contentsOf: overlapURL)
        expect(externalReload.deleteImportHistory(originalHistory, deleteBills: true) != nil && (try? Data(contentsOf: overlapURL)) == linkedExternalBefore, "external linked refund blocks deletion without partial writes")
        externalDocument.entries.removeAll { $0.note == "批次外退款" }
        var groupedClaim = LedgerEntry(date: importedSource.date, kind: .income, amountMinor: 1,
            accountID: importedSource.accountID, category: "报销", note: "批次外报销",
            bookID: importedSource.bookID)
        groupedClaim.reimbursementAllocations = [importedSource.id.uuidString: 1]
        groupedClaim.reimbursementBatchID = UUID()
        externalDocument.entries.append(groupedClaim)
        try externalPersistence.save(externalDocument)
        let claimReload = LedgerStore(fileURL: overlapURL)
        let claimBytes = try Data(contentsOf: overlapURL)
        expect(claimReload.deleteImportHistory(originalHistory, deleteBills: true) != nil &&
               (try? Data(contentsOf: overlapURL)) == claimBytes && claimReload.entries.contains { $0.id == groupedClaim.id },
               "external grouped reimbursement blocks history deletion without modifying ledger")
        let conflictHistoryBase = fixtureDocument()
        let (conflictHistoryStore, conflictHistoryURL) = try fixture("history-write-conflict", conflictHistoryBase.document)
        let conflictHistoryPreview = await preview(conflictHistoryStore, sampleData, "fictional-import-FQ.csv")
        expect(conflictHistoryStore.commitCSVImport(conflictHistoryPreview) == nil, "history concurrency fixture imports")
        let staleHistory = conflictHistoryStore.importHistory.first!
        let competingHistoryStore = LedgerStore(fileURL: conflictHistoryURL)
        let importedConflictID = staleHistory.entryIDs[0]
        expect(competingHistoryStore.batchUpdateNotes(entryIDs: [importedConflictID], note: "其他窗口虚构修改") == nil, "second store changes imported bill")
        let conflictHistoryBefore = try Data(contentsOf: conflictHistoryURL)
        expect(conflictHistoryStore.deleteImportHistory(staleHistory, deleteBills: true) != nil &&
               conflictHistoryStore.deleteImportHistory(staleHistory, deleteBills: false) != nil &&
               (try? Data(contentsOf: conflictHistoryURL)) == conflictHistoryBefore,
               "stale history deletions preserve the newer ledger and both forms fail closed")
        let freshConflict = try LedgerPersistence(fileURL: conflictHistoryURL).loadOrSeed(allowSeeding: false)
        expect(freshConflict.importHistory?.contains(staleHistory) == true &&
               freshConflict.entries.first(where: { $0.id == importedConflictID })?.note == "其他窗口虚构修改",
               "newer bill edit and history both survive stale deletion attempts")
        var crossHistoryBase = fixtureDocument()
        let otherHistoryBook = LedgerBook(name: "虚构另一本", sortOrder: 1)
        crossHistoryBase.document.books.append(otherHistoryBook)
        let (crossHistoryStore, crossHistoryURL) = try fixture("cross-book-history", crossHistoryBase.document)
        let crossHistoryPreview = await preview(crossHistoryStore, sampleData, "fictional-import-FQ.csv")
        expect(crossHistoryStore.commitCSVImport(crossHistoryPreview) == nil, "cross-book history fixture imports")
        let originHistory = crossHistoryStore.importHistory.first!
        crossHistoryStore.selectBook(otherHistoryBook.id)
        let beforeWrongBook = try Data(contentsOf: crossHistoryURL)
        expect(crossHistoryStore.importHistory.isEmpty && crossHistoryStore.deleteImportHistory(originHistory, deleteBills: true) != nil &&
               (try? Data(contentsOf: crossHistoryURL)) == beforeWrongBook, "other book cannot see or delete original book history")
        crossHistoryStore.selectBook(crossHistoryBase.bookID)
        expect(crossHistoryStore.batchMoveRecords(entryIDs: Set(originHistory.entryIDs), to: otherHistoryBook.id) == nil, "imported bill moves to a different fictional book")
        crossHistoryStore.selectBook(crossHistoryBase.bookID)
        let beforeMovedDelete = try Data(contentsOf: crossHistoryURL)
        expect(crossHistoryStore.deleteImportHistory(originHistory, deleteBills: true) != nil &&
               (try? Data(contentsOf: crossHistoryURL)) == beforeMovedDelete, "history cannot delete a moved bill")
        expect(crossHistoryStore.deleteImportHistory(originHistory, deleteBills: false) == nil, "history-only deletion remains available after move")
        let movedHistoryDocument = try LedgerPersistence(fileURL: crossHistoryURL).loadOrSeed(allowSeeding: false)
        expect(movedHistoryDocument.entries.contains { $0.id == originHistory.entryIDs[0] && $0.bookID == otherHistoryBook.id }, "moved bill survives history-only deletion and reload")
        let orderedBase = fixtureDocument()
        let (orderedStore, orderedURL) = try fixture("refund-before-expense", orderedBase.document)
        let reordered = csv([
            row(date: "2026年11月17日 12:00:00", type: "refund", amount: "1", account: "现金", note: "前置退款", tags: "#忽略退款标签") + ["123.0"],
            row(date: "2026年11月15日 12:00:00", type: "支出", amount: "3", account: "现金", note: "后置原账", tags: "#原账标签") + ["123"]
        ], customHeader: header + ["BILLID"])
        let reorderedPreview = await preview(orderedStore, reordered)
        let orderedRefund = reorderedPreview.stagedEntries.first { $0.kind == .refund }
        let orderedExpense = reorderedPreview.stagedEntries.first { $0.note == "后置原账" }
        expect(reorderedPreview.canCommit && orderedRefund?.sourceExpenseID == orderedExpense?.id && reorderedPreview.rows.first?.sourceRowNumber == 3, "refund before expense resolves normalized ID")
        expect(reorderedPreview.rows.first?.tagNames == ["原账标签"] && orderedRefund?.tagIDs == orderedExpense?.tagIDs, "linked refund preview and entry inherit source tags")
        expect(orderedStore.commitCSVImport(reorderedPreview) == nil, "refund before expense commits")
        let orderedReload = LedgerStore(fileURL: orderedURL)
        expect(orderedReload.entries.first { $0.note == "前置退款" }?.sourceExpenseID == orderedReload.entries.first { $0.note == "后置原账" }?.id, "refund before expense link survives reload")
        let malformedLinked = await preview(orderedReload, csv([row(note: "缺失 ID 列")], customHeader: header + ["账单ID"]))
        expect(!malformedLinked.canCommit && malformedLinked.rows.first?.errors.contains(where: { $0.contains("11") }) == true, "linked header with missing row field fails safely")
        let mismatchBefore = try Data(contentsOf: orderedURL)
        let crossRejected = await preview(orderedReload, try Data(contentsOf: refundFixtureDirectory.appendingPathComponent("04_外币退款.csv")))
        expect(!crossRejected.canCommit && orderedReload.commitCSVImport(crossRejected) != nil && (try? Data(contentsOf: orderedURL)) == mismatchBefore, "unsupported cross-currency linked refund cannot partially write")
        let foreignRefundBase = fixtureDocument()
        let foreignRefundURL = root.appendingPathComponent("foreign-linked-refund.json")
        try LedgerPersistence(fileURL: foreignRefundURL).save(foreignRefundBase.document)
        let foreignRefundPrefs = try LedgerFilePreferences(fileURL: foreignRefundURL.deletingPathExtension().appendingPathExtension("preferences.json"))
        var foreignRefundSettings = LedgerLocalPreferenceSnapshot.RecordValues()
        foreignRefundSettings.customCurrencyRates = ["USD": "7.20"]
        _ = foreignRefundPrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let foreignRefundBefore = try Data(contentsOf: foreignRefundURL)
        let foreignRefundStore = LedgerStore(fileURL: foreignRefundURL, preferences: foreignRefundPrefs)
        let foreignRefundData = try Data(contentsOf: refundFixtureDirectory.appendingPathComponent("04_外币退款.csv"))
        let foreignRefundPreview = await preview(foreignRefundStore, foreignRefundData)
        let foreignRefundEntry = foreignRefundPreview.stagedEntries.first { $0.kind == .refund }
        expect(foreignRefundPreview.canCommit && foreignRefundEntry?.amountMinor == 720 && foreignRefundPreview.rows.last?.currencyCode == "USD" && foreignRefundPreview.rows.last?.baseAmountMinor == 720, "linked USD refund previews converted CNY amount")
        let foreignCommitError = foreignRefundStore.commitCSVImport(foreignRefundPreview)
        if let foreignCommitError { fputs("foreign refund commit error: \(foreignCommitError)\n", stderr) }
        expect(foreignCommitError == nil, "linked USD refund commits")
        let foreignReload = LedgerStore(fileURL: foreignRefundURL, preferences: try LedgerFilePreferences(fileURL: foreignRefundURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        let foreignExpense = foreignReload.entries.first { $0.note == "虚构支出" }
        let foreignRefund = foreignReload.entries.first { $0.note == "虚构外币退款" }
        expect(foreignRefund?.sourceExpenseID == foreignExpense?.id && foreignRefund?.amountMinor == 720 && foreignRefund?.currencyCode == "CNY" && foreignExpense?.accountID.map { foreignReload.balanceMinor(for: $0) } == -280, "converted refund and account balance survive reload")
        expect(foreignRefund?.importedRefundFX == LedgerImportedRefundFX(sourceCurrencyCode: "USD", sourceAmountMinor: 100, rateToCNY: "7.20"), "original USD amount and rate snapshot survive reload")
        if let refundID = foreignRefund?.id {
            let refundDraft = foreignReload.makeDraft(kind: .refund, editing: refundID)
            refundDraft.note = "虚构外币退款已编辑"
            expect(foreignReload.save(refundDraft) == nil && foreignReload.entries.first { $0.id == refundID }?.importedRefundFX == foreignRefund?.importedRefundFX, "editing refund note preserves FX snapshot")
            let changedAmount = foreignReload.makeDraft(kind: .refund, editing: refundID)
            changedAmount.amountText = "8.00"
            let beforeChangedAmount = try Data(contentsOf: foreignRefundURL)
            expect(foreignReload.save(changedAmount) != nil && (try? Data(contentsOf: foreignRefundURL)) == beforeChangedAmount, "changing converted refund amount cannot invalidate snapshot")
        } else { expect(false, "foreign refund exists for edit checks") }
        let foreignExportURL = root.appendingPathComponent("foreign-linked-export.json")
        expect(foreignReload.exportBackup(to: foreignExportURL) == nil, "refund FX ledger exports a full backup")
        let restoredFXDirectory = root.appendingPathComponent("foreign-linked-restored", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: foreignExportURL, to: restoredFXDirectory)
        let restoredFX = LedgerStore(fileURL: restoredFXDirectory.appendingPathComponent("ledger.json"))
        expect(restoredFX.entries.first { $0.id == foreignRefund?.id }?.importedRefundFX == foreignRefund?.importedRefundFX, "backup restore preserves original refund FX snapshot")
        if let refundID = foreignRefund?.id, let accountID = foreignExpense?.accountID {
            restoredFX.pendingDeleteID = refundID
            restoredFX.deletePendingEntry()
            expect(!restoredFX.entries.contains { $0.id == refundID } && restoredFX.balanceMinor(for: accountID) == -1000, "deleting restored foreign refund reverses the converted posting")
            let deletedFXReload = LedgerStore(fileURL: restoredFXDirectory.appendingPathComponent("ledger.json"))
            expect(!deletedFXReload.entries.contains { $0.id == refundID } && deletedFXReload.balanceMinor(for: accountID) == -1000 && deletedFXReload.entries.contains { $0.id == foreignExpense?.id }, "refund deletion and original expense survive reload")
        } else { expect(false, "refund and account exist for deletion checks") }
        let foreignBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("foreign-linked-refund.before-wave2-rules-") }
        expect(foreignBackup.flatMap { try? Data(contentsOf: $0) } == foreignRefundBefore, "schema upgrade preserves exact prior ledger bytes")
        let corruptedRefundURL = root.appendingPathComponent("corrupt-refund-snapshot.json")
        var corruptRefundDoc = try LedgerPersistence(fileURL: foreignRefundURL).loadOrSeed(allowSeeding: false)
        if let index = corruptRefundDoc.entries.firstIndex(where: { $0.id == foreignRefund?.id }) {
            corruptRefundDoc.entries[index].importedRefundFX = LedgerImportedRefundFX(sourceCurrencyCode: "USD", sourceAmountMinor: 100, rateToCNY: "8.00")
        }
        var corruptRefundRejected = false
        do { try LedgerPersistence(fileURL: corruptedRefundURL).save(corruptRefundDoc) } catch { corruptRefundRejected = true }
        expect(corruptRefundRejected && !FileManager.default.fileExists(atPath: corruptedRefundURL.path), "invalid refund FX snapshot is rejected before writing")
        do {
            let url = root.appendingPathComponent("source-cny-refund-replay.json")
            try LedgerPersistence(fileURL: url).save(foreignRefundBase.document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = prefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let first = await preview(store, foreignRefundData)
            expect(first.canCommit && store.commitCSVImport(first) == nil, "CNY source and USD refund import for backup replay")
            let backupURL = root.appendingPathComponent("source-cny-refund-replay-backup.json")
            expect(store.exportBackup(to: backupURL) == nil, "CNY source USD refund exports backup")
            let restoredDirectory = root.appendingPathComponent("source-cny-refund-replay-restored", isDirectory: true)
            try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoredDirectory)
            let restoredURL = restoredDirectory.appendingPathComponent("ledger.json")
            let restoredPrefsURL = restoredURL.deletingPathExtension().appendingPathExtension("preferences.json")
            let restoredPrefs = try LedgerFilePreferences(fileURL: restoredPrefsURL)
            var updatedRates = foreignRefundSettings
            updatedRates.customCurrencyRates = ["USD": "8.00"]
            _ = restoredPrefs.set(try JSONEncoder().encode(updatedRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let restored = LedgerStore(fileURL: restoredURL, preferences: restoredPrefs)
            let refund = restored.entries.first { $0.note == "虚构外币退款" }
            expect(refund?.importedRefundFX?.sourceAmountMinor == 100 && refund?.importedRefundFX?.rateToCNY == "7.20", "restored refund retains original amount and rate snapshot")
            let replay = await preview(restored, foreignRefundData)
            let beforeReplay = try Data(contentsOf: restoredURL)
            expect(!replay.canCommit && replay.duplicateRowCount == 2 && restored.commitCSVImport(replay) != nil && (try? Data(contentsOf: restoredURL)) == beforeReplay, "restored CNY source USD refund remains duplicate after rate change")
        }
        let staleFXURL = root.appendingPathComponent("stale-linked-refund.json")
        try LedgerPersistence(fileURL: staleFXURL).save(foreignRefundBase.document)
        let staleFXPrefsURL = staleFXURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let staleFXPrefs = try LedgerFilePreferences(fileURL: staleFXPrefsURL)
        _ = staleFXPrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let staleFXStore = LedgerStore(fileURL: staleFXURL, preferences: staleFXPrefs)
        let staleFXBefore = try Data(contentsOf: staleFXURL)
        let staleFXPreview = await preview(staleFXStore, foreignRefundData)
        let otherFXPrefs = try LedgerFilePreferences(fileURL: staleFXPrefsURL)
        var newerFXSettings = LedgerLocalPreferenceSnapshot.RecordValues()
        newerFXSettings.customCurrencyRates = ["USD": "8.00"]
        _ = otherFXPrefs.set(try JSONEncoder().encode(newerFXSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        expect(staleFXPreview.canCommit && staleFXStore.commitCSVImport(staleFXPreview) != nil && (try? Data(contentsOf: staleFXURL)) == staleFXBefore && staleFXStore.entries == foreignRefundBase.originalEntries, "changed foreign-refund rate rejects entire stale batch")

        var nativeRefundDoc = fixtureDocument().document
        let nativeRefundBook = nativeRefundDoc.books[0].id
        var nativeRefundWallet = LedgerAccount(name: "虚构退款美元钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "USD", sortOrder: 8)
        nativeRefundWallet.assetValuationRate = "7.20"
        nativeRefundDoc.accounts.append(nativeRefundWallet)
        let nativeRefundURL = root.appendingPathComponent("native-linked-refund.json")
        try LedgerPersistence(fileURL: nativeRefundURL).save(nativeRefundDoc)
        let nativeRefundPrefsURL = nativeRefundURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let nativeRefundPrefs = try LedgerFilePreferences(fileURL: nativeRefundPrefsURL)
        _ = nativeRefundPrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let nativeRefundBefore = try Data(contentsOf: nativeRefundURL)
        let nativeRefundStore = LedgerStore(fileURL: nativeRefundURL, preferences: nativeRefundPrefs)
        let nativeRefundData = csv([
            row(type: "支出", amount: "2.00", account: nativeRefundWallet.name, note: "虚构美元原支出", currency: "USD") + ["USD01"],
            row(type: "退款", amount: "1.00", account: nativeRefundWallet.name, note: "虚构美元原币退款", currency: "USD") + ["USD01"]
        ], customHeader: header + ["账单ID"])
        let nativeRefundPreview = await preview(nativeRefundStore, nativeRefundData)
        let nativeStagedRefund = nativeRefundPreview.stagedEntries.first { $0.kind == .refund }
        expect(nativeRefundPreview.canCommit && nativeStagedRefund?.originalAmountMinor == 100 && nativeStagedRefund?.amountMinor == 720, "same-currency native refund previews original and base amounts")
        let nativeRefundError = nativeRefundStore.commitCSVImport(nativeRefundPreview)
        if let nativeRefundError { fputs("native refund commit error: \(nativeRefundError)\n", stderr) }
        expect(nativeRefundError == nil && nativeRefundStore.balanceMinor(for: nativeRefundWallet.id) == 900, "same-currency refund credits the original USD amount")
        let nativeRefundReload = LedgerStore(fileURL: nativeRefundURL, preferences: try LedgerFilePreferences(fileURL: nativeRefundPrefsURL))
        let nativeSavedSource = nativeRefundReload.entries.first { $0.note == "虚构美元原支出" }
        let nativeSavedRefund = nativeRefundReload.entries.first { $0.note == "虚构美元原币退款" }
        expect(nativeRefundReload.balanceMinor(for: nativeRefundWallet.id) == 900 && nativeSavedRefund?.sourceExpenseID == nativeSavedSource?.id && nativeSavedRefund?.originalAmountMinor == 100, "native refund link and USD balance survive reload")
        expect(nativeSavedRefund?.exchangeRate == "7.20" && nativeSavedRefund?.amountMinor == 720, "native refund retains its USD-to-CNY rate and converted amount")
        let nativeRefundBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("native-linked-refund.before-wave2-rules-") }
        expect(nativeRefundBackup.flatMap { try? Data(contentsOf: $0) } == nativeRefundBefore, "native refund schema upgrade saves prior ledger bytes")
        var invalidNativeDocument = try LedgerPersistence(fileURL: nativeRefundURL).loadOrSeed(allowSeeding: false)
        if let index = invalidNativeDocument.entries.firstIndex(where: { $0.id == nativeSavedRefund?.id }) {
            invalidNativeDocument.entries[index].sourceExpenseID = UUID()
        }
        let invalidNativeURL = root.appendingPathComponent("invalid-native-refund.json")
        var invalidNativeRejected = false
        do { try LedgerPersistence(fileURL: invalidNativeURL).save(invalidNativeDocument) } catch { invalidNativeRejected = true }
        expect(invalidNativeRejected && !FileManager.default.fileExists(atPath: invalidNativeURL.path), "native refund with missing source is rejected")
        let staleNativeURL = root.appendingPathComponent("stale-native-refund.json")
        try LedgerPersistence(fileURL: staleNativeURL).save(nativeRefundDoc)
        let staleNativePrefsURL = staleNativeURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let staleNativePrefs = try LedgerFilePreferences(fileURL: staleNativePrefsURL)
        _ = staleNativePrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let staleNativeStore = LedgerStore(fileURL: staleNativeURL, preferences: staleNativePrefs)
        let staleNativeBefore = try Data(contentsOf: staleNativeURL)
        let staleNativePreview = await preview(staleNativeStore, nativeRefundData)
        let otherNativePrefs = try LedgerFilePreferences(fileURL: staleNativePrefsURL)
        _ = otherNativePrefs.set(try JSONEncoder().encode(newerFXSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        expect(staleNativePreview.canCommit && staleNativeStore.commitCSVImport(staleNativePreview) != nil && (try? Data(contentsOf: staleNativeURL)) == staleNativeBefore, "changed native-refund rate rejects entire batch")
        if let refundID = nativeSavedRefund?.id {
            let nativeEdit = nativeRefundReload.makeDraft(kind: .refund, editing: refundID)
            nativeEdit.note = "虚构美元退款已编辑"
            expect(nativeRefundReload.save(nativeEdit) == nil && nativeRefundReload.balanceMinor(for: nativeRefundWallet.id) == 900 && nativeRefundReload.entries.first { $0.id == refundID }?.exchangeRate == "7.20", "editing native refund note preserves original amount and rate")
            nativeRefundReload.pendingDeleteID = refundID
            nativeRefundReload.deletePendingEntry()
            expect(nativeRefundReload.balanceMinor(for: nativeRefundWallet.id) == 800 && !nativeRefundReload.entries.contains { $0.id == refundID }, "deleting native refund reverses USD posting")
            let nativeAfterDelete = LedgerStore(fileURL: nativeRefundURL, preferences: try LedgerFilePreferences(fileURL: nativeRefundPrefsURL))
            expect(nativeAfterDelete.balanceMinor(for: nativeRefundWallet.id) == 800 && nativeAfterDelete.entries.contains { $0.id == nativeSavedSource?.id }, "native refund deletion and source survive reload")
        } else { expect(false, "native refund exists for editing and deletion") }

        do {
            let url = root.appendingPathComponent("cny-source-usd-account-refund.json")
            try LedgerPersistence(fileURL: url).save(nativeRefundDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = prefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let cash = store.accounts.first { $0.name == "现金" }!.id
            let cashBefore = store.balanceMinor(for: cash)
            let data = csv([
                row(type: "支出", amount: "10", account: "现金", note: "人民币原账美元到账", currency: "CNY") + ["CNYUSD"],
                row(type: "退款", amount: "1", account: nativeRefundWallet.name, note: "美元原币到账退款", currency: "USD") + ["CNYUSD"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(result.canCommit && result.rows.last?.refundAccountCurrencyCode == "USD" && result.rows.last?.refundAccountAmountMinor == 100, "CNY expense and USD refund previews native USD posting")
            expect(store.commitCSVImport(result) == nil && store.balanceMinor(for: cash) == cashBefore - 1000 && store.balanceMinor(for: nativeRefundWallet.id) == 1100, "CNY source refund credits native USD account")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let source = reopened.entries.first { $0.note == "人民币原账美元到账" }
            let refund = reopened.entries.first { $0.note == "美元原币到账退款" }
            expect(refund?.sourceExpenseID == source?.id && refund?.importedRefundFX?.sourceAmountMinor == 100 && reopened.balanceMinor(for: nativeRefundWallet.id) == 1100, "USD posting and source snapshot survive reopen")
            var invalidDocument = try LedgerPersistence(fileURL: url).loadOrSeed(allowSeeding: false)
            invalidDocument.schemaVersion = LedgerDocument.microRefundSchemaVersion
            expect((try? LedgerImportedRefundSnapshots.validate(invalidDocument)) == nil, "native imported refund refuses older schema")
            invalidDocument.schemaVersion = LedgerDocument.nativeImportedRefundSchemaVersion
            invalidDocument.accounts[invalidDocument.accounts.firstIndex { $0.id == nativeRefundWallet.id }!].currencyCode = "GBP"
            expect((try? LedgerImportedRefundSnapshots.validate(invalidDocument)) == nil, "native imported refund rejects mismatched account currency")
            let backup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("cny-source-usd-account-refund.before-wave2-rules-") }
            expect(backup.flatMap { try? Data(contentsOf: $0) } == before, "native imported refund keeps pre-upgrade ledger bytes")
            if let refund {
                let draft = reopened.makeDraft(kind: .refund, editing: refund.id)
                draft.note = "美元退款已编辑"
                expect(reopened.save(draft) == nil && reopened.balanceMinor(for: nativeRefundWallet.id) == 1100 && reopened.entries.first { $0.id == refund.id }?.importedRefundFX == refund.importedRefundFX, "native imported refund note edit retains snapshot and USD balance")
                reopened.pendingDeleteID = refund.id
                reopened.deletePendingEntry()
                let after = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
                expect(after.balanceMinor(for: nativeRefundWallet.id) == 1000 && after.balanceMinor(for: cash) == cashBefore - 1000 && after.entries.contains { $0.id == source?.id }, "native imported refund deletion reverses only USD posting")
            } else { expect(false, "native imported refund exists") }
        }

        do {
            var document = nativeRefundDoc
            var gbp = LedgerAccount(name: "人民币原账英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 11)
            gbp.assetValuationRate = "9.00"
            document.accounts.append(gbp)
            let url = root.appendingPathComponent("cny-source-third-account-refund.json")
            try LedgerPersistence(fileURL: url).save(document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let cash = store.accounts.first { $0.name == "现金" }!.id
            let cashBefore = store.balanceMinor(for: cash)
            let data = csv([
                row(type: "支出", amount: "10", account: "现金", note: "人民币原账第三币到账", currency: "CNY") + ["CNYTHIRD"],
                row(type: "退款", amount: "1", account: gbp.name, note: "美元退款英镑到账", currency: "USD") + ["CNYTHIRD"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(result.canCommit && result.rows.last?.refundAccountCurrencyCode == "GBP" && result.rows.last?.refundAccountAmountMinor == 80, "CNY expense USD refund previews GBP 0.80 posting")
            expect(store.commitCSVImport(result) == nil && store.balanceMinor(for: cash) == cashBefore - 1000 && store.balanceMinor(for: gbp.id) == 1080, "CNY source USD refund credits GBP account")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let source = reopened.entries.first { $0.note == "人民币原账第三币到账" }
            let refund = reopened.entries.first { $0.note == "美元退款英镑到账" }
            expect(refund?.sourceExpenseID == source?.id && refund?.importedRefundFX?.sourceAmountMinor == 100 && refund?.thirdCurrencyRefundPosting?.roundedAccountMinor == 80 && reopened.balanceMinor(for: gbp.id) == 1080, "CNY source third-account snapshots and balance survive reopen")
            let accountRows = reopened.accountLedgerRows(gbp.id)
            let accountRow = accountRows.first { $0.entry.id == refund?.id }
            expect(accountRow?.change == 80 && accountRow?.balance == 1080 && reopened.accountFlowTotal(accountRows, incoming: true) == 80, "GBP account ledger row and incoming total use GBP 0.80")
            let cashRow = reopened.accountLedgerRows(cash).first { $0.entry.id == source?.id }
            expect(cashRow?.change == -1000, "CNY account ledger row uses the original CNY expense")
            if let source {
                let day = Calendar.current.dateInterval(of: .day, for: source.date)!
                let totals = reopened.incomeExpenseStatistics(from: day.start, to: day.end)
                let document = try LedgerPersistence(fileURL: url).loadOrSeed(allowSeeding: false)
                let statistics = LedgerStatisticsEngine.snapshot(document: document, scope: LedgerSearchFilter(), period: day, groupsParents: false)!
                expect(totals.expense == 280 && totals.income == 0 && statistics.expense == 280 && statistics.refund == 720, "overview and statistics use CNY 7.20 refund valuation")
            } else { expect(false, "CNY source exists for report checks") }
            var invalid = try LedgerPersistence(fileURL: url).loadOrSeed(allowSeeding: false)
            invalid.schemaVersion = LedgerDocument.nativeImportedRefundSchemaVersion
            expect((try? LedgerImportedRefundSnapshots.validate(invalid)) == nil, "CNY source third-account snapshot refuses older schema")
            invalid.schemaVersion = LedgerDocument.cnyThirdCurrencyRefundSchemaVersion
            invalid.accounts[invalid.accounts.firstIndex { $0.id == gbp.id }!].currencyCode = "HKD"
            expect((try? LedgerImportedRefundSnapshots.validate(invalid)) == nil, "CNY source third-account snapshot rejects mismatched account")
            let backup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("cny-source-third-account-refund.before-wave2-rules-") }
            expect(backup.flatMap { try? Data(contentsOf: $0) } == before, "CNY source third-account upgrade preserves original bytes")
            if let refund {
                let backupURL = root.appendingPathComponent("cny-third-integrity-backup.json")
                expect(reopened.exportBackup(to: backupURL) == nil, "three-currency integrity fixture exports valid backup")
                let validBackup = try LedgerBackupInspector.read(backupURL)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                for mode in ["source-amount", "posting-amount", "missing-source", "old-version"] {
                    var damaged = validBackup.ledger
                    let index = damaged.entries.firstIndex { $0.id == refund.id }!
                    switch mode {
                    case "source-amount":
                        let fx = damaged.entries[index].importedRefundFX!
                        damaged.entries[index].importedRefundFX = LedgerImportedRefundFX(sourceCurrencyCode: fx.sourceCurrencyCode, sourceAmountMinor: fx.sourceAmountMinor + 1, rateToCNY: fx.rateToCNY)
                    case "posting-amount":
                        let posting = damaged.entries[index].thirdCurrencyRefundPosting!
                        damaged.entries[index].thirdCurrencyRefundPosting = LedgerRefundAccountPostingSnapshot(accountCurrency: posting.accountCurrency, accountRateToCNY: posting.accountRateToCNY, accountMinorDecimal: posting.accountMinorDecimal, roundedAccountMinor: posting.roundedAccountMinor + 1)
                    case "missing-source": damaged.entries[index].sourceExpenseID = UUID()
                    default: damaged.schemaVersion = LedgerDocument.nativeImportedRefundSchemaVersion
                    }
                    let damagedLedgerURL = root.appendingPathComponent("damaged-third-ledger-\(mode).json")
                    let damagedLedgerBytes = try encoder.encode(damaged)
                    try damagedLedgerBytes.write(to: damagedLedgerURL)
                    expect((try? LedgerPersistence(fileURL: damagedLedgerURL).loadOrSeed(allowSeeding: false)) == nil && (try? Data(contentsOf: damagedLedgerURL)) == damagedLedgerBytes, "damaged third-currency ledger \(mode) refuses read without overwrite")
                    let damagedBackup = LedgerBackupDocument(format: validBackup.format, schemaVersion: validBackup.schemaVersion,
                        createdAt: validBackup.createdAt, ledger: damaged, filters: validBackup.filters,
                        templates: validBackup.templates, supplement: validBackup.supplement)
                    let damagedBackupURL = root.appendingPathComponent("damaged-third-backup-\(mode).json")
                    try encoder.encode(damagedBackup).write(to: damagedBackupURL)
                    let inspected = try? LedgerBackupInspector.preview(damagedBackupURL)
                    let destination = root.appendingPathComponent("damaged-third-restored-\(mode)", isDirectory: true)
                    let restored = (try? LedgerBackupRestore.restoreCopy(from: damagedBackupURL, to: destination)) != nil
                    expect((mode == "old-version" ? inspected == nil : inspected?.warnings.isEmpty == false) && !restored && !FileManager.default.fileExists(atPath: destination.path), "damaged third-currency backup \(mode) warns and cannot publish restore")
                }
                let draft = reopened.makeDraft(kind: .refund, editing: refund.id)
                draft.note = "第三币退款已编辑"
                expect(reopened.save(draft) == nil && reopened.balanceMinor(for: gbp.id) == 1080 && reopened.entries.first { $0.id == refund.id }?.thirdCurrencyRefundPosting == refund.thirdCurrencyRefundPosting, "CNY source third-account note edit preserves both snapshots")
                reopened.pendingDeleteID = refund.id
                reopened.deletePendingEntry()
                let after = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
                expect(after.balanceMinor(for: gbp.id) == 1000 && after.balanceMinor(for: cash) == cashBefore - 1000 && after.entries.contains { $0.id == source?.id }, "CNY source third-account refund deletion reverses only GBP posting")
            } else { expect(false, "CNY source third-account refund exists") }
        }

        for changedCurrency in ["USD", "GBP"] {
            var document = nativeRefundDoc
            var gbp = LedgerAccount(name: "汇率变化英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 12)
            gbp.assetValuationRate = "9.00"
            document.accounts.append(gbp)
            let url = root.appendingPathComponent("cny-third-stale-\(changedCurrency).json")
            try LedgerPersistence(fileURL: url).save(document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "10", account: "现金", note: "三币旧报价原账", currency: "CNY") + ["CNYTHIRDSTALE"],
                row(type: "退款", amount: "1", account: gbp.name, note: "三币旧报价退款", currency: "USD") + ["CNYTHIRDSTALE"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            rates.customCurrencyRates?[changedCurrency] = changedCurrency == "USD" ? "7.30" : "9.10"
            let external = try LedgerFilePreferences(fileURL: prefsURL)
            _ = external.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            expect(result.canCommit && store.commitCSVImport(result) != nil && (try? Data(contentsOf: url)) == before, "CNY source third-account refund rejects stale \(changedCurrency) rate without writing")
        }

        for (amount, expectedHKD, expectedBase) in [("0.01", Int64(8), Int64(7)), ("0.02", Int64(17), Int64(14))] {
            var document = nativeRefundDoc
            var hkd = LedgerAccount(name: "直接换算港币钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "HKD", sortOrder: 13)
            hkd.assetValuationRate = "0.85"
            document.accounts.append(hkd)
            let url = root.appendingPathComponent("cny-third-small-\(expectedHKD).json")
            try LedgerPersistence(fileURL: url).save(document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "HKD": "0.85"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "10", account: "现金", note: "直接换算人民币原账", currency: "CNY") + ["DIRECT"],
                row(type: "退款", amount: amount, account: hkd.name, note: "直接换算微额退款", currency: "USD") + ["DIRECT"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            let staged = result.stagedEntries.first { $0.kind == .refund }
            expect(result.canCommit && result.rows.last?.refundAccountAmountMinor == expectedHKD && staged?.amountMinor == expectedBase, "small USD refund previews direct HKD posting and independent base rounding")
            expect(store.commitCSVImport(result) == nil && store.balanceMinor(for: hkd.id) == 1000 + expectedHKD, "small USD refund posts direct HKD amount")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            expect(reopened.balanceMinor(for: hkd.id) == 1000 + expectedHKD && reopened.entries.first { $0.note == "直接换算微额退款" }?.thirdCurrencyRefundPosting?.roundedAccountMinor == expectedHKD, "small direct HKD posting survives reopen")
        }
        do {
            var document = nativeRefundDoc
            var gbp = LedgerAccount(name: "不足最小英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 13)
            gbp.assetValuationRate = "9.00"
            document.accounts.append(gbp)
            let url = root.appendingPathComponent("cny-third-zero-posting.json")
            try LedgerPersistence(fileURL: url).save(document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["HKD": "0.85", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "10", account: "现金", note: "不足最小原账", currency: "CNY") + ["ZEROACCOUNT"],
                row(type: "退款", amount: "0.01", account: gbp.name, note: "不足最小退款", currency: "HKD") + ["ZEROACCOUNT"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(!result.canCommit && result.rows.last?.errors.contains(where: { $0.contains("最小单位") }) == true && store.commitCSVImport(result) != nil && (try? Data(contentsOf: url)) == before, "zero GBP posting is explicitly rejected in preview without writing")
        }

        do {
            var document = nativeRefundDoc
            var gbp = LedgerAccount(name: "并发三币英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 14)
            gbp.assetValuationRate = "9.00"
            document.accounts.append(gbp)
            let url = root.appendingPathComponent("cny-third-concurrent.json")
            try LedgerPersistence(fileURL: url).save(document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let setupPrefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = setupPrefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let first = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let second = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let data = csv([
                row(type: "支出", amount: "10", account: "现金", note: "并发三币原账", currency: "CNY") + ["CONCURRENT"],
                row(type: "退款", amount: "1", account: gbp.name, note: "并发三币退款", currency: "USD") + ["CONCURRENT"]
            ], customHeader: header + ["账单ID"])
            let firstPreview = await preview(first, data)
            let secondPreview = await preview(second, data)
            expect(firstPreview.canCommit && secondPreview.canCommit && first.commitCSVImport(firstPreview) == nil, "first of two independent third-currency previews commits")
            let winnerBytes = try Data(contentsOf: url)
            expect(second.commitCSVImport(secondPreview) != nil && (try? Data(contentsOf: url)) == winnerBytes && second.balanceMinor(for: gbp.id) == 1000, "stale third-currency preview cannot overwrite or publish losing balances")
            let editorA = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let editorB = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let refund = editorA.entries.first { $0.note == "并发三币退款" }!
            let draftA = editorA.makeDraft(kind: .refund, editing: refund.id); draftA.note = "并发胜出备注"
            let draftB = editorB.makeDraft(kind: .refund, editing: refund.id); draftB.note = "并发过期备注"
            expect(editorA.save(draftA) == nil, "first third-currency metadata editor commits")
            let editedBytes = try Data(contentsOf: url)
            expect(editorB.save(draftB) != nil && (try? Data(contentsOf: url)) == editedBytes, "stale metadata editor cannot overwrite winner")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let saved = reopened.entries.first { $0.id == refund.id }
            expect(saved?.note == "并发胜出备注" && saved?.importedRefundFX == refund.importedRefundFX && saved?.thirdCurrencyRefundPosting == refund.thirdCurrencyRefundPosting && reopened.balanceMinor(for: gbp.id) == 1080, "winner note, both snapshots, and GBP balance survive reopen")
            let staleProcessStore = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let staleDraft = staleProcessStore.makeDraft(kind: .refund, editing: refund.id)
            staleDraft.note = "跨进程过期备注"
            let child = Process()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = ["--fictional-edit-refund", url.path, refund.id.uuidString]
            try child.run()
            child.waitUntilExit()
            expect(child.terminationStatus == 0, "separate process edits fictional third-currency refund")
            let childBytes = try Data(contentsOf: url)
            expect(staleProcessStore.save(staleDraft) != nil && (try? Data(contentsOf: url)) == childBytes, "stale process cannot overwrite third-currency edit")
            let processReopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let processRefund = processReopened.entries.first { $0.id == refund.id }
            expect(processRefund?.note == "跨进程胜出备注" && processRefund?.importedRefundFX == refund.importedRefundFX && processRefund?.thirdCurrencyRefundPosting == refund.thirdCurrencyRefundPosting && processReopened.balanceMinor(for: gbp.id) == 1080, "cross-process winner retains both snapshots and balance")
        }

        let precisionURL = root.appendingPathComponent("multi-currency-overrefund-precision.json")
        try LedgerPersistence(fileURL: precisionURL).save(nativeRefundDoc)
        let precisionPrefsURL = precisionURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let precisionPrefs = try LedgerFilePreferences(fileURL: precisionPrefsURL)
        _ = precisionPrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let precisionStore = LedgerStore(fileURL: precisionURL, preferences: precisionPrefs)
        var precisionRows = [row(date: "2026年11月15日 10:00:00", type: "支出", amount: "0.05", account: nativeRefundWallet.name, note: "超额精度原账", currency: "USD") + ["PRECISION"]]
        for index in 1...5 {
            precisionRows.append(row(date: "2026年11月15日 10:00:0\(index)", type: "退款", amount: "0.01", account: nativeRefundWallet.name, note: "超额精度退款\(index)", currency: "USD") + ["PRECISION"])
        }
        precisionRows.append(row(date: "2026年11月15日 10:00:06", type: "退款", amount: "0.07", account: "现金", note: "超额人民币退款", currency: "CNY") + ["PRECISION"])
        let precisionPreview = await preview(precisionStore, csv(precisionRows, customHeader: header + ["账单ID"]))
        expect(precisionPreview.canCommit && precisionStore.commitCSVImport(precisionPreview) == nil, "small multi-currency refunds commit for precision check")
        let precisionReload = LedgerStore(fileURL: precisionURL, preferences: try LedgerFilePreferences(fileURL: precisionPrefsURL))
        let precisionExpense = precisionReload.entries.first { $0.note == "超额精度原账" }!
        let precisionExcess = LedgerRefundIncome.portions(for: precisionExpense, in: precisionReload.entries)
        expect(precisionExcess.count == 1 && precisionExcess[0].refund.note == "超额人民币退款" && precisionExcess[0].amount == 7, "refund excess uses unrounded aggregate rather than per-row CNY rounding")

        let fullyRefundedURL = root.appendingPathComponent("foreign-refund-net-precision.json")
        try LedgerPersistence(fileURL: fullyRefundedURL).save(nativeRefundDoc)
        let fullyRefundedPrefsURL = fullyRefundedURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let fullyRefundedPrefs = try LedgerFilePreferences(fileURL: fullyRefundedPrefsURL)
        _ = fullyRefundedPrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let fullyRefundedStore = LedgerStore(fileURL: fullyRefundedURL, preferences: fullyRefundedPrefs)
        let fullyRefundedPreview = await preview(fullyRefundedStore, csv(Array(precisionRows.dropLast()), customHeader: header + ["账单ID"]))
        expect(fullyRefundedPreview.canCommit && fullyRefundedStore.commitCSVImport(fullyRefundedPreview) == nil, "five small refunds fixture commits")
        let fullExpense = fullyRefundedStore.entries.first { $0.note == "超额精度原账" }!
        let fullDocument = try LedgerPersistence(fileURL: fullyRefundedURL).loadOrSeed(allowSeeding: false)
        let fullPeriod = DateInterval(start: Calendar.current.startOfDay(for: fullExpense.date), duration: 86400)
        let fullOverview = fullyRefundedStore.incomeExpenseStatistics(from: fullPeriod.start, to: fullPeriod.end)
        let fullSearch = LedgerSearchEngine.summary([fullExpense], document: fullDocument)!
        let fullStatistics = LedgerStatisticsEngine.snapshot(document: fullDocument, scope: LedgerSearchFilter(), period: fullPeriod, groupsParents: false)!
        expect(fullOverview.expense == 0 && fullSearch.expense == 0 && fullStatistics.expense == 0, "fully refunded foreign expense has zero net in overview, search, and statistics")

        let fullRefund = fullyRefundedStore.entries.first { $0.note == "超额精度退款5" }!
        expect(fullyRefundedStore.remainingRefundMinor(for: fullExpense.id) == 0, "fully refunded foreign expense has no remaining refundable base amount")
        expect(fullyRefundedStore.remainingRefundMinor(for: fullExpense.id, excluding: fullRefund.id) == 7, "editing one foreign refund restores its precisely valued refundable amount")

        let fullCategory = fullyRefundedStore.expenseByCategory(from: fullPeriod.start, to: fullPeriod.end).first { $0.categoryID == fullExpense.categoryID }
        expect(fullCategory?.amount == 0 && fullyRefundedStore.budgetSpentMinor(for: fullExpense.date) == 100, "fully refunded foreign expense has zero category and budget impact")
        var differentlyExcluded = fullDocument
        let excludedRefundIndex = differentlyExcluded.entries.firstIndex { $0.note == "超额精度退款5" }!
        differentlyExcluded.entries[excludedRefundIndex].excludeFromIncomeExpense = true
        let excludedURL = root.appendingPathComponent("foreign-refund-distinct-exclusions.json")
        try LedgerPersistence(fileURL: excludedURL).save(differentlyExcluded)
        let excludedStore = LedgerStore(fileURL: excludedURL)
        expect(excludedStore.incomeExpenseStatistics(from: fullPeriod.start, to: fullPeriod.end).expense == 7 && excludedStore.budgetSpentMinor(for: fullExpense.date) == 100, "income and budget independently honor their refund exclusion flags")

        var budgetExcluded = fullDocument
        budgetExcluded.entries[budgetExcluded.entries.firstIndex { $0.note == "超额精度退款5" }!].excludeFromBudget = true
        let budgetExcludedURL = root.appendingPathComponent("foreign-refund-budget-exclusion.json")
        try LedgerPersistence(fileURL: budgetExcludedURL).save(budgetExcluded)
        let budgetExcludedStore = LedgerStore(fileURL: budgetExcludedURL)
        expect(budgetExcludedStore.incomeExpenseStatistics(from: fullPeriod.start, to: fullPeriod.end).expense == 0 && budgetExcludedStore.budgetSpentMinor(for: fullExpense.date) == 107, "budget-only exclusion does not change income-expense net")

        var partiallyRefundedDocument = fullDocument
        partiallyRefundedDocument.entries.removeAll { $0.note == "超额精度退款4" || $0.note == "超额精度退款5" }
        let partialSearch = LedgerSearchEngine.summary([fullExpense], document: partiallyRefundedDocument)!
        let partialStats = LedgerStatisticsEngine.snapshot(document: partiallyRefundedDocument, scope: LedgerSearchFilter(), period: fullPeriod, groupsParents: false)!
        expect(partialSearch.expense == 14 && partialStats.expense == 14, "partially refunded foreign expense rounds remaining value once")

        do {
            let url = root.appendingPathComponent("distinct-micro-refund-fingerprints.json")
            try LedgerPersistence(fileURL: url).save(nativeRefundDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = prefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let expense = row(type: "支出", amount: "1", account: nativeRefundWallet.name, note: "微额去重原账", currency: "USD") + ["MICRODUP"]
            let one = row(type: "退款", amount: "0.01", account: "现金", note: "微额去重退款", currency: "CNY") + ["MICRODUP"]
            let two = row(type: "退款", amount: "0.02", account: "现金", note: "微额去重退款", currency: "CNY") + ["MICRODUP"]
            let duplicate = await preview(store, csv([expense, one, one], customHeader: header + ["账单ID"]))
            let before = try Data(contentsOf: url)
            expect(!duplicate.canCommit && duplicate.duplicateRowCount == 1 && store.commitCSVImport(duplicate) != nil && (try? Data(contentsOf: url)) == before, "identical micro refunds remain blocked without writing")
            let distinct = await preview(store, csv([expense, one, two], customHeader: header + ["账单ID"]))
            expect(distinct.canCommit && distinct.stagedEntries.filter { $0.kind == .refund }.count == 2, "different source micro amounts must not collide after target rounding")
            let commitError = store.commitCSVImport(distinct)
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            expect(commitError == nil && reopened.entries.filter { $0.note == "微额去重退款" }.count == 2, "distinct micro refunds commit and survive reload")
            let replay = await preview(reopened, csv([expense, one, two], customHeader: header + ["账单ID"]))
            expect(!replay.canCommit && replay.duplicateRowCount == 3, "replaying source and both micro refunds remains blocked")
            var changedRates = foreignRefundSettings
            changedRates.customCurrencyRates = ["USD": "2.00"]
            let revisedPrefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = revisedPrefs.set(try JSONEncoder().encode(changedRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let afterRateChange = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let repricedReplay = await preview(afterRateChange, csv([expense, one, two], customHeader: header + ["账单ID"]))
            expect(!repricedReplay.canCommit && repricedReplay.duplicateRowCount == 3, "source and micro refunds remain duplicates even if target rate changes")
        }

        do {
            let url = root.appendingPathComponent("cross-month-fx-refund.json")
            try LedgerPersistence(fileURL: url).save(nativeRefundDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = prefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(date: "2026年01月15日 10:00:00", type: "支出", amount: "1", account: nativeRefundWallet.name, note: "跨月外币支出", currency: "USD") + ["CROSSMONTH"],
                row(date: "2026年02月15日 10:00:00", type: "退款", amount: "8.20", account: "现金", note: "跨月超额退款", currency: "CNY") + ["CROSSMONTH"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(result.canCommit && store.commitCSVImport(result) == nil, "cross-month foreign expense and excess refund commit")
            let expense = store.entries.first { $0.note == "跨月外币支出" }!
            let refund = store.entries.first { $0.note == "跨月超额退款" }!
            let january = Calendar.current.dateInterval(of: .month, for: expense.date)!
            let february = Calendar.current.dateInterval(of: .month, for: refund.date)!
            let januaryTotals = store.incomeExpenseStatistics(from: january.start, to: january.end)
            let februaryTotals = store.incomeExpenseStatistics(from: february.start, to: february.end)
            expect(januaryTotals.expense == 0 && januaryTotals.income == 0 && februaryTotals.expense == 0 && februaryTotals.income == 100, "cross-month excess follows refund month and original expense is reduced")
            let document = try LedgerPersistence(fileURL: url).loadOrSeed(allowSeeding: false)
            let janStats = LedgerStatisticsEngine.snapshot(document: document, scope: LedgerSearchFilter(), period: january, groupsParents: false)!
            let febStats = LedgerStatisticsEngine.snapshot(document: document, scope: LedgerSearchFilter(), period: february, groupsParents: false)!
            expect(janStats.expense == 0 && febStats.refundIncome == 100, "statistics agree on cross-month FX refund and excess")
            expect(store.budgetSpentMinor(for: expense.date) == 0 && LedgerRefundIncome.portion(forRefund: refund, in: document.entries)?.amount == 100, "budget and refund drilldown agree on FX excess")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            expect(reopened.incomeExpenseStatistics(from: february.start, to: february.end).income == 100 && reopened.incomeExpenseStatistics(from: january.start, to: january.end).expense == 0, "cross-month FX totals survive reopen")
        }

        do {
            let url = root.appendingPathComponent("out-of-order-multicurrency-refunds.json")
            try LedgerPersistence(fileURL: url).save(nativeRefundDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            // The later CNY refund intentionally appears before the earlier GBP refund.
            let data = csv([
                row(date: "2026年01月15日 10:00:00", type: "支出", amount: "1", account: nativeRefundWallet.name, note: "多币跨月原账", currency: "USD") + ["ORDERFX"],
                row(date: "2026年03月15日 10:00:00", type: "退款", amount: "8.20", account: "现金", note: "三月人民币退款", currency: "CNY") + ["ORDERFX"],
                row(date: "2026年02月15日 10:00:00", type: "退款", amount: "0.40", account: "现金", note: "二月英镑退款", currency: "GBP") + ["ORDERFX"]
            ], customHeader: header + ["账单ID"])
            let previewResult = await preview(store, data)
            expect(previewResult.canCommit && store.commitCSVImport(previewResult) == nil, "out-of-order multi-currency refund batch commits")
            let expense = store.entries.first { $0.note == "多币跨月原账" }!
            let early = store.entries.first { $0.note == "二月英镑退款" }!
            let late = store.entries.first { $0.note == "三月人民币退款" }!
            let portions = LedgerRefundIncome.portions(for: expense, in: store.entries)
            expect(portions.count == 1 && portions[0].refund.id == late.id && portions[0].amount == 460, "refund chronology assigns the CNY 4.60 excess to the later refund")
            let february = Calendar.current.dateInterval(of: .month, for: early.date)!
            let march = Calendar.current.dateInterval(of: .month, for: late.date)!
            expect(store.incomeExpenseStatistics(from: february.start, to: february.end).income == 0 && store.incomeExpenseStatistics(from: march.start, to: march.end).income == 460, "multi-currency excess appears only in later month")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let reloadedExpense = reopened.entries.first { $0.id == expense.id }!
            expect(LedgerRefundIncome.portions(for: reloadedExpense, in: reopened.entries).first?.refund.id == late.id && reopened.incomeExpenseStatistics(from: march.start, to: march.end).income == 460, "refund chronology and monthly excess survive reload")
        }

        do {
            let url = root.appendingPathComponent("same-time-cross-refunds.json")
            try LedgerPersistence(fileURL: url).save(nativeRefundDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(date: "2026年02月15日 10:00:00", type: "支出", amount: "1", account: nativeRefundWallet.name, note: "同时间原账", currency: "USD") + ["SAMETIME"],
                row(date: "2026年02月15日 11:00:00", type: "退款", amount: "4.00", account: "现金", note: "同时间人民币", currency: "CNY") + ["SAMETIME"],
                row(date: "2026年02月15日 11:00:00", type: "退款", amount: "0.50", account: "现金", note: "同时间英镑", currency: "GBP") + ["SAMETIME"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(result.canCommit && store.commitCSVImport(result) == nil, "same-time cross-currency refunds import")
            var document = try LedgerPersistence(fileURL: url).loadOrSeed(allowSeeding: false)
            let source = document.entries.first { $0.note == "同时间原账" }!
            let sameCreation = Date(timeIntervalSince1970: 1700000000)
            for index in document.entries.indices where document.entries[index].sourceExpenseID == source.id {
                document.entries[index].createdAt = sameCreation
            }
            let expected = LedgerRefundIncome.portions(for: source, in: document.entries)
            expect(expected.reduce(0) { $0 + $1.amount } == 130, "same-time refunds preserve exact CNY 1.30 excess")
            document.entries.reverse()
            try LedgerPersistence(fileURL: url).save(document)
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let reopenedSource = reopened.entries.first { $0.id == source.id }!
            let actual = LedgerRefundIncome.portions(for: reopenedSource, in: reopened.entries)
            expect(actual.map { $0.refund.id } == expected.map { $0.refund.id } && actual.map { $0.amount } == expected.map { $0.amount }, "same-time refund assignment remains stable after row reorder and reload")
        }

        let repeatingURL = root.appendingPathComponent("repeating-cross-overrefund.json")
        try LedgerPersistence(fileURL: repeatingURL).save(nativeRefundDoc)
        let repeatingPrefsURL = repeatingURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let repeatingPrefs = try LedgerFilePreferences(fileURL: repeatingPrefsURL)
        _ = repeatingPrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let repeatingStore = LedgerStore(fileURL: repeatingURL, preferences: repeatingPrefs)
        var repeatingRows = [row(date: "2026年11月15日 10:00:00", type: "支出", amount: "1", account: nativeRefundWallet.name, note: "循环小数原支出", currency: "USD") + ["REPEAT"]]
        for index in 1...3 {
            repeatingRows.append(row(date: "2026年11月15日 10:00:0\(index)", type: "退款", amount: "2.40", account: "现金", note: "循环小数退款\(index)", currency: "CNY") + ["REPEAT"])
        }
        repeatingRows.append(row(date: "2026年11月15日 10:00:04", type: "退款", amount: "0.01", account: "现金", note: "循环小数超额", currency: "CNY") + ["REPEAT"])
        let repeatingPreview = await preview(repeatingStore, csv(repeatingRows, customHeader: header + ["账单ID"]))
        expect(repeatingPreview.canCommit && repeatingStore.commitCSVImport(repeatingPreview) == nil, "repeating-decimal linked refund batch commits")
        let microRefund = repeatingStore.entries.first { $0.note == "循环小数超额" }!
        expect(microRefund.originalAmountMinor == 0 && microRefund.crossCurrencyRefund?.sourceMinor == 1 && LedgerCurrency.displayEntryAmount(microRefund) == "¥0.01", "micro refund preserves and displays actual source amount")
        let microReload = LedgerStore(fileURL: repeatingURL, preferences: try LedgerFilePreferences(fileURL: repeatingPrefsURL))
        expect(LedgerMoneyDisplayOptions().entryAmount(microRefund, directionRequested: "+") == "+¥0.01", "micro refund actual bill display shows original source and positive direction")
        expect(LedgerMoneyDisplayOptions(minimumFractionDigits: 2, usesGroupingSeparator: true, showsDirectionSigns: false).entryAmount(microRefund, directionRequested: "+") == "¥0.01", "micro refund display respects hidden direction preference")
        expect(LedgerMoneyDisplayOptions().microRefundExplanation(microRefund) == "原退款 ¥0.01 · 折算不足 $0.01", "micro refund editor explanation distinguishes original and target amounts")
        expect(LedgerMoneyDisplayOptions().microRefundExplanation(precisionExpense) == nil, "ordinary entry has no micro-refund explanation")
        let microStored = try LedgerPersistence(fileURL: repeatingURL).loadOrSeed(allowSeeding: false)
        expect(microStored.schemaVersion >= LedgerDocument.microRefundSchemaVersion, "micro refund upgrades ledger schema")
        let microBackup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("repeating-cross-overrefund.before-wave2-rules-") }
        expect(microBackup.flatMap { try? LedgerPersistence(fileURL: $0).loadOrSeed(allowSeeding: false) } != nil, "micro refund retains readable pre-upgrade backup")
        let microEdit = microReload.makeDraft(kind: .refund, editing: microRefund.id)
        microEdit.note = "微额退款备注"
        expect(microReload.save(microEdit) == nil && microReload.entries.first { $0.id == microRefund.id }?.crossCurrencyRefund == microRefund.crossCurrencyRefund, "micro refund metadata edit preserves precise snapshot")
        let repeatingExpense = repeatingStore.entries.first { $0.note == "循环小数原支出" }!
        let repeatingExcess = LedgerRefundIncome.portions(for: repeatingExpense, in: repeatingStore.entries)
        expect(repeatingExcess.count == 1 && repeatingExcess[0].refund.note == "循环小数超额" && repeatingExcess[0].amount == 1, "three repeating cross conversions do not hide or invent excess")

        let mixedAccountURL = root.appendingPathComponent("same-currency-mixed-account-refund.json")
        try LedgerPersistence(fileURL: mixedAccountURL).save(nativeRefundDoc)
        let mixedPrefsURL = mixedAccountURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let mixedPrefs = try LedgerFilePreferences(fileURL: mixedPrefsURL)
        _ = mixedPrefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let mixedStore = LedgerStore(fileURL: mixedAccountURL, preferences: mixedPrefs)
        let mixedData = csv([
            row(type: "支出", amount: "2.00", account: nativeRefundWallet.name, note: "虚构外币混合原账", currency: "USD") + ["MIX01"],
            row(type: "退款", amount: "1.00", account: "现金", note: "虚构外币退人民币账户", currency: "USD") + ["MIX01"]
        ], customHeader: header + ["账单ID"])
        let mixedPreview = await preview(mixedStore, mixedData)
        let mixedCNY = mixedStore.accounts.first { $0.name == "现金" }!.id
        let mixedCNYBefore = mixedStore.balanceMinor(for: mixedCNY)
        expect(mixedPreview.canCommit && mixedPreview.stagedEntries.first { $0.kind == .refund }?.amountMinor == 720, "USD refund into CNY account previews converted posting")
        expect(mixedStore.commitCSVImport(mixedPreview) == nil && mixedStore.balanceMinor(for: nativeRefundWallet.id) == 800 && mixedStore.balanceMinor(for: mixedCNY) == mixedCNYBefore + 720, "mixed-account refund preserves USD and CNY posting units")
        let mixedReload = LedgerStore(fileURL: mixedAccountURL, preferences: try LedgerFilePreferences(fileURL: mixedPrefsURL))
        let mixedSource = mixedReload.entries.first { $0.note == "虚构外币混合原账" }
        let mixedRefund = mixedReload.entries.first { $0.note == "虚构外币退人民币账户" }
        expect(mixedReload.balanceMinor(for: nativeRefundWallet.id) == 800 && mixedReload.balanceMinor(for: mixedCNY) == mixedCNYBefore + 720 && mixedRefund?.sourceExpenseID == mixedSource?.id && mixedRefund?.originalAmountMinor == 100, "mixed-account balances, original amount and link survive reload")
        if let mixedRefundID = mixedRefund?.id {
            mixedReload.pendingDeleteID = mixedRefundID
            mixedReload.deletePendingEntry()
            expect(mixedReload.balanceMinor(for: nativeRefundWallet.id) == 800 && mixedReload.balanceMinor(for: mixedCNY) == mixedCNYBefore && !mixedReload.entries.contains { $0.id == mixedRefundID }, "deleting mixed-account refund reverses only the CNY posting")
            let mixedAfterDelete = LedgerStore(fileURL: mixedAccountURL, preferences: try LedgerFilePreferences(fileURL: mixedPrefsURL))
            expect(mixedAfterDelete.balanceMinor(for: nativeRefundWallet.id) == 800 && mixedAfterDelete.balanceMinor(for: mixedCNY) == mixedCNYBefore && mixedAfterDelete.entries.contains { $0.id == mixedSource?.id }, "mixed-account deletion and original expense survive reload")
        } else { expect(false, "mixed-account refund exists for deletion") }
        // Synthetic snapshot checks do not enable CSV import of cross-currency refunds.
        let snapshotURL = root.appendingPathComponent("cross-refund-snapshot.json")
        var snapshotDocument = nativeRefundDoc
        snapshotDocument.schemaVersion = LedgerDocument.crossCurrencyRefundSchemaVersion
        snapshotDocument.screenshotImportReceipts = []
        let snapshotSource = nativeRefundPreview.stagedEntries.first { $0.kind == .expense }!
        var snapshotRefund = nativeStagedRefund!
        let crossSnapshot = LedgerRefundConversionSnapshot.make(sourceCurrency: "CNY", targetCurrency: "USD", sourceMinor: 720,
            sourceRateToCNY: "1", targetRateToCNY: "7.20", supportedCurrencies: LedgerCurrency.codes)!
        snapshotRefund.accountID = snapshotDocument.accounts.first { $0.name == "现金" }!.id
        snapshotRefund.crossCurrencyRefund = crossSnapshot
        snapshotDocument.entries.append(contentsOf: [snapshotSource, snapshotRefund])
        try LedgerPersistence(fileURL: snapshotURL).save(snapshotDocument)
        let loadedSnapshotDocument = try LedgerPersistence(fileURL: snapshotURL).loadOrSeed(allowSeeding: false)
        expect(loadedSnapshotDocument.entries.first { $0.id == snapshotRefund.id }?.crossCurrencyRefund == crossSnapshot, "cross-currency refund snapshot survives ledger reload")
        var invalidSnapshotDocument = snapshotDocument
        invalidSnapshotDocument.schemaVersion = LedgerDocument.importedRefundFXSchemaVersion
        expect((try? LedgerImportedRefundSnapshots.validate(invalidSnapshotDocument)) == nil, "cross-currency snapshot requires upgraded schema")
        invalidSnapshotDocument = snapshotDocument
        invalidSnapshotDocument.entries[invalidSnapshotDocument.entries.count - 1].amountMinor += 1
        expect((try? LedgerImportedRefundSnapshots.validate(invalidSnapshotDocument)) == nil, "cross-currency snapshot rejects mismatched base amount")
        invalidSnapshotDocument = snapshotDocument
        invalidSnapshotDocument.entries[invalidSnapshotDocument.entries.count - 1].sourceExpenseID = UUID()
        expect((try? LedgerImportedRefundSnapshots.validate(invalidSnapshotDocument)) == nil, "cross-currency snapshot rejects missing source")
        // The fictional source expense is USD; refund arrives in CNY account.
        for refundCurrency in ["CNY", "GBP"] {
            let crossURL = root.appendingPathComponent("different-refund-\(refundCurrency).json")
            try LedgerPersistence(fileURL: crossURL).save(nativeRefundDoc)
            let crossPrefsURL = crossURL.deletingPathExtension().appendingPathExtension("preferences.json")
            let crossPrefs = try LedgerFilePreferences(fileURL: crossPrefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = crossPrefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: crossURL)
            let crossStore = LedgerStore(fileURL: crossURL, preferences: crossPrefs)
            let cashID = crossStore.accounts.first { $0.name == "现金" }!.id
            let cashBefore = crossStore.balanceMinor(for: cashID)
            let batch = csv([
                row(type: "支出", amount: "2.00", account: nativeRefundWallet.name, note: "不同币种原支出", currency: "USD") + ["CROSS01"],
                row(type: "退款", amount: "1.00", account: "现金", note: "不同币种退款", currency: refundCurrency) + ["CROSS01"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(crossStore, batch)
            let expectedBase: Int64 = refundCurrency == "CNY" ? 100 : 900
            let expectedTarget: Int64 = refundCurrency == "CNY" ? 14 : 125
            let staged = result.stagedEntries.first { $0.kind == .refund }
            expect(result.canCommit && staged?.crossCurrencyRefund?.sourceCurrency == refundCurrency && staged?.originalAmountMinor == expectedTarget && staged?.amountMinor == expectedBase, "USD expense and \(refundCurrency) refund preview converted amounts and snapshot")
            expect(crossStore.commitCSVImport(result) == nil && crossStore.balanceMinor(for: nativeRefundWallet.id) == 800 && crossStore.balanceMinor(for: cashID) == cashBefore + expectedBase, "cross refund commits both account postings")
            let reloaded = LedgerStore(fileURL: crossURL, preferences: try LedgerFilePreferences(fileURL: crossPrefsURL))
            let saved = reloaded.entries.first { $0.note == "不同币种退款" }
            expect(saved?.crossCurrencyRefund == staged?.crossCurrencyRefund && saved?.sourceExpenseID == reloaded.entries.first { $0.note == "不同币种原支出" }?.id && reloaded.balanceMinor(for: cashID) == cashBefore + expectedBase, "cross refund snapshot and link survive reopen")
            let backup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("different-refund-\(refundCurrency).before-wave2-rules-") }
            expect(backup.flatMap { try? Data(contentsOf: $0) } == before, "cross refund schema upgrade keeps original ledger bytes")
            if let id = saved?.id {
                let edit = reloaded.makeDraft(kind: .refund, editing: id)
                edit.note = "更新跨币退款备注"
                let editError = reloaded.save(edit)
                if let editError { fputs("cross refund edit error: \(editError)\n", stderr) }
                expect(editError == nil && reloaded.entries.first { $0.id == id }?.crossCurrencyRefund == saved?.crossCurrencyRefund && reloaded.balanceMinor(for: cashID) == cashBefore + expectedBase, "cross refund note edit preserves snapshot and actual CNY posting")
                let editReload = LedgerStore(fileURL: crossURL, preferences: try LedgerFilePreferences(fileURL: crossPrefsURL))
                expect(editReload.entries.first { $0.id == id }?.note == "更新跨币退款备注" && editReload.entries.first { $0.id == id }?.crossCurrencyRefund == saved?.crossCurrencyRefund, "cross refund note and snapshot survive edit reload")
                let beforeBadEdit = try Data(contentsOf: crossURL)
                let badEdit = reloaded.makeDraft(kind: .refund, editing: id)
                badEdit.amountText = "3.00"
                expect(reloaded.save(badEdit) != nil && (try? Data(contentsOf: crossURL)) == beforeBadEdit, "cross refund amount edit is rejected without write")
                reloaded.pendingDeleteID = id
                reloaded.deletePendingEntry()
                let afterDelete = LedgerStore(fileURL: crossURL, preferences: try LedgerFilePreferences(fileURL: crossPrefsURL))
                expect(afterDelete.balanceMinor(for: cashID) == cashBefore && afterDelete.balanceMinor(for: nativeRefundWallet.id) == 800 && afterDelete.entries.contains { $0.note == "不同币种原支出" }, "cross refund deletion reverses the correct account after reopen")
            } else { expect(false, "cross refund exists for deletion") }
        }
        for refundCurrency in ["CNY", "GBP"] {
            let url = root.appendingPathComponent("native-cross-refund-\(refundCurrency).json")
            try LedgerPersistence(fileURL: url).save(nativeRefundDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "2", account: nativeRefundWallet.name, note: "原币账户原支出", currency: "USD") + ["NATIVE"],
                row(type: "退款", amount: "1", account: nativeRefundWallet.name, note: "原币账户跨币退款", currency: refundCurrency) + ["NATIVE"]
            ], customHeader: header + ["账单ID"])
            let previewResult = await preview(store, data)
            let expectedNative: Int64 = refundCurrency == "CNY" ? 14 : 125
            expect(previewResult.canCommit && previewResult.stagedEntries.first { $0.kind == .refund }?.originalAmountMinor == expectedNative, "cross refund into USD account previews converted native amount")
            expect(previewResult.rows.last?.refundAccountCurrencyCode == "USD" && previewResult.rows.last?.refundAccountAmountMinor == expectedNative, "preview exposes original-expense-currency account amount")
            expect(store.commitCSVImport(previewResult) == nil && store.balanceMinor(for: nativeRefundWallet.id) == 800 + expectedNative, "cross refund posts native USD account amount")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let refund = reopened.entries.first { $0.note == "原币账户跨币退款" }
            expect(reopened.balanceMinor(for: nativeRefundWallet.id) == 800 + expectedNative && refund?.crossCurrencyRefund?.sourceCurrency == refundCurrency, "native cross refund and balance survive reload")
            if let id = refund?.id {
                let draft = reopened.makeDraft(kind: .refund, editing: id)
                draft.note = "原币退款编辑"
                let editError = reopened.save(draft)
                if let editError { fputs("native cross refund edit error: \(editError)\n", stderr) }
                expect(editError == nil && reopened.balanceMinor(for: nativeRefundWallet.id) == 800 + expectedNative && reopened.entries.first { $0.id == id }?.crossCurrencyRefund == refund?.crossCurrencyRefund, "native cross refund note edit preserves balance and snapshot")
                let edited = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
                expect(edited.entries.first { $0.id == id }?.note == "原币退款编辑" && edited.balanceMinor(for: nativeRefundWallet.id) == 800 + expectedNative, "native cross refund edit survives reopen")
                let beforeEdit = try Data(contentsOf: url)
                let invalidDraft = reopened.makeDraft(kind: .refund, editing: id)
                invalidDraft.amountText = "3.00"
                expect(reopened.save(invalidDraft) != nil && (try? Data(contentsOf: url)) == beforeEdit, "native cross refund amount edit cannot alter snapshot")
                reopened.pendingDeleteID = id
                reopened.deletePendingEntry()
                let after = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
                expect(after.balanceMinor(for: nativeRefundWallet.id) == 800 && after.entries.contains { $0.note == "原币账户原支出" }, "native cross refund deletion restores USD balance")
            } else { expect(false, "native cross refund exists for deletion") }
        }
        do {
            var mismatchDocument = nativeRefundDoc
            var gbpWallet = LedgerAccount(name: "虚构英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 9)
            gbpWallet.assetValuationRate = "9.00"
            mismatchDocument.accounts.append(gbpWallet)
            let url = root.appendingPathComponent("cross-account-mismatch.json")
            try LedgerPersistence(fileURL: url).save(mismatchDocument)
            let prefs = try LedgerFilePreferences(fileURL: url.deletingPathExtension().appendingPathExtension("preferences.json"))
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let mismatched = csv([
                row(type: "支出", amount: "2", account: nativeRefundWallet.name, note: "不匹配原支出", currency: "USD") + ["BADACCOUNT"],
                row(type: "退款", amount: "1", account: gbpWallet.name, note: "不匹配到账", currency: "CNY") + ["BADACCOUNT"]
            ], customHeader: header + ["账单ID"])
            let unlinked = await preview(store, csv([row(type: "退款", amount: "1", account: nativeRefundWallet.name, note: "未关联退款", currency: "GBP")]))
            expect(!unlinked.canCommit && store.commitCSVImport(unlinked) != nil && (try? Data(contentsOf: url)) == before, "unlinked refund with mismatched foreign account rejects without writing")
            let result = await preview(store, mismatched)
            expect(result.canCommit, "cross refund can preview third currency destination")
            expect(store.commitCSVImport(result) == nil && store.balanceMinor(for: gbpWallet.id) == 1011 && store.balanceMinor(for: nativeRefundWallet.id) == 800, "third currency account receives direct conversion")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: url.deletingPathExtension().appendingPathExtension("preferences.json")))
            let refund = reopened.entries.first { $0.note == "不匹配到账" }
            expect(refund?.thirdCurrencyRefundPosting?.roundedAccountMinor == 11 && reopened.balanceMinor(for: gbpWallet.id) == 1011, "third currency posting survives reopen")
            let backup = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("cross-account-mismatch.before-wave2-rules-") }
            expect(backup.flatMap { try? Data(contentsOf: $0) } == before, "third currency upgrade backs up exact original ledger")
            if let refund {
                var corrupt = try LedgerPersistence(fileURL: url).loadOrSeed(allowSeeding: false)
                corrupt.entries[corrupt.entries.firstIndex { $0.id == refund.id }!].accountID = nativeRefundWallet.id
                expect((try? LedgerImportedRefundSnapshots.validate(corrupt)) == nil, "third currency snapshot rejects mismatched actual account")
                let draft = reopened.makeDraft(kind: .refund, editing: refund.id)
                draft.note = "第三币退款备注"
                let editError = reopened.save(draft)
                if let editError { fputs("third-currency edit error: \(editError)\n", stderr) }
                expect(editError == nil && reopened.balanceMinor(for: gbpWallet.id) == 1011 && reopened.entries.first { $0.id == refund.id }?.thirdCurrencyRefundPosting == refund.thirdCurrencyRefundPosting, "third currency note edit retains posting snapshot and balance")
                let afterEdit = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: url.deletingPathExtension().appendingPathExtension("preferences.json")))
                expect(afterEdit.entries.first { $0.id == refund.id }?.note == "第三币退款备注" && afterEdit.balanceMinor(for: gbpWallet.id) == 1011, "third currency note edit survives reopen")
                let backupURL = root.appendingPathComponent("third-currency-export.json")
                expect(reopened.exportBackup(to: backupURL) == nil, "third currency ledger exports full backup")
                let restoredDirectory = root.appendingPathComponent("third-currency-restored", isDirectory: true)
                try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoredDirectory)
                let restored = LedgerStore(fileURL: restoredDirectory.appendingPathComponent("ledger.json"))
                let restoredRefund = restored.entries.first { $0.id == refund.id }
                expect(restoredRefund?.crossCurrencyRefund == refund.crossCurrencyRefund && restoredRefund?.thirdCurrencyRefundPosting == refund.thirdCurrencyRefundPosting && restored.balanceMinor(for: gbpWallet.id) == 1011, "backup restore preserves both cross-refund snapshots and account balance")
                restored.pendingDeleteID = refund.id
                restored.deletePendingEntry()
                expect(restored.balanceMinor(for: gbpWallet.id) == 1000 && reopened.balanceMinor(for: gbpWallet.id) == 1011, "restored refund deletion reverses restored account only")
                let editBefore = try Data(contentsOf: url)
                let invalid = reopened.makeDraft(kind: .refund, editing: refund.id)
                invalid.amountText = "2"
                expect(reopened.save(invalid) != nil && (try? Data(contentsOf: url)) == editBefore, "third currency amount change rejects without writing")
                reopened.pendingDeleteID = refund.id
                reopened.deletePendingEntry()
                let after = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: url.deletingPathExtension().appendingPathExtension("preferences.json")))
                expect(after.balanceMinor(for: gbpWallet.id) == 1000 && after.balanceMinor(for: nativeRefundWallet.id) == 800, "third currency deletion reverses only GBP posting")
            } else { expect(false, "third currency refund exists for deletion") }
        }
        for refundCurrency in ["GBP", "HKD"] {
            var document = nativeRefundDoc
            var wallet = LedgerAccount(name: "组合英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 9)
            wallet.assetValuationRate = "9.00"
            document.accounts.append(wallet)
            let url = root.appendingPathComponent("third-combination-\(refundCurrency).json")
            try LedgerPersistence(fileURL: url).save(document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00", "HKD": "0.85"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "2", account: nativeRefundWallet.name, note: "组合原支出", currency: "USD") + ["COMBO"],
                row(type: "退款", amount: "1", account: wallet.name, note: "组合退款", currency: refundCurrency) + ["COMBO"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            let expected: Int64 = refundCurrency == "GBP" ? 100 : 9
            expect(result.canCommit && store.commitCSVImport(result) == nil && store.balanceMinor(for: wallet.id) == 1000 + expected, "\(refundCurrency) refund into GBP account uses correct native posting")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            expect(reopened.balanceMinor(for: wallet.id) == 1000 + expected && reopened.entries.first { $0.note == "组合退款" }?.thirdCurrencyRefundPosting?.roundedAccountMinor == expected, "\(refundCurrency) third-account snapshot and balance survive reload")
        }
        do {
            var document = nativeRefundDoc
            var wallet = LedgerAccount(name: "虚构汇率英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 9)
            wallet.assetValuationRate = "9.00"
            document.accounts.append(wallet)
            let url = root.appendingPathComponent("third-rate-stale.json")
            try LedgerPersistence(fileURL: url).save(document)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "2", account: nativeRefundWallet.name, note: "第三币旧报价原账", currency: "USD") + ["THIRDSTALE"],
                row(type: "退款", amount: "1", account: wallet.name, note: "第三币旧报价退款", currency: "CNY") + ["THIRDSTALE"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            rates.customCurrencyRates?["GBP"] = "9.10"
            let external = try LedgerFilePreferences(fileURL: prefsURL)
            _ = external.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            expect(result.canCommit && store.commitCSVImport(result) != nil && (try? Data(contentsOf: url)) == before, "third currency account rate change rejects batch without writing")
        }
        do {
            var microDocument = nativeRefundDoc
            var hkdWallet = LedgerAccount(name: "微额港币钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "HKD", sortOrder: 10)
            hkdWallet.assetValuationRate = "0.85"
            microDocument.accounts.append(hkdWallet)
            let microURL = root.appendingPathComponent("micro-third-currency-refund.json")
            try LedgerPersistence(fileURL: microURL).save(microDocument)
            let microPrefsURL = microURL.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: microPrefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "HKD": "0.85"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: microURL, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "1", account: nativeRefundWallet.name, note: "微额外币原账", currency: "USD") + ["MICROTHIRD"],
                row(type: "退款", amount: "0.01", account: hkdWallet.name, note: "微额第三币退款", currency: "CNY") + ["MICROTHIRD"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(result.canCommit && result.stagedEntries.first { $0.kind == .refund }?.thirdCurrencyRefundPosting?.roundedAccountMinor == 1, "micro refund previews one HKD cent despite zero USD target cents")
            expect(result.rows.last?.refundAccountCurrencyCode == "HKD" && result.rows.last?.refundAccountAmountMinor == 1, "preview exposes actual third-currency account amount")
            expect(store.commitCSVImport(result) == nil && store.balanceMinor(for: hkdWallet.id) == 1001 && store.balanceMinor(for: nativeRefundWallet.id) == 900, "micro refund credits actual HKD cent")
            let reopened = LedgerStore(fileURL: microURL, preferences: try LedgerFilePreferences(fileURL: microPrefsURL))
            let saved = reopened.entries.first { $0.note == "微额第三币退款" }
            expect(saved?.originalAmountMinor == 0 && saved?.crossCurrencyRefund?.sourceMinor == 1 && reopened.balanceMinor(for: hkdWallet.id) == 1001, "micro third-currency snapshot and balance survive reopen")
            if let saved {
                let draft = reopened.makeDraft(kind: .refund, editing: saved.id)
                draft.note = "微额第三币退款备注"
                expect(reopened.save(draft) == nil && reopened.balanceMinor(for: hkdWallet.id) == 1001 && reopened.entries.first { $0.id == saved.id }?.thirdCurrencyRefundPosting == saved.thirdCurrencyRefundPosting, "micro third-currency metadata edit preserves posting")
                reopened.pendingDeleteID = saved.id
                reopened.deletePendingEntry()
                expect(reopened.balanceMinor(for: hkdWallet.id) == 1000, "micro third-currency deletion reverses HKD cent")
            } else { expect(false, "micro refund exists for edit and deletion") }
        }
        do {
            let url = root.appendingPathComponent("micro-unrepresentable-native.json")
            try LedgerPersistence(fileURL: url).save(nativeRefundDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = prefs.set(try JSONEncoder().encode(foreignRefundSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let before = try Data(contentsOf: url)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "1", account: nativeRefundWallet.name, note: "不可表示原账", currency: "USD") + ["ZEROPOST"],
                row(type: "退款", amount: "0.01", account: nativeRefundWallet.name, note: "不可表示到账", currency: "CNY") + ["ZEROPOST"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(!result.canCommit && store.commitCSVImport(result) != nil && (try? Data(contentsOf: url)) == before, "unrepresentable zero USD account posting is rejected in preview without write")
        }
        do {
            var linkedDocument = nativeRefundDoc
            let targetBook = LedgerBook(name: "虚构退款迁移目标", sortOrder: 20)
            linkedDocument.books.append(targetBook)
            var wallet = LedgerAccount(name: "虚构关联英镑钱包", openingBalanceMinor: 1000, bookID: nativeRefundBook, kind: .cash, currencyCode: "GBP", sortOrder: 9)
            wallet.assetValuationRate = "9.00"
            linkedDocument.accounts.append(wallet)
            let url = root.appendingPathComponent("cross-refund-source-lifecycle.json")
            try LedgerPersistence(fileURL: url).save(linkedDocument)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var rates = foreignRefundSettings
            rates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(rates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let data = csv([
                row(type: "支出", amount: "2", account: nativeRefundWallet.name, note: "跨币原账生命周期", currency: "USD") + ["LIFECYCLE"],
                row(type: "退款", amount: "1", account: wallet.name, note: "跨币退款生命周期", currency: "CNY") + ["LIFECYCLE"]
            ], customHeader: header + ["账单ID"])
            let result = await preview(store, data)
            expect(result.canCommit && store.commitCSVImport(result) == nil, "cross-currency linked lifecycle fixture commits")
            let source = store.entries.first { $0.note == "跨币原账生命周期" }!
            let refund = store.entries.first { $0.note == "跨币退款生命周期" }!
            let beforeMove = try Data(contentsOf: url)
            expect(store.batchMoveRecords(entryIDs: [source.id], to: targetBook.id) != nil && (try? Data(contentsOf: url)) == beforeMove && store.balanceMinor(for: wallet.id) == 1011, "cross-currency linked migration rejects without partial write")
            let draft = store.makeDraft(kind: .expense, editing: source.id)
            draft.note = "跨币原账已编辑"
            expect(store.save(draft) == nil && store.entries.first { $0.id == refund.id }?.sourceExpenseID == source.id && store.balanceMinor(for: wallet.id) == 1011, "source note edit preserves linked refund and target balance")
            let beforeInvalid = try Data(contentsOf: url)
            let invalid = store.makeDraft(kind: .expense, editing: source.id)
            invalid.currencyCode = "GBP"; invalid.exchangeRate = "9.00"
            expect(store.save(invalid) != nil && (try? Data(contentsOf: url)) == beforeInvalid, "changing linked source currency rejects without write")
            store.pendingDeleteID = source.id
            store.deletePendingEntry()
            expect(!store.entries.contains { $0.id == source.id || $0.id == refund.id } && store.balanceMinor(for: nativeRefundWallet.id) == 1000 && store.balanceMinor(for: wallet.id) == 1000, "deleting linked source reverses both native postings once")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            expect(!reopened.entries.contains { $0.id == source.id || $0.id == refund.id } && reopened.balanceMinor(for: nativeRefundWallet.id) == 1000 && reopened.balanceMinor(for: wallet.id) == 1000, "source deletion and restored balances survive reopen")
        }
        for changedCurrency in ["USD", "GBP"] {
            let staleURL = root.appendingPathComponent("cross-stale-\(changedCurrency).json")
            try LedgerPersistence(fileURL: staleURL).save(nativeRefundDoc)
            let prefsURL = staleURL.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            var originalRates = foreignRefundSettings
            originalRates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
            _ = prefs.set(try JSONEncoder().encode(originalRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let originalBytes = try Data(contentsOf: staleURL)
            let store = LedgerStore(fileURL: staleURL, preferences: prefs)
            let batch = csv([
                row(type: "支出", amount: "2.00", account: nativeRefundWallet.name, note: "旧汇率原支出", currency: "USD") + ["STALE"],
                row(type: "退款", amount: "1.00", account: "现金", note: "旧汇率退款", currency: "GBP") + ["STALE"]
            ], customHeader: header + ["账单ID"])
            let previewBeforeChange = await preview(store, batch)
            var changed = originalRates
            changed.customCurrencyRates?[changedCurrency] = changedCurrency == "USD" ? "7.30" : "9.10"
            let externalPrefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = externalPrefs.set(try JSONEncoder().encode(changed), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            expect(previewBeforeChange.canCommit && store.commitCSVImport(previewBeforeChange) != nil && (try? Data(contentsOf: staleURL)) == originalBytes, "cross refund rejects changed \(changedCurrency) rate without partial write")
        }
        let fixtureNames = ["03_重复归一ID.csv", "04_外币退款.csv"]
        for (index, name) in fixtureNames.enumerated() {
            let original = fixtureDocument()
            let (isolatedStore, ledgerURL) = try fixture("refund-file-\(index)", original.document)
            let before = try Data(contentsOf: ledgerURL)
            let source = try Data(contentsOf: refundFixtureDirectory.appendingPathComponent(name))
            let result = await preview(isolatedStore, source, name)
            expect(!result.canCommit && !result.errors.isEmpty, "fictional refund fixture \(index) is explicitly rejected")
            expect(isolatedStore.commitCSVImport(result) != nil && (try? Data(contentsOf: ledgerURL)) == before && isolatedStore.entries == original.originalEntries, "fictional refund fixture \(index) leaves ledger and entries unchanged")
        }

        do {
            let base = fixtureDocument()
            let (store, url) = try fixture("refund-symbol-cleaning", base.document)
            let refund = await preview(store, csv([row(type: "退款", amount: "¥-1,234.50", account: "现金", note: "虚构符号退款")]))
            expect(!refund.canCommit && refund.rows.first?.amountMinor == 123450, "refund amount strips original parser's supported currency and separator symbols")
            expect(store.commitCSVImport(refund) != nil && !LedgerStore(fileURL: url).entries.contains { $0.note == "虚构符号退款" }, "cleaning cannot bypass source confirmation")
            let linked = await preview(store, csv([
                row(type: "支出", amount: "10", account: "现金", note: "符号原支出") + ["SYMBOL"],
                row(type: "refund", amount: "$-1.25", account: "现金", note: "符号关联退款") + ["SYMBOL"]
            ], customHeader: header + ["账单ID"]))
            expect(linked.canCommit && linked.stagedEntries.first { $0.kind == .refund }?.amountMinor == 125, "linked English refund uses same symbol cleaning")
            let expense = await preview(store, csv([row(type: "支出", amount: "-1.25", account: "现金", note: "非退款负数")]))
            expect(!expense.canCommit, "refund-specific cleaning does not broaden expense amount parsing")
        }

        let longTagBase = fixtureDocument()
        let (longTagStore, longTagURL) = try fixture("long-tag-boundary", longTagBase.document)
        let sixtyCharacterTag = String(repeating: "账", count: 60)
        let acceptedLongTag = await preview(longTagStore, csv([row(account: "现金", note: "虚构长标签", tags: "#" + sixtyCharacterTag)]))
        expect(acceptedLongTag.canCommit && acceptedLongTag.rows.first?.tagNames == [sixtyCharacterTag], "60-character tag remains intact in row preview")
        expect(longTagStore.commitCSVImport(acceptedLongTag) == nil, "60-character tag imports successfully")
        let reloadedLongTag = LedgerStore(fileURL: longTagURL)
        let importedLongTag = reloadedLongTag.entries.first { $0.note == "虚构长标签" }
        expect(importedLongTag?.tagIDs.count == 1 && reloadedLongTag.tags.contains { $0.id == importedLongTag?.tagIDs.first && $0.name == sixtyCharacterTag }, "60-character tag and reference survive ledger reload")
        let beforeTooLong = try Data(contentsOf: longTagURL)
        let rejectedLongTag = await preview(reloadedLongTag, csv([row(account: "现金", note: "虚构超长标签", tags: "#" + sixtyCharacterTag + "账")]))
        expect(!rejectedLongTag.canCommit && rejectedLongTag.rows.first?.errors.contains(where: { $0.contains("60") }) == true, "61-character tag is rejected in preview")
        expect(reloadedLongTag.commitCSVImport(rejectedLongTag) != nil && (try? Data(contentsOf: longTagURL)) == beforeTooLong, "61-character tag does not write ledger")

        let unlinkedRefundBase = fixtureDocument()
        let (unlinkedRefundStore, unlinkedRefundURL) = try fixture("unlinked-refund-import", unlinkedRefundBase.document)
        let refundFile = refundFixtureDirectory.appendingPathComponent("05_中文退款.csv")
        let refundPreview = await preview(unlinkedRefundStore, try Data(contentsOf: refundFile), "05_中文退款.csv")
        expect(!refundPreview.canSubmitReview && unlinkedRefundStore.commitCSVImport(refundPreview) != nil, "unlinked refund requires explicit confirmation")
        var options = LedgerImportReviewOptions().bound(to: refundPreview)
        options.refundSources[2] = unlinkedRefundBase.originalEntries[0].id
        let bound = await unlinkedRefundStore.reviewImport(data: try Data(contentsOf: refundFile), fileName: "05_中文退款.csv", isWechat: false, options: options)
        expect(unlinkedRefundStore.submitImport(bound) == nil, "explicitly linked Chinese refund imports")
        let refundReload = LedgerStore(fileURL: unlinkedRefundURL)
        let refundEntry = refundReload.entries.first { $0.note == "虚构中文退款" }
        expect(refundEntry?.kind == .refund && refundEntry?.amountMinor == 200 && refundEntry?.sourceExpenseID == unlinkedRefundBase.originalEntries[0].id && refundEntry?.accountID.map { refundReload.balanceMinor(for: $0) } == 200, "linked refund and account balance survive reload")
        let englishRefundData = try Data(contentsOf: refundFixtureDirectory.appendingPathComponent("01_十列未关联.csv"))
        let englishRefundPreview = await preview(refundReload, englishRefundData, "01_十列未关联.csv")
        expect(!englishRefundPreview.canSubmitReview && englishRefundPreview.rows.first?.isRefundCandidate == true, "unlinked English refund requires confirmation")
        let refundReplay = await refundReload.reviewImport(data: try Data(contentsOf: refundFile), fileName: "05_中文退款.csv", isWechat: false, options: options)
        expect(!refundReplay.canCommit && refundReplay.duplicateRowCount == 1, "explicitly linked refund replay requires decision")

        let repeatedAccountBase = fixtureDocument()
        let (repeatedAccountStore, _) = try fixture("repeated-account", repeatedAccountBase.document)
        let repeatedAccountPreview = await preview(repeatedAccountStore, csv([row(note: "账户1"), row(amount: "2", note: "账户2")]))
        expect(repeatedAccountPreview.canCommit && repeatedAccountPreview.newAccountNames == ["实验导入账户FQ"] && repeatedAccountPreview.stagedAccounts.count == 1, "multiple valid rows reuse one planned unknown account")
        expect(repeatedAccountStore.commitCSVImport(repeatedAccountPreview) == nil && repeatedAccountStore.accounts.count == 3, "the repeated unknown account is created once")
        let repeatedAccount = repeatedAccountStore.accounts.first { $0.name == "实验导入账户FQ" }!
        expect(repeatedAccountStore.balanceMinor(for: repeatedAccount.id) == -300, "multiple imported expenses update the new account balance once per row")

        var crossBookBase = fixtureDocument()
        let foreignBook = LedgerBook(name: "另一虚构账本")
        let foreignAccount = LedgerAccount(name: "仅其他账本账户", openingBalanceMinor: 0, bookID: foreignBook.id, kind: .cash, sortOrder: 0)
        crossBookBase.document.books.append(foreignBook)
        crossBookBase.document.accounts.append(foreignAccount)
        let (crossBookStore, _) = try fixture("cross-book-account", crossBookBase.document)
        let crossBookName = await preview(crossBookStore, csv([row(account: foreignAccount.name)]))
        expect(!crossBookName.canCommit && crossBookName.errors.contains(where: { $0.contains("其他账本") }), "an account name owned by another book is not silently reused or duplicated")

        let hiddenBase = fixtureDocument()
        let (hiddenStore, hiddenURL) = try fixture("hidden-account-scope", hiddenBase.document)
        hiddenStore.setAccountHidden(hiddenBase.accountA, hidden: true)
        hiddenStore.setShowsHiddenAccountsAndBills(true)
        let hiddenPreview = await preview(hiddenStore, csv([row(account: "现金", note: "隐藏账户预览")]))
        let hiddenLedgerBytes = try Data(contentsOf: hiddenURL)
        expect(hiddenPreview.canCommit, "an explicitly visible hidden account can be included in a preview")
        hiddenStore.setShowsHiddenAccountsAndBills(false)
        expect(hiddenStore.commitCSVImport(hiddenPreview) != nil && hiddenStore.entries == hiddenBase.originalEntries && (try? Data(contentsOf: hiddenURL)) == hiddenLedgerBytes, "commit rechecks current account visibility after a preference-only change")

        let staleBase = fixtureDocument()
        let (staleStore, _) = try fixture("stale-preview", staleBase.document)
        let stalePreview = await preview(staleStore, csv([row(note: "待提交")]))
        let change = staleStore.makeDraft(kind: .expense)
        change.accountID = staleBase.accountA; change.category = "服饰"; change.amountText = "1"; change.note = "预览后修改"
        expect(staleStore.save(change) == nil, "change the ledger after import preview")
        let staleEntryCount = staleStore.entries.count
        expect(staleStore.commitCSVImport(stalePreview) != nil && staleStore.entries.count == staleEntryCount && staleStore.accounts.count == 2, "a stale preview cannot commit after ledger content changes")

        var staleBookBase = fixtureDocument()
        let secondBook = LedgerBook(name: "另一目标账本")
        staleBookBase.document.books.append(secondBook)
        let (staleBookStore, _) = try fixture("stale-book", staleBookBase.document)
        let wrongBookPreview = await preview(staleBookStore, csv([row(note: "账本锁定")]))
        staleBookStore.selectBook(secondBook.id)
        expect(staleBookStore.commitCSVImport(wrongBookPreview) != nil && staleBookStore.entries.isEmpty, "changing the selected book invalidates a preview")

        let failWriteBase = fixtureDocument()
        let (failWriteStore, failWriteURL) = try fixture("failed-write", failWriteBase.document)
        let failWritePreview = await preview(failWriteStore, csv([row(note: "写失败")]))
        try FileManager.default.removeItem(at: failWriteURL)
        try FileManager.default.createDirectory(at: failWriteURL, withIntermediateDirectories: true)
        expect(failWriteStore.commitCSVImport(failWritePreview) != nil && failWriteStore.entries == failWriteBase.originalEntries && failWriteStore.accounts.count == 2, "a persistence failure publishes neither entries nor planned accounts")

        let maxMoney = "92233720368547758.07"
        let overflowBase = fixtureDocument()
        let (overflowStore, overflowURL) = try fixture("asset-overflow", overflowBase.document)
        let overflowBefore = try Data(contentsOf: overflowURL)
        let overflowPreview = await preview(overflowStore, csv([row(amount: maxMoney, account: "巨大账户甲", note: "最大整数甲"), row(amount: maxMoney, account: "巨大账户乙", note: "最大整数乙")]))
        expect(overflowPreview.canCommit && overflowPreview.newAccountNames.count == 2, "maximum Int64 minor-unit amounts parse without rounding")
        expect(overflowStore.commitCSVImport(overflowPreview) != nil && (try? Data(contentsOf: overflowURL)) == overflowBefore && overflowStore.accounts.count == 2 && overflowStore.entries == overflowBase.originalEntries, "aggregate account overflow rejects the whole import without a partial write")

        let hugeFile = await preview(store, Data(repeating: 0x41, count: LedgerCSVImport.maximumFileBytes + 1))
        expect(!hugeFile.canCommit && hugeFile.errors.first?.contains("5 MiB") == true, "file-size cap is enforced before parsing")
        let hugeCell = Data((csvLine(header) + "\r\n" + csvLine(row(note: String(repeating: "x", count: LedgerCSVImport.maximumFieldBytes + 1)))).utf8)
        let hugeCellPreview = await preview(store, hugeCell)
        expect(!hugeCellPreview.canCommit && hugeCellPreview.errors.first?.contains("16 KiB") == true, "cell-size cap bounds quoted and unquoted data")
        let tooManyRows = csv(Array(repeating: Array(repeating: "", count: 10), count: LedgerCSVImport.maximumRows + 1), bom: false)
        let tooManyPreview = await preview(store, tooManyRows)
        expect(!tooManyPreview.canCommit && tooManyPreview.errors.first?.contains("5000 行") == true, "row-count cap is enforced by the parser")

        print("PASS: \(checks) CSV import checks")
    }
}
