# Portable PowerShell development environments

Status: prospective specification, 2026-09-06.

Provide a pinned devenv shell for profile maintenance, with PowerShell and the CI-compatible Pester 5.7.1 and
PSScriptAnalyzer 1.25.0 modules. Module archives must be hash-verified and available from the Nix store;
entering the shell must not install modules into the maintainer’s profile or run profile fragments.

The development image contains tools only. Docker and Podman bind the checkout explicitly, preserve the
caller’s ownership, and do not mount the host home. Apple container is an explicit macOS-only adapter.
Unsupported platforms fail clearly. PowerShell commands use NoProfile. Operational profile installation and
desktop customization remain separate from validation.

Acceptance requires the exact module versions to resolve in a clean environment, deterministic repository
checks to pass, engine argument/failure tests, and actual Linux container execution. Existing Pester sharding,
analyzer gates, and coverage remain enforced. Document the supported Nix platforms, differences between safe
native checks and isolated full checks, and any unavailable macOS/Apple evidence.

CI uses affected-path selection, cancellation of superseded runs, and an aggregate gate that fails when
selected validation fails. Follow the repository playbook for focused tooling commits and protected delivery.
Development tooling alone must not trigger a semantic product release.

## Native packaging cutover

Build all three editor variants and the Nix image on the isolated native runner.
Preserve unprivileged setup and existing image acceptance commands. Require explicit
review receipts and immutable SHA refs for PR builds, then a genuine protected
main rebuild. Retire automatic hosted image checks only after exact-head native
acceptance; preserve metadata and publication authority separately.
