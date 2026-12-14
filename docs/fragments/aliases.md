# profile.d/aliases.ps1

## Purpose

Tier: standard

## Usage

See the fragment source: `aliases.ps1` for examples and usage notes.

## Enable helpers

- function Enable-Aliases (lazy enabler; imports or config when called)

## Dependencies

None explicit; see the fragment for runtime checks and optional tooling dependencies.

## Notes

Keep this fragment idempotent and avoid heavy probes at dot-source. Prefer provider-first checks and lazy enablers like Enable-* helpers.
