#!/usr/bin/env python3
"""Publish bounded PR feedback from verified opaque native report packets."""
import argparse
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import urllib.error
import urllib.request
import zipfile
import zlib

SPEC = importlib.util.spec_from_file_location('native_codeql', Path(__file__).with_name('publish-native-codeql.py'))
COMMON = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(COMMON)
REPO = COMMON.REPOSITORY
LABELS = {'policy', 'windows', 'dependencies', 'metrics'}
MARKER = '<!-- native-feedback:'


class Github:
    def __init__(self, token):
        self.token = token
        self.opener = urllib.request.build_opener(COMMON.NoRedirect)

    def request(self, path, body=None, method=None):
        if not path.startswith('/repos/' + REPO + '/') or '..' in path or '://' in path:
            raise RuntimeError('Feedback is restricted to the canonical repository')
        request = urllib.request.Request('https://api.github.com' + path,
            data=None if body is None else json.dumps(body).encode(), method=method,
            headers={'Authorization': 'Bearer ' + self.token, 'Accept': 'application/vnd.github+json',
                     'Content-Type': 'application/json', 'User-Agent': 'native-feedback/1',
                     'X-GitHub-Api-Version': '2026-03-10'})
        try:
            with self.opener.open(request, timeout=30) as response:
                data = response.read(8 * 1024 * 1024 + 1)
        except urllib.error.HTTPError as error:
            raise RuntimeError(f'GitHub feedback HTTP {error.code}; response withheld') from None
        if len(data) > 8 * 1024 * 1024:
            raise RuntimeError('GitHub response exceeds feedback budget')
        try:
            result = json.loads(data) if data else None
        except (ValueError, RecursionError) as error:
            raise RuntimeError('Invalid GitHub response') from error
        if result is not None and not isinstance(result, (dict, list)):
            raise RuntimeError('Invalid GitHub response schema')
        return result


def listing(client, path):
    result = []
    for page in range(1, 6):
        batch = client.request(path + f'?per_page=100&page={page}')
        if not isinstance(batch, list):
            raise RuntimeError('Expected a GitHub list')
        result.extend(batch)
        if len(batch) < 100:
            return result
    raise RuntimeError('GitHub inventory exceeds feedback pagination budget')


def safe_path(value):
    return (isinstance(value, str) and len(value) <= 1024 and '\\' not in value
            and not PurePosixPath(value).is_absolute() and ':' not in value
            and all(part not in {'', '.', '..'} for part in value.split('/')))


def packet(root, path):
    index = json.loads(COMMON.read(root, str(path.relative_to(root)), 1024 * 1024))
    if (index.get('repo') != 39 or index.get('forge') != 2 or index.get('complete') is not True
            or index.get('status') not in {'success', 'failure'}
            or index.get('selected_labels') != sorted(LABELS)):
        return None
    if (not isinstance(index.get('revision'), str) or not COMMON.SHA.fullmatch(index['revision'])
            or type(index.get('pipeline')) is not int or index['pipeline'] <= 0):
        raise ValueError('Invalid native source identity')
    workflows = index.get('workflows')
    if not isinstance(workflows, list) or len(workflows) > len(LABELS):
        raise ValueError('Invalid feedback workflow inventory')
    contents = {}
    for workflow in workflows:
        label = workflow['name']
        if label not in LABELS or label in contents:
            raise ValueError('Invalid or duplicate feedback workflow')
        if workflow.get('status') not in {'success', 'failure'}:
            continue
        hashes = workflow['files']
        digest = hashes.get('deliverables.zip')
        if not isinstance(digest, str) or not COMMON.DIGEST.fullmatch(digest):
            raise ValueError('Missing authoritative packet digest')
        archive = COMMON.read(root, str(path.parent.relative_to(root) / label / 'deliverables.zip'))
        if hashlib.sha256(archive).hexdigest() != digest:
            raise ValueError('Packet differs from its authoritative digest')
        with zipfile.ZipFile(io.BytesIO(archive)) as zipped:
            infos = zipped.infolist()
            if (len(infos) > 4096 or len({i.filename for i in infos}) != len(infos)
                    or sum(i.file_size for i in infos) > 64 * 1024 * 1024
                    or any(not safe_path(i.filename) or i.is_dir() or i.flag_bits & 1
                           or stat.S_ISLNK(i.external_attr >> 16) or i.file_size > 32 * 1024 * 1024
                           or i.compress_type not in {zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED} for i in infos)):
                raise ValueError('Unsafe feedback archive')
            # Only read the fixed data formats used by this trusted publisher.
            wanted = {'outcomes.json', 'code-metrics.json', 'module-updates.json', 'psscriptanalyzer-advisory.json', 'cspell-output.log'}
            files = {}
            for item in infos:
                name = PurePosixPath(item.filename).name
                if name in wanted:
                    if name in files:
                        raise ValueError('Ambiguous feedback report')
                    files[name] = zipped.read(item)
            if label == 'policy':
                files['documentation-summary.json'] = json.dumps({
                    'functions': sum(i.filename.startswith('docs/api/functions/') and i.filename.endswith('.md') for i in infos),
                    'aliases': sum(i.filename.startswith('docs/api/aliases/') and i.filename.endswith('.md') for i in infos),
                }).encode()
            contents[label] = files
    return index, contents


