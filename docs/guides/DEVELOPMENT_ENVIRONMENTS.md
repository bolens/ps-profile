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
