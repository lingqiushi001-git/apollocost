import ApolloCostCore
import Foundation

/// Host-side regression for the production iOS controller. Run with run-local-store-smoke.sh.
@main
struct LocalStoreSmoke {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message: message) }
    }

    @MainActor static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let file = root.appendingPathComponent("Documents/ApolloCost/ledger.json")
        let app = try AppLedgerController(ledgerURL: file)
        let originalCount = app.store.entries.count
        try check(originalCount == 14 && app.store.accounts.count == 5, "演示数据初始化失败")
        let alias: String
        if file.path.hasPrefix("/private/var/") {
            alias = String(file.path.dropFirst("/private".count))
        } else if file.path.hasPrefix("/var/") {
            alias = "/private" + file.path
        } else {
            alias = file.path
        }
        let aliasedFile = URL(fileURLWithPath: alias)
        let stale = try AppLedgerController(ledgerURL: aliasedFile)

        let quotes = ["USD": "7.18", "HKD": "0.91", "GBP": "8.96"]
        for (code, rate) in quotes {
            try check(app.store.setCustomRate(rate, for: code) == nil && app.rate(code) == rate,
                      "本地汇率写入失败 " + code)
        }

        let wallet = try required(app.store.accounts.first { $0.currencyCode == "USD" }, "缺少美元账户")
        let category = try required(app.store.ordinaryEntryCategories.first { $0.kind == .expense }, "缺少支出分类")
        let draft = app.store.makeDraft(kind: .expense)
        app.store.selectRecordAccount(wallet.id, draft: draft)
        draft.selectCategory(category)
        draft.amountText = "12.50"
        draft.note = "合成外币费用"
        if let message = app.store.save(draft) { throw Failure(message: message) }
        let saved = try required(app.store.entries.first { $0.note == draft.note }, "未生成外币账单")
        try check(saved.amountMinor == 8_975 && saved.originalAmountMinor == 1_250 && saved.currencyCode == "USD",
                  "美元支出折算不符")
        let reopen = try AppLedgerController(ledgerURL: aliasedFile)
        try check(reopen.store.entries.count == originalCount + 1, "重开未读回新增费用")
        try check(quotes.allSatisfy { reopen.rate($0.key) == $0.value }, "重开未读回汇率")
        try check(stale.replaceWithDemo(populated: false) != nil, "陈旧会话覆盖了新版本")
        if let message = reopen.replaceWithDemo(populated: false) { throw Failure(message: message) }
        let empty = try AppLedgerController(ledgerURL: file)
        try check(empty.store.entries.isEmpty && empty.store.accounts.count == 1, "空账本重开后发生重播种")
        if let message = empty.replaceWithDemo(populated: true) { throw Failure(message: message) }
        let restored = try AppLedgerController(ledgerURL: aliasedFile)
        try check(restored.store.entries.count == originalCount && restored.store.accounts.count == 5,
                  "恢复演示账本失败")

        let incomplete = root.appendingPathComponent("declared-copy/ledger.json")
        try manager.createDirectory(at: incomplete.deletingLastPathComponent(), withIntermediateDirectories: true)
        let marker = incomplete.deletingPathExtension().appendingPathExtension("preferences-scope.json")
        try Data(#"{"format":"ApolloCostLocalPreferenceScope","version":1}"#.utf8).write(to: marker)
        do {
            _ = try AppLedgerController(ledgerURL: incomplete)
            throw Failure(message: "声明本地偏好的副本缺少偏好时仍可打开")
        } catch let error as Failure { throw error }
        catch { try check(!manager.fileExists(atPath: incomplete.path), "副本缺少偏好时仍新建了账本") }

        let damaged = Data("malformed synthetic ledger".utf8)
        try damaged.write(to: file, options: .atomic)
        do {
            _ = try AppLedgerController(ledgerURL: file)
            throw Failure(message: "错误打开损坏账本")
        } catch let error as Failure { throw error }
        catch { try check(try Data(contentsOf: file) == damaged, "启动覆盖损坏账本") }
        print("通过：真实 iOS 演示首建、三币汇率、外币支出、重开、清空/重置、陈旧和损坏文件保护")
    }

    static func required<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message: message) }
        return value
    }
}
