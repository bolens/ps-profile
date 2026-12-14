#Requires -Version 7.0
<#
.SYNOPSIS
    Runs the explicit bootstrap smoke cases with an actual PowerShell path array.
.PARAMETER ReproOnly
    Runs the agent-mode reproduction instead of the bootstrap regression cases.
#>
[CmdletBinding()]
param([switch]$ReproOnly)
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$previousDebug = $env:PS_PROFILE_DEBUG
try {
    $env:PS_PROFILE_DEBUG = '1'
    if ($ReproOnly) {
        & (Join-Path $root 'scripts/repro_set_agentmode.ps1')
    }
    else {
        & (Join-Path $root 'scripts/utils/code-quality/run-pester.ps1') -TestFile @(
            (Join-Path $root 'tests/unit/utility/repro/utility-repro-set-agentmode.tests.ps1')
            (Join-Path $root 'tests/unit/profile/alias/profile-alias.tests.ps1')
        )
    }
    $status = $LASTEXITCODE
}
finally {
    $env:PS_PROFILE_DEBUG = $previousDebug
}
exit $status
