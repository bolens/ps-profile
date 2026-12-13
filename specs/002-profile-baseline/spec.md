# Feature specification: Modular PowerShell profile and shared library contracts

**Created**: 2026-09-05
**Status**: Retrospective baseline
**Inspected revision**: `839b06c87c6f47ab9e7361812092e9d5fc7d9e08`
**Input**: The owner requested a fleet-wide Spec Kit retrofit and implementation audit.

A small profile entry point loads dependency-aware fragments and shared library modules across supported PowerShell environments.

This specification records existing contracts after implementation. It does not
claim that the original work followed Spec Kit. New behavior requires a separate
change contract. Existing feature specifications remain authoritative within their
own scope.

## User scenarios and testing

### User story 1: Use documented source (P1)

A maintainer selects the supported source or entry point.

**Acceptance**: Behavior and outputs match the requirement mapping below.

### User story 2: Handle boundary cases (P2)

Inputs are invalid or optional content is missing.

**Acceptance**: Named source checks preserve explicit failure or fallback behavior.

### User story 3: Maintain the contract (P3)

A future change affects this baseline.

**Acceptance**: Revise the owning source, documentation, and acceptance evidence together.

## Requirements

- **FR-001**: Startup MUST preserve modular dependency order, lazy optional tooling, and idempotent fragment loading.
- **FR-002**: Shared scripts MUST use canonical library ownership for paths, logging, exits, configuration, and processes.
- **FR-003**: Missing or failing fragments MUST retain the documented recovery behavior without preventing valid fragments from loading.
- **FR-004**: Testing MUST use isolated fixtures and no-profile execution without installing modules or modifying the live profile.
- **FR-005**: CI partitioning MUST retain complete result aggregation and the measured completion target of the existing feature spec.

## Corrective requirements from the 2026-09-06 legacy audit

These requirements follow inspection of `71fc9fcf9365077ce969abf2d18e848269191e10`;
they do not claim the defects were already fixed in the original baseline.

- **FR-006**: Environment-file debug tracing MUST identify loaded keys without printing their values.
- **FR-007**: Variable expansion MUST substitute each original reference once, preserve the referenced value literally (including dollar signs), distinguish overlapping variable names, and retain unresolved references.
- **FR-008**: A one-character quote value MUST NOT abort subsequent environment assignments. Matching quote pairs retain the existing unquoting behavior.
- **FR-009**: Lazy functions and fragment proxies MUST report an unsuccessful initialization when their original stub remains installed, without recursively invoking the stub. Successful initialization MUST preserve argument forwarding and subsequent direct calls.
- **FR-010**: The coverage analyzer MUST return failure for failed tests even when measured coverage meets its threshold. It MAY still save coverage diagnostics. Successful, fully covered fixture tests MUST return success.
- **FR-011**: An external-tool wrapper MUST invoke the resolved command object rather than resolving its own wrapper name again. A tool becoming available after wrapper registration MUST execute once and preserve its output and native exit status.
- **FR-012**: Lazy registration MUST preserve an already owned alias rather than overriding a rejected alias registration. An external application alone retains the shared helper’s existing alias-precedence behavior.

## Success criteria

- **SC-001**: Every requirement has a named source owner and acceptance check in `coverage.md`.
- **SC-002**: The listed native checks pass for the reviewed candidate, with unavailable environments and operational checks recorded separately.
- **SC-003**: Retrofitting preserves existing interfaces and completed specifications. Any confirmed
  implementation gap is corrected under an explicit requirement before it is marked complete.

## Edge cases and operational limits

Local Linux PowerShell checks do not establish native Windows/macOS behavior. Existing CI performance evidence
describes its recorded revision and run, not a future timing guarantee. No module installation, live profile
replacement, or generated API-doc rewrite was performed.
