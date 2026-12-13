#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
pwsh -NoProfile -NonInteractive -File scripts/checks/check-development.ps1
python3 -m unittest discover -s tests -p test_development_container.py
shellcheck scripts/check-development.sh
ruff check scripts/development-container.py tests/test_development_container.py
