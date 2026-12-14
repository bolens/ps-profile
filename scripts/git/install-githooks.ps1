<#
scripts/git/install-githooks.ps1

.SYNOPSIS
    Installs git hooks by copying PowerShell hook scripts into .git/hooks.

.DESCRIPTION
    Copy PowerShell hook scripts from scripts/git/hooks into .git/hooks as lightweight
    wrappers that invoke pwsh. Intended for Windows developers using PowerShell.
    Creates wrapper scripts that ensure hooks are executed with pwsh.

.PARAMETER GitDir
    The git hooks directory path relative to the repo root. Defaults to '.git/hooks'.

.PARAMETER DryRun
    If specified, shows what hooks would be installed without actually installing them.

.PARAMETER RepositoryRoot
    Optional repository root containing scripts/git/hooks and the target Git
    directory. Defaults to automatic repository root detection.

.EXAMPLE
    pwsh -NoProfile -File scripts\git\install-githooks.ps1

    Installs git hooks into .git/hooks.

.EXAMPLE
    pwsh -NoProfile -File scripts\git\install-githooks.ps1 -GitDir '.git/hooks'

    Installs git hooks in the standard git hooks directory.

.EXAMPLE
    pwsh -NoProfile -File scripts\git\install-githooks.ps1 -DryRun

    Shows what hooks would be installed without actually installing them.
#>

param(
    [string]$GitDir = '.git/hooks',

    [switch]$DryRun,

    [string]$RepositoryRoot
)

# Import ModuleImport first (bootstrap)
$scriptsDir = Split-Path -Parent $PSScriptRoot
$moduleImportPath = Join-Path $scriptsDir 'lib' 'ModuleImport.psm1'
if ($moduleImportPath -and -not [string]::IsNullOrWhiteSpace($moduleImportPath) -and -not (Test-Path -LiteralPath $moduleImportPath)) {
    throw "ModuleImport module not found at: $moduleImportPath. PSScriptRoot: $PSScriptRoot"
}
Import-Module $moduleImportPath -DisableNameChecking -ErrorAction Stop

# Import shared utilities using ModuleImport
Import-LibModule -ModuleName 'ExitCodes' -ScriptPath $PSScriptRoot -DisableNameChecking -Global
Import-LibModule -ModuleName 'PathResolution' -ScriptPath $PSScriptRoot -DisableNameChecking -Global
Import-LibModule -ModuleName 'Logging' -ScriptPath $PSScriptRoot -DisableNameChecking -Global
Import-LibModule -ModuleName 'PowerShellDetection' -ScriptPath $PSScriptRoot -DisableNameChecking -Global
Import-LibModule -ModuleName 'Platform' -ScriptPath $PSScriptRoot -DisableNameChecking -Global
Import-LibModule -ModuleName 'Command' -ScriptPath $PSScriptRoot -DisableNameChecking -Global

# Get repository root
if ($RepositoryRoot) {
    $repoRoot = [System.IO.Path]::GetFullPath($RepositoryRoot)
}
else {
    try {
        $repoRoot = Get-RepoRoot -ScriptPath $PSScriptRoot
    }
    catch {
        Exit-WithCode -ExitCode $EXIT_SETUP_ERROR -ErrorRecord $_
    }
}

$gitTopLevel = (& git -C $repoRoot rev-parse --show-toplevel 2>$null).Trim()
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($gitTopLevel) -or
    [System.IO.Path]::GetFullPath($gitTopLevel) -ne [System.IO.Path]::GetFullPath($repoRoot)) {
    Exit-WithCode -ExitCode $EXIT_SETUP_ERROR -Message "Repository root '$repoRoot' is not a Git worktree."
}

