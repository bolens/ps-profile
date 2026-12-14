#!/usr/bin/env python3
# cspell:ignore zizmor reviewdog rdjson
"""Run bounded native checks and preserve outcomes, including advisory failures."""
import argparse
import importlib.util
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import time

PROCESS_SPEC = importlib.util.spec_from_file_location('native_process', Path(__file__).with_name('native_process.py'))
PROCESS = importlib.util.module_from_spec(PROCESS_SPEC)
PROCESS_SPEC.loader.exec_module(PROCESS)

MAX_LOG = 8 * 1024 * 1024


def run_check(name, command, timeout, advisory, output, cwd):
    log = output / f'{name}.log'
    started = time.monotonic()
    limited = False
    group = PROCESS.ProcessGroup()
    with log.open('wb') as stream:
        try:
            process = subprocess.Popen(command, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT, **group.options)
        except BaseException:
            if group.job:
                group.job.close()
            raise
        try:
            group.attach(process)
            while process.poll() is None:
                if time.monotonic() - started > timeout or log.stat().st_size > MAX_LOG:
                    limited = True
                    break
                try:
                    process.wait(timeout=0.25)
                except subprocess.TimeoutExpired:
                    pass
        finally:
            limited = group.close(process) or limited
    if log.stat().st_size > MAX_LOG:
        limited = True
        with log.open('r+b') as stream:
            stream.truncate(MAX_LOG)
    return {'name': name, 'exitCode': 124 if limited else process.returncode,
            'advisory': advisory, 'limited': limited, 'durationSeconds': round(time.monotonic() - started, 3)}


def checks(mode, root, output):
    pwsh = shutil.which('pwsh')
    if not pwsh:
        raise RuntimeError('Verified PowerShell must be on PATH')
    def ps(name, script, args=(), timeout=300, advisory=False):
        return (name, [pwsh, '-NoProfile', '-NonInteractive', '-File', str(root / script), *args], timeout, advisory)
    if mode == 'metrics':
        result = [
            ps('code-metrics', 'scripts/utils/metrics/collect-code-metrics.ps1', advisory=True),
            ps('profile-metrics', 'scripts/utils/metrics/benchmark-startup.ps1',
               ['-Iterations', '1', '-SkipFragmentTimings'], 480, True),
            ps('snapshot', 'scripts/utils/metrics/save-metrics-snapshot.ps1',
               ['-IncludeCodeMetrics', '-IncludePerformanceMetrics'], 180, True),
            ps('dashboard', 'scripts/utils/metrics/generate-dashboard.ps1', ['-IncludeHistorical'], 180, True),
            ps('export', 'scripts/utils/metrics/export-metrics.ps1', ['-IncludeCodeMetrics', '-IncludePerformance'], 180, True)]
        if os.environ.get('CI_PIPELINE_EVENT') in {'cron', 'manual'}:
            result.append(ps('trends', 'scripts/ci/analyze-native-metrics.ps1', advisory=True))
        return result
    if mode == 'windows':
        return [('process-contracts', [sys.executable, '-m', 'unittest', 'discover', '-s', 'tests', '-p', 'test_native_extras.py'], 120, False),
                ps('agent-mode-repro', 'scripts/ci/run-bootstrap-smoke.ps1', ['-ReproOnly']),
                ps('bootstrap-smoke', 'scripts/ci/run-bootstrap-smoke.ps1', timeout=600),
                ps('dependencies', 'scripts/utils/dependencies/validate-dependencies.ps1'),
                ps('startup-benchmark', 'scripts/utils/metrics/benchmark-startup.ps1',
                   ['-Iterations', '2', '-FragmentIterations', '1', '-FragmentTimeoutSeconds', '15'], 1200),
                *([ps('update-baseline', 'scripts/utils/metrics/benchmark-startup.ps1',
                      ['-Iterations', '3', '-FragmentIterations', '1', '-FragmentTimeoutSeconds', '15', '-UpdateBaseline'], 1200)]
                  if os.environ.get('CI_PIPELINE_EVENT') == 'push' and os.environ.get('CI_COMMIT_BRANCH') == 'main' else [])]
    if mode == 'dependencies':
        return [ps('module-updates', 'scripts/utils/dependencies/check-module-updates.ps1',
                   ['-ReportFile', str(output / 'module-updates.json')], 600, True)]
    shared = Path(os.environ['NATIVE_SHARED_TOOLING'])
    base = subprocess.check_output(['git', 'rev-parse', 'refs/remotes/origin/main'], cwd=root, text=True).strip()
    return [('native-tool-contracts', [sys.executable, '-m', 'unittest', 'discover', '-s', 'tests', '-p', 'test_native*.py'], 120, False),
            ('actionlint', ['actionlint', '-color'], 120, False),
            ('workflow-security', ['zizmor', '--offline', '--min-severity', 'medium', '--min-confidence', 'medium', '.github'], 180, False),
            ('spec-kit', [sys.executable, str(shared / 'scripts/validate-spec-kit.py'), '--expected-version', 'current', str(root)], 120, False),
            ps('commit-messages', 'scripts/checks/check-commit-messages.ps1', ['-Base', base, '-SkipFetch']),
            ps('api-documentation', 'scripts/checks/check-doc-freshness.ps1'),
            ps('configured-analyzer', 'scripts/utils/code-quality/run-lint.ps1', ['-RepositoryRoot', str(root)], 600),
            ps('review-diagnostics', 'scripts/ci/collect-review-diagnostics.ps1', ['-OutputPath', str(output)], 600, True),
            ('cspell-output', [shutil.which('node'), os.environ['NATIVE_PNPM_JS'], 'exec', 'cspell',
                               '**/*.md', '--no-progress', '--no-summary', '--no-color'], 300, True)]


