# profile.d/dev.ps1

## Purpose

Development shortcuts (docker, podman, k8s, node, python, cargo)

## Usage

See the fragment source: `dev.ps1` for examples and usage notes.

## Dependencies

None explicit; see the fragment for runtime checks and optional tooling dependencies.

## Notes

Keep this fragment idempotent and avoid heavy probes at dot-source. Prefer provider-first checks and lazy enablers like Enable-* helpers.
