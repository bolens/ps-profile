<#
scripts/checks/check-commit-messages.ps1

.SYNOPSIS
    Validates commit messages against Conventional Commits format.

.DESCRIPTION
    Validates commit subjects in the current branch against Conventional Commits format.
    By default compares commits on HEAD against origin/main. Exits 0 when all commit
    subjects pass, non-zero when any fail. Allows merge commits, revert commits, and
    auto-merge commits.

.PARAMETER Base
    The base branch or commit to compare against. Defaults to 'origin/main'.

.PARAMETER GitExecutable
    Git executable or command used to inspect commits. Defaults to git.

.PARAMETER SkipFetch
    Skips refreshing origin/main before validating the commit range.

.EXAMPLE
    pwsh -NoProfile -File scripts\checks\check-commit-messages.ps1

    Validates commits against origin/main.

.EXAMPLE
    pwsh -NoProfile -File scripts\checks\check-commit-messages.ps1 -Base 'origin/develop'

    Validates commits against origin/develop.
#>

param(
    [string]$Base = 'origin/main',
    [string]$GitExecutable = 'git',
    [switch]$SkipFetch
)

# Import ModuleImport first (bootstrap)
$moduleImportPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib' 'ModuleImport.psm1'
Import-Module $moduleImportPath -DisableNameChecking -ErrorAction Stop

# Import shared utilities using ModuleImport
Import-LibModule -ModuleName 'ExitCodes' -ScriptPath $PSScriptRoot -DisableNameChecking -Global
Import-LibModule -ModuleName 'Logging' -ScriptPath $PSScriptRoot -DisableNameChecking -Global

Write-ScriptMessage -Message "Checking commits against base: $Base"

if (-not $SkipFetch) {
    try {
        # Ensure we have the base ref locally
        & $GitExecutable fetch origin +refs/heads/main:refs/remotes/origin/main 2>$null
    }
    catch {
        # A local base may still be available, so validation continues.
    }
}

# Get commit list between base and HEAD (exclude merges)
$commitRange = '{0}..HEAD' -f $Base
$commits = & $GitExecutable rev-list --no-merges --reverse $commitRange 2>$null
if ($LASTEXITCODE -ne 0) {
    Exit-WithCode -ExitCode $EXIT_RUNTIME_ERROR -Message "Unable to read commit range $commitRange (git exit code $LASTEXITCODE)"
}
if (-not $commits) {
    $successMessage = "No commits to check against $Base"
    if ($GitExecutable -ne 'git' -and $env:PS_PROFILE_TEST_MODE -eq '1') {
        Write-ScriptMessage -Message $successMessage
        return
    }
    Exit-WithCode -ExitCode $EXIT_SUCCESS -Message $successMessage
}

# Use List for better performance than array concatenation
$errors = [System.Collections.Generic.List[PSCustomObject]]::new()
# Include the dependency prefix configured in .github/dependabot.yml.
$typeRegex = 'feat|fix|chore|docs|style|refactor|perf|test|build|ci|deps|revert|wip'
$convRegex = "^(?:($typeRegex))(?:\([a-z0-9_\-]+\))?:\s.+$"

# Compile regex patterns once for better performance
$mergeRegex = [regex]::new('^Merge\s', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$revertRegex = [regex]::new('^Revert\s', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$autoMergeRegex = [regex]::new('^Auto-merge', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$convRegexCompiled = [regex]::new($convRegex, [System.Text.RegularExpressions.RegexOptions]::Compiled)

foreach ($c in $commits) {
    $subjectOutput = & $GitExecutable log -1 --pretty=format:%s $c
    if ($LASTEXITCODE -ne 0) {
        Exit-WithCode -ExitCode $EXIT_RUNTIME_ERROR -Message "Unable to read commit $c (git exit code $LASTEXITCODE)"
    }
    $subject = ([string]$subjectOutput).Trim()
    if (-not $subject) { continue }

    if ($mergeRegex.IsMatch($subject) -or $revertRegex.IsMatch($subject) -or $autoMergeRegex.IsMatch($subject)) {
        continue
    }

    if (-not $convRegexCompiled.IsMatch($subject)) {
        $errors.Add([PSCustomObject]@{ Commit = $c; Subject = $subject })
    }
}

if ($errors.Count -gt 0) {
    $errorDetails = $errors | ForEach-Object { "Commit: {0} - {1}" -f $_.Commit, $_.Subject }
    $errorMessage = "Found $($errors.Count) commit(s) with invalid commit subjects:`n$($errorDetails -join "`n")"
    Exit-WithCode -ExitCode $EXIT_VALIDATION_FAILURE -Message $errorMessage
}

$successMessage = 'All commit subjects conform to Conventional Commits'
if ($GitExecutable -ne 'git' -and $env:PS_PROFILE_TEST_MODE -eq '1') {
    Write-ScriptMessage -Message $successMessage
    return
}
Exit-WithCode -ExitCode $EXIT_SUCCESS -Message $successMessage
