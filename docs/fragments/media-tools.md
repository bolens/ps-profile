# profile.d/media-tools.ps1

## Purpose

Media processing and conversion tools

## Usage

See the fragment source: `media-tools.ps1` for examples and usage notes.

## Dependencies

None explicit; see the fragment for runtime checks and optional tooling dependencies.

## Notes

Keep this fragment idempotent and avoid heavy probes at dot-source. Prefer provider-first checks and lazy enablers like Enable-* helpers.
