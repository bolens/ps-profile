#Requires -Version 5.1
<#
.SYNOPSIS
    Runs a canonical Windows job with verified, job-private tools.
.PARAMETER Job
    Canonical bundle or performance job name.
.PARAMETER Supplement
    Optional native acceptance or dependency-report group using the verified tools.
#>
[CmdletBinding()]
param(
    [ValidatePattern('^(bundle|performance)-[1-8]$')][string]$Job = 'bundle-1',
    [ValidateSet('', 'windows', 'dependencies')][string]$Supplement = ''
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$work = Join-Path ([IO.Path]::GetTempPath()) ('ps-native-' + [guid]::NewGuid().ToString('N'))
$status = 1
function Get-VerifiedArchive {
    param([string]$Url, [string]$Hash, [string]$Destination)
    $archive = Join-Path $work ([guid]::NewGuid().ToString('N') + '.zip')
    Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $archive -TimeoutSec 600
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant() -ne $Hash) {
        throw 'Native tool archive checksum mismatch.'
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $Destination
    Remove-Item -LiteralPath $archive -Force
}
try {
    if ($env:OS -ne 'Windows_NT') { throw 'Expected a Windows worker.' }
    New-Item -ItemType Directory -Path $work | Out-Null
    Get-VerifiedArchive 'https://github.com/PowerShell/PowerShell/releases/download/v7.6.10/PowerShell-7.6.10-win-x64.zip' '7d871531806eb1646264e4bbabd9f0c30c23355591bc756bb9909448c29ae166' (Join-Path $work 'pwsh')
    Get-VerifiedArchive 'https://nodejs.org/dist/v26.13.1/node-v26.13.1-win-x64.zip' 'e2edda75bfb089654705cf65a13b58933bfd5f57148e8ebda916f58a2474f1f7' (Join-Path $work 'node')
    Get-VerifiedArchive 'https://cdn.powershellgallery.com/packages/pester.5.7.1.nupkg' '4a27904c6814a5fbe4758f8e49861f6a1994aee77b71165a5c43c0371ba6c580' (Join-Path $work 'modules/Pester/5.7.1')
    Get-VerifiedArchive 'https://cdn.powershellgallery.com/packages/psscriptanalyzer.1.25.0.nupkg' '14e634c828eb98efb9f40b2918ba90f139ed5eccdf663a2a747736d996995d60' (Join-Path $work 'modules/PSScriptAnalyzer/1.25.0')
    Get-VerifiedArchive 'https://www.python.org/ftp/python/3.14.0/python-3.14.0-embed-amd64.zip' '8d4d3590c10449d78aa4375f534e6d5f3027d67fdc362dd1a882279db6f90fdf' (Join-Path $work 'python')
    $env:PATH = (Join-Path $work 'pwsh') + ';' + (Join-Path $work 'node/node-v26.13.1-win-x64') + ';' + $env:PATH
    $coreModulePath = (Join-Path $work 'modules') + ';' + (Join-Path $work 'pwsh/Modules')
    $desktopExecutable = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $desktopModulePath = (Join-Path $work 'modules') + ';' + (Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/Modules')
    $env:PSModulePath = $coreModulePath
    $env:PS_PROFILE_CACHE_DIR = Join-Path $work 'cache'
    $env:POWERSHELL_TELEMETRY_OPTOUT = '1'
    $env:npm_config_cache = Join-Path $work 'npm-cache'
    if ($Job -eq 'bundle-1') {
        & npm.cmd install --prefix (Join-Path $work 'pnpm') pnpm@11.5.3 --ignore-scripts --no-audit --no-fund
        if ($LASTEXITCODE -ne 0) { throw 'Cannot install pinned pnpm.' }
        & node.exe (Join-Path $work 'pnpm/node_modules/pnpm/bin/pnpm.cjs') install --frozen-lockfile --ignore-scripts
        if ($LASTEXITCODE -ne 0) { throw 'Cannot install locked validation dependencies.' }
        $env:PS_PROFILE_REQUIRE_CSPELL = '1'
    }
    $output = Join-Path $work 'reports'
    New-Item -ItemType Directory -Path $output | Out-Null
    if ($Supplement) {
        & (Join-Path $work 'python/python.exe') "$PSScriptRoot/run-native-extras.py" $Supplement
        $status = $LASTEXITCODE
    }
    else {
    try {
        & (Join-Path $work 'pwsh/pwsh.exe') -NoLogo -NoProfile -NonInteractive -File "$PSScriptRoot/run-native-pester.ps1" -Platform windows-latest -Job $Job -OutputPath $output
        $status = $LASTEXITCODE
        if ($status -eq 0 -and $Job -eq 'bundle-1') {
            $env:PSModulePath = $desktopModulePath
            & $desktopExecutable -NoProfile -NonInteractive -Command 'if ($PSVersionTable.PSVersion.Major -ne 5) { throw "Expected Windows PowerShell 5.1" }; Get-Command Test-Path, Get-Content, ConvertTo-Json -ErrorAction Stop | Out-Null'
            if ($LASTEXITCODE -ne 0) { throw 'Windows PowerShell 5.1 smoke failed.' }
            # Windows PowerShell bootstraps the verified runtime; repository
            # validation tools and the profile require PowerShell 7+.
            $env:PSModulePath = $coreModulePath
            & (Join-Path $work 'pwsh/pwsh.exe') -NoProfile -NonInteractive -File "$PSScriptRoot/../checks/validate-profile.ps1"
            $status = $LASTEXITCODE
        }
    }
    finally {
        & (Join-Path $work 'python/python.exe') "$PSScriptRoot/publish-native-reports.py" $output --repo 39 --label "pester-windows-$Job"
        if ($LASTEXITCODE -ne 0) { $status = 1 }
    }
    }
}
catch { Write-Error -ErrorRecord $_ -ErrorAction Continue; $status = 1 }
finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop }
}
exit $status