$gitHooksDir = if ($GitDir -eq '.git/hooks') {
    $resolvedHooks = (& git -C $repoRoot rev-parse --git-path hooks).Trim()
    if ([System.IO.Path]::IsPathRooted($resolvedHooks)) {
        $resolvedHooks
    }
    else {
        Join-Path $repoRoot $resolvedHooks
    }
}
else {
    Join-Path $repoRoot $GitDir
}
if ($gitHooksDir -and -not [string]::IsNullOrWhiteSpace($gitHooksDir) -and -not (Test-Path -LiteralPath $gitHooksDir)) {
    Exit-WithCode -ExitCode $EXIT_SETUP_ERROR -Message "Git hooks directory '$gitHooksDir' not found. Run this from the repo root."
}

$srcHooks = Join-Path $repoRoot 'scripts' 'git' 'hooks'
if ($srcHooks -and -not [string]::IsNullOrWhiteSpace($srcHooks) -and -not (Test-Path -LiteralPath $srcHooks)) {
    Exit-WithCode -ExitCode $EXIT_SETUP_ERROR -Message "Source hooks directory not found: $srcHooks"
}

$hookFiles = @(Get-ChildItem -Path $srcHooks -Filter '*.ps1' -File)

if ($DryRun) {
    Write-ScriptMessage -Message "DRY RUN MODE: Would install $($hookFiles.Count) hook(s)..." -ForegroundColor Yellow
}

foreach ($hf in $hookFiles) {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($hf.Name)
    $target = Join-Path $gitHooksDir $name

    # Common hooks serve every linked checkout; resolve the active root at invocation.
    $psExe = Get-PowerShellExecutable
    $psExeLiteral = $psExe -replace "'", "''"
    $hookRelative = "scripts/git/hooks/$($hf.Name)" -replace "'", "''"
    $wrapperContent = @"
#!/bin/sh
repo_root=`$(git rev-parse --show-toplevel) || exit `$?
exec '$psExeLiteral' -NoProfile -File "`$repo_root/$hookRelative" `"`$@`"
"@
    if (Test-IsWindows) {
        $wrapperContent = @"
#!/usr/bin/env pwsh
`$repoRoot = & git rev-parse --show-toplevel
if (`$LASTEXITCODE -ne 0) { exit `$LASTEXITCODE }
& '$psExeLiteral' -NoProfile -File (Join-Path `$repoRoot '$hookRelative') @args
exit `$LASTEXITCODE
"@
    }

    if ($DryRun) {
        Write-ScriptMessage -Message "[DRY RUN] Would install hook: $name -> $target" -ForegroundColor Yellow
    }
    else {
        Write-ScriptMessage -Message "Installing hook: $name -> $target"
        Set-Content -LiteralPath $target -Value $wrapperContent -Encoding UTF8

        # Try to make the wrapper executable on supported systems
        try {
            if (Test-IsWindows) {
                # On Windows, try to grant read+execute permissions using icacls (best-effort)
                if (Test-CommandAvailable -CommandName 'icacls') {
                    try { 
                        icacls $target /grant "$($env:USERNAME):RX" > $null 2>&1 
                    } 
                    catch { 
                        # Non-fatal - permissions may not be critical
                    }
                }
            }
            else {
                # On Unix-like systems, use chmod to set executable bit
                if (Test-CommandAvailable -CommandName 'chmod') {
                    & chmod +x $target
                    Write-ScriptMessage -Message "Set executable bit on $target"
                }
            }
        }
        catch {
            # Non-fatal - permissions may not be critical on all systems
        }
    }
}

if ($DryRun) {
    if ($RepositoryRoot -and $env:PS_PROFILE_TEST_MODE -eq '1') {
        return
    }
    Exit-WithCode -ExitCode $EXIT_SUCCESS -Message "DRY RUN: Would install $($hookFiles.Count) hook(s). Run without -DryRun to apply changes."
}
else {
    if ($RepositoryRoot -and $env:PS_PROFILE_TEST_MODE -eq '1') {
        return
    }
    Exit-WithCode -ExitCode $EXIT_SUCCESS -Message "Git hooks installed. Ensure .git/hooks/* are executable if using a Unix-like environment."
}
