import os, subprocess, sys, tempfile, unittest
from pathlib import Path
from persistent_simulation import Server, Device, Conflict

class PersistentSyncTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.server_path = str(Path(self.tmp.name) / 'server.sqlite')
        self.device_path = str(Path(self.tmp.name) / 'device.sqlite')
        self.server = Server(self.server_path, 'ledger-1', 10000)
        self.device = Device(self.device_path, 'ledger-1', 10000)

    def test_same_balance_different_ledger_is_rejected(self):
        other = Server(str(Path(self.tmp.name) / 'other.sqlite'), 'ledger-2', 10000)
        self.device.put('op-a', 'A', -1000)
        with self.assertRaises(Conflict): self.device.flush(other)
        self.assertEqual(other.view(), ({}, 0, 0, 10000))
        self.assertEqual(self.device.pending_count(), 1)

    def test_multiple_offline_edits_restart_and_replay(self):
        self.device.put('a1', 'A', -1000)
        self.device.put('a2', 'A', -1800)
        self.device.delete('a3', 'A')
        self.device.put('b1', 'B', -2500)
        self.device.close()
        device = Device(self.device_path, 'ledger-1', 10000)
        device.flush(self.server)
        device.close()
        device = Device(self.device_path, 'ledger-1', 10000)
        device.flush(self.server)
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))
        self.assertTrue(self.server.is_deleted('A'))
        self.assertEqual(device.pending_count(), 0)
        device.close()

    def test_process_crash_after_server_commit_before_ack(self):
        self.device.put('crash-b', 'B', -2500)
        self.device.close(); self.server.close()
        code = "from persistent_simulation import Server,Device; import os; s=Server(os.environ['SERVER'],'ledger-1',10000); d=Device(os.environ['DEVICE'],'ledger-1',10000); d.send_one(s, crash_after_commit=True)"
        env = dict(os.environ, SERVER=self.server_path, DEVICE=self.device_path)
        p = subprocess.run([sys.executable, '-c', code], cwd=Path(__file__).parent, env=env)
        self.assertEqual(p.returncode, 91)
        server = Server(self.server_path, 'ledger-1', 10000)
        device = Device(self.device_path, 'ledger-1', 10000)
        self.assertEqual(device.pending_count(), 1)
        device.flush(server)
        self.assertEqual(server.view(), ({'B': -2500}, 1, -2500, 7500))
        self.assertEqual(device.pending_count(), 0)
        device.close(); server.close()

    def test_reopen_identity_and_changed_operation_payload_fail_closed(self):
        with self.assertRaises(Conflict): Device(self.device_path, 'another-ledger', 10000)
        self.server.submit('ledger-1', 'once', 'A', 0, -1000)
        self.server.close()
        server = Server(self.server_path, 'ledger-1', 10000)
        server.submit('ledger-1', 'once', 'A', 0, -1000)
        with self.assertRaises(Conflict): server.submit('ledger-1', 'once', 'A', 0, -2000)
        self.assertEqual(server.view(), ({'A': -1000}, 1, -1000, 9000))
        server.close()

    def test_partial_success_keeps_failed_and_following_operations(self):
        self.device.put('seed', 'A', -1000); self.device.flush(self.server)
        other = Device(str(Path(self.tmp.name) / 'other-device.sqlite'), 'ledger-1', 10000)
        other.refresh(self.server)
        other.put('add-b', 'B', -2500)
        other.put('old-a', 'A', -1800)
        other.put('add-c', 'C', -300)
        self.device.delete('delete-a', 'A'); self.device.flush(self.server)
        with self.assertRaises(Conflict): other.flush(self.server)
        self.assertEqual(other.pending_count(), 2)
        other.close(); other = Device(str(Path(self.tmp.name) / 'other-device.sqlite'), 'ledger-1', 10000)
        self.assertEqual(other.pending_count(), 2)
        self.assertEqual(self.server.view(), ({'B': -2500}, 1, -2500, 7500))
        self.assertTrue(self.server.is_deleted('A'))
        other.close()

    def test_stale_edit_does_not_resurrect_confirmed_delete(self):
        self.device.put('seed', 'A', -1000); self.device.flush(self.server)
        stale = Device(str(Path(self.tmp.name) / 'stale.sqlite'), 'ledger-1', 10000)
        stale.refresh(self.server); stale.put('stale-edit', 'A', -1800)
        self.device.delete('delete', 'A'); self.device.flush(self.server)
        stale.close(); stale = Device(str(Path(self.tmp.name) / 'stale.sqlite'), 'ledger-1', 10000)
        with self.assertRaises(Conflict): stale.flush(self.server)
        self.assertTrue(self.server.is_deleted('A'))
        self.assertEqual(self.server.view(), ({}, 0, 0, 10000))
        self.assertEqual(stale.pending_count(), 1)
        stale.close()

if __name__ == '__main__': unittest.main(verbosity=2)
