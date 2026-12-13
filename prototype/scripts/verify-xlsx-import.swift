import Foundation

@main struct CheckWorkbookImport {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("apollo-xlsx-check-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        let header = ["日期", "类型", "金额", "一级分类", "二级分类", "账户1", "账户2", "备注", "货币", "标签"]
        let spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let ns = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let package = "http://schemas.openxmlformats.org/package/2006/relationships"
        let prefix = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        var document = LedgerDocument.starter()
        let book = document.books[0]
        let other = LedgerBook(name: "工作簿测试乙", createdAt: Date(timeIntervalSince1970: 1_700_000_000), sortOrder: 1)
        document.books.append(other)
        let ledger = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: ledger).save(document)
        let preferences = try LedgerFilePreferences(fileURL: root.appendingPathComponent("preferences.json"))
        guard preferences.set(book.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let store = LedgerStore(fileURL: ledger, preferences: preferences)
        let before = try Data(contentsOf: ledger)
        var checks = 0
        func check(_ ok: @autoclosure () -> Bool, _ label: String) {
            guard ok() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
            checks += 1
        }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--reference-template" {
            let reference = URL(fileURLWithPath: CommandLine.arguments[2])
            let data = try Data(contentsOf: reference)
            let preview = await store.previewCSVImport(data: data, fileName: reference.lastPathComponent)
            check(preview.rows.map(\.rowNumber) == [2, 3, 4] &&
                preview.rows.map(\.amountMinor) == [4_000, 100_000, 100_000],
                "the shipped workbook reaches row validation with its fixed header and numeric amounts")
            check(preview.rows[0].errors.contains { $0.contains("外币") },
                "the foreign example identifies unsupported currency")
            check(preview.rows[1].kind == .income && preview.stagedEntries.contains { !$0.tagIDs.isEmpty },
                "the tagged income example retains its tag in the staged entry")
            check(preview.rows[2].kind == .transfer && preview.stagedEntries.contains { $0.kind == .transfer && $0.fromAccountID != nil && $0.toAccountID != nil },
                "the transfer example retains both account roles")
            check(!preview.canCommit && store.commitCSVImport(preview) != nil,
                "no subset of the shipped example can be committed")
            check((try? Data(contentsOf: ledger)) == before &&
                (try? Data(contentsOf: reference)) == data, "the test preserves the fixture and the synthetic ledger")
            print("PASS: \(checks) installed reference workbook checks")
            return
        }
        func workbook(_ name: String, serial: String = "46341.5", day1904: Bool = false,
                      extraSheet: Bool = false, external: Bool = false, useShared: Bool = true,
                      formula: Bool = false, doctype: Bool = false, extraColumn: Bool = false,
                      prefixHeader: String = "", target: String = "worksheets/fiction.xml", taxonomy: Bool = false,
                      currency: String = "CNY", accountName: String = "工作簿测试账户",
                      kind: String = "支出", toAccount: String = "", extraTags: String = "", linkedRefund: Bool = false, idFirst: Bool = false, refundCurrency: String? = nil, refundAccount: String? = nil) throws -> Data {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let part = folder.appendingPathComponent("xl", isDirectory: true)
            try fm.createDirectory(at: folder.appendingPathComponent("_rels"), withIntermediateDirectories: true)
            for directory in ["_rels", "worksheets"] {
                try fm.createDirectory(at: part.appendingPathComponent(directory), withIntermediateDirectories: true)
            }
            let dateFlag = day1904 ? "true" : "false"
            let bookXML = "<workbook xmlns=\"\(spreadsheet)\" xmlns:r=\"\(ns)\"><workbookPr date1904=\"\(dateFlag)\"/><sheets><sheet name=\"流水\" sheetId=\"1\" r:id=\"sheetKey\"/>"
                + (extraSheet ? "<sheet name=\"乙\" sheetId=\"2\" r:id=\"otherKey\"/>" : "") + "</sheets></workbook>"
            let relXML = "<Relationships xmlns=\"\(package)\"><Relationship Id=\"sheetKey\" Type=\"\(ns)/worksheet\" Target=\"\(target)\""
                + (external ? " TargetMode=\"External\"" : "") + "/>"
                + (useShared ? "<Relationship Id=\"texts\" Type=\"\(ns)/sharedStrings\" Target=\"/xl/sharedStrings.xml\"/>" : "") + "</Relationships>"
            let sharedValues = [prefixHeader + header[0]] + Array(header.dropFirst()) + ["支出", "服饰", "工作簿测试账户", "CNY"]
            let sharedXML = "<sst xmlns=\"\(spreadsheet)\">" + sharedValues.map { "<si><t>\($0)</t></si>" }.joined() + "</sst>"
            func inline(_ column: Character, _ row: Int, _ text: String) -> String {
                "<c r=\"\(column)\(row)\" t=\"inlineStr\"><is><t>\(text)</t></is></c>"
            }
            let heading = zip("ABCDEFGHIJ", sharedValues.prefix(10)).enumerated().map { index, pair in
                useShared ? "<c r=\"\(pair.0)1\" t=\"s\"><v>\(index)</v></c>" : inline(pair.0, 1, pair.1)
            }.joined()
            let cached = formula ? "<f>6+6.34</f><v>12.34</v>" : "<v>12.34</v>"
            let wrong = extraColumn ? "<c r=\"K2\"><v>1</v></c>" : ""
            let idHeading = linkedRefund ? inline("K", 1, "账单ID") : ""
            let idSource = linkedRefund ? inline("K", 2, "900") : ""
            let refundRow = linkedRefund ? "<row r=\"3\"><c r=\"A3\"><v>\(serial)</v></c>" + inline("B", 3, "退款") + "<c r=\"C3\"><v>2</v></c>" + inline("F", 3, refundAccount ?? accountName) + inline("H", 3, "虚构工作簿退款") + inline("I", 3, refundCurrency ?? currency) + inline("K", 3, "900.0") + "</row>" : ""
            var rows = "<row r=\"1\">\(heading)\(idHeading)</row><row r=\"2\"><c r=\"A2\"><v>\(serial)</v></c>"
                + inline("B", 2, kind) + "<c r=\"C2\">\(cached)</c>" + inline("D", 2, "服饰")
                + (taxonomy ? inline("E", 2, "虚构工作簿子类") : "")
                + inline("F", 2, accountName) + (toAccount.isEmpty ? "" : inline("G", 2, toAccount)) + inline("H", 2, "虚构 &amp; 样本") + inline("I", 2, currency)
                + (taxonomy ? inline("J", 2, "#工作簿甲#工作簿乙") : (extraTags.isEmpty ? "" : inline("J", 2, extraTags))) + wrong + idSource + "</row>" + refundRow
            if idFirst {
                let shiftedHeader = ["账单ID"] + header
                let headerCells = zip("ABCDEFGHIJK", shiftedHeader).map { inline($0.0, 1, $0.1) }.joined()
                let expense = inline("A", 2, "777") + "<c r=\"B2\"><v>\(serial)</v></c>" + inline("C", 2, "支出") + "<c r=\"D2\"><v>12.34</v></c>" + inline("E", 2, "服饰") + inline("G", 2, accountName) + inline("I", 2, "前置 ID 支出") + inline("J", 2, "CNY")
                let refund = inline("A", 3, "777.0") + "<c r=\"B3\"><v>\(serial)</v></c>" + inline("C", 3, "退款") + "<c r=\"D3\"><v>2</v></c>" + inline("G", 3, accountName) + inline("I", 3, "前置 ID 退款") + inline("J", 3, "CNY")
                rows = "<row r=\"1\">\(headerCells)</row><row r=\"2\">\(expense)</row><row r=\"3\">\(refund)</row>"
            }
            let sheet = (doctype ? "<!DOCTYPE worksheet [<!ELEMENT worksheet ANY>]>" : "")
                + "<worksheet xmlns=\"\(spreadsheet)\"><sheetData>\(rows)</sheetData></worksheet>"
            for (path, xml) in [("workbook.xml", bookXML), ("_rels/workbook.xml.rels", relXML),
                                ("sharedStrings.xml", sharedXML), ("worksheets/fiction.xml", sheet)] {
                try (prefix + xml).write(to: part.appendingPathComponent(path), atomically: false, encoding: .utf8)
            }
            let types = "http://schemas.openxmlformats.org/package/2006/content-types"
            let mime = "application/vnd.openxmlformats-officedocument.spreadsheetml"
            let contentTypes = "<Types xmlns=\"\(types)\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
                + "<Override PartName=\"/xl/workbook.xml\" ContentType=\"\(mime).sheet.main+xml\"/><Override PartName=\"/xl/worksheets/fiction.xml\" ContentType=\"\(mime).worksheet+xml\"/>"
                + "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"\(mime).sharedStrings+xml\"/></Types>"
            let rootRelationships = "<Relationships xmlns=\"\(package)\"><Relationship Id=\"book\" Type=\"\(ns)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
            try (prefix + contentTypes).write(to: folder.appendingPathComponent("[Content_Types].xml"), atomically: false, encoding: .utf8)
            try (prefix + rootRelationships).write(to: folder.appendingPathComponent("_rels/.rels"), atomically: false, encoding: .utf8)
            let destination = folder.appendingPathComponent("样本.xlsx")
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.currentDirectoryURL = folder
            zip.arguments = ["-q", "-r", destination.path, "[Content_Types].xml", "_rels", "xl"]
            try zip.run()
            zip.waitUntilExit()
            guard zip.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
            return try Data(contentsOf: destination)
        }

