import Foundation

@main struct StageOneFixtureCheck {
    @MainActor static func main() {
        do { try run() }
        catch { fputs("Fixture check failed: \(error.localizedDescription)\n", stderr); exit(1) }
    }
    @MainActor static func run() throws {
        guard CommandLine.arguments.count == 4 else { throw CocoaError(.fileReadInvalidFileName) }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let baselineURL = URL(fileURLWithPath: CommandLine.arguments[2])
        let authorizedURL = URL(fileURLWithPath: CommandLine.arguments[3])
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(LedgerDocument.self, from: Data(contentsOf: source))
        let baseline = try decoder.decode(LedgerDocument.self, from: Data(contentsOf: baselineURL))
        let authorized = try decoder.decode([LedgerEntry].self, from: Data(contentsOf: authorizedURL))
        func require(_ test: Bool, _ message: String) throws {
            if !test { throw NSError(domain: "FictionalFixtureIntegrity", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        try require(document.books.count == 1 && document.books[0].name == "实验iCost1024", "Unexpected fixture identity")
        try require(baseline.entries.count == 7 && authorized.count == 3, "Unexpected baseline or authorized sample count")
        try require(Set(document.entries.map(\.id)).count == 10 && document.entries.count == 10, "Unexpected or duplicate bill; possible accidental posting")
        let expected = baseline.entries + authorized
        try require(expected.allSatisfy { item in document.entries.first(where: { $0.id == item.id }) == item }, "A bill differs from the frozen authorized samples")
        try require(document.entries.allSatisfy { $0.attachmentPaths.isEmpty && $0.location == nil }, "Fixture contains unexpected attachments or location")
        try require(authorized.first(where: { $0.kind == .transfer })?.amountMinor == 700 && authorized.first(where: { $0.kind == .income })?.amountMinor == 350 && authorized.first(where: { $0.kind == .expense })?.amountMinor == 525, "Authorized sample amounts changed")

        // Read the real store calculations on a disposable copy, never migrate the running preview.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ApolloCostStage1Check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let copy = root.appendingPathComponent("ledger.json")
        try FileManager.default.copyItem(at: source, to: copy)
        let store = LedgerStore(fileURL: copy)
        try require(store.storageMessage == nil && store.entries.count == 10, "Store could not safely load the fixture")
        guard let a = store.accounts.first(where: { $0.name == "实验A20261024" }),
              let b = store.accounts.first(where: { $0.name == "实验B20261024" }) else { throw CocoaError(.fileReadCorruptFile) }
        let aBalance = store.balanceMinor(for: a.id), bBalance = store.balanceMinor(for: b.id)
        try require(aBalance == 98450 && bBalance == 50750 && store.totalBalanceMinor == 149200, "Actual balances differ from UI samples")
        let date = ISO8601DateFormatter().date(from: "2026-11-11T20:00:00Z")!
        let period = Calendar.current.dateInterval(of: .month, for: date)!
        let totals = store.incomeExpenseStatistics(from: period.start, to: period.end)
        try require(totals.income == 375 && totals.expense == 1175, "Actual income or expense differs from UI samples")
        let result: [String: Any] = ["entry_count": store.entries.count, "a_balanceMinor": aBalance,
            "b_balanceMinor": bBalance, "netMinor": store.totalBalanceMinor,
            "incomeMinor": totals.income, "expenseMinor": totals.expense,
            "authorized_records_match": true, "original_records_match": true]
        print(String(data: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
    }
}
