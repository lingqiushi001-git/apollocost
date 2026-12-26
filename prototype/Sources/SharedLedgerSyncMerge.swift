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
    /// 纯值三路合并引擎（继承 Wave 3A：可交换、幂等、严禁 LWW 静默覆盖核心财务字段）。
    public static func merge(
        local: [SharedLedgerEntry],
        remote: [SharedLedgerEntry],
        baseSnapshots: [UUID: SharedLedgerEntry],
        members: [SharedLedgerMember],
        book: SharedLedgerBook,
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
                merged.append(localEntry)
                nextBases[id] = localEntry

            case (nil, let remoteEntry?):
                if isAuthorizedWrite(entry: remoteEntry, base: b, memberMap: memberMap, book: book) {
                    merged.append(remoteEntry)
                    nextBases[id] = remoteEntry
                } else {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: .unauthorizedLateWrite,
                        baseSnapshot: b,
                        localVersion: b ?? remoteEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    if let b {
                        merged.append(b)
                    }
                }

            case (let localEntry?, let remoteEntry?):
                if localEntry == remoteEntry {
                    merged.append(localEntry)
                    nextBases[id] = localEntry
                    continue
                }

                // 阶段一授权校验：迟到/被降级/已移出/跨作者写入归入隔离队列
                let remoteChanged = b.map { $0 != remoteEntry } ?? true
                if remoteChanged && !isAuthorizedWrite(entry: remoteEntry, base: b, memberMap: memberMap, book: book) {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: .unauthorizedLateWrite,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    merged.append(localEntry)
                    continue
                }

                let localChanged = b.map { $0 != localEntry } ?? true
                if localChanged && !isAuthorizedWrite(entry: localEntry, base: b, memberMap: memberMap, book: book) {
                    conflicts.append(SharedEntryConflict(
                        bookID: book.id,
                        entryID: id,
                        reason: .unauthorizedLateWrite,
                        baseSnapshot: b,
                        localVersion: localEntry,
                        remoteVersion: remoteEntry,
                        detectedAt: now
                    ))
                    merged.append(remoteEntry)
                    continue
                }

                // 仅单侧修改（对比 base）直接采纳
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

                // 删除分歧：edit vs delete 严禁静默覆盖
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
                    if let b {
                        merged.append(b)
                    } else {
                        merged.append(localEntry)
                    }
                    continue
                }

                // 尝试非核心字段三路自动合并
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
                    // 为保证交换律：有 base 时主状态保留 base，无 base 时按确定性顺序兜底
                    if let b {
                        merged.append(b)
                    } else {
                        merged.append(localEntry)
                    }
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

    /// 冲突解决三选一：保留我的 / 采用对方 / 另存为两笔（为对方版本生成新 UUID 副本）。
    public static func resolveConflict(
        _ conflict: SharedEntryConflict,
        resolution: SharedConflictResolution,
        in entries: [SharedLedgerEntry],
        now: Date = Date()
    ) -> [SharedLedgerEntry] {
        var result = entries.filter { $0.id != conflict.entryID }
        let nextRevision = max(conflict.localVersion.revision, conflict.remoteVersion.revision) + 1

        switch resolution {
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
                isDeleted: false,
                payerActorID: r.payerActorID,
                sharedPoolID: r.sharedPoolID,
                settlementFromActorID: r.settlementFromActorID,
                settlementToActorID: r.settlementToActorID,
                splitMode: r.splitMode,
                splitAllocations: r.splitAllocations,
                createdAt: now,
                updatedAt: now
            )
            result.append(copy)
        }

        return result.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private static func isAuthorizedWrite(
        entry: SharedLedgerEntry,
        base: SharedLedgerEntry?,
        memberMap: [String: SharedLedgerMember],
        book: SharedLedgerBook
    ) -> Bool {
        let writerActorID = base == nil ? entry.createdByActorID : entry.lastModifiedByActorID
        guard let writer = memberMap[writerActorID],
              writer.status == .active,
              writer.role != .viewer,
              !book.isArchived else {
            return false
        }
        // 阶段一 D3 严格「谁记谁改」：修改现有流水必须与创建者一致
        if let base, base.createdByActorID != writerActorID {
            return false
        }
        if entry.createdByActorID != writerActorID {
            return false
        }
        return true
    }

    /// 仅当核心财务字段完全一致，且非核心字段无同字段冲突时返回自动合并结果。
    private static func attemptThreeWayMerge(
        local: SharedLedgerEntry,
        remote: SharedLedgerEntry,
        base: SharedLedgerEntry
    ) -> SharedLedgerEntry? {
        // 核心财务字段必须与 base 相比无冲突（若任意两侧同时改动同一核心字段则直接隔离）
        if hasCoreFinancialDivergence(local: local, remote: remote, base: base) {
            return nil
        }

        var combined = base
        combined.kind = resolveField(base.kind, local.kind, remote.kind)
        combined.amountMinor = resolveField(base.amountMinor, local.amountMinor, remote.amountMinor)
        combined.currencyCode = resolveField(base.currencyCode, local.currencyCode, remote.currencyCode)
        combined.exchangeRateToBookBase = resolveField(base.exchangeRateToBookBase, local.exchangeRateToBookBase, remote.exchangeRateToBookBase)
        combined.baseAmountMinor = resolveField(base.baseAmountMinor, local.baseAmountMinor, remote.baseAmountMinor)
        combined.date = resolveField(base.date, local.date, remote.date)
        combined.payerActorID = resolveField(base.payerActorID, local.payerActorID, remote.payerActorID)
        combined.sharedPoolID = resolveField(base.sharedPoolID, local.sharedPoolID, remote.sharedPoolID)
        combined.settlementFromActorID = resolveField(base.settlementFromActorID, local.settlementFromActorID, remote.settlementFromActorID)
        combined.settlementToActorID = resolveField(base.settlementToActorID, local.settlementToActorID, remote.settlementToActorID)
        combined.splitMode = resolveField(base.splitMode, local.splitMode, remote.splitMode)
        combined.splitAllocations = resolveField(base.splitAllocations, local.splitAllocations, remote.splitAllocations)

        // 非核心字段：若双侧同时修改同一非核心字段且取值不同则保守隔离
        guard let mergedNote = mergeNonCoreField(base.note, local.note, remote.note),
              let mergedCategoryID = mergeNonCoreField(base.categoryID, local.categoryID, remote.categoryID),
              let mergedCategoryName = mergeNonCoreField(base.categoryName, local.categoryName, remote.categoryName) else {
            return nil
        }
        combined.note = mergedNote
        combined.categoryID = mergedCategoryID
        combined.categoryName = mergedCategoryName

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

        // 确定性 lastModifiedByActorID，保证交换律
        if local.updatedAt != remote.updatedAt {
            combined.lastModifiedByActorID = local.updatedAt > remote.updatedAt
                ? local.lastModifiedByActorID
                : remote.lastModifiedByActorID
        } else {
            combined.lastModifiedByActorID = max(local.lastModifiedByActorID, remote.lastModifiedByActorID)
        }
        return combined
    }

    private static func hasCoreFinancialDivergence(
        local: SharedLedgerEntry,
        remote: SharedLedgerEntry,
        base: SharedLedgerEntry
    ) -> Bool {
        func conflicts<T: Equatable>(_ b: T, _ l: T, _ r: T) -> Bool {
            l != b && r != b && l != r
        }
        return conflicts(base.kind, local.kind, remote.kind)
            || conflicts(base.amountMinor, local.amountMinor, remote.amountMinor)
            || conflicts(base.currencyCode, local.currencyCode, remote.currencyCode)
            || conflicts(base.exchangeRateToBookBase, local.exchangeRateToBookBase, remote.exchangeRateToBookBase)
            || conflicts(base.baseAmountMinor, local.baseAmountMinor, remote.baseAmountMinor)
            || conflicts(base.date, local.date, remote.date)
            || conflicts(base.payerActorID, local.payerActorID, remote.payerActorID)
            || conflicts(base.sharedPoolID, local.sharedPoolID, remote.sharedPoolID)
            || conflicts(base.settlementFromActorID, local.settlementFromActorID, remote.settlementFromActorID)
            || conflicts(base.settlementToActorID, local.settlementToActorID, remote.settlementToActorID)
            || conflicts(base.splitMode, local.splitMode, remote.splitMode)
            || conflicts(base.splitAllocations, local.splitAllocations, remote.splitAllocations)
    }

    private static func resolveField<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T {
        if local != base && remote == base { return local }
        if remote != base && local == base { return remote }
        return local
    }

    private static func mergeNonCoreField<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T? {
        if local == remote { return local }
        if local != base && remote == base { return local }
        if remote != base && local == base { return remote }
        return nil
    }
}
