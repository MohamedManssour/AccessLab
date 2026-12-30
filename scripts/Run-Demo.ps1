#Requires -Version 5.1
[CmdletBinding()]
param([string]$OutputRoot = (Join-Path $PSScriptRoot '../data/demos'))
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$demoId = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
$folder = Join-Path ([IO.Path]::GetFullPath($OutputRoot)) $demoId
$state = Join-Path $folder 'state.json'
$runs = Join-Path $folder 'runs'
Write-Host 'AccessLab: simulated employee lifecycle. No Windows accounts or passwords are touched.'
$preview = & (Join-Path $PSScriptRoot 'Invoke-Lifecycle.ps1') -RequestFile (Join-Path $root 'samples/01-joiners.csv') -StatePath $state -OutputRoot $runs
$allResults = New-Object 'System.Collections.Generic.List[object]'
foreach ($file in @('01-joiners.csv', '02-movers.csv', '03-leavers.csv')) {
    $result = & (Join-Path $PSScriptRoot 'Invoke-Lifecycle.ps1') -RequestFile (Join-Path $root ('samples/' + $file)) -StatePath $state -OutputRoot $runs -Apply -Confirm:$false
    foreach ($item in $result.Results) { $allResults.Add($item) }
}
Import-Module (Join-Path $root 'src/AccessLab.Core.psm1')
$snapshot = Get-Content -LiteralPath $state -Encoding UTF8 -Raw | ConvertFrom-Json
$summary = Join-Path $folder 'summary'
Write-LabReport -Snapshot $snapshot -Results $allResults.ToArray() -Directory $summary -RunType 'Complete simulated lifecycle'
Write-Host "Open the final report: $(Join-Path $summary 'report.html')"
Write-Host 'Expected: lab.casey is enabled in Finance; lab.riley is disabled with no department groups.'
[pscustomobject]@{ Source = 'Demo'; Folder = $folder; FinalReport = (Join-Path $summary 'report.html') }