        let linkedURL = root.appendingPathComponent("linked-workbook-ledger.json")
        try LedgerPersistence(fileURL: linkedURL).save(document)
        let linkedStore = LedgerStore(fileURL: linkedURL)
        let linkedPreview = await linkedStore.previewCSVImport(data: try workbook("linked-refund", linkedRefund: true), fileName: "虚构关联退款.xlsx")
        let source = linkedPreview.stagedEntries.first { $0.kind == .expense }
        check(linkedPreview.canCommit && linkedPreview.stagedEntries.first { $0.kind == .refund }?.sourceExpenseID == source?.id && linkedPreview.rows.last?.sourceRowNumber == 2, "11-column workbook previews linked refund")
        check(linkedStore.commitCSVImport(linkedPreview) == nil, "11-column workbook commits linked batch")
        let linkedReload = LedgerStore(fileURL: linkedURL)
        check(linkedReload.entries.contains { $0.kind == .refund && $0.sourceExpenseID == source?.id && $0.amountMinor == 200 }, "workbook refund link survives reload")

        let firstColumnPreview = await linkedStore.previewCSVImport(data: try workbook("linked-id-first", idFirst: true), fileName: "虚构前置账单ID.xlsx")
        check(firstColumnPreview.canCommit && firstColumnPreview.rows.first?.date != nil && firstColumnPreview.rows.last?.sourceRowNumber == 2, "bill ID before numeric date preserves date parsing and association")

