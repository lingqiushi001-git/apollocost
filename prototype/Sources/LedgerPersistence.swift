import CryptoKit
import Darwin
import Foundation

enum LedgerImportedRefundSnapshots {
    static func usesNativeAccount(_ entry: LedgerEntry, accounts: [LedgerAccount]) -> Bool {
        guard entry.importedRefundFX != nil, let accountID = entry.accountID,
              let account = accounts.first(where: { $0.id == accountID }) else { return false }
        return account.currencyCode != "CNY"
    }

    static func validate(_ document: LedgerDocument) throws {
        for entry in document.entries {
            if let cross = entry.crossCurrencyRefund {
                guard document.schemaVersion >= LedgerDocument.crossCurrencyRefundSchemaVersion,
                      cross.isValid(supportedCurrencies: LedgerCurrency.codes),
                      (cross.roundedTargetMinor > 0 || document.schemaVersion >= LedgerDocument.microRefundSchemaVersion),
                      entry.kind == .refund, entry.importedRefundFX == nil,
                      entry.currencyCode == cross.targetCurrency, entry.currencyCode != "CNY",
                      entry.exchangeRate == cross.targetRateToCNY,
                      entry.originalAmountMinor == cross.roundedTargetMinor,
                      entry.amountMinor == cross.baseMinor,
                      let sourceID = entry.sourceExpenseID,
                      document.entries.filter({ $0.id == sourceID && $0.bookID == entry.bookID && $0.kind == .expense && $0.currencyCode == cross.targetCurrency }).count == 1,
                      let accountID = entry.accountID,
                      document.accounts.contains(where: { account in
                          guard account.id == accountID else { return false }
                          if let posting = entry.thirdCurrencyRefundPosting {
                              return account.currencyCode == posting.accountCurrency && account.kind != .credit && account.kind != .loan
                          }
                          return account.currencyCode == "CNY" || (account.currencyCode == cross.targetCurrency && account.kind != .credit && account.kind != .loan)
                      }),
                      entry.thirdCurrencyRefundPosting.map({ document.schemaVersion >= LedgerDocument.thirdCurrencyRefundSchemaVersion && $0.isValid(refund: cross, supportedCurrencies: LedgerCurrency.codes) }) ?? true else {
                    throw NSError(domain: "ApolloCost.CrossCurrencyRefund", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "跨币种退款快照、原账或到账账户无效。"])
                }
            }
            if entry.thirdCurrencyRefundPosting != nil && entry.crossCurrencyRefund == nil &&
               (entry.importedRefundFX == nil || document.schemaVersion < LedgerDocument.cnyThirdCurrencyRefundSchemaVersion) {
                throw NSError(domain: "ApolloCost.CrossCurrencyRefund", code: 2, userInfo: [NSLocalizedDescriptionKey: "缺少跨币种退款快照。"])
            }
            if entry.kind == .refund, entry.currencyCode != "CNY",
               let accountID = entry.accountID,
               let account = document.accounts.first(where: { $0.id == accountID }), account.currencyCode != "CNY" {
                guard document.schemaVersion >= LedgerDocument.importedRefundFXSchemaVersion,
                      (account.currencyCode == entry.currencyCode || account.currencyCode == entry.thirdCurrencyRefundPosting?.accountCurrency),
                      LedgerAccountValuation.nativeOrdinaryAmount(entry, account: account) != nil,
                      let sourceID = entry.sourceExpenseID,
                      document.entries.filter({ $0.id == sourceID && $0.bookID == entry.bookID && $0.kind == .expense && $0.currencyCode == entry.currencyCode }).count == 1 else {
                    throw NSError(domain: "ApolloCost.ImportedRefundFX", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "外币退款的原账或原币账户关联无效。"])
                }
            }
            guard let snapshot = entry.importedRefundFX else { continue }
            guard document.schemaVersion >= LedgerDocument.importedRefundFXSchemaVersion,
                  entry.kind == .refund, entry.currencyCode == "CNY", entry.exchangeRate == nil,
                  entry.originalAmountMinor == nil, snapshot.sourceCurrencyCode != "CNY",
                  LedgerCurrency.codes.contains(snapshot.sourceCurrencyCode), snapshot.sourceAmountMinor > 0,
                  LedgerCurrency.convert(snapshot.sourceAmountMinor, rate: snapshot.rateToCNY) == entry.amountMinor,
                  let sourceID = entry.sourceExpenseID,
                  document.entries.filter({ $0.id == sourceID && $0.bookID == entry.bookID && $0.kind == .expense && $0.currencyCode == "CNY" }).count == 1,
                  let accountID = entry.accountID,
                  document.accounts.contains(where: { account in
                      guard account.id == accountID else { return false }
                      if account.currencyCode == "CNY" { return entry.thirdCurrencyRefundPosting == nil }
                      guard document.schemaVersion >= LedgerDocument.nativeImportedRefundSchemaVersion,
                            account.kind != .credit, account.kind != .loan else { return false }
                      if let posting = entry.thirdCurrencyRefundPosting {
                          guard document.schemaVersion >= LedgerDocument.cnyThirdCurrencyRefundSchemaVersion,
                                account.currencyCode == posting.accountCurrency,
                                let conversion = snapshot.conversionToCNY,
                                posting.isValid(refund: conversion, supportedCurrencies: LedgerCurrency.codes) else { return false }
                      } else if account.currencyCode != snapshot.sourceCurrencyCode { return false }
                      return LedgerAccountValuation.nativeOrdinaryAmount(entry, account: account) != nil
                  }) else {
                throw NSError(domain: "ApolloCost.ImportedRefundFX", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "导入退款的原币、汇率或关联账单无效。"])
            }
        }
    }
}

enum LedgerRetainedAccountPostings {
    static func validate(_ document: LedgerDocument) throws {
        let accounts = Set(document.accounts.map(\.id))
        let books = Set(document.books.map(\.id))
        for entry in document.entries {
            guard let ids = entry.retainedAccountPostingIDs else { continue }
            let retained = Set(ids)
            guard document.schemaVersion >= LedgerDocument.retainedAccountPostingSchemaVersion,
                  entry.bookID.map(books.contains) == true,
                  !ids.isEmpty, retained.count == ids.count,
                  retained.isSubset(of: entry.referencedAccountIDs),
                  retained.isSubset(of: accounts) else {
                throw NSError(domain: "ApolloCost.RetainedAccountPostings", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "迁移账单的原账户关联无效。"])
            }
        }
    }
}

/// Ledger-wide identity boundary for externally requested ordinary entries.
/// Requests may be reused after their entry is deleted; no tombstones are kept.
enum LedgerExternalEntryMarkers {
    static func validate(_ document: LedgerDocument) throws {
        var requestIDs = Set<UUID>()
        let entryIDCounts = Dictionary(document.entries.map { ($0.id, 1) }, uniquingKeysWith: +)
        for entry in document.entries {
            guard let requestID = entry.externalRequestID else { continue }
            guard document.schemaVersion >= 18 else {
                throw invalid("外部记账请求标识需要账本版本 18 或更高版本。")
            }
            guard requestIDs.insert(requestID).inserted, entryIDCounts[entry.id] == 1 else {
                throw invalid("外部记账请求标识已存在，不能重复生成账单。")
            }
            guard [.expense, .income, .transfer].contains(entry.kind),
                  entry.installmentPlanID == nil, entry.installmentTermID == nil, entry.installmentComponent == nil,
                  !entry.isRecurringOwned, entry.relatedLoanAccountID == nil,
                  entry.sourceExpenseID == nil, entry.reimbursementAdjustmentReceiptID == nil,
                  entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil,
                  entry.currencyCode == "CNY", entry.foreignTransfer == nil,
                  entry.originalAmountMinor == nil, entry.originalFeeMinor == nil, entry.originalDiscountMinor == nil,
                  entry.exchangeRate == nil,
                  let bookID = entry.bookID,
                  document.books.contains(where: { $0.id == bookID && $0.currencyCode == "CNY" }) else {
                throw invalid("外部记账请求标识只能用于人民币普通支出、收入或转账。")
            }
            if let categoryID = entry.categoryID {
                guard document.categories.contains(where: {
                    $0.id == categoryID && $0.bookID == bookID && $0.kind == entry.kind && $0.isOrdinaryEntryCategory
                }) else {
                    throw invalid("外部记账请求不能关联特殊派生分类或不匹配的分类。")
                }
            }
        }
    }