def added_lines(files):
    result = {}
    for file in files:
        path, patch = file.get('filename'), file.get('patch')
        if not safe_path(path) or not isinstance(patch, str):
            continue
        lines, number = set(), None
        for line in patch.splitlines():
            match = re.match(r'^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@', line)
            if match:
                number = int(match[1])
            elif number is not None:
                if line.startswith('+'):
                    lines.add(number)
                if not line.startswith(('-', '\\')):
                    number += 1
        result[path] = lines
    return result


def diagnostics(files, added):
    result = []
    raw = files.get('psscriptanalyzer-advisory.json', b'[]')
    records = json.loads(raw.decode('utf-8-sig'))
    if not isinstance(records, list) or len(records) > 50000:
        raise ValueError('Invalid analyzer diagnostics')
    findings = []
    for item in records:
        findings.append((item.get('FilePath'), item.get('Line'), f"{item.get('RuleName', 'PSScriptAnalyzer')}: {item.get('Message', '')}"))
    for line in files.get('cspell-output.log', b'').decode('utf-8', errors='replace').splitlines():
        match = re.match(r'^(.+?):(\d+):\d+\s+-\s+(.+)$', line)
        if match:
            findings.append((match[1], int(match[2]), 'cspell: ' + match[3]))
    seen = set()
    for path, line, message in findings:
        if safe_path(path) and type(line) is int and line in added.get(path, set()):
            key = (path, line, message)
            if key not in seen:
                result.append({'path': path, 'line': line, 'side': 'RIGHT', 'body': message[:1500]})
                seen.add(key)
        if len(result) == 30:
            break
    return result


def body_for(label, files, revision):
    outcomes = json.loads(files.get('outcomes.json', b'[]'))
    if not isinstance(outcomes, list) or len(outcomes) > 50:
        raise ValueError('Invalid check outcomes')
    lines = [f'{MARKER}{label} -->', f'Native {label} results for `{revision}`.', '']
    commit_failed = None
    for item in outcomes:
        if (not isinstance(item, dict) or not re.fullmatch('[a-z0-9-]{1,80}', item.get('name', ''))
                or type(item.get('exitCode')) is not int or type(item.get('advisory')) is not bool):
            raise ValueError('Invalid check outcome')
        lines.append(f"- {item['name']}: {'passed' if item['exitCode'] == 0 else 'failed'}" + (' (advisory)' if item['advisory'] else ''))
        if item['name'] == 'commit-messages':
            commit_failed = item['exitCode'] != 0
    if label == 'metrics' and 'code-metrics.json' in files:
        metrics = json.loads(files['code-metrics.json'].decode('utf-8-sig'))
        for key in ('TotalFiles', 'TotalLines', 'TotalFunctions', 'TotalComplexity', 'DuplicateFunctions'):
            value = metrics.get(key)
            if type(value) in {int, float} and 0 <= value <= 10**15:
                lines.append(f'- {key}: {value}')
    if label == 'policy' and 'documentation-summary.json' in files:
        summary = json.loads(files['documentation-summary.json'])
        lines.append(f"- API documentation retained: {summary['functions']} functions and {summary['aliases']} aliases.")
    if label == 'dependencies' and 'module-updates.json' in files:
        report = json.loads(files['module-updates.json'].decode('utf-8-sig'))
        updates = report.get('Updates') or []
        if isinstance(updates, dict):
            updates = [updates]
        if not isinstance(updates, list) or len(updates) > 1000:
            raise ValueError('Invalid dependency update inventory')
        lines.append(f'- Modules with available updates: {len(updates)}.')
        for update in updates[:10]:
            fields = [update.get(key, '') for key in ('Name', 'CurrentVersion', 'LatestVersion')]
            if not all(isinstance(value, str) and re.fullmatch('[A-Za-z0-9._+-]{1,100}', value) for value in fields):
                raise ValueError('Invalid dependency version summary')
            lines.append(f'- {fields[0]}: {fields[1]} → {fields[2]}')
    return '\n'.join(lines), commit_failed


