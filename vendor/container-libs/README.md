# Pinned upstream patch

`container-libs-21b053ac.patch` is the unmodified patch for
[nlewo/container-libs commit 21b053ac62f3137de42585611953e923577d0e10](https://github.com/nlewo/container-libs/commit/21b053ac62f3137de42585611953e923577d0e10).
The adjacent Apache 2.0 license is copied from that revision.

`../../scripts/cache-nix2container-patch.nix` normalizes these bytes into the same fixed-output
store path requested by the locked nix2container Skopeo dependency. This removes
fresh-builder dependence on GitHub API quotas without changing the upstream
source or its verified Nix hash. The patch-only whitespace attribute preserves
upstream Go context lines while retaining all other whitespace checks.
