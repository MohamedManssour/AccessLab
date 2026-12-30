#Requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Demo', 'ActiveDirectory')][string]$Mode = 'Demo', [string]$StatePath = (Join-Path $PSScriptRoot '../data/demo-state.json'), [string]$OutputDirectory = (Join-Path $PSScriptRoot ('../data/reports/' + [guid]::NewGuid().ToString('N'))))
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../src/AccessLab.Core.psm1') -Force
if ($Mode -eq 'Demo') {
    $snapshot = Get-Content -LiteralPath $StatePath -Encoding UTF8 -Raw | ConvertFrom-Json
    if ($snapshot.Source -ne 'Demo') { throw 'Expected a Demo state file.' }
} else {
    Import-Module (Join-Path $PSScriptRoot '../src/AccessLab.AD.psm1') -Force
    $snapshot = Get-LabADSnapshot
}
Write-LabReport -Snapshot $snapshot -Results @() -Directory $OutputDirectory -RunType 'Read-only inventory'
Write-Host "Report: $(Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) 'report.html')"

