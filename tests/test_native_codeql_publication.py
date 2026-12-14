"""The trusted SARIF consumer binds report bytes to current forge identities."""
import base64
import gzip
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import urllib.error
import zipfile

SPEC = importlib.util.spec_from_file_location(
    'native_codeql_publication', Path(__file__).resolve().parents[1] / '.github/scripts/publish-native-codeql.py')
PUBLISH = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PUBLISH)
HEAD, MERGE, BASE = 'a' * 40, 'b' * 40, 'c' * 40


class PublicationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.directory = self.root / 'repo-39' / ('123-' + HEAD)
        self.reports = self.directory / 'codeql-actions'
        self.reports.mkdir(parents=True)
        self.analysis = {'version': 1, 'toolVersion': '2.27.6', 'sourceCommit': HEAD,
                         'analyzedCommit': MERGE, 'ref': 'refs/pull/7/merge',
                         'sourceRoot': 'file:///workspace/', 'exitCode': 0}
        self.sarif = {'version': '2.1.0', 'runs': [{'tool': {'driver': {'name': 'CodeQL', 'semanticVersion': '2.27.6'}},
                                                 'automationDetails': {'id': '/language:actions/'}, 'results': []}]}
        self.index = {'repo': 39, 'forge': 2, 'complete': True, 'selected_labels': ['codeql-actions'],
                      'status': 'failure', 'pipeline': 123, 'revision': HEAD, 'event': 'pull_request',
                      'ref': 'refs/pull/7/head', 'workflows': [{'name': 'codeql-actions', 'status': 'success', 'files': {}}]}
        self.write()
        self.calls = []
        self.pull = {'state': 'open', 'head': {'sha': HEAD}, 'base': {'ref': 'main', 'sha': BASE}}
        self.merge_ref = {'ref': 'refs/pull/7/merge', 'object': {'type': 'commit', 'sha': MERGE}}
        self.parents = [{'sha': BASE}, {'sha': HEAD}]
        owner = self
        class Client:
            def request(self, path, body=None):
                owner.calls.append((path, body))
                if path.endswith('/pulls/7'):
                    return owner.pull
                if path.endswith('/git/ref/pull/7/merge'):
                    return owner.merge_ref
                if path.endswith('/commits/' + MERGE):
                    return {'parents': owner.parents}
                if path.endswith('/code-scanning/sarifs'):
                    return {'id': 'sarif-1'}
                if path.endswith('/sarifs/sarif-1'):
                    return {'processing_status': 'complete'}
                if path.endswith('/git/ref/heads/main'):
                    return {'object': {'sha': HEAD}}
                raise AssertionError(path)
        self.client = Client()
        self.state = {'repository': PUBLISH.REPOSITORY, 'published': {}}

    def write(self, extra=None):
        sidecar = json.dumps(self.analysis).encode()
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, 'w', compression=zipfile.ZIP_DEFLATED) as zipped:
            zipped.writestr('analysis.json', sidecar)
            zipped.writestr('codeql.sarif', json.dumps(self.sarif))
            for name, content in (extra or {}).items():
                zipped.writestr(name, content)
        files = {'analysis.json': sidecar, 'deliverables.zip': stream.getvalue()}
        for name, content in files.items():
            (self.reports / name).write_bytes(content)
        self.index['workflows'][0]['files'] = {name: hashlib.sha256(content).hexdigest() for name, content in files.items()}
        self.index_path = self.directory / 'native-report-index.json'
        self.index_path.write_text(json.dumps(self.index))

    def publish(self, state=None):
        return PUBLISH.publish(self.client, self.root, self.state if state is None else state,
                               sleep=lambda _: self.fail('complete receipt must not wait'))

    def test_successful_analysis_publishes_even_when_unrelated_pipeline_check_failed(self):
        state, receipts = self.publish()
        self.assertEqual(receipts[0]['status'], 'published')
        body = next(body for path, body in self.calls if body is not None)
        self.assertEqual((body['commit_sha'], body['ref']), (MERGE, 'refs/pull/7/merge'))
        self.assertEqual(json.loads(gzip.decompress(base64.b64decode(body['sarif']))), self.sarif)
        self.calls.clear()
        self.publish(state)
        self.assertFalse(self.calls)

    def test_failed_workflow_cannot_promote_a_success_claimed_in_payload(self):
        self.index['workflows'][0]['status'] = 'failure'
        self.write()
        state, receipt = self.publish()
        self.assertEqual(state, self.state)
        self.assertEqual(receipt, [])
        self.assertFalse(self.calls)

    def test_changed_pr_head_or_merge_is_superseded_without_upload(self):
        for field in ('head', 'merge_ref'):
            original = json.loads(json.dumps(self.pull))
            original_ref = json.loads(json.dumps(self.merge_ref))
            if field == 'head':
                self.pull[field]['sha'] = 'd' * 40
            else:
                self.merge_ref['object']['sha'] = 'd' * 40
            state, receipts = self.publish()
            self.assertEqual(receipts[0]['status'], 'superseded')
            self.assertEqual(state, self.state)
            self.assertFalse(any(body for _, body in self.calls))
            self.pull = original
            self.merge_ref = original_ref
            self.calls.clear()

    def test_current_api_pr_without_legacy_merge_field_uses_exact_git_ref(self):
        self.assertNotIn('merge_commit_sha', self.pull)
        _, receipts = self.publish()
        self.assertEqual(receipts[0]['status'], 'published')
        self.assertIn(('/repos/' + PUBLISH.REPOSITORY + '/git/ref/pull/7/merge', None), self.calls)

    def test_unknown_merge_ref_is_retryable_without_upload_or_checkpoint(self):
        for value in [None, {}, {'ref': 'refs/pull/7/head', 'object': {'type': 'commit', 'sha': MERGE}},
                      {'ref': 'refs/pull/7/merge', 'object': {'type': 'tag', 'sha': MERGE}},
                      {'ref': 'refs/pull/7/merge', 'object': {'type': 'commit', 'sha': True}}]:
            with self.subTest(value=value):
                self.merge_ref = value
                with self.assertRaises(RuntimeError):
                    self.publish()
                self.assertEqual(self.state['published'], {})
                self.assertFalse(any(body for _, body in self.calls))
                self.calls.clear()

    def test_changed_merge_parents_are_superseded_and_unknown_parents_are_retryable(self):
        for parents in [[{'sha': 'd' * 40}, {'sha': HEAD}], [{'sha': BASE}, {'sha': 'd' * 40}]]:
            self.parents = parents
            state, receipts = self.publish()
            self.assertEqual(receipts[0]['status'], 'superseded')
            self.assertEqual(state, self.state)
            self.assertFalse(any(body for _, body in self.calls))
            self.calls.clear()
        self.parents = []
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assertEqual(self.state['published'], {})
        self.assertFalse(any(body for _, body in self.calls))

    def test_hash_corruption_and_zip_traversal_fail_before_any_github_request(self):
        (self.reports / 'analysis.json').write_text('changed')
        _, receipts = self.publish()
        self.assertEqual(receipts[0]['status'], 'rejected')
        self.assertFalse(self.calls)
        self.write(extra={'../escape': 'untrusted'})
        _, receipts = self.publish()
        self.assertEqual(receipts[0]['status'], 'rejected')
        self.assertFalse(self.calls)

    def test_report_symlink_and_unapproved_sarif_tool_are_rejected(self):
        original = self.reports / 'analysis.json'
        copied = self.reports / 'copy.json'
        original.rename(copied)
        original.symlink_to(copied)
        _, receipts = self.publish()
        self.assertEqual(receipts[0]['status'], 'rejected')
        original.unlink()
        self.sarif['runs'][0]['tool']['driver']['name'] = 'Other tool'
        self.write()
        _, receipts = self.publish()
        self.assertEqual(receipts[0]['status'], 'rejected')
        self.assertFalse(self.calls)

    def test_main_requires_exact_current_revision(self):
        self.index.update(event='push', ref='refs/heads/main')
        self.analysis.update(analyzedCommit=HEAD, ref='refs/heads/main')
        self.write()
        _, receipts = self.publish()
        self.assertEqual(receipts[0]['commit'], HEAD)
        self.assertEqual(receipts[0]['ref'], 'refs/heads/main')

    def test_bad_checkpoint_is_rejected_before_api_requests(self):
        self.state['published'] = {'bad-key': {}}
        with self.assertRaises(ValueError):
            self.publish()
        self.assertFalse(self.calls)

    def valid_second_report(self):
        """Keep a later valid record behind the malformed first record."""
        import shutil
        later = self.root / 'repo-39' / ('124-' + HEAD)
        shutil.copytree(self.directory, later)
        index = dict(self.index, pipeline=124)
        (later / 'native-report-index.json').write_text(json.dumps(index))

    def assert_rejected_then_published(self):
        state, receipts = self.publish()
        self.assertEqual([r['status'] for r in receipts], ['rejected', 'published'])
        self.assertEqual(list(state['published']), ['124:' + HEAD])

    def test_wrong_main_target_does_not_block_later_report(self):
        self.valid_second_report()
        self.index.update(event='push', ref='refs/heads/main')
        self.write()
        self.assert_rejected_then_published()

    def test_deep_json_does_not_block_later_report(self):
        self.valid_second_report()
        self.index_path.write_text('[' * 2000 + '0' + ']' * 2000)
        self.assert_rejected_then_published()

    def test_oversized_compressed_sarif_does_not_block_later_report(self):
        self.valid_second_report()
        real_compress = gzip.compress
        count = 0
        def compress(data, **kwargs):
            nonlocal count
            count += 1
            return b'x' * (8 * 1024 * 1024 + 1) if count == 1 else real_compress(data, **kwargs)
        with patch.object(PUBLISH.gzip, 'compress', compress):
            self.assert_rejected_then_published()

    def test_payload_rejection_does_not_block_later_report(self):
        for failure in ('upload', 'processing'):
            with self.subTest(failure=failure):
                if not (self.root / 'repo-39' / ('124-' + HEAD)).exists():
                    self.valid_second_report()
                original = self.client.request
                failed = False
                def request(path, body=None):
                    nonlocal failed
                    if not failed and ((failure == 'upload' and body is not None)
                                       or (failure == 'processing' and path.endswith('/sarifs/sarif-1'))):
                        failed = True
                        if failure == 'upload':
                            raise PUBLISH.RejectedReport('invalid SARIF')
                        return {'processing_status': 'failed'}
                    return original(path, body)
                with patch.object(self.client, 'request', request):
                    self.assert_rejected_then_published()

    def test_authentication_and_processing_timeout_are_retried(self):
        for error in (RuntimeError('HTTP 403'), TimeoutError('processing deadline')):
            with self.subTest(error=type(error).__name__):
                with patch.object(self.client, 'request', side_effect=error):
                    with self.assertRaises(type(error)):
                        self.publish()
                self.assertEqual(self.state['published'], {})

    def test_http_payload_errors_are_distinct_from_authentication_or_service_errors(self):
        client = PUBLISH.Github('unused-test-token')
        path = '/repos/' + PUBLISH.REPOSITORY + '/code-scanning/sarifs'
        for code in (400, 413, 422, 401, 403, 429, 500, 503):
            error = urllib.error.HTTPError('https://api.github.com' + path, code, 'test', {}, None)
            expected = PUBLISH.RejectedReport if code in (400, 413, 422) else RuntimeError
            with self.subTest(code=code), patch.object(client.opener, 'open', side_effect=error):
                with self.assertRaises(expected):
                    client.request(path, {'sarif': 'test'})


if __name__ == '__main__':
    unittest.main()