    static func validateTransition(from previous: LedgerDocument, to candidate: LedgerDocument) throws {
        try validate(previous)
        try validate(candidate)
        let previousByID = Dictionary(previous.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in candidate.entries {
            if let old = previousByID[entry.id], old.externalRequestID != entry.externalRequestID {
                throw invalid("编辑已有账单时不能新增、替换或移除外部请求标识。")
            }
        }
    }

    static func validationMessage(_ document: LedgerDocument) -> String? {
        do { try validate(document); return nil }
        catch { return error.localizedDescription }
    }

    private static func invalid(_ message: String) -> NSError {
        NSError(domain: "ApolloCost.ExternalEntry", code: 18,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}

import Darwin

public struct LedgerBackupDocument: Codable {
    let format: String
    let schemaVersion: Int
    let createdAt: Date
    let ledger: LedgerDocument
    let filters: [LedgerFilterPreset]
    var templates: [LedgerRecordTemplate]? = nil
    var supplement: LedgerBackupSupplement? = nil

    public static let currentSchemaVersion = 3

    public init(format: String, schemaVersion: Int, createdAt: Date, ledger: LedgerDocument,
                filters: [LedgerFilterPreset], templates: [LedgerRecordTemplate]? = nil,
                supplement: LedgerBackupSupplement? = nil) {
        self.format = format
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        var ledger = ledger
        ledger.requireAllocationSchema()
        self.ledger = ledger
        self.filters = filters
        self.templates = templates
        self.supplement = supplement
    }
}

extension LedgerBackupDocument {
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        format = try values.decode(String.self, forKey: .format)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        ledger = try LedgerDocument(from: values.superDecoder(forKey: .ledger), requiresCompleteSections: true)
        filters = try values.decode([LedgerFilterPreset].self, forKey: .filters)
        templates = try values.decodeIfPresent([LedgerRecordTemplate].self, forKey: .templates)
        supplement = try values.decodeIfPresent(LedgerBackupSupplement.self, forKey: .supplement)
    }
}

public struct LedgerBackupPreview {
    public let createdAt: Date
    public let bookCount: Int
    public let accountCount: Int
    public let entryCount: Int
    let filterCount: Int
    let templateCount: Int
    let installmentPlanCount: Int
    let recurringPlanCount: Int
    let ledgerSchemaVersion: Int
    public let warnings: [String]
    public let filtersWithMissingReferences: Int
    public internal(set) var backupSchemaVersion: Int = 2
    public internal(set) var attachmentCount: Int = 0
    public internal(set) var attachmentBytes: Int = 0
    public internal(set) var includesGroupOrder: Bool = false
    public internal(set) var includesPreferences: Bool = false
}

public enum LedgerBackupTemplateCodec {
    static let maximumBytes = 8 * 1024 * 1024

    static func encodeWithoutLimit(_ templates: [LedgerRecordTemplate]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(templates)
    }

    static func encode(_ templates: [LedgerRecordTemplate]) throws -> Data {
        let data = try encodeWithoutLimit(templates)
        guard data.count <= maximumBytes else {
            throw NSError(domain: "ApolloCost.Backup", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "模板内容超过 8 MiB，未生成备份。"])
        }
        return data
    }

    static func save(_ templates: [LedgerRecordTemplate], to destination: URL) throws {
        try encode(templates).write(to: destination, options: .atomic)
    }

    static func load(from source: URL) throws -> [LedgerRecordTemplate] {
        let values = try Data(contentsOf: source)
        guard values.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([LedgerRecordTemplate].self, from: values)
    }

    public static func loadIfPresent(from source: URL) throws -> [LedgerRecordTemplate] {
        var metadata = stat()
        guard source.path.withCString({ lstat($0, &metadata) }) == 0 else {
            if errno == ENOENT { return [] }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard (metadata.st_mode & S_IFMT) == S_IFREG,
              metadata.st_size <= maximumBytes else { throw CocoaError(.fileReadCorruptFile) }
        let templates = try load(from: source)
        guard Set(templates.map(\.id)).count == templates.count else { throw CocoaError(.fileReadCorruptFile) }
        return templates
    }
}

public enum LedgerBackupInspector {
    public static let maximumBackupBytes = 64 * 1024 * 1024

    public static func preview(_ source: URL) throws -> LedgerBackupPreview {
        try preview(read(source))
    }

    static func read(_ source: URL) throws -> LedgerBackupDocument {
        guard source.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maximumBackupBytes else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: source)
        guard data.count <= maximumBackupBytes else { throw CocoaError(.fileReadTooLarge) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(LedgerBackupDocument.self, from: data)
        guard backup.format == "ApolloCostBackup", (1...LedgerBackupDocument.currentSchemaVersion).contains(backup.schemaVersion),
              backup.schemaVersion < 2 || backup.templates != nil,
              backup.schemaVersion < 3 || backup.supplement != nil,
              backup.ledger.schemaVersion > 0, backup.ledger.schemaVersion <= LedgerDocument.currentSchemaVersion else {
            throw NSError(domain: "ApolloCost.Backup", code: 1, userInfo: [NSLocalizedDescriptionKey: "备份类型或版本不受支持。"])
        }
        return backup
    }

    static func preview(_ backup: LedgerBackupDocument) throws -> LedgerBackupPreview {
        guard backup.format == "ApolloCostBackup",
              (1...LedgerBackupDocument.currentSchemaVersion).contains(backup.schemaVersion),
              backup.schemaVersion < 2 || backup.templates != nil,
              backup.schemaVersion < 3 || backup.supplement != nil,
              backup.ledger.schemaVersion > 0,
              backup.ledger.schemaVersion <= LedgerDocument.currentSchemaVersion else {
            throw NSError(domain: "ApolloCost.Backup", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "备份类型或版本不受支持。"])
        }
        let ledger = backup.ledger
        let templates = backup.templates ?? []
        var warnings: [String] = []
        if ledger.schemaVersion < LedgerDocument.baseSchemaVersion {
            warnings.append("备份中的账本版本过旧，无法直接恢复为副本。")
        }
        if !ledger.books.contains(where: { !$0.isArchived }) {
            warnings.append("备份没有可打开的账本。")
        }
        if backup.schemaVersion < 3 && ledger.entries.contains(where: { !$0.attachmentPaths.isEmpty }) {
            warnings.append("旧版备份引用了未包含在文件中的附件。")
        }
        if backup.schemaVersion >= 3, let supplement = backup.supplement {
            do {
                try supplement.validate(referencedPaths: ledger.entries.flatMap(\.attachmentPaths),
                    allowedDefaultGroupKeys: Set(LedgerAccountType.groups + ["投资账户", "借贷账户"]))
            } catch { warnings.append("附件或本地偏好检查未通过：\(error.localizedDescription)") }
        }
        if let error = LedgerInstallmentLedger.validationMessage(ledger) {
            warnings.append("分期计划关联检查未通过：\(error)")
        }
        if let error = LedgerRecurringLedger.validationMessage(ledger) {
            warnings.append("周期计划关联检查未通过：\(error)")
        }
        if let error = LedgerExternalEntryMarkers.validationMessage(ledger) {
            warnings.append("外部记账请求标识检查未通过：\(error)")
        }
        do {
            try LedgerSavingsPlan.validate(ledger)
            try LedgerScreenshotImportReceipt.validate(ledger)
            try LedgerImportHistory.validate(ledger)
            try LedgerRetainedAccountPostings.validate(ledger)
            try LedgerImportedRefundSnapshots.validate(ledger)
            try LedgerSplitGroup.validate(ledger.entries)
            try LedgerReimbursementAllocationSnapshot.validate(ledger)
        }
        catch { warnings.append(error.localizedDescription) }
        if let error = LedgerAccountValuation.validationError(in: ledger) { warnings.append(error) }
        func hasDuplicates(_ ids: [UUID]) -> Bool { Set(ids).count != ids.count }
        let entryIdentities = Set(ledger.entries.map(LedgerSearchEntryIdentity.init))
        if hasDuplicates(ledger.books.map(\.id)) || hasDuplicates(ledger.accounts.map(\.id)) ||
           hasDuplicates(ledger.categories.map(\.id)) || hasDuplicates(ledger.tags.map(\.id)) ||
           entryIdentities.count != ledger.entries.count || hasDuplicates(backup.filters.map(\.id)) {
            warnings.append("存在重复的记录标识。")
        }
        let books = Set(ledger.books.map(\.id))
        let accounts = Set(ledger.accounts.map(\.id))
        let categories = Set(ledger.categories.map(\.id))
        let tags = Set(ledger.tags.map(\.id))
        let entryIDs = Set(ledger.entries.map(\.id))
        let filtersWithMissingReferences = backup.filters.filter { filter in
            (filter.accountID.map { !accounts.contains($0) } ?? false) ||
            (filter.categoryID.map { !categories.contains($0) } ?? false) ||
            (filter.tagID.map { !tags.contains($0) } ?? false)
        }.count
        if ledger.accounts.contains(where: { $0.bookID.map { !books.contains($0) } ?? true }) ||
           ledger.entries.contains(where: { $0.bookID.map { !books.contains($0) } ?? true }) ||
           ledger.categories.contains(where: { !books.contains($0.bookID) }) ||
           ledger.tags.contains(where: { !books.contains($0.bookID) }) ||
           backup.filters.contains(where: { !books.contains($0.bookID) }) ||
           templates.contains(where: { !books.contains($0.bookID) || $0.entry.bookID != $0.bookID }) {
            warnings.append("部分记录、筛选方案或模板找不到所属账本，或模板快照账本不一致。")
        }
        if ledger.entries.contains(where: { entry in
            let ids = [entry.accountID, entry.fromAccountID, entry.toAccountID,
                       entry.feeMinor > 0 ? entry.feeAccountID : nil,
                       entry.discountMinor > 0 ? entry.discountAccountID : nil]
            return ids.compactMap { $0 }.contains(where: { !accounts.contains($0) })
        }) { warnings.append("部分流水引用的账户不存在。") }
        if ledger.entries.contains(where: { entry in
            ([entry.categoryID]).compactMap { $0 }.contains { !categories.contains($0) }
        }) ||
           ledger.categories.contains(where: { $0.parentID.map { !categories.contains($0) } ?? false }) {
            warnings.append("部分流水或分类引用的分类不存在。")
        }
        if ledger.entries.contains(where: { $0.tagIDs.contains(where: { !tags.contains($0) }) }) {
            warnings.append("部分流水引用的标签不存在。")
        }
        if ledger.entries.contains(where: { $0.sourceExpenseID.map { !entryIDs.contains($0) } ?? false }) {
            warnings.append("部分关联流水的原记录不存在。")
        }
        warnings.append(contentsOf: templateWarnings(templates, in: ledger))
        let accountByID = Dictionary(ledger.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categoryByID = Dictionary(ledger.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tagByID = Dictionary(ledger.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let crossBookEntry = ledger.entries.contains { entry in
            let accountIDs = [entry.accountID, entry.fromAccountID, entry.toAccountID,
                              entry.feeMinor > 0 ? entry.feeAccountID : nil,
                              entry.discountMinor > 0 ? entry.discountAccountID : nil]
            let categoryIDs = [entry.categoryID]
            let sourceInOtherBook = entry.sourceExpenseID.map {
                entryIDs.contains($0) && !entryIdentities.contains(.init(bookID: entry.bookID, entryID: $0))
            } ?? false
            return accountIDs.compactMap { $0 }.contains { id in
                accountByID[id].map { $0.sharedAcrossBooks != true && $0.bookID != entry.bookID && !entry.retainsPosting(to: id) } ?? false
            } ||
                categoryIDs.compactMap { $0 }.contains { categoryByID[$0].map { Optional($0.bookID) != entry.bookID } ?? false } ||
                entry.tagIDs.contains { tagByID[$0].map { !$0.isAvailable(in: entry.bookID) } ?? false } ||
                sourceInOtherBook
        }
        let crossBookCategory = ledger.categories.contains { category in
            category.parentID.flatMap { categoryByID[$0] }.map { $0.bookID != category.bookID } ?? false
        }
        let crossBookFilter = backup.filters.contains { filter in
            (filter.accountID.flatMap { accountByID[$0] }.map { $0.sharedAcrossBooks != true && $0.bookID != filter.bookID } ?? false) ||
            (filter.categoryID.flatMap { categoryByID[$0] }.map { $0.bookID != filter.bookID } ?? false) ||
            (filter.tagID.flatMap { tagByID[$0] }.map { !$0.isAvailable(in: filter.bookID) } ?? false)
        }
        let crossBookBudget = ledger.books.contains { book in
            (book.categoryBudgets ?? []).contains { categoryByID[$0.categoryID].map { $0.bookID != book.id } ?? false }
        }
        if crossBookEntry || crossBookCategory || crossBookFilter || crossBookBudget {
            warnings.append("部分记录存在跨账本关联。")
        }
        return LedgerBackupPreview(createdAt: backup.createdAt, bookCount: backup.ledger.books.count,
            accountCount: backup.ledger.accounts.count, entryCount: backup.ledger.entries.count,
            filterCount: backup.filters.count, templateCount: templates.count,
            installmentPlanCount: LedgerInstallmentLedger.plans(in: ledger).count,
            recurringPlanCount: LedgerRecurringLedger.plans(in: ledger).count,
            ledgerSchemaVersion: backup.ledger.schemaVersion, warnings: warnings,
            filtersWithMissingReferences: filtersWithMissingReferences,
            backupSchemaVersion: backup.schemaVersion,
            attachmentCount: backup.schemaVersion >= 3 ? (backup.supplement?.attachments.count ?? 0) : 0,
            attachmentBytes: backup.schemaVersion >= 3 ? (backup.supplement?.attachments.reduce(0) { $0 + $1.data.count } ?? 0) : 0,
            includesGroupOrder: backup.schemaVersion >= 3 && backup.supplement?.assetGroupOrder != nil,
            includesPreferences: backup.schemaVersion >= 3 && backup.supplement != nil)
    }

    static func templateWarnings(_ templates: [LedgerRecordTemplate], in ledger: LedgerDocument) -> [String] {
        var warnings: [String] = []
        func hasDuplicates(_ ids: [UUID]) -> Bool { Set(ids).count != ids.count }
        if hasDuplicates(templates.map(\.id)) { warnings.append("模板标识重复。") }

        let books = Set(ledger.books.map(\.id))
        let accountByID = Dictionary(ledger.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categoryByID = Dictionary(ledger.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tagByID = Dictionary(ledger.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if templates.contains(where: { !books.contains($0.bookID) || $0.entry.bookID != $0.bookID }) {
            warnings.append("部分模板找不到所属账本，或模板快照账本不一致。")
        }
        if templates.contains(where: { template in
            let entry = template.entry
            return entry.isSplitGroupMember || entry.splitLineIndex != nil || ![EntryKind.expense, .income, .transfer].contains(entry.kind) ||
                template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || template.name.count > 60 ||
                entry.currencyCode != "CNY" ||
                entry.installmentPlanID != nil || entry.installmentTermID != nil || entry.installmentComponent != nil ||
                entry.isRecurringOwned || entry.externalRequestID != nil ||
                (entry.exchangeRate != nil && Decimal(string: entry.exchangeRate!) != Decimal(1)) ||
                entry.foreignTransfer != nil || entry.sourceExpenseID != nil ||
                !entry.attachmentPaths.isEmpty || entry.location != nil
        }) {
            warnings.append("部分模板包含不支持的类型、币种或关联信息。")
        }
        if templates.contains(where: { template in
            let entry = template.entry
            let accountIDs = [entry.accountID, entry.fromAccountID, entry.toAccountID,
                              entry.feeMinor > 0 ? entry.feeAccountID : nil,
                              entry.discountMinor > 0 ? entry.discountAccountID : nil] + template.splitLines.map(\.accountID)
            return accountIDs.compactMap { $0 }.contains { id in
                guard let account = accountByID[id], let ownerBookID = account.bookID else { return true }
                return !books.contains(ownerBookID)
            }
        }) {
            warnings.append("部分模板引用的账户不存在。")
        }
        if templates.contains(where: { template in
            ([template.entry.categoryID] + template.splitLines.map(\.categoryID))
                .compactMap { $0 }.contains { id in
                    guard let category = categoryByID[id] else { return true }
                    return !books.contains(category.bookID)
                }
        }) {
            warnings.append("部分模板引用的分类不存在。")
        }
        if templates.contains(where: { template in
            template.entry.tagIDs.contains { id in
                guard let tag = tagByID[id] else { return true }
                return !books.contains(tag.bookID) || !tag.isAvailable(in: template.bookID)
            }
        }) {
            warnings.append("部分模板引用的标签不存在。")
        }
        if templates.contains(where: { template in
            let entry = template.entry
            let accountIDs = [entry.accountID, entry.fromAccountID, entry.toAccountID,
                              entry.feeMinor > 0 ? entry.feeAccountID : nil,
                              entry.discountMinor > 0 ? entry.discountAccountID : nil] + template.splitLines.map(\.accountID)
            let categoryIDs = [entry.categoryID] + template.splitLines.map(\.categoryID)
            return accountIDs.compactMap { $0 }.contains {
                accountByID[$0].map { $0.sharedAcrossBooks != true && $0.bookID != template.bookID } ?? false
            } || categoryIDs.compactMap { $0 }.contains {
                categoryByID[$0].map { $0.bookID != template.bookID } ?? false
            } || entry.tagIDs.contains {
                tagByID[$0].map { !$0.isAvailable(in: template.bookID) } ?? false
            }
        }) {
            warnings.append("部分模板存在跨账本关联。")
        }
        do {
            if try LedgerBackupTemplateCodec.encodeWithoutLimit(templates).count > LedgerBackupTemplateCodec.maximumBytes {
                warnings.append("模板内容超过 8 MiB。")
            }
        } catch {
            warnings.append("模板无法编码为受支持的备份数据。")
        }
        return warnings
    }
}

public enum LedgerBackupRestore {
    static let openCopyArgument = "--open-restored-copy"
    private static let copyMarkerName = ".apollocost-restored-copy"

    public static func isRestoredCopy(_ ledger: URL) -> Bool {
        FileManager.default.fileExists(atPath: ledger.resolvingSymlinksInPath()
            .deletingLastPathComponent().appendingPathComponent(copyMarkerName).path)
    }

    typealias CopyLocation = LedgerLocalPreferenceScope.RestoredCopy

    static func copyLocation(at directory: URL) throws -> CopyLocation {
        guard directory.isFileURL, try fileKind(at: directory) == S_IFDIR else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let folder = directory.resolvingSymlinksInPath().standardizedFileURL
        for name in ["ledger.json", "ledger.filters.json", "ledger.templates.json"] {
            guard try fileKind(at: folder.appendingPathComponent(name)) == S_IFREG else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        let ledgerURL = folder.appendingPathComponent("ledger.json")
        let marker = folder.appendingPathComponent(copyMarkerName)
        let canInitializePreferences: Bool
        if let kind = try fileKind(at: marker) {
            guard kind == S_IFREG else { throw CocoaError(.fileReadCorruptFile) }
            let markerBytes = try FileHandle(forReadingFrom: marker).read(upToCount: 64)
            switch markerBytes {
            case Data("ApolloCostRestoredCopy:1:legacy\n".utf8): canInitializePreferences = true
            case Data("ApolloCostRestoredCopy:1:scoped\n".utf8): canInitializePreferences = false
            default: throw CocoaError(.fileReadCorruptFile)
            }
        } else {
            // Backup format 3 copies made before this open action already declared local scope.
            canInitializePreferences = false
        }
        if !canInitializePreferences {
            try LedgerLocalPreferenceScope.validateMarker(LedgerLocalPreferenceScope.markerURL(for: ledgerURL))
        }
        let preferenceURL = folder.appendingPathComponent("ledger.preferences.json")
        let preferenceKind = try fileKind(at: preferenceURL)
        guard preferenceKind == S_IFREG || (canInitializePreferences && preferenceKind == nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return CopyLocation(ledgerURL: ledgerURL, canInitializePreferences: canInitializePreferences)
    }

    private static func fileKind(at url: URL) throws -> mode_t? {
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        return info.st_mode & S_IFMT
    }

    public struct PreparedCopy {
        public let preview: LedgerBackupPreview
        fileprivate let backup: LedgerBackupDocument
    }

    public static func prepare(_ source: URL) throws -> PreparedCopy {
        let backup = try LedgerBackupInspector.read(source)
        let preview = try LedgerBackupInspector.preview(backup)
        guard preview.warnings.isEmpty else {
            throw NSError(domain: "ApolloCost.Backup", code: 2,
                userInfo: [NSLocalizedDescriptionKey: preview.warnings.joined(separator: "\n")])
        }
        return PreparedCopy(preview: preview, backup: backup)
    }

    static func restoreCopy(from source: URL, to destination: URL) throws {
        try restoreCopy(from: source, to: destination, afterCoreFilesStaged: {})
    }

    static func restoreCopy(from source: URL, to destination: URL,
                            afterCoreFilesStaged: () throws -> Void) throws {
        try restoreCopy(prepare(source), to: destination, afterCoreFilesStaged: afterCoreFilesStaged)
    }

    public static func restoreCopy(_ prepared: PreparedCopy, to destination: URL,
                            afterCoreFilesStaged: () throws -> Void = {}) throws {
        guard destination.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let publication = try LedgerBackupDestination(destination)
        let destination = publication.url
        let backup = prepared.backup
        let manager = FileManager.default
        guard !manager.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".apollocost-restore-\(UUID().uuidString)")
        try manager.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: temporary) }
        if backup.schemaVersion >= 3, let supplement = backup.supplement {
            try LedgerBackupAssets.stage(supplement.attachments, toOwnedStagingDirectory: temporary)
        }
        try LedgerPersistence(fileURL: temporary.appendingPathComponent("ledger.json")).save(backup.ledger)
        try FilterPresetPersistence(fileURL: temporary.appendingPathComponent("ledger.filters.json")).save(backup.filters)
        try afterCoreFilesStaged()
        let templates = backup.templates ?? []
        let templatesURL = temporary.appendingPathComponent("ledger.templates.json")
        try LedgerBackupTemplateCodec.save(templates, to: templatesURL)
        if backup.schemaVersion >= 3, let supplement = backup.supplement {
            if let groups = supplement.assetGroupOrder {
                let bytes = try LedgerBackupGroupOrderCodec.encode(groups,
                    allowedDefaultGroupKeys: Set(LedgerAccountType.groups + ["投资账户", "借贷账户"]))
                try bytes.write(to: temporary.appendingPathComponent("ledger.asset-groups.json"), options: .atomic)
                let reread = try LedgerBackupGroupOrderCodec.decode(
                    Data(contentsOf: temporary.appendingPathComponent("ledger.asset-groups.json")),
                    allowedDefaultGroupKeys: Set(LedgerAccountType.groups + ["投资账户", "借贷账户"]))
                guard reread == groups else { throw CocoaError(.fileReadCorruptFile) }
            }
            let preferencesURL = temporary.appendingPathComponent("ledger.preferences.json")
            var localPreferences = supplement.preferences
            // Restored copies never inherit automatic posting authority.
            localPreferences.automaticRecurringExecution = nil
            try localPreferences.encoded().write(to: preferencesURL, options: .atomic)
            let markerURL = LedgerLocalPreferenceScope.markerURL(for: temporary.appendingPathComponent("ledger.json"))
            try LedgerLocalPreferenceScope.markerData.write(to: markerURL, options: .atomic)
            try LedgerLocalPreferenceScope.validateMarker(markerURL)
            let restoredPreferences = try LedgerLocalPreferenceSnapshot.decode(Data(contentsOf: preferencesURL))
            guard restoredPreferences == localPreferences else { throw CocoaError(.fileReadCorruptFile) }
            let restoredImages = try LedgerBackupAssets.capture(
                snapshot: backup.ledger.entries.flatMap(\.attachmentPaths), directory: temporary)
            guard restoredImages == supplement.attachments.sorted(by: { $0.relativePath < $1.relativePath }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        let restoredLedger = try LedgerPersistence(fileURL: temporary.appendingPathComponent("ledger.json")).loadOrSeed()
        let restoredFilters = try FilterPresetPersistence(fileURL: temporary.appendingPathComponent("ledger.filters.json")).load()
        guard restoredLedger == backup.ledger, restoredFilters == backup.filters else {
            throw NSError(domain: "ApolloCost.Backup", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "恢复副本中的账本或筛选方案与预检数据不符。"])
        }
        let restoredTemplates = try LedgerBackupTemplateCodec.load(from: templatesURL)
        guard try LedgerBackupTemplateCodec.encode(restoredTemplates) == LedgerBackupTemplateCodec.encode(templates) else {
            throw NSError(domain: "ApolloCost.Backup", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "恢复副本中的模板校验失败。"])
        }
        let scope = backup.schemaVersion < 3 ? "legacy" : "scoped"
        try Data("ApolloCostRestoredCopy:1:\(scope)\n".utf8).write(to: temporary.appendingPathComponent(copyMarkerName))
        guard !manager.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        try publication.validateParent()
        try LedgerBackupPublication.moveExclusively(from: temporary, to: destination)
    }
}

public enum LedgerBackupExporter {
    public static func write(_ backup: LedgerBackupDocument, to destination: URL) throws {
        guard destination.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let publication = try LedgerBackupDestination(destination)
        let destination = publication.url
        let manager = FileManager.default
        guard !manager.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try LedgerImportHistory.validate(backup.ledger)
        try LedgerSplitGroup.validate(backup.ledger.entries)
        let data = try encoder.encode(backup)
        guard data.count <= LedgerBackupInspector.maximumBackupBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(LedgerBackupDocument.self, from: data)
        guard decoded.format == "ApolloCostBackup",
              (1...LedgerBackupDocument.currentSchemaVersion).contains(decoded.schemaVersion),
              (1...LedgerDocument.currentSchemaVersion).contains(decoded.ledger.schemaVersion),
              decoded.schemaVersion < 2 || decoded.templates != nil,
              decoded.schemaVersion < 3 || decoded.supplement != nil else {
            throw NSError(domain: "ApolloCost.Backup", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "备份类型或版本不受支持。"])
        }
        try LedgerExternalEntryMarkers.validate(decoded.ledger)
        try LedgerSavingsPlan.validate(decoded.ledger)
        try LedgerScreenshotImportReceipt.validate(decoded.ledger)
        try LedgerImportHistory.validate(decoded.ledger)
        try LedgerRetainedAccountPostings.validate(decoded.ledger)
        try LedgerImportedRefundSnapshots.validate(decoded.ledger)
        try LedgerSplitGroup.validate(decoded.ledger.entries)
        try LedgerReimbursementAllocationSnapshot.validate(decoded.ledger)
        _ = try LedgerBackupTemplateCodec.encode(decoded.templates ?? [])
        if decoded.schemaVersion >= 3 {
            let inspected = try LedgerBackupInspector.preview(decoded)
            guard inspected.warnings.isEmpty else {
                throw NSError(domain: "ApolloCost.Backup", code: 8,
                    userInfo: [NSLocalizedDescriptionKey: inspected.warnings.joined(separator: "\n")])
            }
        }
        let templateWarnings = LedgerBackupInspector.templateWarnings(decoded.templates ?? [], in: decoded.ledger)
        guard templateWarnings.isEmpty else {
            throw NSError(domain: "ApolloCost.Backup", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: templateWarnings.joined(separator: "\n")])
        }
        if let error = LedgerInstallmentLedger.validationMessage(decoded.ledger) {
            throw NSError(domain: "ApolloCost.Backup", code: 6,
                          userInfo: [NSLocalizedDescriptionKey: "分期计划关联检查未通过：\(error)"])
        }
        if let error = LedgerRecurringLedger.validationMessage(decoded.ledger) {
            throw NSError(domain: "ApolloCost.Backup", code: 7,
                          userInfo: [NSLocalizedDescriptionKey: "周期计划关联检查未通过：\(error)"])
        }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".apollocost-backup-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)
        try publication.validateParent()
        try LedgerBackupPublication.moveExclusively(from: temporary, to: destination)
    }
}

enum InstalledLedgerMigration {
    static func copyIfNeeded(from source: URL, to destination: URL) throws {
        try copyIfNeeded(from: source, to: destination) { staged, final in
            try FileManager.default.moveItem(at: staged, to: final)
        }
    }

    // The injected move is internal so the isolated migration check can force a
    // failure during commit and verify rollback without relying on permissions.
    static func copyIfNeeded(from source: URL, to destination: URL,
                             moveStagedItem: (URL, URL) throws -> Void) throws {
        guard source.isFileURL, destination.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }

        // Once an installed ledger exists it is authoritative. Do not inspect
        // legacy files: they may legitimately be older after normal use.
        let destinationParent = destination.deletingLastPathComponent()
        let destinationParentKind = try kind(at: destinationParent)
        if destinationParentKind == .file { throw migrationError("安装目录路径不是文件夹。") }
        try rejectSymlinkAncestors(of: destinationParent)
        switch try kind(at: destination) {
        case .file: return
        case .missing: break
        case .directory: throw migrationError("安装目录中的账本路径不是文件。")
        }

        let sourceParent = source.deletingLastPathComponent()
        let sourceParentKind = try kind(at: sourceParent)
        if sourceParentKind == .missing { return }
        guard sourceParentKind == .directory else { throw migrationError("旧数据目录不是普通文件夹。") }
        try rejectSymlinkAncestors(of: sourceParent)
        if destinationParentKind == .file { throw migrationError("安装目录路径不是文件夹。") }

        guard try kind(at: source) == .file else {
            if try kind(at: source) == .missing { return }
            throw migrationError("旧账本不是普通文件，已停止迁移。")
        }

        let sourceBase = source.deletingPathExtension().lastPathComponent
        let destinationBase = destination.deletingPathExtension().lastPathComponent

        let sourcePreferences = sourceParent.appendingPathComponent(sourceBase + ".preferences.json")
        let sourcePreferenceScope = sourceParent.appendingPathComponent(sourceBase + ".preferences-scope.json")
        let sourcePreferencesKind = try kind(at: sourcePreferences)
        let sourcePreferenceScopeKind = try kind(at: sourcePreferenceScope)
        guard sourcePreferencesKind == .missing || sourcePreferencesKind == .file else {
            throw migrationError("旧账本偏好路径不是普通文件，已停止迁移。")
        }
        guard sourcePreferenceScopeKind == .missing || sourcePreferenceScopeKind == .file else {
            throw migrationError("旧账本偏好范围标记路径不是普通文件，已停止迁移。")
        }
        if sourcePreferenceScopeKind == .file {
            guard sourcePreferencesKind == .file else {
                throw migrationError("旧账本声明了独立偏好范围，但偏好文件缺失，已停止迁移。")
            }
            do { try LedgerLocalPreferenceScope.validateMarker(sourcePreferenceScope) }
            catch { throw migrationError("旧账本偏好范围标记无效：\(error.localizedDescription)") }
        }
        if sourcePreferencesKind == .file {
            try validatePreferencesSnapshot(at: sourcePreferences)
        }

        var pending: [MigrationItem] = []
        for suffix in ["filters.json", "templates.json", "asset-groups.json",
                       "preferences.json", "preferences-scope.json"] {
            let sourceSidecar = sourceParent.appendingPathComponent(sourceBase + "." + suffix)
            let destinationSidecar = destinationParent.appendingPathComponent(destinationBase + "." + suffix)
            if let item = try prepareItem(source: sourceSidecar, destination: destinationSidecar, expected: .file) {
                pending.append(item)
            }
        }

        let sourceAttachments = sourceParent.appendingPathComponent("attachments", isDirectory: true)
        let destinationAttachments = destinationParent.appendingPathComponent("attachments", isDirectory: true)
        if let item = try prepareItem(source: sourceAttachments, destination: destinationAttachments, expected: .directory) {
            pending.append(item)
        }

        // The primary ledger is committed last and acts as the completion marker.
        guard let ledgerItem = try prepareItem(source: source, destination: destination, expected: .file) else {
            throw migrationError("账本迁移状态不一致，已停止写入。")
        }
        pending.append(ledgerItem)

        let manager = FileManager.default
        var createdParent = false
        if destinationParentKind == .missing {
            try manager.createDirectory(at: destinationParent, withIntermediateDirectories: true)
            createdParent = true
        }

        let staging = destinationParent.appendingPathComponent(".migration-\(UUID().uuidString)", isDirectory: true)
        var stagingCreated = false
        var committed: [URL] = []
        var succeeded = false
        defer {
            if stagingCreated { try? manager.removeItem(at: staging) }
            if !succeeded && createdParent && (try? manager.contentsOfDirectory(atPath: destinationParent.path).isEmpty) == true {
                try? manager.removeItem(at: destinationParent)
            }
        }
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        stagingCreated = true

        var stagedItems: [StagedMigrationItem] = []
        for item in pending {
            let staged = staging.appendingPathComponent(item.destination.lastPathComponent,
                                                         isDirectory: item.kind == .directory)
            try copy(item.source, to: staged, kind: item.kind)
            guard try sameContent(item.source, staged, kind: item.kind) else {
                throw migrationError("暂存文件校验失败，已停止迁移。")
            }
            stagedItems.append(StagedMigrationItem(staged: staged, destination: item.destination))
        }

        do {
            for item in stagedItems {
                guard try kind(at: item.destination) == .missing else {
                    throw migrationError("安装目录在迁移期间发生变化，已停止覆盖。")
                }
                try moveStagedItem(item.staged, item.destination)
                committed.append(item.destination)
            }
            succeeded = true
        } catch {
            for url in committed.reversed() { try? manager.removeItem(at: url) }
            throw error
        }
    }

    private enum ItemKind: Equatable { case missing, file, directory }
    private struct MigrationItem { let source: URL; let destination: URL; let kind: ItemKind }
    private struct StagedMigrationItem { let staged: URL; let destination: URL }

    private static func kind(at url: URL) throws -> ItemKind {
        var info = stat()
        let result = url.path.withCString { lstat($0, &info) }
        guard result == 0 else {
            if errno == ENOENT { return .missing }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: "无法检查迁移路径：\(url.lastPathComponent)"])
        }
        let mode = info.st_mode & mode_t(S_IFMT)
        if mode == mode_t(S_IFLNK) { throw migrationError("迁移路径包含符号链接，已停止操作：\(url.lastPathComponent)") }
        if mode == mode_t(S_IFREG) { return .file }
        if mode == mode_t(S_IFDIR) { return .directory }
        throw migrationError("迁移路径包含不支持的文件类型：\(url.lastPathComponent)")
    }

    private static func validatePreferencesSnapshot(at url: URL) throws {
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_size >= 0,
              info.st_size <= off_t(LedgerLocalPreferenceSnapshot.maximumEncodedBytes) else {
            throw migrationError("旧账本偏好文件超过 24 MiB 或不是普通文件，已停止迁移。")
        }
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch { throw migrationError("旧账本偏好文件无法读取：\(error.localizedDescription)") }
        guard data.count <= LedgerLocalPreferenceSnapshot.maximumEncodedBytes else {
            throw migrationError("旧账本偏好文件超过 24 MiB，已停止迁移。")
        }
        do { _ = try LedgerLocalPreferenceSnapshot.decode(data) }
        catch { throw migrationError("旧账本偏好快照无效：\(error.localizedDescription)") }
    }

    private static func rejectSymlinkAncestors(of directory: URL) throws {
        let standardized = directory.standardizedFileURL
        let resolved = directory.resolvingSymlinksInPath().standardizedFileURL
        guard standardized.path == resolved.path else {
            throw migrationError("迁移目录路径包含符号链接，已停止操作：\(directory.lastPathComponent)")
        }
    }

    private static func prepareItem(source: URL, destination: URL, expected: ItemKind) throws -> MigrationItem? {
        let sourceKind = try kind(at: source)
        let destinationKind = try kind(at: destination)
        if sourceKind == .missing {
            guard destinationKind == .missing else {
                throw migrationError("安装目录存在旧源中没有的同名数据，已停止迁移：\(destination.lastPathComponent)")
            }
            return nil
        }
        guard sourceKind == expected else { throw migrationError("旧数据类型不正确：\(source.lastPathComponent)") }
        if destinationKind != .missing {
            guard destinationKind == expected,
                  try sameContent(source, destination, kind: expected) else {
                throw migrationError("安装目录中的同名数据与旧数据不同，已停止覆盖：\(destination.lastPathComponent)")
            }
            return nil
        }
        if expected == .directory { try validateTree(source, root: source) }
        return MigrationItem(source: source, destination: destination, kind: expected)
    }

    private static func sameContent(_ lhs: URL, _ rhs: URL, kind: ItemKind) throws -> Bool {
        guard try self.kind(at: lhs) == kind, try self.kind(at: rhs) == kind else { return false }
        if kind == .file { return try Data(contentsOf: lhs) == Data(contentsOf: rhs) }
        guard kind == .directory else { return false }
        try validateTree(lhs, root: lhs); try validateTree(rhs, root: rhs)
        let leftNames = try FileManager.default.contentsOfDirectory(atPath: lhs.path).sorted()
        let rightNames = try FileManager.default.contentsOfDirectory(atPath: rhs.path).sorted()
        guard leftNames == rightNames else { return false }
        for name in leftNames {
            let left = lhs.appendingPathComponent(name), right = rhs.appendingPathComponent(name)
            let leftKind = try self.kind(at: left), rightKind = try self.kind(at: right)
            guard leftKind == rightKind else { return false }
            if leftKind == .file {
                guard try Data(contentsOf: left) == Data(contentsOf: right) else { return false }
            } else if leftKind == .directory {
                guard try sameContent(left, right, kind: .directory) else { return false }
            } else { return false }
        }
        return true
    }

    private static func validateTree(_ directory: URL, root: URL) throws {
        guard try kind(at: directory) == .directory else { throw migrationError("附件路径不是文件夹。") }
        let rootPath = root.standardizedFileURL.path
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            let child = directory.appendingPathComponent(name).standardizedFileURL
            guard child.path.hasPrefix(rootPath + "/") else { throw migrationError("附件路径越出所属目录，已停止迁移。") }
            switch try kind(at: child) {
            case .file: break
            case .directory: try validateTree(child, root: root)
            case .missing: throw migrationError("附件在检查期间消失，已停止迁移。")
            }
        }
    }

