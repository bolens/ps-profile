# Woodpecker validation

Run the existing changelog policy checker on Python 3.14, followed by the locked
Markdown and spelling checks on Node 24 and the README link checker at a recorded
package version. The changelog checker uses the standard library and validates
the tracked changelog without generating or rewriting it.

## CI groups and local commands

The workflow keeps its existing `woodpecker` identity so required status names
remain stable. Use the [shared purpose phases](https://github.com/bolens/.github/blob/main/docs/woodpecker-transition.md#ci-organization)
and these repository commands to reproduce each group:

| Phase | Woodpecker step | Local command |
| --- | --- | --- |
| `validate` | `source-policy` | `bash scripts/ci/check-policy.sh` |
| `validate` | `validate-changelog` | `python3 scripts/check-changelog.py` |
| `validate` | `documents` | `pnpm exec markdownlint` with the tracked pipeline's file list; `pnpm exec cspell "**/*" --no-progress --no-summary`; `pnpm dlx markdown-link-check@3.15.0 README.md` |
| `test` | Existing hosted PowerShell checks | `make validate`; `make test` in an isolated `pwsh -NoProfile` environment |
| `publish` | Existing Release workflow | Protected-main semantic-release; no local publication command |

Use the frozen pnpm lockfile before local document checks. Portable changelog
and document validation does not replace Pester, platform checks, security
checks or the release authority.

## Acceptance and recovery

The pipeline runs on pull requests and main pushes with immutable clone/runtime
images. It has no host mounts, Docker socket, privileged mode or publishing
secrets. Package installation is confined to the disposable job container.
The duplicate hosted Source lint is retired after accepted native PR and main
verification. The native `ci/woodpecker/pr/woodpecker` status is required alongside
GitHub's unchanged `Pester result` and `commit-message-check`. Platform, real
Docker, security and release checks retain their own coverage and authority.
A container or lint result does not prove installation, runtime or publication.

Require exact-head PR checks, a reviewed squash merge, and genuine native main
success before retiring duplicates. Keep existing required status names until
their replacements have passed and host settings agree. Recover through a
corrective PR without changing live profiles or installations.

Review image digests monthly and after security releases. Existing Dockerfile
updaters do not monitor these Woodpecker YAML references. Direct tool pins and
image updates require a reviewed PR and successful native execution.

The pnpm overrides pin security fixes for YAML/TOML parsing and the Markdown
linter’s glob matcher while upstream dependency ranges catch up. The matcher
override is limited to markdownlint-cli; its glob and ignore behavior must pass
with the repository checks. Keep release-age protections enabled, rerun a frozen
install and the moderate-or-higher audit gate, and remove overrides when upstream
ranges include the fixes. Existing runtime dependency overrides remain separate.

The `source-policy` group runs the existing shared SourceLint selector at
`7603518f305fb76f7bb1b9979f2692521f633b82` over the complete Python and shell
sets in `.github/source-lint.json`. It uses Ruff 0.15.20 and the shared locked
tooling. Local reproduction requires Git, Node 24, Python 3 with venv support
and ShellCheck; all downloaded tooling is installed in a disposable temporary
directory. No PowerShell module or live profile is loaded or installed by this
check. Its duplicate hosted Source lint is retired. Future status migrations
still require exact-head native PR and genuine-main results and a separately
reviewed settings change that preserves every other required check.

## Remaining native checks

The `policy` workflow runs native helper and publisher contract tests, workflow
lint and security checks, Spec Kit integrity, commit validation, documentation
freshness, and analyzer diagnostics. `windows` preserves bootstrap regression tests,
dependency validation and startup benchmarks. `metrics` keeps the daily collection,
snapshot, dashboard, export and trend reports; `dependencies` keeps the weekly
PowerShell module report, and `dependency-audit` gates moderate npm vulnerabilities.
Linux setup runs explicitly in Bash, including commands that need its exports.

`codeql-actions` uses the checksum-pinned CodeQL 2.27.6 Actions bundle and the
security-and-quality suite. The trusted GitHub publication workflow verifies
repository, commit, PR merge parents and tool version, then waits for successful
SARIF processing before recording state. Feedback publication validates current
PR heads and posts bounded summaries and annotations. Both workflows restore
state only from successful schedule or manual runs on canonical main and retain
their evidence for 90 days. Native jobs receive no publication token.

The hosted compute owners remain active during qualification. Replace required
hosted contexts only after the corresponding native PR and merged-main checks
pass and trusted publication succeeds. Require the native platform and policy
contexts as well as the reviewed immutable packaging result; the document status
alone does not aggregate the platform matrix. Keep release, assignment, updater
and trusted publication authority in GitHub, with manual hosted recovery checks.

## Activating the compute owner

`WOODPECKER_COMPUTE_PRIMARY` is a repository variable. Unset or `false` preserves
hosted compute. The value `true` retires its automatic jobs; existing
manual dispatches still run. Each existing job condition is retained, including
matrix selection and result aggregation. Release, assignment, Spec Kit updates
and trusted native publication remain outside this switch.

Require and read back every native platform, policy and reviewed packaging
context before introducing or activating this switch. Skipped GitHub jobs can
satisfy required checks, so the old hosted contexts alone cannot protect the
transition. The native requirements are installed alongside the old requirements
through qualification. After native PR and genuine main checks, report retention
and trusted publication succeed, remove only the replaced hosted requirements,
then set the variable to `true`.

Rollback sets the variable to `false` and obtains fresh hosted checks on the
current source before restoring any old requirement. Changing the variable does
not rerun previously skipped jobs. Keep the native requirements until their
replacement has passed. The owner inventory contract tests prevent compute job
chains or write controls from silently escaping their reviewed classification.
