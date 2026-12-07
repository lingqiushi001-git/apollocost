import Foundation

/// Root-local UI context only. It carries no draft, template/external identity,
/// ledger mutation, or globally shared presentation state.
struct OrdinaryEntryRoute: Identifiable {
    enum EntryContext: String, CaseIterable {
        case manual
        case selectedDate
        case startup
        case account
    }

    let id = UUID()
    let entryContext: EntryContext
    let defaultAccountID: UUID?
    let date: Date?
}

enum LedgerOrdinaryEntryPresentationPolicy {
    static func allowsNewEntry(ordinaryAlreadyOpen: Bool, hasOtherLocalPresentation: Bool,
                                hasExternalRequest: Bool, otherWindowOwnsSheet: Bool) -> Bool {
        !ordinaryAlreadyOpen && !hasOtherLocalPresentation && !hasExternalRequest && !otherWindowOwnsSheet
    }
}

struct LedgerQuickEntryActivation {
    private var returnedFromBackground = false

    mutating func applicationDidResignActive() {
        returnedFromBackground = true
    }

    mutating func takeForegroundReturn() -> Bool {
        let isReturn = returnedFromBackground
        returnedFromBackground = false
        return isReturn
    }

    static func allowsForegroundDraft(quickOpen: Bool, foregroundMode: Bool,
                                      isActiveWindow: Bool, hasBlockingModal: Bool,
                                      hasBook: Bool, canPresentDraft: Bool) -> Bool {
        quickOpen && foregroundMode && isActiveWindow && !hasBlockingModal && hasBook && canPresentDraft
    }
}
