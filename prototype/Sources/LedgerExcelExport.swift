import Foundation
import Darwin

// XLSX is an export for inspection, not a restorable backup.
public enum LedgerExcelExporter {
    private enum Cell { case text(String), money(Int64) }
    private static let xmlHeader = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"

    public static func write(_ ledger: LedgerDocument, to destination: URL) throws {
        guard destination.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        let books = Dictionary(ledger.books.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let accounts = Dictionary(ledger.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let formatter = ISO8601DateFormatter()
        func name(_ id: UUID?, _ table: [UUID: String]) -> String { id.flatMap { table[$0] } ?? "" }
        let entryRows: [[Cell]] = [["流水ID", "账本", "时间（UTC）", "类型", "本位币金额", "原币币种", "账户", "转出账户", "转入账户", "分类", "备注", "手续费", "优惠", "原支出ID", "不计收支", "不计预算", "组合付款明细", "手续费账户", "优惠账户", "报销状态", "已报销金额", "原币金额", "汇率（原币兑本位币）", "原币手续费", "原币优惠"].map(Cell.text)] + ledger.entries.map { e in
            [.text(e.id.uuidString), .text(name(e.bookID, books)), .text(formatter.string(from: e.date)), .text(e.kind.title), .money(e.amountMinor), .text(e.currencyCode), .text(name(e.accountID, accounts)), .text(name(e.fromAccountID, accounts)), .text(name(e.toAccountID, accounts)), .text(e.category), .text(e.note), .money(e.feeMinor), .money(e.discountMinor), .text(e.sourceExpenseID?.uuidString ?? ""), .text(e.excludeFromIncomeExpense ? "是" : "否"), .text(e.excludeFromBudget ? "是" : "否"), .text(e.splitGroupID.map { $0.uuidString + " #" + String((e.splitLineIndex ?? 0) + 1) } ?? ""), .text(name(e.feeAccountID, accounts)), .text(name(e.discountAccountID, accounts)), .text(e.reimbursementStatus.rawValue), .money(e.reimbursementAmountMinor), e.originalAmountMinor.map(Cell.money) ?? .text(""), .text(e.exchangeRate ?? ""),
             e.originalFeeMinor.map(Cell.money) ?? .text(""), e.originalDiscountMinor.map(Cell.money) ?? .text("")]
        }
        let accountRows: [[Cell]] = [["账户ID", "账本", "账户", "类型", "期初金额", "币种", "已隐藏", "已归档"].map(Cell.text)] + ledger.accounts.map { a in
            [.text(a.id.uuidString), .text(name(a.bookID, books)), .text(a.name), .text(a.kind.title), .money(a.openingBalanceMinor), .text(a.currencyCode), .text(a.isHidden ? "是" : "否"), .text(a.isArchived ? "是" : "否")]
        }
        let bookRows: [[Cell]] = [["账本ID", "账本", "币种", "已归档"].map(Cell.text)] + ledger.books.map { b in
            [.text(b.id.uuidString), .text(b.name), .text(b.currencyCode), .text(b.isArchived ? "是" : "否")]
        }
        var entries: [(path: String, data: Data)] = []
        func put(_ path: String, _ content: String) { entries.append((path, Data(content.utf8))) }
        put("[Content_Types].xml", xmlHeader + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" + (1...3).map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined() + "</Types>")
        put("_rels/.rels", xmlHeader + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        put("xl/workbook.xml", xmlHeader + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"流水\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"账户\" sheetId=\"2\" r:id=\"rId2\"/><sheet name=\"账本\" sheetId=\"3\" r:id=\"rId3\"/></sheets></workbook>")
        put("xl/_rels/workbook.xml.rels", xmlHeader + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + (1...3).map { "<Relationship Id=\"rId\($0)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined() + "</Relationships>")
        for (index, rows) in [entryRows, accountRows, bookRows].enumerated() {
            put("xl/worksheets/sheet\(index + 1).xml", try sheet(rows))
        }
        let archive = try LedgerZipArchive.write(entries: entries)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".apollocost-excel-\(UUID().uuidString)")
        let descriptor = temporary.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600)) }
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { try? fm.removeItem(at: temporary) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: archive)
        try handle.close()
        // FileManager.moveItem can overwrite a competing export between its check and rename.
        // Publish the complete file and check for a collision in one filesystem operation.
        let result = temporary.path.withCString { source in
            destination.path.withCString { target in Darwin.renamex_np(source, target, UInt32(RENAME_EXCL)) }
        }
        if result != 0 {
            let code = errno
            if code == EEXIST { throw CocoaError(.fileWriteFileExists) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: destination.path])
        }
    }

    private static func moneyString(_ value: Int64) -> String {
        let amount = value.magnitude
        return "\(value < 0 ? "-" : "")\(amount / 100).\(String(format: "%02llu", amount % 100))"
    }
    private static func sheet(_ rows: [[Cell]]) throws -> String {
        guard rows.count <= 1_048_576 else { throw CocoaError(.fileWriteOutOfSpace) }
        let formattedColumns = max(17, rows.first?.count ?? 0)
        var xml = xmlHeader + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><cols><col min=\"1\" max=\"\(formattedColumns)\" width=\"20\" customWidth=\"1\"/></cols><sheetData>"
        for (index, row) in rows.enumerated() {
            xml += "<row r=\"\(index + 1)\">"
            for (column, cell) in row.enumerated() {
                let reference = "\(String(UnicodeScalar(65 + column)!))\(index + 1)"
                switch cell {
                case .money(let value) where value.magnitude <= 999_999_999_999_999:
                    xml += "<c r=\"\(reference)\"><v>\(moneyString(value))</v></c>"
                case .money(let value):
                    xml += "<c r=\"\(reference)\" t=\"inlineStr\"><is><t>\(moneyString(value))</t></is></c>"
                case .text(let value):
                    guard value.utf16.count <= 32767, value.unicodeScalars.allSatisfy({ $0.value == 9 || $0.value == 10 || $0.value == 13 || (0x20...0xD7FF).contains($0.value) || (0xE000...0xFFFD).contains($0.value) || (0x10000...0x10FFFF).contains($0.value) }) else {
                        throw NSError(domain: "ApolloCost.Excel", code: 1, userInfo: [NSLocalizedDescriptionKey: "文本包含 Excel 不支持的字符或超过单元格长度限制。"])
                    }
                    let escaped = value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                    xml += "<c r=\"\(reference)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escaped)</t></is></c>"
                }
            }
            xml += "</row>"
        }
        let lastColumn = String(UnicodeScalar(65 + (rows.first?.count ?? 1) - 1)!)
        return xml + "</sheetData><autoFilter ref=\"A1:\(lastColumn)\(rows.count)\"/></worksheet>"
    }
}

extension LedgerDocument {
    /// Produces a self-contained export scope using a fixed-point transitive closure
    /// for single-entry exports (closing over split groups, refunds, claim receipts, and adjustments).
    public func scopedForExport(bookID: UUID?, interval: DateInterval?, entryID: UUID?) -> LedgerDocument {
        guard bookID != nil || interval != nil || entryID != nil else { return self }

        let filteredEntries: [LedgerEntry]
        if let entryID {
            let candidates = entries.filter { $0.id == entryID && (bookID == nil || $0.bookID == bookID) }
            if let target = candidates.first {
                let scopedBookID = target.bookID
                let bookEntries = entries.filter { $0.bookID == scopedBookID }
                var relatedIDs: Set<UUID> = [target.id]
                var relatedGroups: Set<UUID> = []
                if let groupID = target.splitGroupID { relatedGroups.insert(groupID) }

                var previousCount = 0
                var previousGroupCount = 0
                while relatedIDs.count != previousCount || relatedGroups.count != previousGroupCount {
                    previousCount = relatedIDs.count
                    previousGroupCount = relatedGroups.count
                    for entry in bookEntries {
                        if relatedIDs.contains(entry.id) {
                            if let groupID = entry.splitGroupID { relatedGroups.insert(groupID) }
                            if let sourceID = entry.sourceExpenseID { relatedIDs.insert(sourceID) }
                            relatedIDs.formUnion(entry.claimSourceIDs)
                            if let adjReceiptID = entry.reimbursementAdjustmentReceiptID {
                                relatedIDs.insert(adjReceiptID)
                            }
                        }
                        if let groupID = entry.splitGroupID, relatedGroups.contains(groupID) {
                            relatedIDs.insert(entry.id)
                        }
                        if let sourceID = entry.sourceExpenseID, relatedIDs.contains(sourceID) {
                            relatedIDs.insert(entry.id)
                        }
                        if !entry.claimSourceIDs.isEmpty && !entry.claimSourceIDs.isDisjoint(with: relatedIDs) {
                            relatedIDs.insert(entry.id)
                            relatedIDs.formUnion(entry.claimSourceIDs)
                        }
                        if let adjID = entry.reimbursementAdjustmentReceiptID, relatedIDs.contains(adjID) {
                            relatedIDs.insert(entry.id)
                        }
                    }
                }
                filteredEntries = bookEntries.filter { relatedIDs.contains($0.id) }
            } else {
                filteredEntries = []
            }
        } else {
            filteredEntries = entries.filter { entry in
                if let bookID, entry.bookID != bookID { return false }
                if let interval {
                    let day = entry.accountingDate
                    return day >= interval.start && day < interval.end
                }
                return true
            }
        }

        var usedBookIDs = Set(filteredEntries.compactMap(\.bookID))
        if let bookID { usedBookIDs.insert(bookID) }
        var usedAccountIDs = Set<UUID>()
        for entry in filteredEntries {
            usedAccountIDs.formUnion(entry.referencedAccountIDs)
        }

        var scoped = self
        scoped.entries = filteredEntries
        scoped.books = usedBookIDs.isEmpty ? books : books.filter { usedBookIDs.contains($0.id) }
        if entryID != nil {
            scoped.accounts = accounts.filter { usedAccountIDs.contains($0.id) }
        } else {
            scoped.accounts = accounts.filter { account in
                usedAccountIDs.contains(account.id) || (bookID == nil || account.bookID == bookID)
            }
        }
        return scoped
    }
}
