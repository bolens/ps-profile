#!/usr/bin/env bash
# Native profile validation uses verified modules and the lockfile toolchain.
set -euo pipefail
export HOME=/tmp/native-pester-home
export PATH=/tmp/native-pester-tools/pwsh:/tmp/native-pester-tools/node/bin:$PATH
export PSModulePath=/tmp/native-pester-tools/modules:/tmp/native-pester-tools/pwsh/Modules
export npm_config_cache=/tmp/native-pester-tools/npm-cache PS_PROFILE_REQUIRE_CSPELL=1
npm install --prefix /tmp/native-pester-tools/pnpm pnpm@11.5.3 --ignore-scripts --no-audit --no-fund
node /tmp/native-pester-tools/pnpm/node_modules/pnpm/bin/pnpm.cjs install --frozen-lockfile --ignore-scripts
output="$CI_WORKSPACE/tests/test-artifacts/native-validation"
mkdir -p "$output"
status=0
pwsh -NoProfile -NonInteractive -File scripts/checks/validate-profile.ps1 >"$output/validation.log" 2>&1 || status=$?
cat "$output/validation.log"
python3 scripts/ci/publish-native-reports.py "$output" --repo 39 --label "$1"
exit "$status"
