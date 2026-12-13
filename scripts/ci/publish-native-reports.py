#!/usr/bin/env python3
"""Emit opaque reports with the checksum-pinned shared native packet codec."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import urllib.request

REVISION = 'e590340a06e61715d3800118f488a34bc7e6e1df'
DIGEST = '69b2031a2b059c2589677ef72874e7b70afcb33584457e889b4c685ba863a06e'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', type=Path)
    parser.add_argument('--repo', type=int, choices=(39, 41), required=True)
    parser.add_argument('--label', required=True)
    args = parser.parse_args()
    url = f'https://raw.githubusercontent.com/bolens/.github/{REVISION}/scripts/native-reports.py'
    request = urllib.request.Request(url, headers={'User-Agent': 'native-report-producer/1'})
    with urllib.request.urlopen(request, timeout=60) as response:
        data = response.read(1024 * 1024 + 1)
    if len(data) > 1024 * 1024 or hashlib.sha256(data).hexdigest() != DIGEST:
        raise ValueError('Shared report codec integrity failure')
    with tempfile.TemporaryDirectory(prefix='native-report-codec-') as directory:
        script = Path(directory) / 'native-reports.py'
        script.write_bytes(data)
        return subprocess.call([sys.executable, str(script), 'pack', str(args.root),
            '--repo', str(args.repo), '--pipeline', os.environ['CI_PIPELINE_NUMBER'],
            '--revision', os.environ['CI_COMMIT_SHA'], '--label', args.label])


if __name__ == '__main__':
    sys.exit(main())
