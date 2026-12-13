import Foundation

@main @MainActor enum GroupedClaimEditChecks {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { precondition(value(), label); checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-group-edit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = LedgerBook(name: "实验合并编辑"), other = LedgerBook(name: "实验隔离")
        var a = LedgerAccount(name: "实验垫付", openingBalanceMinor: 10000, bookID: book.id)
        var b = LedgerAccount(name: "实验到账", openingBalanceMinor: 0, bookID: book.id)
        a.sharedAcrossBooks = true
        b.sharedAcrossBooks = true
        let category = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        let sourceDate = Date(timeIntervalSinceNow: -600), receiptDate = Date(timeIntervalSinceNow: -100)
        let first = LedgerEntry(date: sourceDate, kind: .expense, amountMinor: 1000, accountID: a.id, category: category.name, note: "实验支出10", bookID: book.id, categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
        let second = LedgerEntry(date: sourceDate.addingTimeInterval(1), kind: .expense, amountMinor: 500, accountID: a.id, category: category.name, note: "实验支出5", bookID: book.id, categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
        let untouched = LedgerEntry(date: sourceDate, kind: .income, amountMinor: 777, category: "实验隔离收入", note: "保留", bookID: other.id)
        let path = root.appendingPathComponent("group.json")
        try LedgerPersistence(fileURL: path).save(LedgerDocument(books: [book, other], accounts: [a, b], categories: [category], tags: [], entries: [first, second, untouched]))
        let persistedUntouched = try LedgerPersistence(fileURL: path).loadOrSeed().entries.first { $0.id == untouched.id }!
        let store = LedgerStore(fileURL: path); store.selectBook(book.id)
        let sourceIDs: Set<UUID> = [first.id, second.id]
        check(store.applyReplicaBatchReimbursement(expenseIDs: sourceIDs, accountID: b.id, date: receiptDate, amountText: "15") == nil, "create full15 aggregate")
        let receiptID = store.entries.first { $0.isGroupedReimbursementReceipt }!.id
        let settledSources = store.entries.filter { sourceIDs.contains($0.id) }
        func receipt() -> LedgerEntry { store.entries.first { $0.id == receiptID }! }
        func differences() -> [LedgerEntry] { store.entries.filter { $0.reimbursementAdjustmentReceiptID == receiptID } }
        func edit(_ amount: String, _ account: UUID? = nil, _ date: Date? = nil, _ note: String = "实验收据备注") -> String? {
            store.updateReplicaReimbursementReceipt(receiptID: receiptID, amountText: amount, accountID: account ?? b.id, date: date ?? receiptDate, note: note)
        }
        check(receipt().note.isEmpty && differences().isEmpty, "full receipt has no fabricated note or difference")
        check(store.balanceMinor(for: a.id) == 8500 && store.balanceMinor(for: b.id) == 1500, "cash posted once")
        check(edit("17") == nil, "BL15 to17 saves")
        check(receipt().amountMinor == 1700 && receipt().reimbursementAllocations!.values.reduce(0,+) == 1700, "receipt identity and allocation conservation")
        check(differences().count == 1 && differences()[0].kind == .income && differences()[0].amountMinor == 200 && differences()[0].accountID == b.id, "income difference2 follows receipt")
        check(differences()[0].note == "实验收据备注", "difference stores user remark only")
        check(receipt().groupedReimbursementSubtitle(in: store.entries) == "共2笔 · 实验收据备注", "receipt count is derived alongside user note")
        check(differences()[0].groupedReimbursementSubtitle(in: store.entries) == "批量报销2笔 · 实验收据备注", "difference count is derived alongside user note")
        check(store.entries.filter { sourceIDs.contains($0.id) } == settledSources, "editing receipt preserves every settled-source field")
        check(store.balanceMinor(for: b.id) == 1700 && store.balanceMinor(for: a.id) == 8500, "difference never double-posts cash")
        let overpaidDifferenceBeforeNote = differences()[0], allocationsBeforeNote = receipt().reimbursementAllocations
        check(edit("17", b.id, receiptDate, "实验收据第二版") == nil, "BN overpaid receipt note-only edit saves")
        check(differences()[0] == overpaidDifferenceBeforeNote && receipt().reimbursementAllocations == allocationsBeforeNote, "note-only edit preserves every difference field and original allocation")
        check(receipt().note == "实验收据第二版" && differences()[0].note == "实验收据备注", "overpaid receipt and difference keep independent remarks")
        let noteReopened = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(noteReopened.entries.first { $0.id == receiptID }?.note == "实验收据第二版" && noteReopened.entries.first { $0.id == overpaidDifferenceBeforeNote.id }?.note == "实验收据备注", "restart data preserves independent notes")
        check(edit("17", a.id, receiptDate, "实验收据第二版") == nil, "move aggregate endpoint toA")
        check(store.balanceMinor(for: a.id) == 10200 && store.balanceMinor(for: b.id) == 0 && differences()[0].accountID == a.id, "whole receipt and difference follow account")
        check(differences()[0].note == "实验收据第二版", "financial account edit refreshes difference from receipt note")
        check(edit("13") == nil, "overpaid to underpaid group edit saves")
        check(differences().count == 1 && differences()[0].kind == .expense && differences()[0].amountMinor == 200 && differences()[0].accountID == b.id, "expense difference2 on receipt account")
        check(store.balanceMinor(for: a.id) == 8500 && store.balanceMinor(for: b.id) == 1300, "underpayment cash remains13")
        check(store.reimbursementOverviewTotals.reimbursed == 1500 && store.reimbursementOverviewTotals.pending == 0, "source settlement stays15")
        let underpaidDifferenceBeforeNote = differences()[0]
        check(edit("13", b.id, receiptDate, "实验不足备注第二版") == nil, "BN underpaid receipt note-only edit saves")
        check(differences()[0] == underpaidDifferenceBeforeNote && receipt().note == "实验不足备注第二版", "underpaid difference keeps its own remark and all fields on note-only edit")
        check(store.balanceMinor(for: a.id) == 8500 && store.balanceMinor(for: b.id) == 1300 && store.entries.filter { sourceIDs.contains($0.id) } == settledSources, "note-only changes preserve cash and settled source fields")
        let metadataPath = root.appendingPathComponent("underpaid-metadata.json")
        try Data(contentsOf: path).write(to: metadataPath)
        let metadataStore = LedgerStore(fileURL: metadataPath); metadataStore.selectBook(book.id)
        let metadataBaseline = metadataStore.entries, metadataDifferenceID = differences()[0].id
        let metadataDraft = metadataStore.makeDraft(kind: .expense, editing: metadataDifferenceID)
        metadataDraft.note = "实验差额独立备注"; metadataDraft.excludeFromIncomeExpense = true; metadataDraft.excludeFromBudget = true
        check(metadataStore.save(metadataDraft) == nil, "underpaid group detail saves own note and both exclusion toggles")
        let metadataDifference = metadataStore.entries.first { $0.id == metadataDifferenceID }!
        check(metadataDifference.note == "实验差额独立备注" && metadataDifference.excludeFromIncomeExpense && metadataDifference.excludeFromBudget, "both underpaid difference exclusion values retained")
        check(metadataStore.entries.filter { $0.id != metadataDifferenceID } == metadataBaseline.filter { $0.id != metadataDifferenceID }, "difference metadata does not rewrite receipt or settled sources")
        check(metadataStore.balanceMinor(for: a.id) == 8500 && metadataStore.balanceMinor(for: b.id) == 1300 && metadataStore.entries.count == metadataBaseline.count, "difference metadata changes neither cash nor financial row count")
        let restoredMetadata = metadataStore.makeDraft(kind: .expense, editing: metadataDifferenceID)
        restoredMetadata.excludeFromIncomeExpense = false; restoredMetadata.excludeFromBudget = false
        check(metadataStore.save(restoredMetadata) == nil, "underpaid difference exclusions can be restored through same detail path")
        check(metadataStore.entries.first { $0.id == metadataDifferenceID }?.reimbursementAdjustmentReceiptID == receiptID, "detail toggle roundtrip retains exact receipt relationship")
        let earlier = sourceDate.addingTimeInterval(-86400)
        let beforeInvalidDate = try Data(contentsOf: path)
        check(edit("13", b.id, earlier, "") != nil && (try? Data(contentsOf: path)) == beforeInvalidDate, "reject backdating before sources")
        let revisedDate = sourceDate.addingTimeInterval(10)
        check(edit("13", b.id, revisedDate, "") == nil, "allow date after sources")
        check(receipt().date == revisedDate && differences()[0].date == revisedDate.addingTimeInterval(1), "group difference follows receipt date")
        check(differences()[0].note.isEmpty && store.entries.filter { sourceIDs.contains($0.id) } == settledSources, "empty group note does not inherit parent note")
        check(edit("15", b.id, receiptDate, "") == nil && differences().isEmpty, "full amount removes statistical difference")
        let fullBytes = try Data(contentsOf: path)
        check(edit("15", b.id, receiptDate, "") == nil && (try? Data(contentsOf: path)) == fullBytes, "full15 no-op byte exact")
        check(edit("17") == nil, "income difference recreated after full amount")
        check(edit("17", b.id, receiptDate, "实验迁移前收据独立备注") == nil && differences()[0].note == "实验收据备注", "prepare independently noted receipt and difference for migration regression")
        let saved = try LedgerPersistence(fileURL: path).loadOrSeed()
        let reopened = LedgerStore(fileURL: path); reopened.selectBook(book.id)
        check(reopened.entries == saved.entries.filter { $0.bookID == book.id } && reopened.balanceMinor(for: b.id) == 1700, "restart preserves every persisted group field")
        check(saved.schemaVersion == 45 && receipt().reimbursementAllocationSnapshot?.history.count == 4, "v45 stores each amount revision")
        check(saved.entries.first { $0.id == untouched.id } == persistedUntouched, "other book entry unchanged")
        check(store.ordinaryEntryCategories.allSatisfy { $0.isReimbursementSystemCategory != true }, "generated differences remain outside ordinary category grid")
        let movePath = root.appendingPathComponent("move.json"); try LedgerPersistence(fileURL: movePath).save(saved)
        let moving = LedgerStore(fileURL: movePath); moving.selectBook(book.id)
        let moveBefore = try Data(contentsOf: movePath)
        check(moving.batchMoveRecords(entryIDs: [first.id, receiptID], to: other.id) != nil && (try? Data(contentsOf: movePath)) == moveBefore, "mixed parent and receipt selection remains guarded")
        check(moving.batchMoveRecords(entryIDs: sourceIDs, to: other.id) == nil, "BL both-parent overpaid migration saves")
        let expectedClosure = sourceIDs.union([receiptID, differences()[0].id])
        check(moving.activeBookID == other.id && Set(moving.entries.filter { expectedClosure.contains($0.id) }.map(\.id)) == expectedClosure, "migration switches book with all four identities")
        check(moving.entries.filter { expectedClosure.contains($0.id) }.allSatisfy { $0.bookID == other.id }, "all four records have target ownership")
        check(moving.balanceMinor(for: a.id) == 8500 && moving.balanceMinor(for: b.id) == 1700, "migration preserves shared-account cash")
        check(moving.entries.first { $0.id == receiptID }?.reimbursementAllocations == receipt().reimbursementAllocations, "migration preserves allocation identity")
        check(moving.batchMoveRecords(entryIDs: sourceIDs, to: book.id) == nil && moving.activeBookID == book.id, "same two parents reverse entire group")
        check(Set(moving.entries.map(\.id)) == expectedClosure && moving.entries.allSatisfy { $0.bookID == book.id }, "reverse restores all closure identities and books")
        check(moving.entries.filter { expectedClosure.contains($0.id) }.allSatisfy { row in
            guard let original = saved.entries.first(where: { $0.id == row.id }) else { return false }
            var comparable = row; comparable.updatedAt = original.updatedAt
            return comparable == original
        }, "reverse restores financial and relationship fields, excluding update timestamp")
        let underMovePath = root.appendingPathComponent("under-move.json"); try LedgerPersistence(fileURL: underMovePath).save(saved)
        let underMoving = LedgerStore(fileURL: underMovePath); underMoving.selectBook(book.id)
        check(underMoving.updateReplicaReimbursementReceipt(receiptID: receiptID, amountText: "13", accountID: b.id, date: receiptDate, note: "") == nil, "prepare isolated underpaid group")
        let underDifferenceID = underMoving.entries.first { $0.reimbursementAdjustmentReceiptID == receiptID }!.id
        let underNoteDraft = underMoving.makeDraft(kind: .expense, editing: underDifferenceID)
        underNoteDraft.note = "实验BP差额独立备注"
        check(underMoving.save(underNoteDraft) == nil, "BP independent underpaid difference note saves before migration")
        let underBaseline = try LedgerPersistence(fileURL: underMovePath).loadOrSeed()
        let underMoveBytes = try Data(contentsOf: underMovePath)
        let underClosureIDs = sourceIDs.union([receiptID, underDifferenceID])
        check(underMoving.batchMoveRecords(entryIDs: underClosureIDs, to: other.id) != nil && (try? Data(contentsOf: underMovePath)) == underMoveBytes, "explicit receipt and difference selection cannot broaden BOTHparent scope")
        check(underMoving.batchMoveRecords(entryIDs: [first.id, receiptID], to: other.id) != nil && (try? Data(contentsOf: underMovePath)) == underMoveBytes, "parent mixed with receipt remains guarded")
        for selectedParent in [first.id, second.id] {
            let singlePath = root.appendingPathComponent("under-single-" + selectedParent.uuidString + ".json")
            try LedgerPersistence(fileURL: singlePath).save(underBaseline)
            let single = LedgerStore(fileURL: singlePath); single.selectBook(book.id)
            check(single.batchMoveRecords(entryIDs: [selectedParent], to: other.id) == nil, "BS either one parent carries entire underpaid group")
            check(single.activeBookID == other.id && Set(single.entries.filter { underClosureIDs.contains($0.id) }.map(\.id)) == underClosureIDs && single.entries.filter { underClosureIDs.contains($0.id) }.allSatisfy { $0.bookID == other.id }, "single selection carries every closure identity once to target")
            check(single.balanceMinor(for: a.id) == 8500 && single.balanceMinor(for: b.id) == 1300, "single selection preserves source principal and13 cash")
            check(single.entries.first { $0.id == receiptID }?.note == "" && single.entries.first { $0.id == underDifferenceID }?.note == "实验BP差额独立备注", "single selection preserves independent notes")
            check(Set(single.ordinaryEntryCategories.map(\.name)) == ["餐饮"], "single selection maps unselected source and hides system categories")
            let singleTarget = try LedgerPersistence(fileURL: singlePath).loadOrSeed()
            check(singleTarget.entries.first { $0.id == untouched.id } == persistedUntouched, "single selection leaves preexisting target row intact")
            let singleRestart = LedgerStore(fileURL: singlePath); singleRestart.selectBook(other.id)
            check(singleRestart.entries == singleTarget.entries.filter { $0.bookID == other.id }, "restart preserves every single-selection migrated field")
            let reverseParent = selectedParent == first.id ? second.id : first.id
            check(singleRestart.batchMoveRecords(entryIDs: [reverseParent], to: book.id) == nil, "other single parent reverses entire underpaid group")
            check(Set(singleRestart.entries.map(\.id)) == underClosureIDs && singleRestart.entries.allSatisfy { row in
                guard let original = underBaseline.entries.first(where: { $0.id == row.id }) else { return false }
                var comparable = row; comparable.updatedAt = original.updatedAt
                return comparable == original
            }, "single-selection roundtrip restores every source category financial and relationship field")
            check(singleRestart.balanceMinor(for: a.id) == 8500 && singleRestart.balanceMinor(for: b.id) == 1300, "single-selection reverse never reposts cash")
        }
        for amount in ["15", "17"] {
            for selectedParent in [first.id, second.id] {
                let singlePath = root.appendingPathComponent("BU-single-" + amount + "-" + selectedParent.uuidString + ".json")
                try LedgerPersistence(fileURL: singlePath).save(underBaseline)
                var single = LedgerStore(fileURL: singlePath); single.selectBook(book.id)
                check(single.updateReplicaReimbursementReceipt(receiptID: receiptID, amountText: amount, accountID: b.id, date: receiptDate, note: "实验BU到账独立备注") == nil, "BU prepare full or overpaid group")
                if let difference = single.entries.first(where: { $0.reimbursementAdjustmentReceiptID == receiptID }) {
                    let draft = single.makeDraft(kind: .income, editing: difference.id); draft.note = "实验BU差额独立备注"
                    check(single.save(draft) == nil, "BU independent difference note saves")
                }
                let baseline = try LedgerPersistence(fileURL: singlePath).loadOrSeed()
                single = LedgerStore(fileURL: singlePath); single.selectBook(book.id)
                let closureIDs = Set(baseline.entries.filter { $0.bookID == book.id }.map(\.id))
                let cash: Int64 = amount == "15" ? 1500 : 1700
                check(closureIDs.count == (amount == "15" ? 3 : 4), "BU exact closure count")
                let bytes = try Data(contentsOf: singlePath)
                check(single.batchMoveRecords(entryIDs: [selectedParent, receiptID], to: other.id) != nil && (try? Data(contentsOf: singlePath)) == bytes, "BU extra receipt rejects atomically")
                check(single.batchMoveRecords(entryIDs: [selectedParent], to: other.id) == nil, "BU either single source carries full or overpaid group")
                check(single.activeBookID == other.id && Set(single.entries.filter { closureIDs.contains($0.id) }.map(\.id)) == closureIDs && single.entries.filter { closureIDs.contains($0.id) }.allSatisfy { $0.bookID == other.id }, "BU all identities move exactly once")
                check(single.balanceMinor(for: a.id) == 8500 && single.balanceMinor(for: b.id) == cash, "BU principal and receipt cash preserved")
                check(Set(single.ordinaryEntryCategories.map(\.name)) == ["餐饮"], "BU unselected source mapped and system category hidden")
                let target = try LedgerPersistence(fileURL: singlePath).loadOrSeed()
                check(target.entries.first { $0.id == untouched.id } == persistedUntouched, "BU preexisting target untouched")
                check(single.entries.filter { closureIDs.contains($0.id) }.allSatisfy { row in
                    guard let original = baseline.entries.first(where: { $0.id == row.id }) else { return false }
                    var comparable = row; comparable.bookID = original.bookID; comparable.categoryID = original.categoryID; comparable.updatedAt = original.updatedAt
                    return comparable == original
                }, "BU every financial relationship and independent note preserved")
                let restart = LedgerStore(fileURL: singlePath); restart.selectBook(other.id)
                check(restart.entries == target.entries.filter { $0.bookID == other.id }, "BU restart preserves target fields")
                let reverseParent = selectedParent == first.id ? second.id : first.id
                check(restart.batchMoveRecords(entryIDs: [reverseParent], to: book.id) == nil, "BU other single source reverses group")
                check(Set(restart.entries.map(\.id)) == closureIDs && restart.entries.allSatisfy { row in
                    guard let original = baseline.entries.first(where: { $0.id == row.id }) else { return false }
                    var comparable = row; comparable.updatedAt = original.updatedAt
                    return comparable == original
                }, "BU roundtrip restores categories financial relationship and note fields")
                check(restart.balanceMinor(for: a.id) == 8500 && restart.balanceMinor(for: b.id) == cash, "BU reverse never reposts cash")
            }
        }
        check(underMoving.batchMoveRecords(entryIDs: sourceIDs, to: other.id) == nil, "BP BOTHparents carry underpaid aggregate")
        check(underMoving.activeBookID == other.id && Set(underMoving.entries.filter { underClosureIDs.contains($0.id) }.map(\.id)) == underClosureIDs, "underpaid migration switches book and carries all four identities once")
        check(underMoving.entries.filter { underClosureIDs.contains($0.id) }.allSatisfy { $0.bookID == other.id }, "every underpaid closure row belongs to target")
        check(underMoving.balanceMinor(for: a.id) == 8500 && underMoving.balanceMinor(for: b.id) == 1300, "underpaid migration preserves13 cash and15 source principal")
        check(underMoving.entries.first { $0.id == receiptID }?.note == "" && underMoving.entries.first { $0.id == underDifferenceID }?.note == "实验BP差额独立备注", "underpaid migration preserves distinct receipt and difference notes")
        let underTarget = try LedgerPersistence(fileURL: underMovePath).loadOrSeed()
        check(underTarget.entries.first { $0.id == untouched.id } == persistedUntouched, "underpaid migration leaves existing target entry untouched")
        check(Set(underMoving.ordinaryEntryCategories.map(\.name)) == ["餐饮"], "only copied parent category enters ordinary target grid")
        let generatedExpense = underMoving.categories.filter { $0.kind == .expense && $0.isReimbursementSystemCategory == true }
        check(generatedExpense.count == 1 && generatedExpense[0].id == underMoving.entries.first { $0.id == underDifferenceID }?.categoryID, "underpaid difference copies marked systemexpense category")
        check(underMoving.entries.first { $0.id == receiptID }?.reimbursementAllocations == underBaseline.entries.first { $0.id == receiptID }?.reimbursementAllocations, "underpaid allocation identities and amounts unchanged")
        let underRestart = LedgerStore(fileURL: underMovePath); underRestart.selectBook(other.id)
        check(underRestart.entries == underTarget.entries.filter { $0.bookID == other.id } && underRestart.balanceMinor(for: b.id) == 1300, "restart preserves all migrated underpaid fields and cash")
        check(underRestart.batchMoveRecords(entryIDs: sourceIDs, to: book.id) == nil && underRestart.activeBookID == book.id, "same BOTHparents reverse underpaid closure")
        check(Set(underRestart.entries.map(\.id)) == underClosureIDs && underRestart.entries.allSatisfy { $0.bookID == book.id }, "underpaid reverse has exactly four original identities")
        check(underRestart.entries.allSatisfy { row in
            guard let original = underBaseline.entries.first(where: { $0.id == row.id }) else { return false }
            var comparable = row; comparable.updatedAt = original.updatedAt
            return comparable == original
        }, "underpaid roundtrip preserves all financial relationship category and note fields")
        check(underRestart.balanceMinor(for: a.id) == 8500 && underRestart.balanceMinor(for: b.id) == 1300, "underpaid roundtrip does not repost cash")
        for flag in ["excludeFromIncomeExpense", "excludeFromBudget"] {
            var flagged = underBaseline
            let i = flagged.entries.firstIndex { $0.id == underDifferenceID }!
            if flag == "excludeFromBudget" { flagged.entries[i].excludeFromBudget = true }
            else { flagged.entries[i].excludeFromIncomeExpense = true }
            let flagPath = root.appendingPathComponent(flag + ".json"); try LedgerPersistence(fileURL: flagPath).save(flagged)
            let flagStore = LedgerStore(fileURL: flagPath); flagStore.selectBook(book.id)
            let flagBytes = try Data(contentsOf: flagPath)
            check(flagStore.batchMoveRecords(entryIDs: sourceIDs, to: other.id) != nil && (try? Data(contentsOf: flagPath)) == flagBytes, "unobserved migration with enabled difference flag stays guarded: " + flag)
        }
        var collisionDocument = underBaseline
        let ordinarySameName = LedgerCategory(bookID: other.id, name: generatedExpense[0].name, kind: .expense)
        collisionDocument.categories.append(ordinarySameName)
        let collisionPath = root.appendingPathComponent("under-system-category-collision.json")
        try LedgerPersistence(fileURL: collisionPath).save(collisionDocument)
        let collisionStore = LedgerStore(fileURL: collisionPath); collisionStore.selectBook(book.id)
        check(collisionStore.batchMoveRecords(entryIDs: sourceIDs, to: other.id) == nil, "ordinary same-name target category does not block marked system category copy")
        let movedSystemID = collisionStore.entries.first { $0.id == underDifferenceID }!.categoryID
        check(movedSystemID != ordinarySameName.id && collisionStore.categories.contains { $0.id == movedSystemID && $0.isReimbursementSystemCategory == true }, "generated expense never reuses ordinary same-name category identity")
        check(collisionStore.ordinaryEntryCategories.contains { $0.id == ordinarySameName.id } && !collisionStore.ordinaryEntryCategories.contains { $0.id == movedSystemID }, "ordinary category remains visible while generated category stays hidden")
        let underMutations: [(String, (inout LedgerDocument) -> Void)] = [
            ("wrong difference amount", { d in let i=d.entries.firstIndex { $0.id == underDifferenceID }!;d.entries[i].amountMinor=201 }),
            ("wrong difference cash endpoint", { d in let i=d.entries.firstIndex { $0.id == underDifferenceID }!;d.entries[i].accountID=a.id }),
            ("missing difference", { d in d.entries.removeAll { $0.id == underDifferenceID } }),
            ("duplicated difference", { d in var e=d.entries.first { $0.id == underDifferenceID }!;e.id=UUID();d.entries.append(e) }),
            ("unmarked system expense", { d in let id=d.entries.first { $0.id == underDifferenceID }!.categoryID!;let i=d.categories.firstIndex { $0.id == id }!;d.categories[i].isReimbursementSystemCategory=nil }),
            ("source refund", { d in d.entries.append(LedgerEntry(date: receiptDate, kind: .refund, amountMinor: 1, sourceExpenseID: first.id, category: "实验退款", note: "实验关联", bookID: book.id)) }),
            ("incorrect allocation", { d in let i=d.entries.firstIndex { $0.id == receiptID }!;d.entries[i].reimbursementAllocations![first.id.uuidString]=1 })
        ]
        for (name, mutate) in underMutations {
            var corrupted = underBaseline; mutate(&corrupted)
            let corruptPath = root.appendingPathComponent(UUID().uuidString + ".json")
            if name == "incorrect allocation" {
                do { try LedgerPersistence(fileURL: corruptPath).save(corrupted); preconditionFailure(name) }
                catch CocoaError.fileReadCorruptFile { check(!FileManager.default.fileExists(atPath: corruptPath.path), "reject inconsistent cash at storage boundary") }
                continue
            }
            try LedgerPersistence(fileURL: corruptPath).save(corrupted)
            let corruptStore = LedgerStore(fileURL: corruptPath); corruptStore.selectBook(book.id)
            let before = try Data(contentsOf: corruptPath), beforeRows = corruptStore.entries, beforeCategories = corruptStore.categories
            check(corruptStore.batchMoveRecords(entryIDs: sourceIDs, to: other.id) != nil, "reject malformed underpaid migration: " + name)
            check(corruptStore.batchMoveRecords(entryIDs: [first.id], to: other.id) != nil, "single-parent rejects malformed underpaid closure: " + name)
            check((try? Data(contentsOf: corruptPath)) == before && corruptStore.entries == beforeRows && corruptStore.categories == beforeCategories && corruptStore.activeBookID == book.id, "malformed underpaid migration changes no rows categories book or bytes: " + name)
        }
        let underFailPath = root.appendingPathComponent("under-move-persist-failure.json")
        try LedgerPersistence(fileURL: underFailPath).save(underBaseline)
        let underFailure = LedgerStore(fileURL: underFailPath); underFailure.selectBook(book.id)
        let underFailureRows = underFailure.entries, underFailureCategories = underFailure.categories
        try FileManager.default.removeItem(at: underFailPath)
        try FileManager.default.createDirectory(at: underFailPath, withIntermediateDirectories: false)
        check(underFailure.batchMoveRecords(entryIDs: sourceIDs, to: other.id) != nil, "underpaid migration reports persistence failure")
        check(underFailure.batchMoveRecords(entryIDs: [first.id], to: other.id) != nil, "single-parent migration reports persistence failure")
        check(underFailure.entries == underFailureRows && underFailure.categories == underFailureCategories && underFailure.activeBookID == book.id, "failed underpaid migration publishes no copied category rows or target book")
        let differenceID = differences()[0].id
        let mutations: [(String, (inout LedgerDocument) -> Void)] = [
            ("refund association", { d in d.entries.append(LedgerEntry(date: receiptDate, kind: .refund, amountMinor: 1, sourceExpenseID: first.id, category: "实验退款", note: "实验关联", bookID: book.id)) }),
            ("missing source", { d in d.entries.removeAll { $0.id == second.id } }),
            ("foreign source", { d in let i=d.entries.firstIndex { $0.id == first.id }!;d.entries[i].currencyCode="USD" }),
            ("source tag", { d in let i=d.entries.firstIndex { $0.id == first.id }!;d.entries[i].tagIDs=[UUID()] }),
            ("incomplete settlement", { d in let i=d.entries.firstIndex { $0.id == first.id }!;d.entries[i].reimbursementAmountMinor=999 }),
            ("allocation mismatch", { d in let i=d.entries.firstIndex { $0.id == receiptID }!;d.entries[i].reimbursementAllocations![first.id.uuidString]=1 }),
            ("foreign receipt", { d in let i=d.entries.firstIndex { $0.id == receiptID }!;d.entries[i].currencyCode="USD" }),
            ("wrong difference", { d in let i=d.entries.firstIndex { $0.id == differenceID }!;d.entries[i].amountMinor=201 }),
            ("different endpoint", { d in let i=d.entries.firstIndex { $0.id == differenceID }!;d.entries[i].accountID=a.id }),
            ("crossbook difference", { d in let i=d.entries.firstIndex { $0.id == differenceID }!;d.entries[i].bookID=other.id }),
            ("unmarked receipt category", { d in let id=d.entries.first { $0.id == receiptID }!.categoryID!;let i=d.categories.firstIndex { $0.id == id }!;d.categories[i].isReimbursementSystemCategory=nil }),
            ("extra receipt", { d in var e=d.entries.first { $0.id == receiptID }!;e.id=UUID();d.entries.append(e) })
        ]
        for (name, mutate) in mutations {
            var document = saved; mutate(&document)
            let testPath=root.appendingPathComponent(UUID().uuidString+".json")
            if ["missing source", "allocation mismatch"].contains(name) {
                do { try LedgerPersistence(fileURL: testPath).save(document); preconditionFailure(name) }
                catch CocoaError.fileReadCorruptFile { check(!FileManager.default.fileExists(atPath: testPath.path), "reject malformed snapshot: " + name) }
                continue
            }
            try LedgerPersistence(fileURL:testPath).save(document)
            let candidate=LedgerStore(fileURL:testPath);candidate.selectBook(book.id);let before=try Data(contentsOf:testPath),memory=candidate.entries
            check(candidate.updateReplicaReimbursementReceipt(receiptID:receiptID,amountText:"18",accountID:b.id,date:receiptDate,note:"实验修改") != nil, "reject " + name)
            check((try? Data(contentsOf:testPath)) == before && candidate.entries == memory, "rejected edit is atomic " + name)
        }
        let validBytes = try Data(contentsOf: path)
        check(edit("0") != nil && (try? Data(contentsOf:path)) == validBytes, "zero rejected without writes")
        check(edit("17",b.id,Date(timeIntervalSince1970:.nan)) != nil && (try? Data(contentsOf:path)) == validBytes, "nonfinite date rejected")
        check(edit(Money.inputString(Int64.max)) != nil && (try? Data(contentsOf:path)) == validBytes, "asset overflow rolls back")
        let failPath=root.appendingPathComponent("failure.json");try LedgerPersistence(fileURL:failPath).save(saved)
        let failure=LedgerStore(fileURL:failPath);failure.selectBook(book.id);let original=failure.entries,originalCategories=failure.categories
        try FileManager.default.removeItem(at:failPath);try FileManager.default.createDirectory(at:failPath,withIntermediateDirectories:false)
        check(failure.updateReplicaReimbursementReceipt(receiptID:receiptID,amountText:"18",accountID:b.id,date:receiptDate,note:"实验失败") != nil, "persistence failure reported")
        check(failure.entries == original && failure.categories == originalCategories, "failed persistence restores full closure")
        let failedReceipt = failure.entries.first { $0.id == receiptID }!
        check(failure.updateReplicaReimbursementReceipt(receiptID:receiptID,amountText:Money.inputString(failedReceipt.amountMinor),accountID:failedReceipt.accountID,date:failedReceipt.date,note:"实验仅备注失败") != nil, "note-only persistence failure reported")
        check(failure.entries == original && failure.categories == originalCategories, "failed note-only edit restores all receipt and difference fields")
        print("PASS: \(checks) isolated BL grouped receipt edit checks")
    }
}
