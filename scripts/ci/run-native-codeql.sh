#!/usr/bin/env bash
# cspell:ignore CodeQL qlpacks sarif zstd
# Analyze the Actions language with the same immutable bundle as the hosted owner.
set -euo pipefail
umask 077
root=$(git rev-parse --show-toplevel)
source_commit=$(git rev-parse HEAD)
[[ -z "${CI_COMMIT_SHA:-}" || "$source_commit" == "$CI_COMMIT_SHA" ]]
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
output="$root/tests/test-artifacts/native-codeql"
mkdir -p "$output"
ref="refs/heads/${CI_COMMIT_BRANCH:-main}"
if [[ "${CI_PIPELINE_EVENT:-manual}" == pull_request ]]; then
    # Use the forge merge ref, and reject a different PR head racing this job.
    pull=${CI_COMMIT_REF#refs/pull/}
    pull=${pull%/head}
    [[ "$pull" =~ ^[1-9][0-9]*$ ]]
    ref="refs/pull/$pull/merge"
    git -c credential.helper= fetch --no-tags origin "$ref"
    merge=$(git rev-parse FETCH_HEAD)
    test "$(git rev-parse "$merge^2")" = "$source_commit"
    git checkout --quiet --detach "$merge"
fi
analyzed_commit=$(git rev-parse HEAD)
archive="$work/codeql.tar.zst"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 30 --max-time 600 --max-filesize 100000000 --output "$archive" \
    https://github.com/github/codeql-action/releases/download/codeql-bundle-v2.27.5/codeql-bundle-actions-linux64.tar.zst
printf '%s  %s\n' fd7915e9f242d823de40fafed58f49816dba8e5a8f443191924eaf9c792f6655 "$archive" | sha256sum --check --strict
mkdir "$work/bundle"
tar --zstd -xf "$archive" -C "$work/bundle"
codeql="$work/bundle/codeql/codeql"
python3 scripts/ci/run-native-extras.py command --name version --timeout 60 --logs "$output" -- "$codeql" version --format=json
cp "$output/version.log" "$output/version.json"
mapfile -t suites < <(find "$work/bundle/codeql" -type f -path '*/actions-queries/*/codeql-suites/actions-security-and-quality.qls')
test "${#suites[@]}" = 1
status=0
python3 scripts/ci/run-native-extras.py command --name create --timeout 600 --logs "$output" -- \
    "$codeql" database create "$work/database" --language=actions --build-mode=none --source-root="$root" || status=$?
if [[ "$status" == 0 ]]; then
    python3 scripts/ci/run-native-extras.py command --name analyze --timeout 1200 --logs "$output" -- \
        "$codeql" database analyze "$work/database" "${suites[0]}" --threads=2 --ram=2048 \
        --format=sarif-latest --sarif-category=/language:actions --output="$output/codeql.sarif" || status=$?
fi
python3 - "$output/analysis.json" "$source_commit" "$analyzed_commit" "$ref" "$root" "$status" <<'PY'
import json,sys
from pathlib import Path
file,source,analyzed,ref,root,status=sys.argv[1:]
Path(file).write_text(json.dumps({'version':1,'toolVersion':'2.27.5','sourceCommit':source,
    'analyzedCommit':analyzed,'ref':ref,'sourceRoot':Path(root).as_uri()+'/',
    'exitCode':int(status)},indent=2)+'\n')
PY
mkdir -p "$output/packet"
python3 scripts/ci/archive-reports.py --root "$output" --output "$output/packet/deliverables.zip" \
    analysis.json version.json codeql.sarif create.log analyze.log
cp "$output/analysis.json" "$output/packet/analysis.json"
if [[ "${CODEQL_NATIVE_LOCAL:-0}" != 1 ]]; then
    python3 scripts/ci/publish-native-reports.py "$output/packet" --repo 39 --label codeql-actions
fi
exit "$status"
