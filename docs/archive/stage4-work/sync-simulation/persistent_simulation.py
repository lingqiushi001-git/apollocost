"""Isolated SQLite sync experiment, never connected to ApolloCost or CloudKit."""
import os
import sqlite3

class Conflict(Exception): pass

class Database:
    def __init__(self, path, ledger_id, opening):
        self.db = sqlite3.connect(path)
        self.db.execute('PRAGMA synchronous=FULL')
        self.db.executescript('''
          CREATE TABLE IF NOT EXISTS metadata (ledger_id TEXT NOT NULL, opening INTEGER NOT NULL);
          CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY, revision INTEGER NOT NULL, amount INTEGER);
        ''')
        row = self.db.execute('SELECT ledger_id, opening FROM metadata').fetchone()
        if row is None:
            with self.db: self.db.execute('INSERT INTO metadata VALUES (?,?)', (ledger_id, opening))
        elif row != (ledger_id, opening):
            self.db.close()
            raise Conflict('ledger identity or opening balance mismatch')
        self.ledger_id, self.opening = ledger_id, opening

    def close(self): self.db.close()
    def is_deleted(self, key):
        row = self.db.execute('SELECT amount FROM records WHERE id=?', (key,)).fetchone()
        return row is not None and row[0] is None
    def view(self):
        entries = dict(self.db.execute('SELECT id,amount FROM records WHERE amount IS NOT NULL'))
        total = sum(entries.values())
        return entries, len(entries), total, self.opening + total

class Server(Database):
    def __init__(self, path, ledger_id, opening):
        super().__init__(path, ledger_id, opening)
        self.db.execute('CREATE TABLE IF NOT EXISTS applied (op_id TEXT PRIMARY KEY, record_id TEXT, base INTEGER, amount INTEGER)')
        self.db.commit()

    def submit(self, ledger_id, op_id, record_id, base, amount):
        if ledger_id != self.ledger_id: raise Conflict('different ledger identity')
        with self.db:
            prior = self.db.execute('SELECT record_id,base,amount FROM applied WHERE op_id=?', (op_id,)).fetchone()
            if prior is not None:
                if prior != (record_id, base, amount): raise Conflict('operation ID reuse')
                return
            row = self.db.execute('SELECT revision,amount FROM records WHERE id=?', (record_id,)).fetchone()
            revision = row[0] if row else 0
            if revision != base: raise Conflict('stale revision')
            if row and row[1] is None and amount is not None: raise Conflict('deleted record requires explicit restore')
            self.db.execute('INSERT OR REPLACE INTO records VALUES (?,?,?)', (record_id, base + 1, amount))
            self.db.execute('INSERT INTO applied VALUES (?,?,?,?)', (op_id, record_id, base, amount))

class Device(Database):
    def __init__(self, path, ledger_id, opening):
        super().__init__(path, ledger_id, opening)
        self.db.execute('CREATE TABLE IF NOT EXISTS pending (seq INTEGER PRIMARY KEY AUTOINCREMENT, op_id TEXT UNIQUE, record_id TEXT, base INTEGER, amount INTEGER)')
        self.db.commit()

    def pending_count(self): return self.db.execute('SELECT COUNT(*) FROM pending').fetchone()[0]
    def enqueue(self, op_id, key, amount):
        with self.db:
            row = self.db.execute('SELECT revision FROM records WHERE id=?', (key,)).fetchone()
            prior = self.db.execute('SELECT COUNT(*) FROM pending WHERE record_id=?', (key,)).fetchone()[0]
            base = (row[0] if row else 0) + prior
            self.db.execute('INSERT INTO pending(op_id,record_id,base,amount) VALUES (?,?,?,?)', (op_id, key, base, amount))
    def put(self, op_id, key, amount): self.enqueue(op_id, key, amount)
    def delete(self, op_id, key): self.enqueue(op_id, key, None)

    def send_one(self, server, crash_after_commit=False):
        if self.ledger_id != server.ledger_id: raise Conflict('different ledger identity')
        row = self.db.execute('SELECT seq,op_id,record_id,base,amount FROM pending ORDER BY seq LIMIT 1').fetchone()
        if row is None: return False
        seq, op_id, key, base, amount = row
        server.submit(self.ledger_id, op_id, key, base, amount)
        if crash_after_commit: os._exit(91)
        with self.db:
            self.db.execute('INSERT OR REPLACE INTO records VALUES (?,?,?)', (key, base + 1, amount))
            self.db.execute('DELETE FROM pending WHERE seq=?', (seq,))
        return True

    def flush(self, server):
        while self.send_one(server): pass
        self.refresh(server)

    def refresh(self, server):
        if self.ledger_id != server.ledger_id: raise Conflict('different ledger identity')
        if self.pending_count(): raise Conflict('resolve pending operations before refresh')
        rows = server.db.execute('SELECT id,revision,amount FROM records').fetchall()
        with self.db:
            self.db.execute('DELETE FROM records')
            self.db.executemany('INSERT INTO records VALUES (?,?,?)', rows)