    private static func copy(_ source: URL, to destination: URL, kind: ItemKind) throws {
        switch kind {
        case .file:
            try Data(contentsOf: source).write(to: destination, options: .atomic)
        case .directory:
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            for name in try FileManager.default.contentsOfDirectory(atPath: source.path).sorted() {
                let from = source.appendingPathComponent(name), to = destination.appendingPathComponent(name)
                switch try self.kind(at: from) {
                case .file: try Data(contentsOf: from).write(to: to, options: .atomic)
                case .directory: try copy(from, to: to, kind: .directory)
                case .missing: throw migrationError("附件在复制期间消失，已停止迁移。")
                }
            }
        case .missing:
            throw migrationError("不能暂存不存在的迁移项。")
        }
    }

    private static func migrationError(_ message: String) -> NSError {
        NSError(domain: "ApolloCost.Migration", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

public struct FilterPresetPersistence {
    private struct Document: Codable {
        var schemaVersion: Int = 1
        var presets: [LedgerFilterPreset]
    }

    private let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }

    public func load() throws -> [LedgerFilterPreset] {
        var metadata = stat()
        guard fileURL.path.withCString({ lstat($0, &metadata) }) == 0 else {
            if errno == ENOENT { return [] }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard (metadata.st_mode & S_IFMT) == S_IFREG else { throw CocoaError(.fileReadCorruptFile) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(Document.self, from: Data(contentsOf: fileURL))
        guard document.schemaVersion == 1 else {
            throw NSError(domain: "ApolloCost.FilterPresets", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "筛选方案文件版本不受支持。"])
        }
        return document.presets
    }

    func save(_ presets: [LedgerFilterPreset]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded(presets).write(to: fileURL, options: .atomic)
    }

    func verifySnapshot(_ presets: [LedgerFilterPreset]) throws {
        guard try encoded(load()) == encoded(presets) else {
            throw LedgerPersistence.PersistenceError.changedCompanionFile("筛选方案")
        }
    }

    private func encoded(_ presets: [LedgerFilterPreset]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Document(presets: presets))
    }
}

public final class LedgerPersistence {
    enum PersistenceError: LocalizedError {
        case unsupportedSchema(Int)
        case invalidForeignValuation(String)
        case changedOnDisk
        case changedCompanionFile(String)
        case companionReference(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedSchema(let version):
                return "数据文件版本 \(version) 不在当前 ApolloCost 支持范围内，已停止写入。"
            case .invalidForeignValuation(let message): return message
            case .changedOnDisk:
                return "账本文件已在其他会话中改变。请重新打开账本后再操作。"
            case .changedCompanionFile(let name):
                return "\(name)已在其他会话中改变。请重新打开账本后再操作。"
            case .companionReference(let name):
                return "此变更仍涉及已保存的\(name)。请重新打开账本，处理这些引用后再操作。"
            }
        }
    }

    private enum Revision: Equatable {
        case missing
        case contents(SHA256.Digest)

        init(_ data: Data?) {
            self = data.map { .contents(SHA256.hash(data: $0)) } ?? .missing
        }
    }

    private let fileURL: URL
    private var loadedRevision: Revision?

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func loadOrSeed(allowSeeding: Bool = true, seed: () throws -> LedgerDocument = LedgerDocument.starter) throws -> LedgerDocument {
        let directory = fileURL.deletingLastPathComponent()
        if allowSeeding { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }

        let initialData: Data? = if FileManager.default.fileExists(atPath: directory.path) {
            try LedgerDirectoryLock.withLock(at: directory, exclusive: false) {
                try readCurrentData()
            }
        } else {
            nil
        }

        guard let data = initialData else {
            guard allowSeeding else { throw CocoaError(.fileReadNoSuchFile) }
            loadedRevision = .missing
            var document = try seed()
            document.requireAllocationSchema()
            try save(document)
            return document
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var document = try decoder.decode(LedgerDocument.self, from: data)
        guard (1...LedgerDocument.currentSchemaVersion).contains(document.schemaVersion) else {
            throw PersistenceError.unsupportedSchema(document.schemaVersion)
        }
        if let error = LedgerAccountValuation.validationError(in: document) { throw PersistenceError.invalidForeignValuation(error) }
        try LedgerInstallmentLedger.validate(document)
        try LedgerRecurringLedger.validate(document)
        try LedgerExternalEntryMarkers.validate(document)
        try LedgerSavingsPlan.validate(document)
        try LedgerScreenshotImportReceipt.validate(document)
        try LedgerImportHistory.validate(document)
        try LedgerRetainedAccountPostings.validate(document)
        try LedgerImportedRefundSnapshots.validate(document)
        try LedgerSplitGroup.validate(document.entries)
        try LedgerReimbursementAllocationSnapshot.validate(document)
        loadedRevision = Revision(data)

        if document.schemaVersion < LedgerDocument.baseSchemaVersion {
            document.migrateToCurrentSchema()
            try save(document)
        }
        return document
    }

    public func save(_ document: LedgerDocument) throws {
        try save(document, recurringAction: .preserve)
    }

    func save(
        _ document: LedgerDocument,
        allowingInstallmentPlanRemoval: Bool = false,
        allowingUnpostedInstallmentSettingsUpdate planID: UUID? = nil,
        recurringAction: LedgerRecurringPersistenceAction = .preserve,
        historyAction: LedgerImportHistoryAction = .preserve,
        allowingLifecycleAction lifecycleAction: LedgerInstallmentPlanLifecycleAction? = nil,
        backupLabel: String? = nil,
        replacingEntireLedger: Bool = false,
        deletingBookID: UUID? = nil,
        validatingCompanion: () throws -> Void = {}
    ) throws {
        guard (1...LedgerDocument.currentSchemaVersion).contains(document.schemaVersion) else {
            throw PersistenceError.unsupportedSchema(document.schemaVersion)
        }
        var document = document
        document.requireAllocationSchema()
        try LedgerSplitGroup.validate(document.entries)
        try LedgerInstallmentLedger.validate(document)
        try LedgerRecurringLedger.validate(document)
        try LedgerExternalEntryMarkers.validate(document)
        try LedgerSavingsPlan.validate(document)
        try LedgerScreenshotImportReceipt.validate(document)
        try LedgerImportHistory.validate(document)
        try LedgerRetainedAccountPostings.validate(document)
        try LedgerImportedRefundSnapshots.validate(document)
        try LedgerReimbursementAllocationSnapshot.validate(document)
        let directory = fileURL.deletingLastPathComponent()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(document)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Compare the exact persisted representation. ISO8601 storage drops
        // fractional seconds, so comparing an in-memory Date() with a value
        // read from disk would otherwise reject safe plan transitions.
        let durableCandidate = try decoder.decode(LedgerDocument.self, from: data)
        try LedgerInstallmentLedger.validate(durableCandidate)
        try LedgerRecurringLedger.validate(durableCandidate)
        try LedgerExternalEntryMarkers.validate(durableCandidate)
        try LedgerImportHistory.validate(durableCandidate)
        try LedgerImportedRefundSnapshots.validate(durableCandidate)
        try LedgerSplitGroup.validate(durableCandidate.entries)
        try LedgerReimbursementAllocationSnapshot.validate(durableCandidate)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try LedgerDirectoryLock.withLock(at: directory, exclusive: true) {
            let existingData = try readCurrentData()
            try verifyRevision(of: existingData)
            try validatingCompanion()
            var previousImages = Set<String>()
            let previousLedger = try existingData.map { try decoder.decode(LedgerDocument.self, from: $0) }
            if let version = previousLedger?.schemaVersion, !(1...LedgerDocument.currentSchemaVersion).contains(version) {
                throw PersistenceError.unsupportedSchema(version)
            }
            if let previous = previousLedger {
                previousImages = Set(previous.entries.flatMap(\.attachmentPaths))
            }
            if let previous = previousLedger, !replacingEntireLedger {
                if previous.schemaVersion >= LedgerDocument.wave2RulesSchemaVersion,
                   durableCandidate.schemaVersion < previous.schemaVersion {
                    throw PersistenceError.unsupportedSchema(durableCandidate.schemaVersion)
                }
                try LedgerReimbursementAllocationSnapshot.validateTransition(from: previous, to: durableCandidate)
                try LedgerInstallmentLedger.validateTransition(
                    from: previous, to: durableCandidate,
                    allowPlanRemoval: allowingInstallmentPlanRemoval,
                    allowingUnpostedSettingsUpdate: planID,
                    allowingLifecycleAction: lifecycleAction
                )
                try LedgerRecurringLedger.validateTransition(from: previous, to: durableCandidate, action: recurringAction)
                try LedgerExternalEntryMarkers.validateTransition(from: previous, to: durableCandidate)
                try LedgerScreenshotImportReceipt.validateTransition(from: previous, to: durableCandidate,
                                                                     deletingBookID: deletingBookID)
                try LedgerImportHistory.validateTransition(from: previous, to: durableCandidate, action: historyAction)
                try validateCompanionReferences(from: previous, to: durableCandidate)
            }
            if let backupLabel {
                _ = try createBackup(label: backupLabel)
            } else if let previous = previousLedger, let existingData, !replacingEntireLedger,
                      previous.schemaVersion < durableCandidate.schemaVersion {
                try createBackup(beforeMigrating: previous.schemaVersion, originalData: existingData)
            }
            try data.write(to: fileURL, options: .atomic)
            loadedRevision = Revision(data)
            // Keep the exclusive revision lock through the post-commit unlink.
            if !previousImages.isEmpty {
                LedgerImageStorage(directory: directory).removeReleasedImages(previousImages,
                    retaining: Set(durableCandidate.entries.flatMap(\.attachmentPaths)))
            }
        }
    }

    /// Keep the ledger snapshot stable during export or a companion-file update.
    public func withCurrentSnapshot<T>(exclusive: Bool = false, _ access: () throws -> T) throws -> T {
        try LedgerDirectoryLock.withLock(at: fileURL.deletingLastPathComponent(), exclusive: exclusive) {
            try verifyCurrentRevision()
            return try access()
        }
    }

    // The caller holds the ledger directory lock while checking and publishing.
    public func verifyCurrentRevision() throws {
        try verifyRevision(of: readCurrentData())
    }

    private func verifyRevision(of data: Data?) throws {
        if let loadedRevision, loadedRevision != Revision(data) {
            throw PersistenceError.changedOnDisk
        }
    }

    private func validateCompanionReferences(from previous: LedgerDocument, to candidate: LedgerDocument) throws {
        let removedBooks = Set(previous.books.map(\.id)).subtracting(candidate.books.map(\.id))
        let removedCategories = Set(previous.categories.map(\.id)).subtracting(candidate.categories.map(\.id))
        let accounts = Dictionary(candidate.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changedAccounts = previous.accounts.filter { old in
            guard let current = accounts[old.id] else { return true }
            return old.currencyCode != current.currencyCode || old.bookID != current.bookID ||
                (old.sharedAcrossBooks == true) != (current.sharedAcrossBooks == true)
        }
        let tags = Dictionary(candidate.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changedTags = previous.tags.filter { old in
            guard let current = tags[old.id] else { return true }
            return old.bookID != current.bookID || (old.sharedAcrossBooks == true) != (current.sharedAcrossBooks == true)
        }
        guard !removedBooks.isEmpty || !removedCategories.isEmpty || !changedAccounts.isEmpty || !changedTags.isEmpty else { return }

        let affectedAccounts = Dictionary(changedAccounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let affectedTags = Dictionary(changedTags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func losesAccountAccess(_ id: UUID, in book: UUID) -> Bool {
            guard let old = affectedAccounts[id] else { return false }
            guard let current = accounts[id] else { return true }
            return (old.sharedAcrossBooks == true || old.bookID == book) &&
                current.sharedAcrossBooks != true && current.bookID != book
        }
        func losesTagAccess(_ id: UUID, in book: UUID) -> Bool {
            guard let old = affectedTags[id] else { return false }
            return tags[id].map { old.isAvailable(in: book) && !$0.isAvailable(in: book) } ?? true
        }

        // Check the files under the same lock that excludes template/filter writes.
        let stem = fileURL.deletingPathExtension()
        let templates = try LedgerBackupTemplateCodec.loadIfPresent(from: stem.appendingPathExtension("templates.json"))
        for template in templates {
            let book = template.bookID
            let entry = template.entry
            let accountIDs = [entry.accountID, entry.fromAccountID, entry.toAccountID, entry.relatedLoanAccountID,
                              entry.feeMinor > 0 ? entry.feeAccountID : nil,
                              entry.discountMinor > 0 ? entry.discountAccountID : nil] + template.splitLines.map(\.accountID)
            let categoryIDs = [entry.categoryID] + template.splitLines.map(\.categoryID)
            let invalidAccount = accountIDs.compactMap { $0 }.contains { id in
                if losesAccountAccess(id, in: book) { return true }
                guard let old = affectedAccounts[id], let current = accounts[id] else { return false }
                return old.currencyCode != current.currencyCode
            }
            if removedBooks.contains(book) || invalidAccount ||
                categoryIDs.compactMap({ $0 }).contains(where: removedCategories.contains) ||
                entry.tagIDs.contains(where: { losesTagAccess($0, in: book) }) {
                throw PersistenceError.companionReference("记账模板")
            }
        }
        let filters = try FilterPresetPersistence(fileURL: stem.appendingPathExtension("filters.json")).load()
        if filters.contains(where: { filter in
            removedBooks.contains(filter.bookID) ||
                (filter.accountID.map { losesAccountAccess($0, in: filter.bookID) } ?? false) ||
                (filter.categoryID.map(removedCategories.contains) ?? false) ||
                (filter.tagID.map { losesTagAccess($0, in: filter.bookID) } ?? false)
        }) {
            throw PersistenceError.companionReference("筛选方案")
        }
    }

    private func readCurrentData() throws -> Data? {
        do {
            return try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func createBackup(label: String) throws -> URL {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let directory = fileURL.deletingLastPathComponent()
        let baseName = fileURL.deletingPathExtension().lastPathComponent
        let safeLabel = String(label.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        var backupURL = directory.appendingPathComponent("\(baseName).\(safeLabel)-\(stamp).json")
        var collision = 1
        while FileManager.default.fileExists(atPath: backupURL.path) {
            backupURL = directory.appendingPathComponent("\(baseName).\(safeLabel)-\(stamp)-\(collision).json")
            collision += 1
        }
        try FileManager.default.copyItem(at: fileURL, to: backupURL)
        pruneBackups(baseName: baseName, safeLabel: safeLabel, in: directory, retaining: 20)
        return backupURL
    }

    private func pruneBackups(baseName: String, safeLabel: String, in directory: URL, retaining limit: Int) {
        guard limit > 0, !safeLabel.isEmpty else { return }
        let prefix = "\(baseName).\(safeLabel)-"
        let migrationPrefix = "\(baseName).before-migrate-"
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let candidates = urls.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix(prefix) && name.hasSuffix(".json") && !name.hasPrefix(migrationPrefix)
        }.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if lDate != rDate { return lDate > rDate }
            return lhs.lastPathComponent > rhs.lastPathComponent
        }
        guard candidates.count > limit else { return }
        for obsolete in candidates.dropFirst(limit) {
            try? FileManager.default.removeItem(at: obsolete)
        }
    }

    private func createBackup(beforeMigrating schemaVersion: Int, originalData: Data) throws {
        let directory = fileURL.deletingLastPathComponent()
        let baseName = fileURL.deletingPathExtension().lastPathComponent
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        var backupURL = directory.appendingPathComponent("\(baseName).pre-v\(schemaVersion)-\(stamp).json")
        var collision = 1
        while FileManager.default.fileExists(atPath: backupURL.path) {
            backupURL = directory.appendingPathComponent("\(baseName).pre-v\(schemaVersion)-\(stamp)-\(collision).json")
            collision += 1
        }
        try originalData.write(to: backupURL, options: .withoutOverwriting)
    }
}
