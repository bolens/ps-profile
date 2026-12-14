#Requires -Version 7.0
<#
.SYNOPSIS
    Analyzes the same metric snapshot trends as the former hosted metrics job.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'scripts/lib/metrics/MetricsHistory.psm1') -ErrorAction Stop
Import-Module (Join-Path $root 'scripts/lib/metrics/MetricsTrendAnalysis.psm1') -ErrorAction Stop
$historical = @(Get-HistoricalMetrics -HistoryPath (Join-Path $root 'scripts/data/history'))
if ($historical.Count -lt 2) {
    Write-Output 'Insufficient historical data for trend analysis (need at least 2 snapshots)'
    return
}
foreach ($metric in @('CodeMetrics.TotalFiles', 'CodeMetrics.TotalLines', 'CodeMetrics.TotalFunctions')) {
    $trend = Get-MetricsTrend -HistoricalData $historical -MetricName $metric
    Write-Output "$metric`: $($trend.TrendDirection), growth $($trend.GrowthRate)%, change $($trend.TotalChange)"
}
