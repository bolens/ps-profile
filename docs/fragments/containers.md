# profile.d/containers.ps1

## Purpose

Container engine helpers (Docker/Podman) and Compose utilities

## Usage

See the fragment source: `containers.ps1` for examples and usage notes.

## Dependencies

None explicit; see the fragment for runtime checks and optional tooling dependencies.

## Notes

Keep this fragment idempotent and avoid heavy probes at dot-source. Prefer provider-first checks and lazy enablers like Enable-* helpers.
