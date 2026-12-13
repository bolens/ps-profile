#!/usr/bin/env bash
# cspell:ignore zizmor
# Shared Linux bootstrap for native policy, metrics and dependency audit jobs.
set -euo pipefail
bash scripts/ci/setup-native-pester.sh
export HOME=/tmp/native-pester-home
export PATH=/tmp/native-pester-tools/pwsh:/tmp/native-pester-tools/node/bin:$PATH
export PSModulePath=/tmp/native-pester-tools/modules:/tmp/native-pester-tools/pwsh/Modules
export npm_config_cache=/tmp/native-pester-tools/npm-cache
npm install --prefix /tmp/native-pester-tools/pnpm pnpm@11.5.3 --ignore-scripts --no-audit --no-fund
export NATIVE_PNPM_JS=/tmp/native-pester-tools/pnpm/node_modules/pnpm/bin/pnpm.cjs
node "$NATIVE_PNPM_JS" install --frozen-lockfile --ignore-scripts
if [[ "${1:-}" == policy ]]; then
    apt-get update
    apt-get install -y --no-install-recommends python3-venv shellcheck
    python3 -m venv /tmp/native-pester-tools/policy
    /tmp/native-pester-tools/policy/bin/pip install --disable-pip-version-check zizmor==1.29.0
    export PATH=/tmp/native-pester-tools/policy/bin:$PATH
    curl -fsSLo /tmp/native-pester-tools/actionlint.tgz https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz
    echo '8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8  /tmp/native-pester-tools/actionlint.tgz' | sha256sum -c -
    tar -xzf /tmp/native-pester-tools/actionlint.tgz -C /tmp/native-pester-tools actionlint
    export PATH=/tmp/native-pester-tools:$PATH
    # Immutable tooling checkout; never execute a consumer-owned validator with a token.
    export NATIVE_SHARED_TOOLING=/tmp/native-pester-tools/shared
    git -c init.templateDir= init --quiet "$NATIVE_SHARED_TOOLING"
    tooling=7159a187479e511a9420f8f4eec93246a43fea12
    git -c credential.helper= -C "$NATIVE_SHARED_TOOLING" fetch --quiet --depth=1 https://github.com/bolens/.github.git "$tooling"
    git -C "$NATIVE_SHARED_TOOLING" checkout --quiet --detach FETCH_HEAD
    test "$(git -C "$NATIVE_SHARED_TOOLING" rev-parse HEAD)" = "$tooling"
    git -c credential.helper= fetch --no-tags origin +refs/heads/main:refs/remotes/origin/main
fi
