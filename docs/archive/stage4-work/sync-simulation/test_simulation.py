import unittest
from sync_simulation import Server, Device, Record, Conflict, Snapshot, Versioned

class SyncSimulationTests(unittest.TestCase):
    def setUp(self):
        self.server = Server(opening_balance=10000)
        self.a = Record('A', -1000)
        self.b = Record('B', -2500)
        self.server.submit('seed-A', 'A', 0, self.a)
        self.old = self.server.snapshot()
        self.one = Device.from_snapshot(self.old)
        self.two = Device.from_snapshot(self.old)

    def test_offline_delete_new_and_replay(self):
        self.one.delete('delete-A', 'A')
        self.one.put('add-B', self.b)
        self.one.flush(self.server)
        self.one.flush(self.server)
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))
        self.assertTrue(self.server.is_deleted('A'))
        self.server.import_snapshot(self.old)
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))
        self.assertTrue(self.server.is_deleted('A'))
        self.two.refresh(self.server)
        self.assertEqual(self.two.view(), self.server.view())

    def test_stale_edit_delete_conflict_and_recovery(self):
        self.one.delete('delete-A', 'A')
        self.two.put('edit-A', Record('A', -1800))
        self.one.flush(self.server)
        with self.assertRaises(Conflict):
            self.two.flush(self.server)
        self.assertEqual(self.server.view(), ({}, 0, 0, 10000))
        self.assertEqual(len(self.two.pending), 1)
        self.two.refresh(self.server)
        self.assertTrue(self.two.is_deleted('A'))
        self.two.restore('restore-A', self.a)
        self.two.flush(self.server)
        self.assertEqual(self.server.view(), ({'A': -1000}, 1, -1000, 9000))
        self.server.import_snapshot(self.old)
        self.assertEqual(self.server.view(), ({'A': -1000}, 1, -1000, 9000))

    def test_snapshot_merges_newer_and_rejects_equal_version_divergence(self):
        newer = Snapshot(10000, {'A': Versioned(2, None), 'B': Versioned(1, self.b)})
        self.server.import_snapshot(newer)
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))
        divergent = Snapshot(10000, {'A': Versioned(2, self.a), 'C': Versioned(1, Record('C', -1))})
        with self.assertRaises(Conflict):
            self.server.import_snapshot(divergent)
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))

    def test_local_rollback_is_a_separate_isolated_copy(self):
        self.one.delete('delete-A', 'A')
        self.one.put('add-B', self.b)
        self.one.flush(self.server)
        rollback_copy = Device.from_snapshot(self.old)
        self.assertEqual(rollback_copy.view(), ({'A': -1000}, 1, -1000, 9000))
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))
        self.server.import_snapshot(self.old)
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))

    def test_idempotence_rejects_reused_operation_with_different_payload(self):
        self.server.submit('add-B', 'B', 0, self.b)
        self.server.submit('add-B', 'B', 0, self.b)
        with self.assertRaises(ValueError):
            self.server.submit('add-B', 'B', 0, Record('B', -9000))
        self.assertEqual(self.server.view(), ({'A': -1000, 'B': -2500}, 2, -3500, 6500))

if __name__ == '__main__':
    unittest.main(verbosity=2)
