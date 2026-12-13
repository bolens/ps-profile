"""Native feedback is tied to current PR heads and added diff lines."""
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
import zipfile

SPEC = importlib.util.spec_from_file_location('native_feedback', Path(__file__).resolve().parents[1] / '.github/scripts/publish-native-feedback.py')
PUBLISH = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PUBLISH)
HEAD = 'a' * 40


class FeedbackTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.directory = self.root / 'repo-39' / ('123-' + HEAD)
        self.reports = self.directory / 'policy'
        self.reports.mkdir(parents=True)
        self.index = {'repo': 39, 'forge': 2, 'complete': True, 'selected_labels': sorted(PUBLISH.LABELS),
                      'status': 'failure', 'pipeline': 123, 'revision': HEAD, 'event': 'pull_request',
                      'ref': 'refs/pull/7/head', 'workflows': [{'name': 'policy', 'status': 'failure', 'files': {}}]}
        self.files = {'tests/test-artifacts/native-policy/outcomes.json': json.dumps([
            {'name': 'commit-messages', 'exitCode': 1, 'advisory': False}]),
            'tests/test-artifacts/native-policy/psscriptanalyzer-advisory.json': json.dumps([
                {'FilePath': 'scripts/test.ps1', 'Line': 3, 'RuleName': 'Rule', 'Message': 'finding'},
                {'FilePath': '../escape.ps1', 'Line': 3, 'Message': 'escape'},
                {'FilePath': 'scripts/test.ps1', 'Line': 2, 'Message': 'unchanged'}]),
            'tests/test-artifacts/native-policy/cspell-output.log': 'scripts/test.ps1:4:2 - Unknown word (typo)\n',
            'docs/api/functions/Test.md': '# Test'}
        self.write()
        self.calls, self.comments, self.reviews = [], [], []
        self.pull = {'state': 'open', 'head': {'sha': HEAD}, 'base': {'ref': 'main'}}
        owner = self
        class Client:
            def request(self, path, body=None, method=None):
                owner.calls.append((path, body, method))
                if path.endswith('/pulls/7'):
                    return owner.pull
                if '/files?' in path:
                    return [{'filename': 'scripts/test.ps1', 'patch': '@@ -1,2 +1,4 @@\n same\n same\n+new\n+new'}]
                if '/comments?' in path:
                    return owner.comments
                if '/reviews?' in path:
                    return owner.reviews
                if method in {'POST', 'PATCH'}:
                    return {'id': 1}
                raise AssertionError(path)
        self.client = Client()

    def write(self):
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, 'w', compression=zipfile.ZIP_DEFLATED) as zipped:
            for name, content in self.files.items():
                zipped.writestr(name, content)
        archive = stream.getvalue()
        (self.reports / 'deliverables.zip').write_bytes(archive)
        self.index['workflows'][0]['files']['deliverables.zip'] = hashlib.sha256(archive).hexdigest()
        (self.directory / 'native-report-index.json').write_text(json.dumps(self.index))

    def test_current_head_gets_summary_label_and_only_added_line_annotations(self):
        receipts = PUBLISH.publish(self.client, self.root)
        self.assertEqual(receipts[0]['status'], 'published')
        review = next(body for path, body, _ in self.calls if path.endswith('/reviews') and body)
        self.assertEqual([(c['path'], c['line']) for c in review['comments']], [('scripts/test.ps1', 3), ('scripts/test.ps1', 4)])
        self.assertEqual(review['commit_id'], HEAD)
        self.assertTrue(any(body == {'labels': ['commit-message-invalid']} for _, body, _ in self.calls))
        self.assertTrue(any(body and '1 functions and 0 aliases' in body.get('body', '') for _, body, _ in self.calls))

    def test_changed_head_cannot_publish(self):
        self.pull['head']['sha'] = 'b' * 40
        self.assertEqual(PUBLISH.publish(self.client, self.root)[0]['status'], 'superseded')
        self.assertFalse(any(body for _, body, _ in self.calls))

    def test_existing_bot_feedback_is_idempotent_but_human_marker_is_not_authority(self):
        body, _ = PUBLISH.body_for('policy', {'outcomes.json': self.files['tests/test-artifacts/native-policy/outcomes.json'].encode(),
                                           'documentation-summary.json': b'{"functions":1,"aliases":0}'}, HEAD)
        self.comments = [{'id': 9, 'user': {'login': 'github-actions[bot]', 'type': 'Bot'}, 'body': body}]
        self.reviews = [{'user': {'login': 'github-actions[bot]', 'type': 'Bot'}, 'body': PUBLISH.MARKER + 'review:' + HEAD + ' -->'}]
        PUBLISH.publish(self.client, self.root)
        self.assertFalse(any(body and 'body' in body for _, body, _ in self.calls))
        self.calls.clear()
        self.comments[0]['user'] = {'login': 'human', 'type': 'User'}
        PUBLISH.publish(self.client, self.root)
        self.assertTrue(any(path.endswith('/comments') and method == 'POST' for path, _, method in self.calls))

    def test_corrupt_or_escaping_packet_is_rejected_before_api_calls(self):
        for attack in ('hash', 'path'):
            if attack == 'hash':
                (self.reports / 'deliverables.zip').write_bytes(b'bad')
            else:
                self.files['../escape'] = 'bad'
                self.write()
            self.assertEqual(PUBLISH.publish(self.client, self.root)[0]['status'], 'rejected')
            self.assertFalse(self.calls)

    def test_authorization_failure_propagates_for_retry(self):
        def request(*args, **kwargs):
            raise RuntimeError('HTTP 403')
        self.client.request = request
        with self.assertRaises(RuntimeError):
            PUBLISH.publish(self.client, self.root)

    def test_all_four_report_schemas_preserve_their_feedback(self):
        reports = {
            'metrics': {'outcomes.json': [{'name': 'code-metrics', 'exitCode': 0, 'advisory': True}],
                        'code-metrics.json': {'TotalFiles': 42, 'TotalFunctions': 123}},
            'dependencies': {'outcomes.json': [{'name': 'module-updates', 'exitCode': 0, 'advisory': True}],
                             'module-updates.json': {'Updates': [{'Name': 'Pester', 'CurrentVersion': '5.7.1', 'LatestVersion': '5.7.2'}]}},
            'windows': {'outcomes.json': [{'name': 'dependencies', 'exitCode': 1, 'advisory': False}]},
        }
        for label, files in reports.items():
            directory = self.directory / label
            directory.mkdir()
            stream = io.BytesIO()
            with zipfile.ZipFile(stream, 'w', compression=zipfile.ZIP_DEFLATED) as zipped:
                for name, value in files.items():
                    zipped.writestr('tests/test-artifacts/native-' + label + '/' + name, json.dumps(value))
            archive = stream.getvalue()
            (directory / 'deliverables.zip').write_bytes(archive)
            self.index['workflows'].append({'name': label, 'status': 'success',
                                           'files': {'deliverables.zip': hashlib.sha256(archive).hexdigest()}})
        (self.directory / 'native-report-index.json').write_text(json.dumps(self.index))
        self.assertEqual(PUBLISH.publish(self.client, self.root)[0]['status'], 'published')
        bodies = [body['body'] for path, body, _ in self.calls if path.endswith('/comments') and body]
        self.assertEqual(len(bodies), 4)
        self.assertTrue(any('TotalFiles: 42' in body for body in bodies))
        self.assertTrue(any('Pester: 5.7.1 → 5.7.2' in body for body in bodies))
        self.assertTrue(any('dependencies: failed' in body for body in bodies))


if __name__ == '__main__':
    unittest.main()
