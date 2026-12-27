import Foundation

public struct SharedLedgerMergeResult: Equatable, Sendable {
    public let mergedEntries: [SharedLedgerEntry]
    public let conflicts: [SharedEntryConflict]
    public let newBaseSnapshots: [UUID: SharedLedgerEntry]

    public init(
        mergedEntries: [SharedLedgerEntry],
        conflicts: [SharedEntryConflict],
        newBaseSnapshots: [UUID: SharedLedgerEntry]
    ) {
        self.mergedEntries = mergedEntries
        self.conflicts = conflicts
        self.newBaseSnapshots = newBaseSnapshots
    }
}

public enum SharedLedgerSyncMergeEngine {
    /// 纯值三路合并引擎（v3.0 加固：原子财务元组防跨字段拼单、localOnly 鉴权、exchange/pool 完整验证、满足交换律与幂等性）。
    public static func merge(
        local: [SharedLedgerEntry],
        remote: [SharedLedgerEntry],
        baseSnapshots: [UUID: SharedLedgerEntry],
        members: [SharedLedgerMember],
        book: SharedLedgerBook,
        pools: [SharedPoolAccount] = [],
        now: Date = Date()
    ) -> SharedLedgerMergeResult {
        let localMap = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let remoteMap = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let memberMap = Dictionary(members.map { ($0.actorID, $0) }, uniquingKeysWith: { _, latest in latest })

        let allIDs = Set(localMap.keys)
            .union(remoteMap.keys)
            .sorted { $0.uuidString < $1.uuidString }

        var merged: [SharedLedgerEntry] = []
        var conflicts: [SharedEntryConflict] = []
        var nextBases = baseSnapshots

        for id in allIDs {
            let l = localMap[id]
            let r = remoteMap[id]
            let b = baseSnapshots[id]

            switch (l, r) {
            case (let localEntry?, nil):
                if let failure = authFailureReason(entry: localEntry, base: b, memberMap: memberMap, members: members, book: book, pools: pools) {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: failure,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: b ?? localEntry,
                        detectedAt: now
                    ))
                    if let b { merged.append(b) }
                } else {
                    merged.append(localEntry)
                    nextBases[id] = localEntry
                }

            case (nil, let remoteEntry?):
                if let failure = authFailureReason(entry: remoteEntry, base: b, memberMap: memberMap, members: members, book: book, pools: pools) {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: failure,
                        baseSnapshot: b,
                        localVersion: b ?? remoteEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    if let b { merged.append(b) }
                } else {
                    merged.append(remoteEntry)
                    nextBases[id] = remoteEntry
                }

            case (let localEntry?, let remoteEntry?):
                if localEntry == remoteEntry {
                    merged.append(localEntry)
                    nextBases[id] = localEntry
                    continue
                }

                let localChanged = b.map { $0 != localEntry } ?? true
                let remoteChanged = b.map { $0 != remoteEntry } ?? true
                let localFailure = localChanged
                    ? authFailureReason(entry: localEntry, base: b, memberMap: memberMap, members: members, book: book, pools: pools)
                    : nil
                let remoteFailure = remoteChanged
                    ? authFailureReason(entry: remoteEntry, base: b, memberMap: memberMap, members: members, book: book, pools: pools)
                    : nil

                if let localFailure, let remoteFailure {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: remoteFailure == .poolReferenceInvalid || localFailure == .poolReferenceInvalid ? .poolReferenceInvalid : .unauthorizedLateWrite,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    if let b { merged.append(b) }
                    continue
                }

                if let remoteFailure {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: remoteFailure,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    merged.append(localEntry)
                    continue
                }

                if let localFailure {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: localFailure,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    merged.append(remoteEntry)
                    continue
                }

                if let b {
                    if localEntry == b {
                        merged.append(remoteEntry)
                        nextBases[id] = remoteEntry
                        continue
                    }
                    if remoteEntry == b {
                        merged.append(localEntry)
                        nextBases[id] = localEntry
                        continue
                    }
                }

                if localEntry.isDeleted != remoteEntry.isDeleted {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: .editVsDelete,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    merged.append(b ?? localEntry)
                    continue
                }

                if let base = b, let combined = attemptThreeWayMerge(local: localEntry, remote: remoteEntry, base: base) {
                    merged.append(combined)
                    nextBases[id] = combined
                } else {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: .sameFieldAmountOrSplit,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    merged.append(b ?? localEntry)
                }

            case (nil, nil):
                continue
            }
        }

        return SharedLedgerMergeResult(
            mergedEntries: merged,
            conflicts: conflicts,
            newBaseSnapshots: nextBases
        )
    }

    /// 不可删操作日志并集合并：按 ID 去重、按 (timestamp ASC, id ASC) 确定性排序。
    public static func mergeAuditLogs(
        local: [SharedLedgerAuditEvent],
        remote: [SharedLedgerAuditEvent]
    ) -> [SharedLedgerAuditEvent] {
        var byID: [UUID: SharedLedgerAuditEvent] = [:]
        for event in local { byID[event.id] = event }
        for event in remote where byID[event.id] == nil { byID[event.id] = event }
        return byID.values.sorted {
            if $0.timestamp != $1.timestamp { return $0.timestamp < $1.timestamp }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// 冲突解决三选一：对 editVsDelete 禁止 keepBothAsCopy 复活已删记录。
    public static func resolveConflict(
        _ conflict: SharedEntryConflict,
        resolution: SharedConflictResolution,
        in entries: [SharedLedgerEntry],
        now: Date = Date()
    ) -> [SharedLedgerEntry] {
        var result = entries.filter { $0.id != conflict.entryID }
        let nextRevision = max(conflict.localVersion.revision, conflict.remoteVersion.revision) + 1

        let effectiveResolution: SharedConflictResolution
        if conflict.reason == .editVsDelete && resolution == .keepBothAsCopy {
            effectiveResolution = .keepLocal
        } else if conflict.reason == .unauthorizedLateWrite && resolution == .keepBothAsCopy {
            effectiveResolution = .keepLocal
        } else {
            effectiveResolution = resolution
        }

        switch effectiveResolution {
        case .keepLocal:
            var kept = conflict.localVersion
            kept.revision = nextRevision
            kept.updatedAt = now
            result.append(kept)

        case .acceptRemote:
            var accepted = conflict.remoteVersion
            accepted.revision = nextRevision
            accepted.updatedAt = now
            result.append(accepted)

        case .keepBothAsCopy:
            var kept = conflict.localVersion
            kept.revision = nextRevision
            kept.updatedAt = now
            result.append(kept)

            let r = conflict.remoteVersion
            let copy = SharedLedgerEntry(
                id: UUID(),
                bookID: r.bookID,
                kind: r.kind,
                amountMinor: r.amountMinor,
                currencyCode: r.currencyCode,
                exchangeRateToBookBase: r.exchangeRateToBookBase,
                baseAmountMinor: r.baseAmountMinor,
                date: r.date,
                categoryID: r.categoryID,
                categoryName: r.categoryName,
                note: r.note,
                createdByActorID: r.createdByActorID,
                lastModifiedByActorID: r.lastModifiedByActorID,
                revision: 1,
                fieldModifiedAt: r.fieldModifiedAt,
                isDeleted: r.isDeleted,
                payerActorID: r.payerActorID,
                sharedPoolID: r.sharedPoolID,
                settlementFromActorID: r.settlementFromActorID,
                settlementToActorID: r.settlementToActorID,
                disclosureID: nil,
                splitMode: r.splitMode,
                splitAllocations: r.splitAllocations,
                createdAt: now,
                updatedAt: now
            )
            result.append(copy)
        }

        return result.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private static func authFailureReason(
        entry: SharedLedgerEntry,
        base: SharedLedgerEntry?,
        memberMap: [String: SharedLedgerMember],
        members: [SharedLedgerMember],
        book: SharedLedgerBook,
        pools: [SharedPoolAccount]
    ) -> SharedConflictReason? {
        guard entry.bookID == book.id else {
            return .unauthorizedLateWrite
        }
        let writerActorID = base == nil ? entry.createdByActorID : entry.lastModifiedByActorID
        guard let writer = memberMap[writerActorID] else {
            return .unauthorizedLateWrite
        }

        if entry.kind == .poolRefund {
            guard SharedLedgerPermissionEvaluator.canManageBookSettings(member: writer, book: book) else {
                return .unauthorizedLateWrite
            }
        }

        if let poolID = entry.sharedPoolID {
            guard let pool = pools.first(where: { $0.id == poolID }) else {
                return .poolReferenceInvalid
            }
            guard SharedLedgerPermissionEvaluator.canRecordInAccount(
                actorID: writerActorID,
                member: writer,
                account: pool,
                book: book
            ) else {
                return .unauthorizedLateWrite
            }
        }

        guard let base else {
            return SharedLedgerPermissionEvaluator.canCreateEntry(actorID: writerActorID, member: writer, book: book)
                ? nil
                : .unauthorizedLateWrite
        }

        if entry.isDeleted {
            return SharedLedgerPermissionEvaluator.canDeleteEntry(
                actorID: writerActorID,
                member: writer,
                entry: base,
                book: book,
                pools: pools,
                members: members
            ) ? nil : .unauthorizedLateWrite
        }

        return SharedLedgerPermissionEvaluator.canEditEntry(
            actorID: writerActorID,
            member: writer,
            entry: base,
            book: book,
            pools: pools,
            members: members
        ) ? nil : .unauthorizedLateWrite
    }

    private static func attemptThreeWayMerge(
        local: SharedLedgerEntry,
        remote: SharedLedgerEntry,
        base: SharedLedgerEntry
    ) -> SharedLedgerEntry? {
        let localCoreChanged = coreFinancialTupleChanged(local, base: base)
        let remoteCoreChanged = coreFinancialTupleChanged(remote, base: base)
        if localCoreChanged && remoteCoreChanged && !coreFinancialTuplesEqual(local, remote) {
            return nil
        }

        var combined = base
        if localCoreChanged && !remoteCoreChanged {
            copyCoreFinancialTuple(from: local, into: &combined)
        } else if remoteCoreChanged && !localCoreChanged {
            copyCoreFinancialTuple(from: remote, into: &combined)
        }

        // 成对校验 categoryID + categoryName
        let localCatChanged = local.categoryID != base.categoryID || local.categoryName != base.categoryName
        let remoteCatChanged = remote.categoryID != base.categoryID || remote.categoryName != base.categoryName
        if localCatChanged && remoteCatChanged && (local.categoryID != remote.categoryID || local.categoryName != remote.categoryName) {
            return nil
        } else if localCatChanged && !remoteCatChanged {
            combined.categoryID = local.categoryID
            combined.categoryName = local.categoryName
        } else if remoteCatChanged && !localCatChanged {
            combined.categoryID = remote.categoryID
            combined.categoryName = remote.categoryName
        }

        guard let mergedNote = mergeNonCoreField(base.note, local.note, remote.note) else {
            return nil
        }
        combined.note = mergedNote

        // 强制守恒校验：支出分摊合计必须等于 baseAmountMinor
        if combined.kind == .expense && !combined.splitAllocations.isEmpty {
            guard let sum = Money.safeSum(combined.splitAllocations.map(\.amountMinor)),
                  sum == combined.baseAmountMinor else {
                return nil
            }
        }

        var mergedTimestamps = base.fieldModifiedAt
        for (key, value) in local.fieldModifiedAt {
            mergedTimestamps[key] = max(mergedTimestamps[key] ?? .distantPast, value)
        }
        for (key, value) in remote.fieldModifiedAt {
            mergedTimestamps[key] = max(mergedTimestamps[key] ?? .distantPast, value)
        }
        combined.fieldModifiedAt = mergedTimestamps
        combined.revision = max(local.revision, remote.revision) + 1
        combined.updatedAt = max(local.updatedAt, remote.updatedAt)

        if local.updatedAt != remote.updatedAt {
            combined.lastModifiedByActorID = local.updatedAt > remote.updatedAt
                ? local.lastModifiedByActorID
                : remote.lastModifiedByActorID
        } else {
            combined.lastModifiedByActorID = max(local.lastModifiedByActorID, remote.lastModifiedByActorID)
        }
        return combined
    }

    private static func coreFinancialTuplesEqual(_ a: SharedLedgerEntry, _ b: SharedLedgerEntry) -> Bool {
        a.kind == b.kind
            && a.amountMinor == b.amountMinor
            && a.currencyCode == b.currencyCode
            && a.exchangeRateToBookBase == b.exchangeRateToBookBase
            && a.baseAmountMinor == b.baseAmountMinor
            && a.date == b.date
            && a.payerActorID == b.payerActorID
            && a.sharedPoolID == b.sharedPoolID
            && a.settlementFromActorID == b.settlementFromActorID
            && a.settlementToActorID == b.settlementToActorID
            && a.disclosureID == b.disclosureID
            && a.splitMode == b.splitMode
            && a.splitAllocations == b.splitAllocations
    }

    private static func coreFinancialTupleChanged(_ candidate: SharedLedgerEntry, base: SharedLedgerEntry) -> Bool {
        !coreFinancialTuplesEqual(candidate, base)
    }

    private static func copyCoreFinancialTuple(from src: SharedLedgerEntry, into dst: inout SharedLedgerEntry) {
        dst.kind = src.kind
        dst.amountMinor = src.amountMinor
        dst.currencyCode = src.currencyCode
        dst.exchangeRateToBookBase = src.exchangeRateToBookBase
        dst.baseAmountMinor = src.baseAmountMinor
        dst.date = src.date
        dst.payerActorID = src.payerActorID
        dst.sharedPoolID = src.sharedPoolID
        dst.settlementFromActorID = src.settlementFromActorID
        dst.settlementToActorID = src.settlementToActorID
        dst.disclosureID = src.disclosureID
        dst.splitMode = src.splitMode
        dst.splitAllocations = src.splitAllocations
    }

    private static func mergeNonCoreField<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T? {
        if local == remote { return local }
        if local != base && remote == base { return local }
        if remote != base && local == base { return remote }
        return nil
    }
}
