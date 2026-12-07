import Foundation

@main
struct VerifyInstallmentPreviewGE {
    static var assertions = 0
    static let bookID = UUID(uuidString: "00000000-0000-0000-0000-000000000201")!
    static let accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000202")!
    static let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000203")!

    static func main() throws {
        try testValidatedReadOnlyPreview()
        print("PASS: \(assertions) GE preview API increment assertions")
    }

    static func testValidatedReadOnlyPreview() throws {
        let zeroFalse = draft(precision: 0, interestRounding: false)
        let original = zeroFalse
        let previewZeroFalse = try LedgerInstallmentDomain.previewAllocations(from: zeroFalse)
        check(previewZeroFalse.map(\.principalMinor) == [437, 300, 300]
              && previewZeroFalse.map(\.interestMinor) == [34, 33, 33],
              "0dp false preview matches the saved source vector")

        let previewZeroDefault = try LedgerInstallmentDomain.previewAllocations(
            from: draft(precision: 0, interestRounding: nil)
        )
        check(previewZeroDefault.map(\.principalMinor) == [437, 300, 300]
              && previewZeroDefault.map(\.interestMinor) == [100, 0, 0],
              "0dp nil preview keeps the default integer-interest vector")

        let previewOne = try LedgerInstallmentDomain.previewAllocations(from: draft(precision: 1))
        check(previewOne.map(\.principalMinor) == [337, 350, 350]
              && previewOne.map(\.interestMinor) == [40, 30, 30],
              "1dp preview matches the saved source vector")

        let previewTwo = try LedgerInstallmentDomain.previewAllocations(from: draft(precision: 2))
        check(previewTwo.map(\.principalMinor) == [345, 346, 346]
              && previewTwo.map(\.interestMinor) == [34, 33, 33],
              "legacy 2dp preview keeps the existing allocation path")
        check(previewTwo.count == 3, "preview returns one principal-interest pair per requested term")

        _ = try LedgerInstallmentDomain.previewAllocations(from: zeroFalse)
        check(zeroFalse == original, "preview does not mutate the input draft")

        try expectError("3dp preview reports the current unsupported-precision boundary") {
            let value = draft(precision: 3)
            _ = try LedgerInstallmentDomain.previewAllocations(from: value)
        }
        try expectError("invalid term count rejects without making a partial preview") {
            var value = draft(precision: 2)
            value.termCount = 0
            _ = try LedgerInstallmentDomain.previewAllocations(from: value)
        }
    }

    static func draft(precision: Int, interestRounding: Bool? = nil) -> LedgerInstallmentPlanDraft {
        LedgerInstallmentPlanDraft(
            bookID: bookID, name: "仅预览", creditAccountID: accountID,
            categoryID: categoryID, principalMinor: 1_037, termCount: 3,
            interestMinor: 100,
            firstPlannedAt: Date(timeIntervalSince1970: 1_797_408_000),
            note: "不创建计划", precisionDigits: precision,
            integerInterestRounding: interestRounding
        )
    }

    static func expectError(_ label: String, operation: () throws -> Void) throws {
        do {
            try operation()
            fatalError("Expected preview error: \(label)")
        } catch is LedgerInstallmentDomainError {
            check(true, label)
        }
    }

    static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        assertions += 1
        guard condition() else { fatalError("FAIL: \(label)") }
    }
}
