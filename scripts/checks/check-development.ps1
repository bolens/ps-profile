#Requires -Version 7.0
<#
.SYNOPSIS
    Checks the pinned development tools without loading the user profile.
.DESCRIPTION
    Replaces ambient module search paths, verifies the pinned module versions,
    runs deterministic CI shard-contract tests, and enforces the repository analyzer.
.EXAMPLE
    pwsh -NoProfile -File scripts/checks/check-development.ps1
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../lib/ModuleImport.psm1') -DisableNameChecking -ErrorAction Stop
Import-LibModule -ModuleName 'ExitCodes' -ScriptPath $PSScriptRoot -DisableNameChecking -Global

try {
    $moduleRoot = $env:PS_PROFILE_DEVELOPMENT_MODULES
    if ([string]::IsNullOrWhiteSpace($moduleRoot) -or -not (Test-Path -LiteralPath $moduleRoot -PathType Container)) {
        throw 'Enter the pinned devenv environment before running this check.'
    }
    # PowerShell prepends user paths at startup; reset them inside this process.
    $env:PSModulePath = $moduleRoot + [IO.Path]::PathSeparator + (Join-Path $PSHOME 'Modules')
    Import-Module Pester -RequiredVersion 5.7.1 -ErrorAction Stop
    Import-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -ErrorAction Stop
    foreach ($module in @(Get-Module Pester, PSScriptAnalyzer)) {
        if (-not $module.Path.StartsWith($moduleRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::Ordinal)) {
            throw "Development module resolved outside the pinned store: $($module.Name)"
        }
    }
    $repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $configuration = New-PesterConfiguration
    $configuration.Run.Path = @(
        (Join-Path $repoRoot 'tests/unit/test-runner/ci/test-runner-run-pester-ci-shard.tests.ps1')
        (Join-Path $repoRoot 'tests/unit/test-runner/ci/test-runner-pester-ci-shard-filter.tests.ps1')
    )
    $configuration.Run.PassThru = $true
    $configuration.Output.Verbosity = 'Detailed'
    $result = Invoke-Pester -Configuration $configuration
    if ($result.FailedCount -gt 0 -or $result.TotalCount -eq 0) {
        throw 'Development shard-contract tests failed or discovered no tests.'
    }
    & (Join-Path $repoRoot 'scripts/utils/code-quality/run-lint.ps1') -RepositoryRoot $repoRoot
}
catch {
    Exit-WithCode -ExitCode $EXIT_SETUP_ERROR -ErrorRecord $_
}
