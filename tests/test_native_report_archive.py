"""Opaque report archives preserve deliverables without accepting path escapes."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

SPEC = importlib.util.spec_from_file_location(
    'archive_reports', Path(__file__).resolve().parents[1] / 'scripts/ci/archive-reports.py')
REPORTS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(REPORTS)


class ReportArchiveTests(unittest.TestCase):
    def test_round_trip_preserves_csv_markdown_and_sarif_bytes_once(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            expected = {'data/benchmark.csv': b'name,duration\r\nx,1\r\n',
                        'data/generated.md': '# Generated\n'.encode(),
                        'data/security.sarif': b'{"version":"2.1.0"}\n'}
            for name, content in expected.items():
                file = root / name
                file.parent.mkdir(exist_ok=True)
                file.write_bytes(content)
            output = root / 'packet.zip'
            self.assertEqual(REPORTS.archive(root, ['data', 'data/benchmark.csv'], output), 3)
            with zipfile.ZipFile(output) as archive:
                self.assertEqual({name: archive.read(name) for name in archive.namelist()}, expected)
            with self.assertRaises(FileExistsError):
                REPORTS.archive(root, ['data'], output)

    def test_traversal_and_symlink_ancestor_never_create_packet(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / 'real').mkdir()
            (root / 'real/report').write_text('private')
            (root / 'linked').symlink_to(root / 'real', target_is_directory=True)
            for source in ['../secret', str(root / 'real/report'), 'linked/report']:
                with self.subTest(source=source), self.assertRaises(ValueError):
                    REPORTS.archive(root, [source], root / 'packet.zip')
                self.assertFalse((root / 'packet.zip').exists())

    def test_size_failure_preserves_existing_deliverable(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / 'report').write_bytes(b'12345')
            with patch.object(REPORTS, 'MAX_BYTES', 4), self.assertRaises(ValueError):
                REPORTS.archive(root, ['report'], root / 'packet.zip')
            self.assertFalse((root / 'packet.zip').exists())
            self.assertEqual((root / 'report').read_bytes(), b'12345')

    def test_compressed_limit_fails_before_creating_packet(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / 'report').write_bytes(bytes(range(256)))
            with patch.object(REPORTS, 'MAX_ZIP', 8), self.assertRaises(ValueError):
                REPORTS.archive(root, ['report'], root / 'packet.zip')
            self.assertFalse((root / 'packet.zip').exists())


if __name__ == '__main__':
    unittest.main()
