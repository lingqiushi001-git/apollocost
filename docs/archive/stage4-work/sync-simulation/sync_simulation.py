"""In-memory experiment only. No production sync, persistence or network access."""
from __future__ import annotations
from copy import deepcopy
from dataclasses import dataclass

class Conflict(Exception):
    pass

@dataclass(frozen=True)
class Record:
    id: str
    amount: int

@dataclass(frozen=True)
class Versioned:
    revision: int
    value: Record | None  # None is a retained tombstone.

@dataclass(frozen=True)
class Operation:
    op_id: str
    record_id: str
    base: int
    value: Record | None
    restore: bool = False

@dataclass(frozen=True)
class Snapshot:
    opening_balance: int
    records: dict


def view(opening_balance, records):
    entries = {key: row.value.amount for key, row in records.items() if row.value is not None}
    total = sum(entries.values())
    return entries, len(entries), total, opening_balance + total

class Server:
    def __init__(self, opening_balance):
        self.opening_balance = opening_balance
        self.records = {}
        self.applied = {}

    def submit(self, op_id, record_id, base, value, restore=False):
        op = Operation(op_id, record_id, base, value, restore)
        if op_id in self.applied:
            if self.applied[op_id] != op:
                raise ValueError('operation ID reused with different contents')
            return
        if value is not None and value.id != record_id:
            raise ValueError('record ID mismatch')
        current = self.records.get(record_id, Versioned(0, None))
        if current.revision != base:
            raise Conflict('stale revision')
        if current.revision and current.value is None and value is not None and not restore:
            raise Conflict('explicit restoration required')
        if restore and (not current.revision or current.value is not None or value is None):
            raise Conflict('restore requires a tombstone')
        self.records[record_id] = Versioned(base + 1, value)
        self.applied[op_id] = op

    def snapshot(self):
        return Snapshot(self.opening_balance, deepcopy(self.records))

    def import_snapshot(self, snapshot):
        # Assumes revisions come from the same authoritative server history.
        if snapshot.opening_balance != self.opening_balance:
            raise Conflict('snapshot belongs to a different ledger')
        merged = deepcopy(self.records)
        for record_id, incoming in snapshot.records.items():
            if incoming.revision < 1 or (incoming.value is not None and incoming.value.id != record_id):
                raise ValueError('invalid snapshot record')
            current = merged.get(record_id, Versioned(0, None))
            if incoming.revision == current.revision and incoming != current:
                raise Conflict('equal revision with different contents')
            if incoming.revision > current.revision:
                merged[record_id] = incoming
        self.records = merged

    def is_deleted(self, record_id):
        row = self.records.get(record_id)
        return row is not None and row.value is None

    def view(self):
        return view(self.opening_balance, self.records)

class Device:
    def __init__(self, snapshot):
        self.opening_balance = snapshot.opening_balance
        self.records = deepcopy(snapshot.records)
        self.pending = []

    @classmethod
    def from_snapshot(cls, snapshot):
        return cls(snapshot)

    def put(self, op_id, record):
        row = self.records.get(record.id, Versioned(0, None))
        self.pending.append(Operation(op_id, record.id, row.revision, record))

    def delete(self, op_id, record_id):
        row = self.records.get(record_id, Versioned(0, None))
        self.pending.append(Operation(op_id, record_id, row.revision, None))

    def restore(self, op_id, record):
        row = self.records.get(record.id, Versioned(0, None))
        # The user explicitly resolves the prior conflicting edit by restoring.
        self.pending = [op for op in self.pending if op.record_id != record.id]
        self.pending.append(Operation(op_id, record.id, row.revision, record, True))

    def flush(self, server):
        while self.pending:
            op = self.pending[0]
            server.submit(op.op_id, op.record_id, op.base, op.value, op.restore)
            self.pending.pop(0)
        self.refresh(server)

    def refresh(self, server):
        snap = server.snapshot()
        self.records = snap.records
        self.opening_balance = snap.opening_balance

    def is_deleted(self, record_id):
        row = self.records.get(record_id)
        return row is not None and row.value is None

    def view(self):
        return view(self.opening_balance, self.records)
