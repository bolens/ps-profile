<#
.SYNOPSIS
    Isolated regressions for literal environment values and diagnostic privacy.
#>
BeforeAll {
    $repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
    Import-Module (Join-Path $repoRoot 'scripts/lib/utilities/EnvFile.psm1') -Force -DisableNameChecking
}

AfterAll {
    Remove-Module EnvFile -Force -ErrorAction SilentlyContinue
}

Describe 'Environment file literal values' {
    BeforeEach {
        $script:SavedEnvironment = @{}
        foreach ($name in @('FLEET_ENV_A', 'FLEET_ENV_AB', 'FLEET_ENV_RESULT', 'FLEET_ENV_NEXT', 'FLEET_ENV_UNKNOWN', 'PS_PROFILE_DEBUG')) {
            $script:SavedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
            Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        }
        $script:InputFile = Join-Path $TestDrive 'literal.env'
    }
    AfterEach {
        foreach ($name in $script:SavedEnvironment.Keys) {
            if ($null -eq $script:SavedEnvironment[$name]) {
                Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
            }
            else {
                [Environment]::SetEnvironmentVariable($name, $script:SavedEnvironment[$name])
            }
        }
    }

    It 'Preserves replacement metacharacters without expanding inserted values again' {
        $env:FLEET_ENV_A = 'cost$$-$&-${FLEET_ENV_AB}'
        $env:FLEET_ENV_AB = 'second'
        'FLEET_ENV_RESULT=$FLEET_ENV_A/${FLEET_ENV_AB}' | Set-Content -LiteralPath $script:InputFile
        Load-EnvFile -EnvFilePath $script:InputFile -ErrorAction Stop
        $env:FLEET_ENV_RESULT | Should -Be 'cost$$-$&-${FLEET_ENV_AB}/second'
    }

    It 'Distinguishes overlapping names and preserves an unknown reference' {
        $env:FLEET_ENV_A = 'first'
        $env:FLEET_ENV_AB = 'second'
        'FLEET_ENV_RESULT=$FLEET_ENV_A/$FLEET_ENV_AB/${FLEET_ENV_UNKNOWN}' | Set-Content -LiteralPath $script:InputFile
        Load-EnvFile -EnvFilePath $script:InputFile -ErrorAction Stop
        $env:FLEET_ENV_RESULT | Should -Be 'first/second/${FLEET_ENV_UNKNOWN}'
    }

    It 'Logs the loaded key without the fixture value at debug level three' {
        $env:PS_PROFILE_DEBUG = '3'
        'FLEET_ENV_RESULT=private-fixture-value' | Set-Content -LiteralPath $script:InputFile
        $diagnostics = (Load-EnvFile -EnvFilePath $script:InputFile -ErrorAction Stop 6>&1 | Out-String)
        $env:FLEET_ENV_RESULT | Should -Be 'private-fixture-value'
        $diagnostics | Should -Match 'FLEET_ENV_RESULT'
        $diagnostics | Should -Not -Match 'private-fixture-value'
    }

    It 'Preserves a lone quote and continues loading later assignments' -ForEach @(
        @{ Quote = '"' }
        @{ Quote = "'" }
    ) {
        @("FLEET_ENV_RESULT=$Quote", 'FLEET_ENV_NEXT=next') | Set-Content -LiteralPath $script:InputFile
        { Load-EnvFile -EnvFilePath $script:InputFile -ErrorAction Stop } | Should -Not -Throw
        $env:FLEET_ENV_RESULT | Should -Be $Quote
        $env:FLEET_ENV_NEXT | Should -Be 'next'
    }
}
