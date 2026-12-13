<#
.SYNOPSIS
    Deferred command dispatch must stop when initialization leaves its stub installed.
#>
BeforeAll {
    $repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
    . (Join-Path $repoRoot 'profile.d/bootstrap/FunctionRegistration.ps1')
}

Describe 'Deferred command failure boundaries' {
    BeforeEach {
        $script:OriginalAllowList = Get-Variable AgentModeReplaceAllowed -Scope Global -ValueOnly -ErrorAction SilentlyContinue
        $script:OriginalBodies = @{}
        foreach ($name in @('Load-FragmentForCommand', 'Write-StructuredError', 'Test-CachedCommand', 'Register-FragmentCommand')) {
            $command = Get-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue
            $script:OriginalBodies[$name] = if ($command) { $command.ScriptBlock } else { $null }
        }
        $context = Get-Variable CurrentFragmentContext -Scope Global -ErrorAction SilentlyContinue
        $script:HadContext = $null -ne $context
        $script:OriginalContext = if ($context) { $context.Value } else { $null }
        $script:OriginalPath = $env:PATH
        $global:FleetDeferredCalls = 0
        $global:AgentModeReplaceAllowed = [System.Collections.Generic.HashSet[string]]::new()
    }
    AfterEach {
        $env:PATH = $script:OriginalPath
        if ($script:HadContext) {
            $global:CurrentFragmentContext = $script:OriginalContext
        }
        else {
            Remove-Variable CurrentFragmentContext -Scope Global -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath Alias:\FleetDeferredAlias -Force -ErrorAction SilentlyContinue
        foreach ($name in @('Invoke-FleetDeferredFixture', 'fleet-wrapper-fixture', 'Load-FragmentForCommand', 'Write-StructuredError', 'Test-CachedCommand', 'Register-FragmentCommand')) {
            Remove-Item -LiteralPath "Function:\$name" -Force -ErrorAction SilentlyContinue
        }
        foreach ($name in $script:OriginalBodies.Keys) {
            if ($script:OriginalBodies[$name]) {
                Set-Item -LiteralPath "Function:global:$name" -Value $script:OriginalBodies[$name]
            }
        }
        if ($null -ne $script:OriginalAllowList) {
            $global:AgentModeReplaceAllowed = $script:OriginalAllowList
        }
        else {
            Remove-Variable AgentModeReplaceAllowed -Scope Global -ErrorAction SilentlyContinue
        }
        Remove-Variable FleetDeferredCalls, FleetDeferredError -Scope Global -ErrorAction SilentlyContinue
    }

    It 'Rejects an initializer that leaves the lazy stub in place after one call' {
        Register-LazyFunction -Name 'Invoke-FleetDeferredFixture' -Initializer {
            $global:FleetDeferredCalls++
            if ($global:FleetDeferredCalls -ge 3) { throw 'fixture recursion guard' }
        } | Should -BeTrue
        { Invoke-FleetDeferredFixture } | Should -Throw '*Initializer failed to define function*'
        $global:FleetDeferredCalls | Should -Be 1
    }

    It 'Delegates lazy arguments after a successful initializer and does not initialize twice' {
        Register-LazyFunction -Name 'Invoke-FleetDeferredFixture' -Initializer {
            $global:FleetDeferredCalls++
            Set-Item -LiteralPath Function:global:Invoke-FleetDeferredFixture -Value { $args -join '|' }
        } | Should -BeTrue
        Invoke-FleetDeferredFixture 'with space' second | Should -Be 'with space|second'
        Invoke-FleetDeferredFixture third | Should -Be 'third'
        $global:FleetDeferredCalls | Should -Be 1
    }

    It 'Reports an unresolved fragment proxy after one loader attempt' {
        function global:Load-FragmentForCommand {
            param($CommandName)
            $global:FleetDeferredCalls++
            if ($global:FleetDeferredCalls -ge 3) { throw 'fixture recursion guard' }
        }
        New-FragmentCommandProxy -CommandName 'Invoke-FleetDeferredFixture' -FragmentName fixture | Should -BeTrue
        function global:Write-StructuredError {
            param($ErrorRecord, $OperationName, $Context)
            $global:FleetDeferredError = $ErrorRecord
        }
        Invoke-FleetDeferredFixture
        $global:FleetDeferredError.Exception.Message | Should -Match 'not found after loading fragment'
        $global:FleetDeferredCalls | Should -Be 1
    }

    It 'Delegates proxy arguments to the function installed by its fragment' {
        function global:Load-FragmentForCommand {
            param($CommandName)
            $global:FleetDeferredCalls++
            Set-Item -LiteralPath "Function:global:$CommandName" -Value { $args -join '|' }
        }
        New-FragmentCommandProxy -CommandName 'Invoke-FleetDeferredFixture' -FragmentName fixture | Should -BeTrue
        Invoke-FleetDeferredFixture 'with space' second | Should -Be 'with space|second'
        $global:FleetDeferredCalls | Should -Be 1
    }
    It 'Invokes the resolved executable when an initially missing tool becomes available' {
        Register-ToolWrapper -FunctionName 'fleet-wrapper-fixture' -CommandName 'fleet-wrapper-fixture' | Should -BeTrue
        $bin = Join-Path $TestDrive 'bin'
        $null = New-Item -ItemType Directory -Path $bin -Force
        if ($IsWindows) {
            $executable = Join-Path $bin 'fleet-wrapper-fixture.cmd'
            Set-Content -LiteralPath $executable -Value "@echo fixture-executed`r`n@exit /b 17" -Encoding ascii
        }
        else {
            $executable = Join-Path $bin 'fleet-wrapper-fixture'
            Set-Content -LiteralPath $executable -Value "#!/bin/sh`nprintf 'fixture-executed\n'`nexit 17" -Encoding utf8NoBOM
            [IO.File]::SetUnixFileMode($executable, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute)
        }
        $env:PATH = "$bin$([IO.Path]::PathSeparator)$env:PATH"
        function global:Test-CachedCommand {
            param($Name)
            $global:FleetDeferredCalls++
            if ($global:FleetDeferredCalls -ge 3) { throw 'fixture recursion guard' }
            return $true
        }
        fleet-wrapper-fixture | Should -Be 'fixture-executed'
        $LASTEXITCODE | Should -Be 17
        $global:FleetDeferredCalls | Should -Be 1
    }

    It 'Preserves an existing alias when registering an unrelated lazy function' {
        Set-Alias -Name FleetDeferredAlias -Value Write-Output -Scope Global
        Register-LazyFunction -Name 'Invoke-FleetDeferredFixture' -Alias FleetDeferredAlias -Initializer {
            Set-Item -LiteralPath Function:global:Invoke-FleetDeferredFixture -Value { 'lazy-result' }
        } | Should -BeTrue
        (Get-Alias FleetDeferredAlias).Definition | Should -Be 'Write-Output'
        FleetDeferredAlias 'original target' | Should -Be 'original target'
        Invoke-FleetDeferredFixture | Should -Be 'lazy-result'
    }

    It 'Returns the installed alias description and rejects a later collision' {
        Set-AgentModeAlias -Name FleetDeferredAlias -Target Write-Output -ReturnDefinition | Should -Be 'FleetDeferredAlias -> Write-Output'
        Set-AgentModeAlias -Name FleetDeferredAlias -Target Write-Error -ReturnDefinition | Should -BeFalse
        FleetDeferredAlias 'original target' | Should -Be 'original target'
    }

    It 'Reports an initializer that removes its stub without installing a function' {
        Register-LazyFunction -Name 'Invoke-FleetDeferredFixture' -Initializer {
            Remove-Item -LiteralPath Function:\Invoke-FleetDeferredFixture -Force
        } | Should -BeTrue
        { Invoke-FleetDeferredFixture } | Should -Throw '*Initializer failed to define function*'
    }

    It 'Keeps installed functions and aliases usable when registry notification fails' {
        $global:CurrentFragmentContext = 'fixture-fragment'
        function global:Register-FragmentCommand {
            param($CommandName, $FragmentName, $CommandType, $Target)
            throw 'fixture registry unavailable'
        }
        $body = Set-AgentModeFunction -Name Invoke-FleetDeferredFixture -Body { 'registered-result' } -ReturnScriptBlock
        $body | Should -BeOfType ([scriptblock])
        & $body | Should -Be 'registered-result'
        Invoke-FleetDeferredFixture | Should -Be 'registered-result'
        Set-AgentModeAlias -Name FleetDeferredAlias -Target Invoke-FleetDeferredFixture -ReturnDefinition | Should -Be 'FleetDeferredAlias -> Invoke-FleetDeferredFixture'
        FleetDeferredAlias | Should -Be 'registered-result'
    }

}
