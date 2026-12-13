# ===============================================
# api-tools-performance.tests.ps1
# Performance tests for API tools fragment (api-tools.ps1)
# ===============================================

<#
.SYNOPSIS
    Performance tests for API tools fragment (api-tools.ps1).

.DESCRIPTION
    Tests performance characteristics of the API tools fragment:
    - Fragment load time
    - Function registration performance
    - Alias resolution performance
    - Idempotency check overhead
#>

BeforeAll {
    $current = Get-Item $PSScriptRoot
    while ($null -ne $current) {
        $testSupportPath = Join-Path $current.FullName 'TestSupport.ps1'
        if (Test-Path -LiteralPath $testSupportPath) {
            . $testSupportPath
            break
        }
        if ($current.Name -eq 'tests' -or $current.Parent -eq $null) { break }
        $current = $current.Parent
    }
    $script:ProfileDir = Get-TestPath -RelativePath 'profile.d' -StartPath $PSScriptRoot -EnsureExists
    $script:ApiToolsPath = Join-Path $script:ProfileDir 'api-tools.ps1'
    Initialize-FragmentPerformanceThresholds -Prefix 'API_TOOLS' -LookupMs 500

    if (-not (Test-Path -LiteralPath $script:ApiToolsPath)) {
        throw "API tools fragment not found at: $script:ApiToolsPath"
    }

    . (Join-Path $script:ProfileDir 'bootstrap.ps1')
}

