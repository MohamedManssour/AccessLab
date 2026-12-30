#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Demo', 'ActiveDirectory')][string]$Mode = 'Demo',
    [Parameter(Mandatory)][string]$RequestFile,
    [string]$StatePath = (Join-Path $PSScriptRoot '../data/demo-state.json'),
    [string]$OutputRoot = (Join-Path $PSScriptRoot '../data/runs'),
    [switch]$Apply
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../src/AccessLab.Core.psm1') -Force
$requests = @(Read-LifecycleCsv $RequestFile)
$lock = $null; $lockPath = $null; $failure = $null
try {
    if ($Mode -eq 'Demo') {
        $StatePath = [IO.Path]::GetFullPath($StatePath)
        # Protect the read/plan/write sequence against another local demo process.
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($StatePath))
        $lockPath = $StatePath + '.lock'
        try { $lock = [IO.File]::Open($lockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None) }
        catch { throw 'The demo state is locked. Close the other run. Remove a leftover .lock only after confirming no AccessLab process is using it.' }
        if (Test-Path -LiteralPath $StatePath) { $snapshot = Get-Content -LiteralPath $StatePath -Encoding UTF8 -Raw | ConvertFrom-Json }
        else { $snapshot = New-DemoSnapshot }
        if ($snapshot.Source -ne 'Demo') { throw 'The state file is not a Demo file.' }
    } else {
        Import-Module (Join-Path $PSScriptRoot '../src/AccessLab.AD.psm1') -Force
        $snapshot = Get-LabADSnapshot -Requests $requests
    }
    # Validate the entire batch before the first account mutation.
    $plans = @(New-LifecyclePlan -Requests $requests -Snapshot $snapshot)
    $runType = 'Preview'
    if ($Apply -and -not $WhatIfPreference) { $runType = 'Apply' }
    $runId = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
    $runDirectory = Join-Path ([IO.Path]::GetFullPath($OutputRoot)) $runId
    $null = [IO.Directory]::CreateDirectory($runDirectory)
    $journal = Join-Path $runDirectory 'journal.jsonl'
    Save-LabJson $plans (Join-Path $runDirectory 'plan.json')
    Save-LabJson $snapshot (Join-Path $runDirectory 'before.json')
    $results = New-Object 'System.Collections.Generic.List[object]'
    foreach ($plan in $plans) {
        $status = 'Preview'; $detail = $plan.Changes -join '; '
        if ($failure) { $status = 'NotRun'; $detail = 'An earlier operation failed. Inspect the journal before retrying.' }
        elseif (-not $plan.HasChanges) { $status = 'NoChange'; $detail = 'Account already matches the request. No changes or password resets made.' }
        elseif ($Apply -and $PSCmdlet.ShouldProcess(($Mode + ':' + $plan.SamAccountName), $detail)) {
            $password = $null
            try {
                Add-LabJournal $journal $plan.SamAccountName $plan.Ticket 'Lifecycle operation' 'Started'
                if ($Mode -eq 'Demo') {
                    Invoke-DemoChange -Plan $plan -Snapshot $snapshot
                    Save-LabJson $snapshot $StatePath
                    $status = 'Simulated'
                } else {
                    if ($plan.Action -eq 'joiner') { $password = Read-Host "Temporary password for $($plan.SamAccountName) (not logged)" -AsSecureString }
                    Invoke-LabADChange -Plan $plan -TemporaryPassword $password -JournalPath $journal -Confirm:$false
                    $snapshot = Get-LabADSnapshot -Requests $requests
                    $status = 'DirectoryStateVerified'
                }
                Add-LabJournal $journal $plan.SamAccountName $plan.Ticket 'Lifecycle operation' 'Completed'
            } catch {
                $failure = $_; $status = 'Failed'; $detail = $_.Exception.Message
                Add-LabJournal $journal $plan.SamAccountName $plan.Ticket 'Lifecycle operation; manual review required' 'Failed'
                if ($Mode -eq 'ActiveDirectory') {
                    try { $snapshot = Get-LabADSnapshot -Requests $requests }
                    catch { $runType = 'Failed - latest directory read unavailable; displaying last readable snapshot' }
                } else {
                    if (Test-Path -LiteralPath $StatePath) { $snapshot = Get-Content -LiteralPath $StatePath -Encoding UTF8 -Raw | ConvertFrom-Json }
                    else { $snapshot = New-DemoSnapshot }
                }
            } finally { if ($null -ne $password) { $password.Dispose() } }
        } elseif ($Apply -and -not $WhatIfPreference) { $status = 'Skipped'; $detail = 'Operator declined this operation.' }
        $results.Add([pscustomobject]@{ Ticket = $plan.Ticket; SamAccountName = $plan.SamAccountName; Action = $plan.Action; Status = $status; Detail = $detail })
    }
    Write-LabReport -Snapshot $snapshot -Results $results.ToArray() -Directory $runDirectory -RunType $runType
    $results | Format-Table Ticket, SamAccountName, Action, Status -AutoSize | Out-Host
    Write-Host "Report: $(Join-Path $runDirectory 'report.html')"
    if ($Mode -eq 'Demo') { Write-Host 'SIMULATED PRACTICE: no Windows accounts were changed.' }
    if ($failure) { throw $failure }
    [pscustomobject]@{ Mode = $Mode; RunType = $runType; ReportDirectory = $runDirectory; Results = $results.ToArray() }
} finally {
    # Never remove a lock owned by a different process.
    if ($null -ne $lock) { $lock.Dispose(); [IO.File]::Delete($lockPath) }
}

