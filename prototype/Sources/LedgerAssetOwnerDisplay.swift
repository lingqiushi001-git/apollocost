import Foundation

/// Source type 220. This local candidate supports the existing multi-book-on
/// product subset; the explicit AND remains usable by a future real book gate.
public struct LedgerAssetOwnerOptions: Equatable, Sendable {
    public let isMultiBookEnabled: Bool
    public let ownerSelectionEnabled: Bool

    public init(isMultiBookEnabled: Bool, ownerSelectionEnabled: Bool? = nil) {
        self.isMultiBookEnabled = isMultiBookEnabled
        self.ownerSelectionEnabled = ownerSelectionEnabled ?? false
    }

    public var isEffective: Bool { isMultiBookEnabled && ownerSelectionEnabled }
}

/// Presentation-only owner policy. No account mutation, record eligibility,
/// financial posting, persistence, or preference storage is performed here.
public enum LedgerAssetOwnerDisplay {
    public struct Candidate: Equatable, Sendable {
        public init(id: UUID, ownerBookID: UUID?, isArchived: Bool) {
            self.id = id
            self.ownerBookID = ownerBookID
            self.isArchived = isArchived
        }

        public let id: UUID
        public let ownerBookID: UUID?
        public let isArchived: Bool
    }

    /// Local all-books display is represented by visibleInAllBooks, whereas
    /// sharedAcrossBooks describes posting/record scope and must not replace it.
    public static func ownerBookID(bookID: UUID?, visibleInAllBooks: Bool?) -> UUID? {
        visibleInAllBooks == true ? nil : bookID
    }

    public static func includes(ownerBookID: UUID?, isArchived: Bool,
                         activeBookID: UUID?, options: LedgerAssetOwnerOptions,
                         includesArchived: Bool) -> Bool {
        guard let activeBookID else { return false }
        guard includesArchived || !isArchived else { return false }
        return !options.isEffective || ownerBookID == nil || ownerBookID == activeBookID
    }

    /// Preserves input order; the existing account/group sorting remains owned
    /// by its current UI consumers rather than this new preference.
    public static func filteredIDs(_ candidates: [Candidate], activeBookID: UUID?,
                            options: LedgerAssetOwnerOptions,
                            includesArchived: Bool) -> [UUID] {
        candidates.filter {
            includes(ownerBookID: $0.ownerBookID, isArchived: $0.isArchived,
                     activeBookID: activeBookID, options: options,
                     includesArchived: includesArchived)
        }.map(\.id)
    }
}
