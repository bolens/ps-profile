# profile.d/minio.ps1

## Purpose

MinIO client helpers (mc) — guarded

## Usage

See the fragment source: `minio.ps1` for examples and usage notes.

## Dependencies

None explicit; see the fragment for runtime checks and optional tooling dependencies.

## Notes

Keep this fragment idempotent and avoid heavy probes at dot-source. Prefer provider-first checks and lazy enablers like Enable-* helpers.