        let valid = try workbook("valid")
        if CommandLine.arguments.count > 1 {
            let native = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try fm.createDirectory(at: native, withIntermediateDirectories: true)
            try valid.write(to: native.appendingPathComponent("虚构账单.xlsx"))
            try workbook("native-formula", formula: true).write(to: native.appendingPathComponent("虚构含公式.xlsx"))
            try before.write(to: native.appendingPathComponent("ledger.json"))
            try Data(contentsOf: root.appendingPathComponent("preferences.json")).write(to: native.appendingPathComponent("preferences.json"))
        }
        func preview(_ contents: Data, _ name: String = "样本.xlsx") async -> LedgerCSVImportPreview {
            await store.previewCSVImport(data: contents, fileName: name)
        }

        var live = await preview(valid)
        if !live.canCommit { print("Preview errors:", live.errors) }
        check(live.canCommit && live.bookID == book.id && live.rows.count == 1, "workbook previews a single row in the chosen book")
        check(live.rows.first?.amountMinor == 1_234 && live.rows.first?.note == "虚构 & 样本", "exact minor units and escaped text")
        let expectedDate = LedgerCSVImport.ordinaryDateFormatter(timeZoneID: TimeZone.current.identifier)
            .date(from: "2026年11月15日 12:00:00")
        check(live.rows.first?.date == expectedDate, "Excel numeric date is decoded in local time")
        let alternate = await preview(try workbook("alternate", serial: "44879.5", day1904: true, useShared: false))
        check(alternate.canCommit && alternate.rows.first?.date == expectedDate, "1904 date system and inline header")
        let blankCurrency = await preview(try workbook("blank-currency", currency: ""))
        let lowerCurrency = await preview(try workbook("lower-currency", currency: "cny"))
        check(blankCurrency.canCommit && blankCurrency.stagedEntries.first?.currencyCode == "CNY" && lowerCurrency.canCommit && lowerCurrency.stagedEntries.first?.currencyCode == "CNY", "workbook normalizes blank and lowercase CNY currency")
        let unlinkedRefundWorkbook = await preview(try workbook("unlinked-refund", kind: "退款"))
        check(!unlinkedRefundWorkbook.canSubmitReview && unlinkedRefundWorkbook.rows.first?.isRefundCandidate == true, "unlinked refund requires explicit source")
        let formula = await preview(try workbook("formula", formula: true))
        check(!formula.canCommit && formula.errors.contains { $0.contains("公式") }, "cached formula still rejected")
        let multi = await preview(try workbook("multi", extraSheet: true))
        check(!multi.canCommit && multi.errors.contains { $0.contains("一张") }, "multiple sheets explicitly refused")
        let external = await preview(try workbook("external", external: true))
        check(!external.canCommit && external.errors.contains { $0.contains("引用无效") }, "external worksheet reference is rejected")
        let shifted = await preview(try workbook("shifted", prefixHeader: "不匹配"))
        check(!shifted.canCommit && shifted.errors.contains { $0.contains("表头") }, "workbook uses shared template validation")
        let badColumn = await preview(try workbook("column", extraColumn: true))
        check(!badColumn.canCommit && badColumn.errors.contains { $0.contains("模板外") }, "data beyond the template is not silently dropped")
        let dtd = await preview(try workbook("dtd", doctype: true))
        check(!dtd.canCommit, "XML document type declarations are rejected")
        let invalidDate = await preview(try workbook("invalid-day", serial: "60.5"))
        check(!invalidDate.canCommit && invalidDate.errors.contains { $0.contains("1900") }, "nonexistent date cannot be imported")
        let corrupt = await preview(Data("not a workbook".utf8))
        check(!corrupt.canCommit, "corrupt workbook is rejected")
        let legacy = await preview(valid, "legacy.xls")
        check(!legacy.canCommit && legacy.errors.contains { $0.contains("CSV 或 XLSX") }, "legacy XLS is not accepted by extension")
        check((try? Data(contentsOf: ledger)) == before, "all previews are read-only")
        check(store.commitCSVImport(live) != nil, "changing files invalidates the earlier confirmation")
        live = await preview(valid)
        check(store.commitCSVImport(live) == nil, "workbook commits via ordinary import")
        let savedHistory = try LedgerPersistence(fileURL: ledger).loadOrSeed(allowSeeding: false).importHistory ?? []
        check(savedHistory.count == 1 && savedHistory[0].sourceType == "xlsx" && savedHistory[0].fileName == live.fileName && savedHistory[0].bookID == book.id && savedHistory[0].entryIDs == live.stagedEntries.map(\.id), "XLSX import persists exact source and transaction history")
        let reopened = LedgerStore(fileURL: ledger, preferences: preferences)
        check(reopened.importHistory == savedHistory && reopened.entries.contains { $0.id == savedHistory[0].entryIDs[0] }, "XLSX history and its transaction survive reopening")
        check(store.entries.filter { $0.note == "虚构 & 样本" }.map(\.amountMinor) == [1_234], "one exact transaction")
        let taxonomy = await preview(try workbook("taxonomy", taxonomy: true))
        check(taxonomy.canCommit && taxonomy.stagedCategories.map(\.name) == ["虚构工作簿子类"] && Set(taxonomy.stagedTags.map(\.name)) == Set(["工作簿甲", "工作簿乙"]), "workbook stages child category and tags")
        check(store.commitCSVImport(taxonomy) == nil && store.entries.contains { entry in entry.tagIDs.count == 2 && store.categories.contains { $0.id == entry.categoryID && $0.name == "虚构工作簿子类" } }, "workbook commits child category and both tags")
        let replay = await preview(valid)
        check(!replay.canCommit && replay.duplicateRowCount == 1, "replay cannot duplicate a transaction")
        let csv = "日期,类型,金额,一级分类,二级分类,账户1,账户2,备注,货币,标签\r\n2026年11月15日 12:00:00,支出,12.34,服饰,,工作簿测试账户,,虚构 & 样本,CNY,\r\n"
        let otherFormat = await preview(Data(csv.utf8), "同一笔.csv")
        check(!otherFormat.canCommit && otherFormat.duplicateRowCount == 1, "same transaction is detected across spreadsheet and CSV")
        var rateSettings = LedgerLocalPreferenceSnapshot.RecordValues()
        rateSettings.customCurrencyRates = ["USD": "7.20"]
        _ = preferences.set(try JSONEncoder().encode(rateSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let foreignWorkbook = await preview(try workbook("foreign-usd", currency: "USD"))
        check(foreignWorkbook.canCommit && foreignWorkbook.stagedEntries.first?.originalAmountMinor == 1234 &&
              foreignWorkbook.stagedEntries.first?.amountMinor == 8885 && foreignWorkbook.stagedEntries.first?.exchangeRate == "7.20",
              "workbook captures foreign original and converted amounts at the local rate")
        check(store.commitCSVImport(foreignWorkbook) == nil, "foreign workbook commits atomically")
        var nativeDoc = LedgerDocument.starter()
        let nativeBookID = nativeDoc.books[0].id
        var nativeWallet = LedgerAccount(name: "工作簿美元钱包", openingBalanceMinor: 2000, bookID: nativeBookID,
                                         kind: .cash, currencyCode: "USD", sortOrder: 3)
        nativeWallet.assetValuationRate = "7.20"
        nativeDoc.accounts.append(nativeWallet)
        let nativeLedger = root.appendingPathComponent("native-ledger.json")
        try LedgerPersistence(fileURL: nativeLedger).save(nativeDoc)
        let nativePreferences = try LedgerFilePreferences(fileURL: root.appendingPathComponent("native-preferences.json"))
        _ = nativePreferences.set(nativeBookID.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let nativeStore = LedgerStore(fileURL: nativeLedger, preferences: nativePreferences)
        let linkedNativeURL = root.appendingPathComponent("linked-native-ledger.json")
        try LedgerPersistence(fileURL: linkedNativeURL).save(nativeDoc)
        let linkedNativePrefs = try LedgerFilePreferences(fileURL: root.appendingPathComponent("linked-native-preferences.json"))
        _ = linkedNativePrefs.set(nativeBookID.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let linkedNativeStore = LedgerStore(fileURL: linkedNativeURL, preferences: linkedNativePrefs)
        let linkedNativeWorkbook = await linkedNativeStore.previewCSVImport(data: try workbook("linked-native", currency: "USD", accountName: nativeWallet.name, linkedRefund: true), fileName: "虚构美元退款.xlsx")
        check(linkedNativeWorkbook.canCommit && linkedNativeWorkbook.stagedEntries.first { $0.kind == .refund }?.originalAmountMinor == 200, "workbook previews linked native USD refund")
        check(linkedNativeStore.commitCSVImport(linkedNativeWorkbook) == nil && linkedNativeStore.balanceMinor(for: nativeWallet.id) == 966, "workbook posts expense and refund in original USD")
        let linkedNativeReload = LedgerStore(fileURL: linkedNativeURL, preferences: try LedgerFilePreferences(fileURL: root.appendingPathComponent("linked-native-preferences.json")))
        check(linkedNativeReload.balanceMinor(for: nativeWallet.id) == 966 && linkedNativeReload.entries.contains { $0.kind == .refund && $0.originalAmountMinor == 200 }, "native workbook refund and USD balance survive reload")
        do {
            let url = root.appendingPathComponent("cny-source-native-refund-workbook.json")
            try LedgerPersistence(fileURL: url).save(nativeDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = prefs.set(try JSONEncoder().encode(rateSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let workbookData = try workbook("cny-source-native-refund", currency: "CNY", accountName: "现金", linkedRefund: true, refundCurrency: "USD", refundAccount: nativeWallet.name)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let cash = store.accounts.first { $0.name == "现金" }!.id
            let beforeCash = store.balanceMinor(for: cash)
            let result = await store.previewCSVImport(data: workbookData, fileName: "虚构人民币原账美元退款.xlsx")
            check(result.canCommit && result.rows.last?.refundAccountCurrencyCode == "USD" && result.rows.last?.refundAccountAmountMinor == 200, "CNY source XLSX previews USD 2 native refund")
            check(store.commitCSVImport(result) == nil && store.balanceMinor(for: nativeWallet.id) == 2200 && store.balanceMinor(for: cash) == beforeCash - 1234, "CNY source XLSX commits both account postings")
            let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
            let refund = reopened.entries.first { $0.kind == .refund }
            check(refund?.importedRefundFX?.sourceAmountMinor == 200 && reopened.balanceMinor(for: nativeWallet.id) == 2200, "native refund XLSX snapshot and USD balance survive reload")
            let replay = await reopened.previewCSVImport(data: workbookData, fileName: "虚构人民币原账美元退款.xlsx")
            check(!replay.canCommit && replay.duplicateRowCount == 2, "native refund XLSX replay is blocked")

            let staleURL = root.appendingPathComponent("cny-source-native-refund-stale.json")
            try LedgerPersistence(fileURL: staleURL).save(nativeDoc)
            let stalePrefsURL = staleURL.deletingPathExtension().appendingPathExtension("preferences.json")
            let stalePrefs = try LedgerFilePreferences(fileURL: stalePrefsURL)
            _ = stalePrefs.set(try JSONEncoder().encode(rateSettings), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let staleStore = LedgerStore(fileURL: staleURL, preferences: stalePrefs)
            let stalePreview = await staleStore.previewCSVImport(data: workbookData, fileName: "虚构人民币原账美元退款.xlsx")
            let bytes = try Data(contentsOf: staleURL)
            var changedRates = rateSettings
            changedRates.customCurrencyRates = ["USD": "8.00"]
            let external = try LedgerFilePreferences(fileURL: stalePrefsURL)
            _ = external.set(try JSONEncoder().encode(changedRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            check(stalePreview.canCommit && staleStore.commitCSVImport(stalePreview) != nil && (try? Data(contentsOf: staleURL)) == bytes, "native refund XLSX rejects stale rate without writing")
        }

        var thirdWorkbookDoc = nativeDoc
        var gbpWallet = LedgerAccount(name: "工作簿英镑钱包", openingBalanceMinor: 1000, bookID: nativeBookID, kind: .cash, currencyCode: "GBP", sortOrder: 4)
        gbpWallet.assetValuationRate = "9.00"
        thirdWorkbookDoc.accounts.append(gbpWallet)
        let thirdWorkbookURL = root.appendingPathComponent("third-refund-workbook.json")
        try LedgerPersistence(fileURL: thirdWorkbookURL).save(thirdWorkbookDoc)
        let thirdWorkbookPrefs = try LedgerFilePreferences(fileURL: thirdWorkbookURL.deletingPathExtension().appendingPathExtension("preferences.json"))
        var thirdRates = rateSettings
        thirdRates.customCurrencyRates = ["USD": "7.20", "GBP": "9.00"]
        _ = thirdWorkbookPrefs.set(try JSONEncoder().encode(thirdRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let thirdWorkbookStore = LedgerStore(fileURL: thirdWorkbookURL, preferences: thirdWorkbookPrefs)
        let thirdWorkbookData = try workbook("third-currency-linked", currency: "USD", accountName: nativeWallet.name, linkedRefund: true, refundCurrency: "CNY", refundAccount: gbpWallet.name)
        let thirdWorkbook = await thirdWorkbookStore.previewCSVImport(data: thirdWorkbookData, fileName: "虚构第三币退款.xlsx")
        check(thirdWorkbook.canCommit && thirdWorkbook.stagedEntries.first { $0.kind == .refund }?.thirdCurrencyRefundPosting?.roundedAccountMinor == 22, "cross-currency XLSX previews third-currency refund snapshot")
        check(thirdWorkbookStore.commitCSVImport(thirdWorkbook) == nil && thirdWorkbookStore.balanceMinor(for: nativeWallet.id) == 766 && thirdWorkbookStore.balanceMinor(for: gbpWallet.id) == 1022, "cross-currency XLSX commits native account balances")
        let thirdWorkbookReload = LedgerStore(fileURL: thirdWorkbookURL, preferences: try LedgerFilePreferences(fileURL: thirdWorkbookURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        check(thirdWorkbookReload.balanceMinor(for: gbpWallet.id) == 1022 && thirdWorkbookReload.entries.first { $0.kind == .refund }?.thirdCurrencyRefundPosting?.roundedAccountMinor == 22, "cross-currency XLSX snapshot and balance survive reopen")
        do {
            let url = root.appendingPathComponent("cny-source-third-account-xlsx.json")
            try LedgerPersistence(fileURL: url).save(thirdWorkbookDoc)
            let prefsURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
            let prefs = try LedgerFilePreferences(fileURL: prefsURL)
            _ = prefs.set(try JSONEncoder().encode(thirdRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let data = try workbook("cny-source-third-account-xlsx", currency: "CNY", accountName: "现金", linkedRefund: true, refundCurrency: "USD", refundAccount: gbpWallet.name)
            let store = LedgerStore(fileURL: url, preferences: prefs)
            let cash = store.accounts.first { $0.name == "现金" }!.id
            let cashBefore = store.balanceMinor(for: cash)
            let result = await store.previewCSVImport(data: data, fileName: "虚构人民币原账三币退款.xlsx")
            check(result.canCommit && result.rows.last?.refundAccountCurrencyCode == "GBP" && result.rows.last?.refundAccountAmountMinor == 160, "CNY source USD refund XLSX previews GBP 1.60")
            check(store.commitCSVImport(result) == nil && store.balanceMinor(for: cash) == cashBefore - 1234 && store.balanceMinor(for: gbpWallet.id) == 1160, "CNY source third-account XLSX posts both accounts")
            let backupURL = root.appendingPathComponent("cny-source-third-account-xlsx-backup.json")
            check(store.exportBackup(to: backupURL) == nil, "CNY source third-account XLSX exports backup")
            let restoredDirectory = root.appendingPathComponent("cny-source-third-account-xlsx-restored", isDirectory: true)
            try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoredDirectory)
            let restoredURL = restoredDirectory.appendingPathComponent("ledger.json")
            let restoredPrefs = try LedgerFilePreferences(fileURL: restoredURL.deletingPathExtension().appendingPathExtension("preferences.json"))
            _ = restoredPrefs.set(try JSONEncoder().encode(thirdRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            let restored = LedgerStore(fileURL: restoredURL, preferences: restoredPrefs)
            let refund = restored.entries.first { $0.kind == .refund }
            check(refund?.importedRefundFX?.sourceAmountMinor == 200 && refund?.thirdCurrencyRefundPosting?.roundedAccountMinor == 160 && restored.balanceMinor(for: gbpWallet.id) == 1160, "CNY source third-account XLSX restore preserves snapshots and balance")
            let replay = await restored.previewCSVImport(data: data, fileName: "虚构人民币原账三币退款.xlsx")
            let restoredBefore = try Data(contentsOf: restoredURL)
            check(!replay.canCommit && replay.duplicateRowCount == 2 && restored.commitCSVImport(replay) != nil && (try? Data(contentsOf: restoredURL)) == restoredBefore, "restored CNY source third-account XLSX replay rejects without writing")
        }

        var changedWorkbookRates = thirdRates
        changedWorkbookRates.customCurrencyRates?["USD"] = "2.00"
        let changedWorkbookPrefs = try LedgerFilePreferences(fileURL: thirdWorkbookURL.deletingPathExtension().appendingPathExtension("preferences.json"))
        _ = changedWorkbookPrefs.set(try JSONEncoder().encode(changedWorkbookRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let repricedWorkbookStore = LedgerStore(fileURL: thirdWorkbookURL, preferences: try LedgerFilePreferences(fileURL: thirdWorkbookURL.deletingPathExtension().appendingPathExtension("preferences.json")))
        let repricedWorkbook = await repricedWorkbookStore.previewCSVImport(data: thirdWorkbookData, fileName: "虚构第三币退款.xlsx")
        check(!repricedWorkbook.canCommit && repricedWorkbook.duplicateRowCount == 2, "XLSX expense and refund remain duplicates after target rate changes")
        let conflictURL = root.appendingPathComponent("third-refund-conflict.json")
        try LedgerPersistence(fileURL: conflictURL).save(thirdWorkbookDoc)
        let conflictPrefsURL = conflictURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let conflictPrefs = try LedgerFilePreferences(fileURL: conflictPrefsURL)
        _ = conflictPrefs.set(try JSONEncoder().encode(thirdRates), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        let loser = LedgerStore(fileURL: conflictURL, preferences: conflictPrefs)
        let stalePreview = await loser.previewCSVImport(data: try workbook("third-currency-conflict", currency: "USD", accountName: nativeWallet.name, linkedRefund: true, refundCurrency: "CNY", refundAccount: gbpWallet.name), fileName: "虚构冲突退款.xlsx")
        let winner = LedgerStore(fileURL: conflictURL, preferences: try LedgerFilePreferences(fileURL: conflictPrefsURL))
        let winnerDraft = winner.makeDraft(kind: .expense)
        winnerDraft.accountID = winner.accounts.first { $0.name == "现金" }!.id
        winnerDraft.category = "服饰"; winnerDraft.amountText = "1"; winnerDraft.note = "虚构并发更新"
        check(stalePreview.canCommit && winner.save(winnerDraft) == nil, "independent session writes after third-currency XLSX preview")
        let winnerBytes = try Data(contentsOf: conflictURL)
        check(loser.commitCSVImport(stalePreview) != nil && (try? Data(contentsOf: conflictURL)) == winnerBytes && loser.balanceMinor(for: gbpWallet.id) == 1000, "stale third-currency XLSX cannot overwrite concurrent ledger update")
        let nativeWorkbook = await nativeStore.previewCSVImport(data: try workbook("foreign-native", currency: "USD", accountName: nativeWallet.name), fileName: "虚构.xlsx")
        check(nativeWorkbook.canCommit && nativeWorkbook.stagedEntries.first?.originalAmountMinor == 1234 &&
              nativeWorkbook.stagedEntries.first?.amountMinor == 8885, "foreign-account workbook keeps original and base amounts")
        check(nativeStore.commitCSVImport(nativeWorkbook) == nil && nativeStore.balanceMinor(for: nativeWallet.id) == 766,
              "foreign-account workbook updates the original-currency balance")
        let baseAccount = nativeStore.accounts.first { $0.name == "现金" }!
        let baseBefore = nativeStore.balanceMinor(for: baseAccount.id)
        let crossWorkbook = await nativeStore.previewCSVImport(data: try workbook("cross-transfer", currency: "USD", accountName: nativeWallet.name, kind: "转账", toAccount: "现金", extraTags: "#工作簿转账标签"), fileName: "虚构跨币种.xlsx")
        check(crossWorkbook.canCommit && crossWorkbook.stagedEntries.first?.foreignTransfer?.destinationAmountMinor == 8885 && crossWorkbook.stagedTags.map(\.name) == ["工作簿转账标签"],
              "workbook previews the converted cross-currency destination and tag")
        check(nativeStore.commitCSVImport(crossWorkbook) == nil && nativeStore.balanceMinor(for: nativeWallet.id) == -468 && nativeStore.balanceMinor(for: baseAccount.id) == baseBefore + 8885,
              "cross-currency workbook updates both native account balances")
        check(nativeStore.entries.contains { $0.kind == .transfer && $0.tagIDs.contains { id in nativeStore.tags.contains { $0.id == id && $0.name == "工作簿转账标签" } } },
              "cross-currency workbook retains the tag reference")
        var creditDoc = LedgerDocument.starter()
        let creditBookID = creditDoc.books[0].id
        var creditSource = LedgerAccount(name: "工作簿港币钱包", openingBalanceMinor: 2000, bookID: creditBookID, kind: .cash, currencyCode: "HKD", sortOrder: 3)
        creditSource.assetValuationRate = "0.80"
        var creditCard = LedgerAccount(name: "工作簿信用卡", openingBalanceMinor: -10000, bookID: creditBookID, kind: .credit, sortOrder: 4)
        creditCard.typeIdentifier = "信用卡"; creditCard.creditLimitMinor = 100000
        creditDoc.accounts.append(contentsOf: [creditSource, creditCard])
        let creditLedger = root.appendingPathComponent("credit-workbook-ledger.json")
        try LedgerPersistence(fileURL: creditLedger).save(creditDoc)
        let creditPreferences = try LedgerFilePreferences(fileURL: root.appendingPathComponent("credit-workbook-preferences.json"))
        _ = creditPreferences.set(creditBookID.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let creditStore = LedgerStore(fileURL: creditLedger, preferences: creditPreferences)
        let creditWorkbook = await creditStore.previewCSVImport(data: try workbook("credit-transfer", currency: "CNY", accountName: creditSource.name, kind: "转账", toAccount: creditCard.name), fileName: "虚构信用还款.xlsx")
        check(creditWorkbook.canCommit && creditWorkbook.rows.first?.sourceAmountMinor == 1543 && creditWorkbook.rows.first?.sourceCurrencyCode == "HKD",
              "workbook previews the CNY-priced repayment native source")
        check(creditStore.commitCSVImport(creditWorkbook) == nil && creditStore.balanceMinor(for: creditSource.id) == 457 && creditStore.balanceMinor(for: creditCard.id) == -8766,
              "workbook posts the rounded HKD source and exact CNY credit amounts")
        let externalWorkbook = await preview(try workbook("external-transfer", kind: "转账"))
        let workbookAccount = store.accounts.first { $0.name == "工作簿测试账户" }!
        let workbookBalanceBefore = store.balanceMinor(for: workbookAccount.id)
        check(externalWorkbook.canCommit && externalWorkbook.stagedEntries.first?.fromAccountID == workbookAccount.id &&
              externalWorkbook.stagedEntries.first?.toAccountID == nil, "workbook retains its external destination")
        check(store.commitCSVImport(externalWorkbook) == nil && store.balanceMinor(for: workbookAccount.id) == workbookBalanceBefore - 1234,
              "workbook external transfer posts once to the local account")
        let saved = try LedgerPersistence(fileURL: ledger).loadOrSeed(allowSeeding: false)
        check(saved.books.first { $0.id == other.id } == other && !saved.entries.contains { $0.bookID == other.id }, "second book is unaffected")
        print("PASS: \(checks) isolated XLSX checks")
    }
}
