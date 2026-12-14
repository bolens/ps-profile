"""Native extra checks retain failures and preserve their gating disposition."""
import importlib.util
import json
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


if __name__ == '__main__':
    unittest.main()