def publish(client, root):
    receipts = []
    for path in sorted((root / 'repo-39').glob('*/native-report-index.json'),
                       key=lambda p: p.parent.name.split('-')[0].zfill(20)):
        try:
            record = packet(root, path)
            if record is None:
                continue
            index, contents = record
            match = re.fullmatch(r'refs/pull/([1-9][0-9]*)/head', index.get('ref', '')) if index.get('event') == 'pull_request' else None
            if not match:
                continue
            number, revision = match[1], index['revision']
            prefix = '/repos/' + REPO
            pull = client.request(prefix + '/pulls/' + number)
            if (not isinstance(pull, dict) or pull.get('state') not in {'open', 'closed'}
                    or not isinstance(pull.get('head'), dict) or not isinstance(pull.get('base'), dict)
                    or not isinstance(pull['head'].get('sha'), str) or not COMMON.SHA.fullmatch(pull['head']['sha'])):
                raise RuntimeError('Invalid GitHub PR identity response')
            if pull.get('state') != 'open' or pull.get('base', {}).get('ref') != 'main' or pull.get('head', {}).get('sha') != revision:
                receipts.append({'pipeline': index['pipeline'], 'status': 'superseded'})
                continue
            prepared = [(label, *body_for(label, files, revision)) for label, files in contents.items()]
            annotations = diagnostics(contents.get('policy', {}), added_lines(listing(client, prefix + '/pulls/' + number + '/files')))
        except (ValueError, KeyError, TypeError, AttributeError, RecursionError, zipfile.BadZipFile, zlib.error) as error:
            receipts.append({'source': path.parent.name, 'status': 'rejected', 'reason': type(error).__name__})
            continue
        # All producer formats are validated before writes. API errors fail the workflow for retry.
        comments = listing(client, prefix + '/issues/' + number + '/comments')
        for label, body, commit_failed in prepared:
            existing = next((c for c in comments if c.get('user', {}).get('login') == 'github-actions[bot]'
                             and c.get('user', {}).get('type') == 'Bot'
                             and c.get('body', '').startswith(f'{MARKER}{label} -->')), None)
            if existing:
                if existing['body'] != body:
                    client.request(prefix + '/issues/comments/' + str(int(existing['id'])), {'body': body}, 'PATCH')
            else:
                client.request(prefix + '/issues/' + number + '/comments', {'body': body}, 'POST')
            if commit_failed is True:
                client.request(prefix + '/issues/' + number + '/labels', {'labels': ['commit-message-invalid']}, 'POST')
        if annotations:
            marker = f'{MARKER}review:{revision} -->'
            reviews = listing(client, prefix + '/pulls/' + number + '/reviews')
            if not any(r.get('user', {}).get('login') == 'github-actions[bot]' and r.get('user', {}).get('type') == 'Bot'
                       and r.get('body', '').startswith(marker) for r in reviews):
                client.request(prefix + '/pulls/' + number + '/reviews',
                               {'commit_id': revision, 'event': 'COMMENT', 'body': marker + '\nNative analyzer and spelling findings on added lines.',
                                'comments': annotations}, 'POST')
        receipts.append({'pipeline': index['pipeline'], 'revision': revision, 'status': 'published', 'annotations': len(annotations)})
    return receipts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reports', type=Path, required=True)
    parser.add_argument('--receipt', type=Path, required=True)
    args = parser.parse_args()
    if os.environ.get('GITHUB_REPOSITORY') != REPO or os.environ.get('GITHUB_REF') != 'refs/heads/main':
        raise RuntimeError('Feedback runs only from canonical main')
    receipts = publish(Github(os.environ['GITHUB_TOKEN']), args.reports.resolve())
    args.receipt.write_text(json.dumps(receipts, indent=2) + '\n')
    print(json.dumps({'records': len(receipts)}))


if __name__ == '__main__':
    main()