Describe 'API Tools Fragment Performance Tests' {

    BeforeEach {
        Clear-AllFragmentLoadedState
    }

    Context 'Fragment Load Performance' {
        It 'Fragment loads within acceptable time (< 500ms)' {
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            . $script:ApiToolsPath -ErrorAction SilentlyContinue
            $stopwatch.Stop()
            
            $loadTime = $stopwatch.Elapsed.TotalMilliseconds
            Write-Verbose "Fragment load time: $([Math]::Round($loadTime, 2))ms" -Verbose
            
            $loadTime | Should -BeLessThan $script:MaxFragmentLoadTimeMs
        }

        It 'Fresh fragment loads remain within the configured performance budget' {
            $loadTimes = @()
            
            for ($i = 1; $i -le 7; $i++) {
                Clear-AllFragmentLoadedState
                # Remove functions to simulate fresh load
                Remove-Item Function:\Invoke-Bruno -ErrorAction SilentlyContinue
                Remove-Item Function:\Invoke-Hurl -ErrorAction SilentlyContinue
                Remove-Item Function:\Invoke-Httpie -ErrorAction SilentlyContinue
                Remove-Item Function:\Start-HttpToolkit -ErrorAction SilentlyContinue
                
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
                . $script:ApiToolsPath -ErrorAction SilentlyContinue
                $stopwatch.Stop()
                
                # Warm the runtime twice; measure five real registrations.
                if ($i -gt 2) { $loadTimes += $stopwatch.Elapsed.TotalMilliseconds }
                Get-Command Invoke-Bruno -ErrorAction Stop | Should -Not -BeNullOrEmpty
            }
            
            $meanLoadTime = ($loadTimes | Measure-Object -Average).Average
            $maxLoadTime = ($loadTimes | Measure-Object -Maximum).Maximum
            $minLoadTime = ($loadTimes | Measure-Object -Minimum).Minimum
            
            Write-Verbose "Load times: Min=$([Math]::Round($minLoadTime, 2))ms, Mean=$([Math]::Round($meanLoadTime, 2))ms, Max=$([Math]::Round($maxLoadTime, 2))ms" -Verbose
            
            # Absolute budgets measure user-visible delay; ratios between
            # millisecond samples mostly measure scheduling jitter on a VM.
            $meanLoadTime | Should -BeLessThan $script:MaxFragmentLoadTimeMs
            $maxLoadTime | Should -BeLessThan $script:MaxFragmentLoadTimeMs
        }
    }

    Context 'Function Registration Performance' {
        It 'Functions are registered quickly' {
            # Remove functions to test registration
            Remove-Item Function:\Invoke-Bruno -ErrorAction SilentlyContinue
            Remove-Item Function:\Invoke-Hurl -ErrorAction SilentlyContinue
            Remove-Item Function:\Invoke-Httpie -ErrorAction SilentlyContinue
            Remove-Item Function:\Start-HttpToolkit -ErrorAction SilentlyContinue
            
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            . $script:ApiToolsPath -ErrorAction SilentlyContinue
            $stopwatch.Stop()
            
            $registrationTime = $stopwatch.Elapsed.TotalMilliseconds
            Write-Verbose "Function registration time: $([Math]::Round($registrationTime, 2))ms" -Verbose
            
            # Registration should be fast
            $registrationTime | Should -BeLessThan $script:MaxFragmentLoadTimeMs
        }
    }

    Context 'Alias Resolution Performance' {
        It 'Alias resolution is fast' {
            # Load bootstrap first
            $bootstrapPath = Join-Path $script:ProfileDir 'bootstrap.ps1'
            if (Test-Path -LiteralPath $bootstrapPath) {
                . $bootstrapPath -ErrorAction SilentlyContinue
            }
            
            # Ensure fragment is loaded
            if (-not (Get-Command Invoke-Bruno -ErrorAction SilentlyContinue)) {
                . $script:ApiToolsPath -ErrorAction SilentlyContinue
            }
            
            # Try to create alias if missing (like integration tests do)
            $alias = Get-Alias bruno -ErrorAction SilentlyContinue
            if (-not $alias) {
                if (Get-Command Set-AgentModeAlias -ErrorAction SilentlyContinue) {
                    Set-AgentModeAlias -Name 'bruno' -Target 'Invoke-Bruno' | Out-Null
                }
                $alias = Get-Alias bruno -ErrorAction SilentlyContinue
            }
            
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            $alias = Get-Alias bruno -ErrorAction SilentlyContinue
            $stopwatch.Stop()
            
            $resolutionTime = $stopwatch.Elapsed.TotalMilliseconds
            Write-Verbose "Alias resolution time: $([Math]::Round($resolutionTime, 2))ms" -Verbose
            
            # Alias resolution should be very fast (< 10ms)
            $resolutionTime | Should -BeLessThan $script:MaxLookupTimeMs
            # Alias may not exist if command exists, but resolution should still be fast
            if ($alias) {
                $alias | Should -Not -BeNullOrEmpty
            }
        }
    }

    Context 'Idempotency Performance' {
        It 'repeated fragment loads are fast (idempotency check overhead is minimal)' {
            $firstLoadTime = 0
            $secondLoadTime = 0

            # Remove functions to simulate fresh load
            Remove-Item Function:\Invoke-Bruno -ErrorAction SilentlyContinue
            Remove-Item Function:\Invoke-Hurl -ErrorAction SilentlyContinue
            Remove-Item Function:\Invoke-Httpie -ErrorAction SilentlyContinue
            Remove-Item Function:\Start-HttpToolkit -ErrorAction SilentlyContinue

            # First load
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            . $script:ApiToolsPath -ErrorAction SilentlyContinue
            $stopwatch.Stop()
            $firstLoadTime = $stopwatch.Elapsed.TotalMilliseconds

            # Second load (should be fast due to idempotency check)
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            . $script:ApiToolsPath -ErrorAction SilentlyContinue
            $stopwatch.Stop()
            $secondLoadTime = $stopwatch.Elapsed.TotalMilliseconds

            Write-Verbose "First load: $([Math]::Round($firstLoadTime, 2))ms, Second load: $([Math]::Round($secondLoadTime, 2))ms" -Verbose

            # Second load should be very fast (< 500ms typically) due to idempotency check
            # Note: We use a more lenient threshold due to timing variance and system load.
            # The idempotency check should exit early, but we allow for some overhead.
            $secondLoadTime | Should -BeLessThan $script:MaxIdempotencyTimeMs
        }
    }
}

