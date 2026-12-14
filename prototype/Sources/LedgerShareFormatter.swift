import Foundation

public enum LedgerShareFormatter {
    public static func markdownForPeriod(
        bookName: String,
        periodTitle: String,
        currencyCode: String,
        totals: (income: Int64, expense: Int64, balance: Int64),
        entries: [LedgerEntry],
        accountNames: [UUID: String],
        categoryNames: [UUID: String],
        tagNames: [UUID: String],
        moneyDisplay: LedgerMoneyDisplayOptions = LedgerMoneyDisplayOptions()
    ) -> String {
        let sortedEntries = entries.sorted { lhs, rhs in
            if lhs.accountingDate != rhs.accountingDate { return lhs.accountingDate > rhs.accountingDate }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let safeBook = inlineText(bookName.isEmpty ? "默认账本" : bookName)
        let safePeriod = inlineText(periodTitle)
        let safeCurrency = inlineText(currencyCode.isEmpty ? "CNY" : currencyCode)

        var lines: [String] = []
        lines.append("# \(safeBook) · \(safePeriod) 账本报告")
        lines.append("")
        lines.append("- **账本**：\(safeBook)")
        lines.append("- **周期**：\(safePeriod)")
        lines.append("- **本位币**：\(safeCurrency)")
        lines.append("- **流水笔数**：\(sortedEntries.count) 笔")
        lines.append("")
        lines.append("## 收支汇总")
        lines.append("")
        lines.append("| 指标 | 金额 |")
        lines.append("| :--- | ---: |")
        lines.append("| 收入 | \(formatMoney(totals.income, code: safeCurrency, moneyDisplay: moneyDisplay)) |")
        lines.append("| 支出 | \(formatMoney(totals.expense, code: safeCurrency, moneyDisplay: moneyDisplay)) |")
        lines.append("| 结余 | \(formatMoney(totals.balance, code: safeCurrency, moneyDisplay: moneyDisplay)) |")
        lines.append("")
        lines.append("## 流水明细")
        lines.append("")

        if sortedEntries.isEmpty {
            lines.append("本周期暂无流水记录。")
        } else {
            lines.append("| 日期 | 类型 | 分类 | 账户 | 金额 | 标签 | 备注 |")
            lines.append("| :--- | :--- | :--- | :--- | ---: | :--- | :--- |")
            let dateFormatter = DateFormatter()
            dateFormatter.locale = Locale(identifier: "en_US_POSIX")
            dateFormatter.calendar = Calendar(identifier: .gregorian)
            dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"

            for entry in sortedEntries {
                let dateText = dateFormatter.string(from: entry.accountingDate)
                let kindText = escapedCell(entry.kind.title)
                let categoryText = resolvedCategory(entry, categoryNames: categoryNames)
                let accountText = resolvedAccountSummary(entry, accountNames: accountNames)
                let amountText = escapedCell(formattedEntryAmount(entry, moneyDisplay: moneyDisplay))
                let tagsText = entry.tagIDs.compactMap { tagNames[$0] }.joined(separator: ", ")
                let noteText = escapedCell(entry.note)
                lines.append("| \(dateText) | \(kindText) | \(escapedCell(categoryText)) | \(escapedCell(accountText)) | \(amountText) | \(escapedCell(tagsText.isEmpty ? "—" : tagsText)) | \(noteText.isEmpty ? "—" : noteText) |")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func markdownForEntry(
        _ entry: LedgerEntry,
        bookName: String,
        accountSummary: String,
        categoryName: String,
        tagNames: [String],
        refundedMinor: Int64 = 0,
        moneyDisplay: LedgerMoneyDisplayOptions = LedgerMoneyDisplayOptions()
    ) -> String {
        let titleText = inlineText(categoryName.isEmpty ? entry.kind.title : categoryName)
        let safeBook = inlineText(bookName.isEmpty ? "默认账本" : bookName)
        let safeAccount = inlineText(accountSummary.isEmpty ? "未选择账户" : accountSummary)

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        var lines: [String] = []
        lines.append("# \(titleText) · 单条记录")
        lines.append("")
        lines.append("| 项目 | 内容 |")
        lines.append("| :--- | :--- |")
        lines.append("| 收支类型 | \(escapedCell(entry.kind.title)) |")
        lines.append("| 记账时间 | \(dateFormatter.string(from: entry.accountingDate)) |")
        lines.append("| 所属账本 | \(escapedCell(safeBook)) |")
        lines.append("| \(entry.kind == .transfer ? "账户路径" : "账户") | \(escapedCell(safeAccount)) |")
        lines.append("| 分类 | \(escapedCell(titleText)) |")
        lines.append("| 金额 | \(escapedCell(formattedEntryAmount(entry, moneyDisplay: moneyDisplay))) |")

        if entry.currencyCode != "CNY" {
            lines.append("| 折合人民币 | \(escapedCell(formatMoney(entry.amountMinor, code: "CNY", moneyDisplay: moneyDisplay))) |")
            if let rate = entry.exchangeRate, !rate.isEmpty {
                lines.append("| 入账汇率 | \(escapedCell(rate)) |")
            }
        }
        if entry.discountMinor != 0 {
            lines.append("| 优惠 | \(escapedCell(moneyDisplay.entryDiscount(entry))) |")
        }
        if entry.feeMinor != 0 {
            lines.append("| 手续费 | \(escapedCell(moneyDisplay.entryFee(entry))) |")
        }
        if entry.kind == .expense && refundedMinor > 0 {
            let paid = entry.expensePaidMinor
            let net = max(0, paid - min(paid, refundedMinor))
            lines.append("| 已退金额 | \(escapedCell(formatMoney(refundedMinor, code: "CNY", moneyDisplay: moneyDisplay))) |")
            lines.append("| 退款后净额 | \(escapedCell(formatMoney(net, code: "CNY", moneyDisplay: moneyDisplay))) |")
        }
        if !tagNames.isEmpty {
            lines.append("| 标签 | \(escapedCell(tagNames.joined(separator: "、"))) |")
        }
        if !entry.note.isEmpty {
            lines.append("| 备注 | \(escapedCell(entry.note)) |")
        }
        return lines.joined(separator: "\n")
    }

    private static func formatMoney(_ minor: Int64, code: String, moneyDisplay: LedgerMoneyDisplayOptions) -> String {
        let normalizedMinor = minor == 0 ? 0 : minor
        return moneyDisplay.currency(normalizedMinor, code: code)
    }

    private static func formattedEntryAmount(_ entry: LedgerEntry, moneyDisplay: LedgerMoneyDisplayOptions) -> String {
        let raw = moneyDisplay.entryAmount(entry)
        if let original = entry.originalAmountMinor, original == 0 {
            return stripLeadingSign(raw)
        }
        if entry.originalAmountMinor == nil && entry.amountMinor == 0 {
            return stripLeadingSign(raw)
        }
        return raw
    }

    private static func stripLeadingSign(_ value: String) -> String {
        if let first = value.first, first == "-" || first == "−" || first == "+" {
            return String(value.dropFirst())
        }
        return value
    }

    private static func resolvedCategory(_ entry: LedgerEntry, categoryNames: [UUID: String]) -> String {
        if let id = entry.categoryID, let resolved = categoryNames[id], !resolved.isEmpty {
            return resolved
        }
        return entry.category.isEmpty ? entry.kind.defaultCategory : entry.category
    }

    private static func resolvedAccountSummary(_ entry: LedgerEntry, accountNames: [UUID: String]) -> String {
        if entry.kind == .transfer {
            let fromName = entry.fromAccountID.flatMap { accountNames[$0] } ?? "外部账户"
            let toName = entry.toAccountID.flatMap { accountNames[$0] } ?? "外部账户"
            return "\(fromName) → \(toName)"
        }
        return entry.accountID.flatMap { accountNames[$0] } ?? "未选择账户"
    }

    private static func inlineText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapedCell(_ text: String) -> String {
        inlineText(text).replacingOccurrences(of: "|", with: "\\|")
    }
}