def execute(specifications, output, root):
    results = []
    for name, command, timeout, advisory in specifications:
        try:
            result = run_check(name, command, timeout, advisory, output, root)
        except (OSError, subprocess.SubprocessError) as error:
            (output / f'{name}.log').write_text(f'{type(error).__name__}: {error}\n')
            result = {'name': name, 'exitCode': 2, 'advisory': advisory, 'limited': False}
        results.append(result)
        print(json.dumps(result), flush=True)
    (output / 'outcomes.json').write_text(json.dumps(results, indent=2) + '\n')
    return int(any(item['exitCode'] != 0 and not item['advisory'] for item in results))


def prepare_packet(root, output, artifacts):
    # Emit the ZIP and a small outcome index, not another copy of every raw log.
    # This stays below the shared 48 MiB input-file and 32 MiB compressed-packet budgets.
    packet = output / 'packet'
    packet.mkdir()
    subprocess.run([sys.executable, str(root / 'scripts/ci/archive-reports.py'), '--root', str(root),
                    '--output', str(packet / 'deliverables.zip'), *artifacts], check=True)
    shutil.copyfile(output / 'outcomes.json', packet / 'outcomes.json')
    if sum(file.stat().st_size for file in packet.iterdir()) > 31 * 1024 * 1024:
        raise ValueError('Combined report packet exceeds the producer budget')
    return packet


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['policy', 'metrics', 'windows', 'dependencies', 'command'])
    parser.add_argument('--name')
    parser.add_argument('--timeout', type=int, default=600)
    parser.add_argument('--logs', type=Path)
    arguments = sys.argv[1:]
    separator = arguments.index('--') if '--' in arguments else len(arguments)
    command = arguments[separator + 1:]
    args = parser.parse_args(arguments[:separator])
    root = Path(__file__).resolve().parents[2]
    if args.mode == 'command':
        if (not args.name or not re.fullmatch('[a-z0-9-]{1,80}', args.name) or not command
                or not 0 < args.timeout <= 1800 or args.logs is None
                or not args.logs.resolve().is_relative_to(root)):
            raise ValueError('Expected a bounded command and workspace log directory')
        args.logs.mkdir(parents=True, exist_ok=True)
        result = run_check(args.name, command, args.timeout, False, args.logs, root)
        print(json.dumps(result))
        return result['exitCode']
    if os.environ.get('CI_COMMIT_SHA') and subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip() != os.environ['CI_COMMIT_SHA']:
        raise ValueError('Native check source revision differs from pipeline identity')
    output = root / 'tests/test-artifacts' / ('native-' + args.mode)
    output.mkdir(parents=True, exist_ok=False)
    status = execute(checks(args.mode, root, output), output, root)
    artifacts = [output.relative_to(root).as_posix(), 'scripts/data/psscriptanalyzer-report.json',
                 'psa_for_reviewdog.rdjson']
    if args.mode in {'metrics', 'windows'}:
        artifacts += ['scripts/data/code-metrics.json', 'scripts/data/performance-baseline.json',
                      'scripts/data/metrics-export.json', 'scripts/data/metrics-dashboard.html',
                      'scripts/data/history', 'scripts/data/startup-benchmark.csv']
    if args.mode == 'policy':
        artifacts += ['docs']
    packet = prepare_packet(root, output, artifacts)
    subprocess.run([sys.executable, str(root / 'scripts/ci/publish-native-reports.py'), str(packet),
                    '--repo', '39', '--label', args.mode], check=True)
    return status


if __name__ == '__main__':
    raise SystemExit(main())
