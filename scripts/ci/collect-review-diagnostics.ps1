#Requires -Version 7.0
# cspell:ignore reviewdog
<#
.SYNOPSIS
    Retains advisory analyzer diagnostics separately from the configured lint gate.
.PARAMETER OutputPath
    Job-owned directory for analyzer and review-format reports.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputPath)
$ErrorActionPreference = 'Stop'
Import-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -ErrorAction Stop
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$results = foreach ($path in @('profile.d', 'scripts')) {
    Invoke-ScriptAnalyzer -Path (Join-Path $root $path) -Recurse -Severity Error, Warning, Information
}
$report = Join-Path $OutputPath 'psscriptanalyzer-advisory.json'
$diagnostics = @($results | ForEach-Object {
        $file = $_.ScriptName
        if ($file) {
            $relative = [IO.Path]::GetRelativePath($root, $file)
            if (-not [IO.Path]::IsPathRooted($relative) -and -not $relative.StartsWith('..')) {
                $file = $relative.Replace('\', '/')
            }
        }
        [PSCustomObject]@{
            FilePath = $file
            RuleName = $_.RuleName
            Severity = $_.Severity.ToString()
            Message = $_.Message
            Line = $_.Line
            Column = $_.Column
        }
    })
ConvertTo-Json -InputObject $diagnostics -Depth 5 | Set-Content -LiteralPath $report -Encoding utf8
# The existing converter owns review-format semantics. No publication token is used.
& (Join-Path $root '.github/scripts/psa_to_reviewdog.ps1') -ReportPath $report
if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
