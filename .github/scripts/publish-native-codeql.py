#!/usr/bin/env python3
"""Publish verified native Actions SARIF without executing producer content."""
import argparse
import base64
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import stat
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
import zlib

REPOSITORY = 'bolens/ps-profile'
API_VERSION = '2026-03-10'
LABEL = 'codeql-actions'
TOOL_VERSION = '2.27.6'
MAX_FILE = 32 * 1024 * 1024
SHA = re.compile(r'^[0-9a-f]{40}$')
DIGEST = re.compile(r'^[0-9a-f]{64}$')
MEMBERS = {'analysis.json', 'version.json', 'codeql.sarif', 'create.log', 'analyze.log'}


class RejectedReport(ValueError):
    """A producer-controlled report cannot be published."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Github:
    def __init__(self, token):
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect)

    def request(self, path, body=None):
        if not path.startswith(f'/repos/{REPOSITORY}/') or '..' in path or '://' in path:
            raise RuntimeError('Publication is restricted to the canonical repository')
        request = urllib.request.Request('https://api.github.com' + path,
            data=json.dumps(body).encode() if body is not None else None,
            headers={'Authorization': 'Bearer ' + self.token, 'Accept': 'application/vnd.github+json',
                     'Content-Type': 'application/json', 'User-Agent': 'native-codeql-publication/1',
                     'X-GitHub-Api-Version': API_VERSION})
        try:
            with self.opener.open(request, timeout=30) as response:
                data = response.read(1024 * 1024 + 1)
        except urllib.error.HTTPError as error:
            if body is not None and error.code in {400, 413, 422}:
                raise RejectedReport(f'GitHub rejected SARIF payload with HTTP {error.code}') from None
            raise RuntimeError(f'GitHub publication returned HTTP {error.code}; response withheld') from None
        if len(data) > 1024 * 1024:
            raise RuntimeError('GitHub publication response exceeds budget')
        try:
            result = json.loads(data)
        except (ValueError, RecursionError) as error:
            raise RuntimeError('GitHub returned an invalid JSON response') from error
        if not isinstance(result, dict):
            raise RuntimeError('GitHub returned an unexpected response schema')
        return result


def read(root, relative, limit=MAX_FILE):
    root = root.resolve()
    file = root / relative
    if (not file.resolve().is_relative_to(root)
            or any(p.is_symlink() for p in (file, *file.parents) if p != root and p.is_relative_to(root))
            or not file.is_file() or file.stat().st_size > limit):
        raise ValueError('Unsafe, missing or oversized collected report')
    return file.read_bytes()


def payload(root, index_path):
    index = json.loads(read(root, str(index_path.relative_to(root)), 1024 * 1024))
    if (index.get('repo') != 39 or index.get('forge') != 2 or index.get('complete') is not True
            or index.get('selected_labels') != [LABEL]
            or index.get('status') not in {'success', 'failure'}):
        return None
    revision, number = index.get('revision'), index.get('pipeline')
    if not isinstance(revision, str) or not SHA.fullmatch(revision) or type(number) is not int or number <= 0:
        raise ValueError('Invalid authoritative pipeline identity')
    workflows = index.get('workflows')
    if not isinstance(workflows, list) or len(workflows) != 1 or workflows[0].get('name') != LABEL:
        raise ValueError('Unexpected selected workflow inventory')
    workflow = workflows[0]
    if workflow.get('status') != 'success':
        return None
    hashes = workflow.get('files')
    if not isinstance(hashes, dict):
        raise ValueError('Missing authoritative report hashes')
    def verified(name):
        digest = hashes.get(name)
        if not isinstance(digest, str) or not DIGEST.fullmatch(digest):
            raise ValueError('Missing authoritative report digest')
        relative = index_path.parent.relative_to(root) / LABEL / name
        data = read(root, str(relative))
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('Collected report differs from authoritative hash')
        return data
    sidecar = verified('analysis.json')
    archive = verified('deliverables.zip')
    with zipfile.ZipFile(io.BytesIO(archive)) as zipped:
        infos = zipped.infolist()
        if (not {'analysis.json', 'codeql.sarif'}.issubset({i.filename for i in infos})
                or len(infos) > len(MEMBERS) or len({i.filename for i in infos}) != len(infos)
                or any(i.filename not in MEMBERS or i.file_size > MAX_FILE
                       or i.flag_bits & 1 or stat.S_ISLNK(i.external_attr >> 16)
                       or i.compress_type not in {zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED} for i in infos)
                or sum(i.file_size for i in infos) > 64 * 1024 * 1024):
            raise ValueError('Invalid opaque CodeQL archive layout or budget')
        if zipped.read('analysis.json') != sidecar:
            raise ValueError('Archive metadata differs from its authoritative sidecar')
        sarif = zipped.read('codeql.sarif')
    analysis = json.loads(sidecar)
    if (not isinstance(analysis, dict) or analysis.get('version') != 1 or analysis.get('toolVersion') != TOOL_VERSION
            or analysis.get('sourceCommit') != revision or type(analysis.get('exitCode')) is not int
            or analysis['exitCode'] != 0 or not SHA.fullmatch(analysis.get('analyzedCommit', ''))):
        raise ValueError('CodeQL analysis metadata does not match the native source')
    source = analysis.get('sourceRoot')
    uri = urllib.parse.urlsplit(source) if isinstance(source, str) else None
    if (uri is None or uri.scheme != 'file' or uri.netloc or uri.query or uri.fragment
            or not uri.path.startswith('/') or not uri.path.endswith('/') or len(source) > 2048
            or '..' in urllib.parse.unquote(uri.path).split('/')
            or any(ord(c) < 32 for c in source)):
        raise ValueError('Invalid analysis checkout URI')
    document = json.loads(sarif)
    if not isinstance(document, dict):
        raise ValueError('Expected a SARIF object')
    runs = document.get('runs')
    if (document.get('version') != '2.1.0' or not isinstance(runs, list) or len(runs) != 1
            or runs[0].get('tool', {}).get('driver', {}).get('name') != 'CodeQL'
            or runs[0].get('tool', {}).get('driver', {}).get('semanticVersion') != TOOL_VERSION
            or runs[0].get('automationDetails', {}).get('id') != '/language:actions/'):
        raise ValueError('Expected one approved Actions CodeQL analysis')
    return index, analysis, sarif


def superseded(reason, revision, observed=None):
    print(json.dumps({'status': 'superseded', 'reason': reason, 'revision': revision,
                      'observed': observed, 'apiVersion': API_VERSION}), file=sys.stderr)
    return None


def current_target(client, index, analysis):
    revision, event, ref = index['revision'], index.get('event'), index.get('ref')
    if event in {'push', 'cron', 'manual'} and ref == 'refs/heads/main':
        main = client.request(f'/repos/{REPOSITORY}/git/ref/heads/main')
        if not isinstance(main.get('object'), dict):
            raise RuntimeError('GitHub returned an invalid main object')
        main_sha = main['object'].get('sha')
        if not isinstance(main_sha, str) or not SHA.fullmatch(main_sha):
            raise RuntimeError('GitHub returned an invalid main identity')
        if main_sha != revision:
            return superseded('main-changed', revision, main_sha)
        if analysis['analyzedCommit'] != revision or analysis.get('ref') != ref:
            raise RejectedReport('Main analysis targets another commit or ref')
        return revision, ref
    match = re.fullmatch(r'refs/pull/([1-9][0-9]*)/head', ref or '') if event == 'pull_request' else None
    if not match:
        return None
    pull = client.request(f'/repos/{REPOSITORY}/pulls/{match[1]}')
    if pull.get('state') not in {'open', 'closed'}:
        raise RuntimeError('GitHub returned an invalid PR state')
    if pull['state'] == 'closed':
        return superseded('pr-closed', revision)
    if (not isinstance(pull.get('head'), dict) or not isinstance(pull.get('base'), dict)
            or not isinstance(pull['head'].get('sha'), str) or not SHA.fullmatch(pull['head']['sha'])
            or not isinstance(pull['base'].get('sha'), str) or not SHA.fullmatch(pull['base']['sha'])):
        raise RuntimeError('GitHub returned invalid PR commit identities')
    if pull['head']['sha'] != revision:
        return superseded('head-changed', revision, pull['head']['sha'])
    if pull['base'].get('ref') != 'main':
        return superseded('base-branch-changed', revision)
    expected = f'refs/pull/{match[1]}/merge'
    merge_ref = client.request(f'/repos/{REPOSITORY}/git/ref/pull/{match[1]}/merge')
    if (not isinstance(merge_ref, dict) or merge_ref.get('ref') != expected
            or not isinstance(merge_ref.get('object'), dict)
            or merge_ref['object'].get('type') != 'commit'
            or not isinstance(merge_ref['object'].get('sha'), str)
            or not SHA.fullmatch(merge_ref['object']['sha'])):
        raise RuntimeError('GitHub returned an invalid PR merge reference; retry without checkpointing')
    merge = merge_ref['object']['sha']
    if analysis['analyzedCommit'] != merge or analysis.get('ref') != expected:
        return superseded('merge-ref-changed', revision, merge)
    commit = client.request(f'/repos/{REPOSITORY}/git/commits/{merge}')
    parents = commit.get('parents')
    if (not isinstance(parents, list) or len(parents) != 2
            or any(not isinstance(parent, dict) or not isinstance(parent.get('sha'), str)
                   or not SHA.fullmatch(parent['sha']) for parent in parents)):
        raise RuntimeError('GitHub returned an invalid merge-parent schema')
    if parents[1]['sha'] != revision or parents[0]['sha'] != pull['base']['sha']:
        return superseded('merge-parents-changed', revision, merge)
    return merge, expected


def publish(client, root, previous, sleep=time.sleep):
    root = root.resolve()
    if (not isinstance(previous, dict) or set(previous) != {'repository', 'published'}
            or previous['repository'] != REPOSITORY or not isinstance(previous['published'], dict)
            or len(previous['published']) > 5000):
        raise ValueError('Invalid publication checkpoint')
    for key, value in previous['published'].items():
        if (not re.fullmatch('[1-9][0-9]*:[0-9a-f]{40}', key) or not isinstance(value, dict)
                or set(value) != {'id', 'commit', 'ref'}
                or not isinstance(value['id'], str) or not re.fullmatch('[A-Za-z0-9-]{1,100}', value['id'])
                or not isinstance(value['commit'], str) or not SHA.fullmatch(value['commit'])
                or not isinstance(value['ref'], str)
                or not re.fullmatch(r'refs/(heads/main|pull/[1-9][0-9]*/merge)', value['ref'])):
            raise ValueError('Invalid published source receipt')
    published = dict(previous['published'])
    receipts = []
    for path in sorted((root / 'repo-39').glob('*/native-report-index.json')):
        try:
            record = payload(root, path)
            if record is None:
                continue
            index, analysis, sarif = record
            key = f"{index['pipeline']}:{index['revision']}"
            if key in published:
                continue
            target = current_target(client, index, analysis)
            if target is None:
                receipts.append({'source': key, 'status': 'superseded'})
                continue
            commit, ref = target
            compressed = gzip.compress(sarif, mtime=0)
            if len(compressed) > 8 * 1024 * 1024:
                raise RejectedReport('SARIF exceeds the publication budget')
            if len(published) >= 5000:
                raise RuntimeError('Publication checkpoint is full')
            result = client.request(f'/repos/{REPOSITORY}/code-scanning/sarifs', {
                'commit_sha': commit, 'ref': ref, 'sarif': base64.b64encode(compressed).decode(),
                'checkout_uri': analysis['sourceRoot'], 'tool_name': 'CodeQL', 'validate': True})
            identifier = result.get('id')
            if not isinstance(identifier, str) or not re.fullmatch(r'[A-Za-z0-9-]{1,100}', identifier):
                raise RuntimeError('Invalid SARIF upload receipt')
            for _ in range(60):
                status = client.request(f'/repos/{REPOSITORY}/code-scanning/sarifs/{identifier}')
                if status.get('processing_status') == 'complete':
                    break
                if status.get('processing_status') == 'failed':
                    raise RejectedReport('GitHub rejected the native SARIF analysis')
                if status.get('processing_status') != 'pending':
                    raise RuntimeError('GitHub returned an invalid SARIF processing state')
                sleep(2)
            else:
                raise TimeoutError('SARIF processing did not complete before the deadline')
        except (ValueError, KeyError, TypeError, AttributeError, RecursionError, zipfile.BadZipFile, zlib.error) as error:
            receipts.append({'source': path.parent.name, 'status': 'rejected',
                             'reason': type(error).__name__ + ': ' + str(error)[:300]})
            continue
        published[key] = {'id': identifier, 'commit': commit, 'ref': ref}
        receipts.append({'source': key, 'status': 'published', **published[key]})
    return {'repository': REPOSITORY, 'published': published}, receipts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reports', type=Path, required=True)
    parser.add_argument('--state', type=Path, required=True)
    parser.add_argument('--next-state', type=Path, required=True)
    parser.add_argument('--receipt', type=Path, required=True)
    args = parser.parse_args()
    if os.environ.get('GITHUB_REPOSITORY') != REPOSITORY or os.environ.get('GITHUB_REF') != 'refs/heads/main':
        raise ValueError('Native publication runs only from canonical main')
    previous = json.loads(args.state.read_text()) if args.state.exists() else {'repository': REPOSITORY, 'published': {}}
    state, receipt = publish(Github(os.environ['GITHUB_TOKEN']), args.reports, previous)
    args.next_state.write_text(json.dumps(state, indent=2) + '\n')
    args.receipt.write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps({'published': sum(r['status'] == 'published' for r in receipt),
                      'superseded': sum(r['status'] == 'superseded' for r in receipt),
                      'rejected': sum(r['status'] == 'rejected' for r in receipt)}))


if __name__ == '__main__':
    main()
