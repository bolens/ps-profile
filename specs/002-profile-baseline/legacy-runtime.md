# Legacy runtime contracts

This extension records source inspected at
`71fc9fcf9365077ce969abf2d18e848269191e10` during the requested retrospective audit.
The command-family and helper inventory is still being completed. These contracts
specify observed behavior separately from the corrective requirements in [spec.md](spec.md).

## LR-001: Environment-file parsing and precedence

Owners: [EnvFile](../../scripts/lib/utilities/EnvFile.psm1),
[early profile initialization](../../scripts/lib/profile/ProfileEnvFiles.psm1), and
[environment fragment](../../profile.d/env.ps1).

`Load-EnvFile` accepts a required file path and optional `Overwrite`. Blank and
comment-only lines, lines without an equals sign, and empty keys are ignored.
The first equals sign separates the trimmed key and value; subsequent equals
signs remain data. Matching single or double quote pairs are removed and escaped
matching quotes are unescaped. Existing behavior expands references inside both
quote styles; this is not a shell interpreter or a promise of shell dotenv parity.
A one-character quote remains literal and cannot abort subsequent assignments
(FR-008).

`$NAME` and `${NAME}` references resolve from the current process environment.
Each reference in the original value is replaced once. Inserted values are literal,
including dollar signs, and unknown references remain unchanged (FR-007). Commands
are never evaluated by this parser. Without `Overwrite`, an existing environment
entry is preserved, including an explicitly empty entry on runtimes supporting it.
With `Overwrite`, the parsed value replaces it. These writes affect the current
process environment; they do not update a user or machine environment registry.

A missing path is ignored by default; `ErrorAction Stop` throws. Read/parse failures
are caught, can use structured diagnostics, and throw for `Stop`; this is not an
atomic file transaction, so assignments preceding a later failure remain applied.
Debug level three can identify loaded/skipped keys, but cannot print loaded values
(FR-006).

`Initialize-EnvFiles` uses an explicit repository root when supplied, otherwise its
shared discovery/profile/current-directory fallbacks. It loads `.env` first and
`.env.local` second. The base file follows the caller's `Overwrite` switch; the local
file always overrides earlier values. Missing files are optional. Early profile
initialization explicitly requests overwrite; direct callers retain their default
preservation behavior. This distinction is intentional and must survive refactors.

Acceptance: the existing basic and extended EnvFile tests plus
[literal/privacy regressions](../../tests/unit/library/envfile/library-envfile-literal.tests.ps1)
cover parsing, missing paths, overwrite, diagnostics and initialization. The native
coverage analyzer passed all 58 tests without skips on Linux PowerShell, with
86.93% command coverage for EnvFile. Fixtures use disposable files and process
variables; no personal `.env` file was read. This result does not establish native
Windows/macOS behavior or whole-profile startup correctness.

## LR-002: Function registration and deferred dispatch

Owner: [FunctionRegistration](../../profile.d/bootstrap/FunctionRegistration.ps1).

| Interface | Observable contract |
| --- | --- |
| `Set-AgentModeFunction` | Validate name/body, install a closure globally, and return a boolean or the created script block. Reject conflicting commands except an explicit replacement allowance or promotion of an unowned non-module function from the defining scope. Consume a used allowance. Optional fragment-registry failure cannot invalidate the installed function. |
| `Set-AgentModeAlias` | Preserve an existing alias, function, filter or cmdlet. An external application alone does not block a profile alias. Return boolean or the installed name-to-target description; registry notification is optional. |
| `Register-LazyFunction` | Reject an occupied function name, register an initializer-backed stub, and defer initialization until invocation. After initialization resolve a different function body; an unchanged or missing stub target reports failure instead of recurring (FR-009). Successful calls forward their original arguments; later calls use the installed function directly. Optional alias registration preserves an already owned name (FR-012). |
| `Register-ToolWrapper` | Preserve an occupied wrapper name. On invocation consult cached detection and the selected command type with existing fallback lookup; invoke the resolved command object once (FR-011). Missing tools produce the configured warning, explicit installation hint, inferred installation hint, or generic warning. These hints never install a tool. |
| `New-FragmentCommandProxy` | Require loader support and an explicit or registered fragment mapping. Preserve an existing real function and recognize an existing proxy. On invocation load the command's fragment and call a resolved command with the supplied arguments. A remaining proxy reports the existing structured/unstructured command-not-found error without recursion (FR-009). |
| `Register-FragmentFunction` | Register a function first, then attempt each nonblank alias. Failure to register the function returns false; successful registration returns true even when an individual alias is already owned. |

Nine isolated regressions cover and correct failed lazy/proxy initialization
and a same-named wrapper whose executable becomes available later. Success cases
preserve spaced arguments and native exit status 17 from a disposable executable.
The broader native registration gate passes 69 tests with one explicit cache-state
protection skip, at 81.38% command coverage. These results do not establish
whole-profile or native Windows/macOS compatibility.

## LR-003: Coverage analysis is evidence, not a passing-test substitute

Owner: [analyze-coverage](../../scripts/utils/code-quality/analyze-coverage.ps1).
The CLI accepts source/test paths and a report destination, requires an available
Pester 5+, finds matching tests through explicit mappings and naming conventions,
and rejects a source with no matching tests instead of falling back to the entire
suite. Existing missing/empty-path handling reports no source/tests and exits zero;
that diagnostic is not a verification pass for a requested capability.

Run the selected tests noninteractively and save the available coverage report.
A test failure returns nonzero regardless of coverage percentage (FR-010).
Otherwise, available coverage below 80% returns failure. Reported command coverage
is not branch coverage, native platform evidence, or external-tool compatibility.

The [behavioral CLI fixture](../../tests/unit/utility/analyze/utility-analyze-coverage.tests.ps1)
uses a disposable repository, real one-command source and a real Pester child run.
Both its passing and deliberately failing test achieve 100% command coverage;
their exit codes must remain zero and one respectively. All five fixture cases
pass after the exit-status correction. No modules are installed by this fixture.
