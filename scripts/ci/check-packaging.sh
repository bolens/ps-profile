#!/usr/bin/env bash
# cspell:ignore substituters cachix
# Exercise all editor variants and the source-free Nix development image.
set -euo pipefail
root=$(git rev-parse --show-toplevel)
revision=$(git rev-parse HEAD)
[[ -z "${CI_COMMIT_SHA:-}" || "$revision" == "$CI_COMMIT_SHA" ]]
work=$(mktemp -d)
image="profile-packaging-$(date +%s)-$$"
cleanup() {
    local status=$?
    if docker image inspect "$image" >/dev/null 2>&1; then
        docker image rm --force "$image" >/dev/null || status=1
    fi
    rm -f -- "$root/.devenv/containers/docker.tar" || status=1
    rm -rf -- "$work" || status=1
    exit "$status"
}
trap cleanup EXIT
case "${1:?Specify debian, ubuntu, arch, or nix}" in
    debian|ubuntu|arch)
        dockerfile="$root/.devcontainer/$1/Dockerfile"
        [[ "$1" != debian ]] || dockerfile="$root/.devcontainer/Dockerfile"
        docker build --pull --tag "$image" --file "$dockerfile" "$root/.devcontainer"
        # Never run setup against the agent's checkout. Preserve the full Git
        # identity needed by the existing setup and unit-library acceptance.
        git -c init.templateDir= clone --quiet --no-local -- "$root" "$work/repo"
        git -C "$work/repo" checkout --quiet --detach "$revision"
        chown -R 1000:1000 "$work/repo"
        docker run --rm --init --user vscode --cap-drop=ALL \
            --security-opt=no-new-privileges \
            --mount "type=bind,source=$work/repo,target=/workspace" \
            --workdir /workspace "$image" bash -euc '
                test "$(id -u)" -ne 0
                id -un >/dev/null
                bash .devcontainer/post-create.sh
                pnpm exec markdownlint-cli2 ".devcontainer/**/*.md"
                pwsh -NoProfile -File scripts/utils/code-quality/run-pester-ci-shard.ps1 -Shard unit-library -Quiet
            '
        ;;
    nix)
        export NIX_CONFIG='experimental-features = nix-command flakes
sandbox = false
max-jobs = 1
cores = 2
extra-substituters = https://devenv.cachix.org
extra-trusted-public-keys = devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw='
        nix build --impure --file scripts/cache-nix2container-patch.nix --no-link
        nix profile install --accept-flake-config github:cachix/devenv/b904dcb51fe48c30db250038241507f60752f222
        export PATH="$HOME/.nix-profile/bin:$PATH"
        devenv test
        # The existing helper owns the archive format and load contract.
        python3 scripts/development-container.py build docker
        # Rename the invocation-owned image for cleanup and use an isolated
        # writable source snapshot with the image's documented /env directory.
        docker tag localhost/ps-profile-dev:latest "$image"
        docker image rm localhost/ps-profile-dev:latest
        git -c init.templateDir= clone --quiet --no-local -- "$root" "$work/repo"
        git -C "$work/repo" checkout --quiet --detach "$revision"
        chown -R 1000:1000 "$work/repo"
        docker run --rm --user 1000:1000 --cap-drop=ALL --security-opt=no-new-privileges \
            --env HOME=/env --env XDG_CONFIG_HOME=/env/config \
            --env XDG_CACHE_HOME=/env/cache --env XDG_STATE_HOME=/env/state \
            --mount "type=bind,source=$work/repo,target=/workspace" \
            --workdir /workspace "$image" bash scripts/check-development.sh
        rm -f -- "$root/.devenv/containers/docker.tar"
        ;;
    *) echo 'Unknown packaging variant.' >&2; exit 2 ;;
esac
