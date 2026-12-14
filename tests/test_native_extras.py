"""Native extra checks retain failures and preserve their gating disposition."""
import importlib.util
import json
from types import SimpleNamespace
from unittest.mock import Mock, patch
from pathlib import Path
import sys
import tempfile
import time
import unittest

SPEC = importlib.util.spec_from_file_location(
    'native_extras', Path(__file__).resolve().parents[1] / 'scripts/ci/run-native-extras.py')
EXTRAS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(EXTRAS)


class NativeExtraTests(unittest.TestCase):
    def test_advisory_failure_is_retained_and_gate_failure_propagates(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            result = EXTRAS.execute([
                ('advisory', [sys.executable, '-c', 'print("advisory evidence"); raise SystemExit(7)'], 5, True),
                ('gate', [sys.executable, '-c', 'print("gate evidence"); raise SystemExit(3)'], 5, False)
            ], root, root)
            self.assertEqual(result, 1)
            outcomes = json.loads((root / 'outcomes.json').read_text())
            self.assertEqual([r['exitCode'] for r in outcomes], [7, 3])
            self.assertIn('advisory evidence', (root / 'advisory.log').read_text())
            self.assertIn('gate evidence', (root / 'gate.log').read_text())

    def test_timeout_stops_child_and_does_not_prevent_next_check(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            result = EXTRAS.execute([
                ('timeout', [sys.executable, '-c', 'import time; time.sleep(20)'], 0.1, False),
                ('next', [sys.executable, '-c', 'print("completed")'], 5, False)
            ], root, root)
            self.assertEqual(result, 1)
            outcomes = json.loads((root / 'outcomes.json').read_text())
            self.assertTrue(outcomes[0]['limited'])
            self.assertEqual(outcomes[0]['exitCode'], 124)
            self.assertEqual(outcomes[1]['exitCode'], 0)

    def test_orphaned_child_is_stopped_when_parent_exits_successfully(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            marker = root / 'late-write'
            child = 'import time; from pathlib import Path; time.sleep(0.5); Path(' + repr(str(marker)) + ').write_text("orphan")'
            parent = 'import subprocess,sys; subprocess.Popen([sys.executable,"-c",' + repr(child) + '])'
            result = EXTRAS.run_check('orphan', [sys.executable, '-c', parent], 2, False, root, root)
            self.assertTrue(result['limited'])
            self.assertNotEqual(result['exitCode'], 0)
            time.sleep(0.7)
            self.assertFalse(marker.exists())

    def test_fast_oversized_output_is_a_failed_limit_not_a_successful_truncation(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            command = [sys.executable, '-c', 'import sys; sys.stdout.write("x" * 1025)']
            from unittest.mock import patch
            with patch.object(EXTRAS, 'MAX_LOG', 1024):
                result = EXTRAS.run_check('large', command, 5, False, root, root)
            self.assertTrue(result['limited'])
            self.assertEqual((root / 'large.log').stat().st_size, 1024)


class WindowsJobCompletionTests(unittest.TestCase):
    """Kernel accounting can retain terminated members after their exit signal."""
    def setUp(self):
        self.api = SimpleNamespace()
        self.inventories = [[1]]
        self.queries = 0
        self.waits = {}
        self.closed = []
        self.opened = []
        self.assigned = None
        self.listed = None
        self.query_ok = True
        self.open_ok = True
        self.api.QueryInformationJobObject = self.query
        self.api.OpenProcess = self.open_process
        self.api.WaitForSingleObject = lambda handle, timeout: self.waits.get(handle - 1000, 0)
        self.api.CloseHandle = lambda handle: self.closed.append(handle) or True
        self.job = EXTRAS.PROCESS.WindowsJob.__new__(EXTRAS.PROCESS.WindowsJob)
        self.job.api, self.job.handle = self.api, 99
        self.group = EXTRAS.PROCESS.ProcessGroup.__new__(EXTRAS.PROCESS.ProcessGroup)
        self.group.job = self.job
        self.process = SimpleNamespace(pid=1, poll=Mock(return_value=0),
                                       wait=Mock(return_value=0), kill=Mock())
        for name, replacement in [('get_last_error', lambda: 5),
                                  ('WinError', lambda code: OSError(code, 'Windows API failure'))]:
            patcher = patch.object(EXTRAS.PROCESS.ctypes, name, replacement, create=True)
            patcher.start()
            self.addCleanup(patcher.stop)

    def query(self, handle, kind, output, size, returned):
        if not self.query_ok:
            return False
        members = self.inventories[min(self.queries, len(self.inventories) - 1)]
        self.queries += 1
        record = output._obj
        if kind == 1:  # Old accounting reports the retained terminal root as active.
            record.active = len(members)
        else:
            self.assertEqual(kind, 3)
            record.assigned = len(members) if self.assigned is None else self.assigned
            record.listed = len(members) if self.listed is None else self.listed
            for index, pid in enumerate(members[:len(record.pids)]):
                record.pids[index] = pid
        return True

    def open_process(self, access, inherit, pid):
        self.assertEqual(access, 0x00100000)  # SYNCHRONIZE only; no process data access.
        self.assertFalse(inherit)
        self.opened.append(pid)
        return pid + 1000 if self.open_ok else None

    def close_group(self):
        try:
            return self.group.close(self.process)
        finally:
            self.assertIn(99, self.closed)
            self.process.wait.assert_called_once_with(timeout=30)
            self.process.kill.assert_not_called()

    def test_terminal_root_reference_is_not_a_live_orphan(self):
        self.assertFalse(self.close_group())
        self.assertEqual(self.opened, [])

    def test_one_live_child_is_detected_after_root_leaves_inventory(self):
        self.inventories = [[2]]
        self.waits = {2: 258}  # WAIT_TIMEOUT means the process is not signaled.
        self.assertTrue(self.close_group())

    def test_live_child_is_detected_while_terminal_root_is_retained(self):
        self.inventories = [[1, 2]]
        self.waits = {2: 258}
        self.assertTrue(self.close_group())

    def test_signaled_child_is_not_live_even_with_retained_reference(self):
        self.inventories = [[1, 2]]
        self.waits = {2: 0}  # Exit status 259 would still be terminal with this signal.
        self.assertFalse(self.close_group())
        self.assertEqual(self.opened, [2])
        self.assertIn(1002, self.closed)

    def test_descendant_created_before_a_member_exits_is_rechecked(self):
        self.inventories = [[1, 2], [1, 2, 3]]
        self.waits = {2: 0, 3: 258}
        self.assertTrue(self.close_group())
        self.assertIn(1002, self.closed)
        self.assertIn(1003, self.closed)

    def test_a_terminal_pid_cannot_hide_a_recycled_live_descendant(self):
        self.inventories = [[1, 2, 3]]
        seen, recycled = [], [False]

        def wait(handle, timeout):
            pid = handle - 1000
            if pid not in seen and len(seen) < 2:
                seen.append(pid)
                if len(seen) == 2:
                    # A still-open reference prevents the first PID being reused.
                    recycled[0] = seen[0] + 1000 in self.closed
                    self.inventories.append([1, seen[0]])
                return 0
            return 258 if recycled[0] and pid == seen[0] else 0

        self.api.WaitForSingleObject = wait
        orphaned = self.close_group()
        self.assertEqual(orphaned, recycled[0])
        self.assertTrue(all(pid + 1000 in self.closed for pid in seen))

    def test_duplicate_member_ids_fail_closed(self):
        self.inventories = [[1, 2, 2]]
        with self.assertRaises(OSError):
            self.close_group()

    def test_zero_member_id_fails_closed(self):
        self.inventories = [[0]]
        with self.assertRaises(OSError):
            self.close_group()

    def test_incomplete_process_inventory_fails_and_still_closes_job(self):
        self.assigned, self.listed = 2, 1
        with self.assertRaises(OSError):
            self.close_group()

    def test_oversized_process_inventory_fails_and_still_closes_job(self):
        self.assigned = self.listed = 4097
        with self.assertRaises(OSError):
            self.close_group()

    def test_query_failure_fails_and_still_closes_job(self):
        self.query_ok = False
        with self.assertRaises(OSError):
            self.close_group()

    def test_open_failure_is_not_silently_treated_as_completion(self):
        self.inventories = [[1, 2]]
        self.open_ok = False
        with self.assertRaises(OSError):
            self.close_group()

    def test_failed_wait_closes_member_handle_and_job(self):
        self.inventories = [[1, 2]]
        self.waits = {2: 0xffffffff}
        with self.assertRaises(OSError):
            self.close_group()
        self.assertIn(1002, self.closed)

    def test_unexpected_wait_result_fails_closed(self):
        self.inventories = [[1, 2]]
        self.waits = {2: 17}
        with self.assertRaises(OSError):
            self.close_group()

    def test_continuously_changing_inventory_is_bounded(self):
        self.inventories = [[1, pid] for pid in range(2, 10)]
        with self.assertRaises(OSError):
            self.close_group()
        self.assertLessEqual(self.queries, 4)


if __name__ == '__main__':
    unittest.main()
