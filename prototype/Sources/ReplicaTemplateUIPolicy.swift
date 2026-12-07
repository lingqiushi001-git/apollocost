import Foundation

/// HG: local UI policy. Neither preference mutates templates or ledger records.
enum LedgerTemplateSaveDestination: Equatable {
    case unchanged
    case templateList
    case home
}

struct LedgerTemplateApplicationSnapshot<Draft: AnyObject>: Identifiable {
    let id = UUID()
    let templateID: UUID
    let sourceBookID: UUID
    let draft: Draft
}

/// Owned by one Root's view state; it is never stored on the shared ledger Store.
struct TemplateParentRoute: Identifiable {
    let id = UUID()
    let initialTemplateID: UUID
    let date: Date
    let sourceBookID: UUID
}

enum LedgerTemplateUIPolicy {
    static func initialSourceIsCurrent(sourceBookID: UUID?, activeBookID: UUID?) -> Bool {
        guard let sourceBookID else { return false }
        return activeBookID == sourceBookID
    }

    static func acceptsApplicationCompletion(applicationID: UUID, currentApplicationID: UUID?) -> Bool {
        currentApplicationID == applicationID
    }

    /// An application captures one actual object once; later template deletion
    /// cannot replace the owned draft with a newly constructed ordinary entry.
    static func captureApplication<Draft: AnyObject>(
        templateID: UUID, sourceBookID: UUID?, makeDraft: () -> Draft?
    ) -> LedgerTemplateApplicationSnapshot<Draft>? {
        guard let sourceBookID, let draft = makeDraft() else { return nil }
        return LedgerTemplateApplicationSnapshot(templateID: templateID, sourceBookID: sourceBookID, draft: draft)
    }

    static func hasTemplateParent(overview: Bool, direct: Bool, management: Bool) -> Bool {
        overview || direct || management
    }

    static func localOwnerIsOpen(copiedEntry: Bool, auxiliary: Bool, category: Bool,
                                 settings: Bool, templateParent: Bool) -> Bool {
        copiedEntry || auxiliary || category || settings || templateParent
    }

    static func allowsNewEntry(copiedEntry: Bool, templateParent: Bool,
                                otherWindowOwnsSheet: Bool) -> Bool {
        !copiedEntry && !templateParent && !otherWindowOwnsSheet
    }

    static func commitUnavailableReason(templateSourceBookID: UUID?, activeBookID: UUID?,
                                        targetBookID: UUID?) -> String? {
        guard let templateSourceBookID else { return nil }
        guard activeBookID == templateSourceBookID, targetBookID == templateSourceBookID else {
            return "模板草稿暂不能跨账本保存，请切回原账本"
        }
        return nil
    }

    static func allowsShortcut(templateShortcutsEnabled: Bool?) -> Bool {
        templateShortcutsEnabled ?? true
    }

    static func allowsSaveAsTemplate(templateShortcutsEnabled: Bool?) -> Bool {
        templateShortcutsEnabled ?? true
    }

    /// Source management retains add/edit and direct apply while shortcuts are off.
    static func allowsApplication(management: Bool, templateShortcutsEnabled: Bool?) -> Bool {
        management || allowsShortcut(templateShortcutsEnabled: templateShortcutsEnabled)
    }

    /// Only the ordinary completion action consumes the source return preference.
    /// "Save and record again" retains its existing editor continuation contract.
    static func destinationAfterSave(
        templateID: UUID?,
        isTemplateEditor: Bool,
        succeeded: Bool,
        recordsAgain: Bool = false,
        returnsHomeAfterTemplateEntry: Bool?
    ) -> LedgerTemplateSaveDestination {
        guard succeeded, templateID != nil, !isTemplateEditor, !recordsAgain else {
            return .unchanged
        }
        return (returnsHomeAfterTemplateEntry ?? true) ? .home : .templateList
    }
}

/// A parent list cannot dismiss while its application sheet is still presented.
/// Latch the completed save, consume only after the child sheet did dismiss.
struct LedgerTemplateModalCompletion: Equatable {
    private(set) var pendingDestination: LedgerTemplateSaveDestination = .unchanged
    private(set) var hasDismissed = false

    mutating func didCompleteSave(destination: LedgerTemplateSaveDestination) {
        guard !hasDismissed, pendingDestination == .unchanged, destination != .unchanged else { return }
        pendingDestination = destination
    }

    /// True means the parent may now close and route to the home page.
    /// False leaves the list mounted, including cancellation and failed saves.
    mutating func applicationDidDismiss() -> Bool {
        guard !hasDismissed else { return false }
        hasDismissed = true
        let shouldReturnHome = pendingDestination == .home
        pendingDestination = .unchanged
        return shouldReturnHome
    }
}
