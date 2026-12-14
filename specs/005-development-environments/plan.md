# Implementation plan

1. Prove hash-pinned modules resolve without loading or changing the live user profile.
2. Add devenv inputs, a source-free image, engine adapter, and repository-specific validation commands.
3. Run isolated native/container checks and adapter regressions; preserve existing full Pester and analyzer CI.
4. Add filtered CI and contributor documentation, review the fixed revision, and deliver using the playbook.

Owned scope: development environment files, adapter and validation scripts/tests, CI, ignores, contributor links, and this specification. Profile runtime and installed user configuration are excluded.
