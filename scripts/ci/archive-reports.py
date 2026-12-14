#!/usr/bin/env python3
"""Preserve explicit CI deliverables in one bounded opaque ZIP packet."""
import argparse
from pathlib import Path
import stat
import tempfile
import zipfile

MAX_FILES = 4096
MAX_BYTES = 64 * 1024 * 1024
MAX_ZIP = 30 * 1024 * 1024


def archive(root, paths, destination):
    root = root.resolve()
    files = []
    total = 0
    seen = set()
    for relative in paths:
        relative = Path(relative)
        if relative.is_absolute() or '..' in relative.parts:
            raise ValueError('CI deliverables must use workspace-relative paths')
        path = root
        for part in relative.parts:
            path /= part
            if path.is_symlink():
                raise ValueError('CI deliverables must not contain symbolic links')
        if not path.exists() and not path.is_symlink():
            continue
        candidates = [path] if not path.is_dir() else sorted(path.rglob('*'))
        for file in candidates:
            if file.is_symlink():
                raise ValueError('CI deliverables must not contain symbolic links')
            if file.is_dir():
                continue
            info = file.stat()
            if not stat.S_ISREG(info.st_mode) or not file.resolve().is_relative_to(root):
                raise ValueError('CI deliverable escapes the workspace or is not a regular file')
            if file in seen:
                continue
            seen.add(file)
            total += info.st_size
            files.append(file)
            if len(files) > MAX_FILES or total > MAX_BYTES:
                raise ValueError('CI deliverables exceed the packet budget')
    if not files:
        raise ValueError('No CI deliverables were produced')
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=destination.parent, suffix='.partial') as temporary:
        with zipfile.ZipFile(temporary, 'w', compression=zipfile.ZIP_DEFLATED) as output:
            for file in files:
                output.write(file, file.relative_to(root).as_posix())
            if sum(info.file_size for info in output.infolist()) > MAX_BYTES:
                raise ValueError('CI deliverables grew beyond the packet budget')
        temporary.flush()
        if Path(temporary.name).stat().st_size > MAX_ZIP:
            raise ValueError('Compressed CI deliverables exceed the packet budget')
        # Do not replace an earlier packet silently or copy the packet itself.
        with destination.open('xb') as output:
            temporary.seek(0)
            while chunk := temporary.read(1024 * 1024):
                output.write(chunk)
    return len(files)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path.cwd())
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('paths', nargs='+')
    args = parser.parse_args()
    print(f'Archived {archive(args.root, args.paths, args.output)} deliverables')


if __name__ == '__main__':
    main()
