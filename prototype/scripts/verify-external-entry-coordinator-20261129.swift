import Foundation

@main struct ExternalCoordinatorChecks {
    @MainActor static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) throws {
            guard value() else { throw NSError(domain: "SyntheticExternalCoordinator", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "FAIL after \(checks): \(label)"]) }
            checks += 1
            print("PASS: \(label)")
        }
        let c = ExternalEntryURLCoordinator()
        let a = UUID(), b = UUID(), requestID = UUID()
        let firstURL = URL(string: "apollocost-validation://quick_record?v=1&request_id=\(requestID)&amount=1.00")!
        let secondURL = URL(string: "apollocost-validation://quick_record?v=1&request_id=\(UUID())&amount=2.00")!
        let request = try LedgerExternalEntryRequest.parse(firstURL.absoluteString, expectedScheme: "apollocost-validation")
        c.receive(firstURL, expectedScheme: "apollocost-validation")
        let first = c.delivery!
        c.receive(firstURL, expectedScheme: "apollocost-validation")
        try check(c.delivery?.id == first.id && c.queuedDeliveryCount == 0, "immediate duplicate delivery coalesces")
        c.receive(secondURL, expectedScheme: "apollocost-validation")
        try check(c.delivery?.id == first.id && c.queuedDeliveryCount == 1, "distinct request waits behind first delivery")
        try check(c.claim(first.id, ownerID: a)?.url == firstURL, "first window claims actual URL")
        try check(c.claim(first.id, ownerID: b) == nil, "another window cannot claim owned delivery")
        c.finishDelivery(first.id, ownerID: b)
        try check(c.delivery?.id == first.id, "another window cannot finish owned delivery")
        try check(c.pendingDisposition(for: request) == .available, "no pending draft initially")
        try check(c.beginPending(request, ownerID: a), "owner begins confirmation draft")
        try check(!c.beginPending(request, ownerID: b), "another window cannot replace pending draft")
        try check(c.pendingDisposition(for: request) == .identical, "same request recognized while pending")
        var changed = request; changed.amountMinor = 999
        try check(c.pendingDisposition(for: changed) == .sameIDDifferentPayload, "same ID changed amount does not replace draft")
        var another = request; another.requestID = UUID()
        try check(c.pendingDisposition(for: another) == .anotherRequest, "different ID is separate pending request")
        c.finishPending(ownerID: b)
        try check(c.pendingRequest == request, "another window cannot cancel owner's draft")
        c.finishDelivery(first.id, ownerID: a)
        let second = c.delivery!
        try check(second.url == secondURL && c.queuedDeliveryCount == 0, "queued distinct URL delivered in order")
        try check(c.claim(second.id, ownerID: b) != nil, "next delivery can belong to another window")
        c.finishDelivery(first.id, ownerID: a)
        try check(c.delivery?.id == second.id, "late completion cannot discard next URL")
        c.finishPending(ownerID: a)
        try check(c.pendingRequest == nil && c.pendingDisposition(for: another) == .available, "explicit cancel releases draft identity")
        try check(c.beginPending(another, ownerID: b), "next window may begin after cancellation")
        c.finishPending(ownerID: a)
        try check(c.pendingRequest == another, "late cancellation cannot discard new owner's draft")
        c.setLocalSheetOpen(true, ownerID: a)
        try check(c.hasLocalSheetOpen(inOtherWindow: b) && !c.hasLocalSheetOpen(inOtherWindow: a), "local sheet ownership distinguishes windows")
        c.setLocalSheetOpen(false, ownerID: b)
        try check(c.hasLocalSheetOpen(inOtherWindow: b), "closing other window's sheet retains first owner")
        c.setLocalSheetOpen(false, ownerID: a)
        try check(!c.hasLocalSheetOpen(inOtherWindow: b), "sheet close releases only its ownership")
        c.finishPending(ownerID: b); c.finishDelivery(second.id, ownerID: b)
        try check(c.pendingRequest == nil && c.delivery == nil && c.queuedDeliveryCount == 0, "all explicit completions leave no request")
        print("PASS: \(checks) synthetic coordinator checks; no app window or ledger accessed")
    }
}
