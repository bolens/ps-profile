# Reproducible development environments

Run `devenv shell` for the locked PowerShell, Python, Node 26, the package-pinned pnpm, and command-line
tools. The Nix package supports Linux on x86_64/AArch64 and Apple Silicon macOS; Intel macOS is not supported
by this pinned PowerShell package. Windows contributors retain the existing native workflow or use Linux
through WSL. Entering the shell does not load profile fragments or install modules into the user profile.

Run `devenv test` or `devenv shell -- repo-check` for the environment acceptance gate. It verifies hash-pinned
Pester 5.7.1 and PSScriptAnalyzer 1.25.0, runs the existing deterministic CI shard-contract tests, enforces
the full repository analyzer, and checks the container adapter and its Python/shell sources. The existing full
Pester matrices, coverage, idempotency, security, and quality gates remain required in CI. This bounded
environment gate does not claim to replace them.

PowerShell prepends user module directories at startup. The acceptance script resets the module search path
inside its `-NoProfile` process and verifies that the test modules came from the pinned Nix store. Interactive
`pwsh` retains normal module discovery; use the acceptance command for that isolation guarantee. Do not run
profile installation or module-update commands as routine validation.

## Containers

```sh
python3 scripts/development-container.py build docker
python3 scripts/development-container.py run docker bash scripts/check-development.sh

python3 scripts/development-container.py build podman
python3 scripts/development-container.py run podman bash scripts/check-development.sh

# macOS only, with Apple container installed:
python3 scripts/development-container.py build apple
python3 scripts/development-container.py run apple bash scripts/check-development.sh
```

Images contain tools, without checkout files or local credentials. The adapter binds the current checkout at
`/workspace`, keeps the caller’s UID/GID, and does not mount the host home. Local archives live under ignored
`.devenv/containers/`. Docker/Podman must be installed and usable; engine errors propagate. Apple builds
target the matching Linux architecture. macOS and Apple execution are unverified until recorded separately; CI
currently validates this environment on Linux.

The workflow filters affected paths and cancels superseded runs. Its aggregate check rejects selected-job
failures. See [the release playbook](../../RELEASING.md) for protected delivery and semantic-release behavior.
Development-tooling-only commits use the appropriate non-release Conventional Commit type.

## Native image acceptance

The capacity-one packaging VM builds the Debian, Ubuntu and Arch editor images
and runs their unprivileged setup, Markdown and unit-library checks. A fourth step
builds and exercises the Nix development image through the existing container
helper. Images and source copies belong to the invocation and are cleaned up.

Protected main runs qualify the merged result. A maintainer reviews a canonical
PR commit and invokes `workspace-fleet native-promote bolens/ps-profile PR
--reviewed-head FULL_SHA` on the controller host. Admission requires its private
host receipt, the exact immutable `ci/packaging/FULL_SHA` ref, and live GitHub
update/deletion restrictions with no bypass actors. Direct ref creation grants
no runner authorization. The server binds repository, event and branch. A new
PR head requires a new review and native packaging pass. The controller serializes
packaging with lin02 and drains active work before shutdown; guest jobs receive
no publication credentials.
