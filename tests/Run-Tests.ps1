#Requires -Version 5.1
# Dependency-free functional tests; no Active Directory or Hyper-V changes.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'src/AccessLab.Core.psm1') -Force
$temp = Join-Path ([IO.Path]::GetTempPath()) ('accesslab-tests-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $temp
$script:passed = 0; $script:failed = 0
function Assert-Equal($Actual, $Expected) { if ($Actual -cne $Expected) { throw "Expected [$Expected], got [$Actual]." } }
function Assert-True($Value, [string]$Message = 'Assertion failed.') { if (-not $Value) { throw $Message } }
function Assert-Throws([scriptblock]$Work, [string]$Pattern) {
    $caught = $null
    try { & $Work | Out-Null } catch { $caught = $_ }
    if (-not $caught -or $caught.Exception.Message -notmatch $Pattern) { throw "Expected failure matching '$Pattern'; got '$caught'." }
}
function Test([string]$Name, [scriptblock]$Work) {
    try { & $Work; $script:passed++; Write-Host "PASS $Name" }
    catch { $script:failed++; Write-Host "FAIL $Name -- $($_.Exception.Message)" }
}
function Write-CsvFixture([string]$Body) {
    $path = Join-Path $temp ([guid]::NewGuid().ToString('N') + '.csv')
    [IO.File]::WriteAllText($path, $Body)
    $path
}
$header = 'Action,SamAccountName,GivenName,Surname,Department,Ticket'
$joiners = @(Read-LifecycleCsv (Join-Path $root 'samples/01-joiners.csv'))
$movers = @(Read-LifecycleCsv (Join-Path $root 'samples/02-movers.csv'))
$leavers = @(Read-LifecycleCsv (Join-Path $root 'samples/03-leavers.csv'))
function Populated-Snapshot {
    $snapshot = New-DemoSnapshot
    foreach ($p in @(New-LifecyclePlan $joiners $snapshot)) { Invoke-DemoChange $p $snapshot }
    $snapshot
}
try {
    Test 'all bundled PowerShell files parse' {
        foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object Extension -in @('.ps1', '.psm1')) {
            $tokens = $null; $errors = $null
            $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
            Assert-Equal @($errors).Count 0
        }
    }
    Test 'sample CSV contains two valid joiners' { Assert-Equal $joiners.Count 2; Assert-Equal $joiners[0].SamAccountName 'lab.riley' }
    Test 'CSV rejects password columns' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + ",Password`njoiner,lab.test,Test,User,IT,SD-1001,secret")) } 'CSV columns' }
    Test 'CSV rejects duplicate accounts before changes' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + "`njoiner,lab.test,Test,User,IT,SD-1001`njoiner,LAB.TEST,Test,User,IT,SD-1002")) } 'Duplicate account' }
    Test 'CSV rejects unknown lifecycle actions' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + "`ndelete,lab.test,,,,SD-1001")) } 'Unknown action' }
    Test 'CSV rejects unrestricted or injected account names' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + "`njoiner,administrator,Test,User,IT,SD-1001")) } 'lab\.' }
    Test 'CSV rejects unknown and incorrectly cased departments' {
        foreach ($dept in @('Domain Admins', 'finance')) { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + "`njoiner,lab.test,Test,User,$dept,SD-1001")) } 'Department must' }
    }
    Test 'CSV requires a SupportDesk-style reference' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + "`njoiner,lab.test,Test,User,IT,approved")) } 'ticket reference' }
    Test 'movers cannot silently rename employees' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + "`nmover,lab.casey,New,Name,IT,SD-1001")) } 'Leave GivenName' }
    Test 'leavers cannot supply a destination department' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($header + "`nleaver,lab.casey,,,IT,SD-1001")) } 'Leave Department' }
    Test 'empty CSV is rejected' { Assert-Throws { Read-LifecycleCsv (Write-CsvFixture $header) } '1-100' }
    Test 'overlarge batches are rejected' {
        $lines = @($header) + @(1..101 | ForEach-Object { "joiner,lab.u$_,Test,User,IT,SD-1001" })
        Assert-Throws { Read-LifecycleCsv (Write-CsvFixture ($lines -join "`n")) } '1-100'
    }
    Test 'planning an empty directory does not mutate it' {
        $state = New-DemoSnapshot; $plans = @(New-LifecyclePlan $joiners $state)
        Assert-Equal @($state.Users).Count 0; Assert-Equal $plans.Count 2; Assert-True $plans[0].HasChanges
    }
    Test 'demo joiners receive only their department group' {
        $state = Populated-Snapshot
        Assert-Equal @($state.Users).Count 2; Assert-Equal $state.Users[0].Groups[0] 'AL-IT'; Assert-True $state.Users[0].Enabled
    }
    Test 'repeated identical joiners make no change or duplicate' {
        $state = Populated-Snapshot
        foreach ($p in @(New-LifecyclePlan $joiners $state)) { Assert-True (-not $p.HasChanges); Invoke-DemoChange $p $state }
        Assert-Equal @($state.Users).Count 2
    }
    Test 'existing account with different identity is never adopted' {
        $state = Populated-Snapshot; $state.Users[0].Surname = 'Different'
        Assert-Throws { New-LifecyclePlan $joiners $state } 'already exists with different state'
    }
    Test 'mover removes Sales and assigns Finance' {
        $state = Populated-Snapshot; $p = @(New-LifecyclePlan $movers $state)[0]; Invoke-DemoChange $p $state
        $user = @($state.Users | Where-Object SamAccountName -eq 'lab.casey')[0]
        Assert-Equal $user.Department 'Finance'; Assert-Equal ($user.Groups -join ',') 'AL-Finance'
        Assert-True (-not (@(New-LifecyclePlan $movers $state)[0].HasChanges))
    }
    Test 'leaver is disabled and retained with no department groups' {
        $state = Populated-Snapshot; $p = @(New-LifecyclePlan $leavers $state)[0]; Invoke-DemoChange $p $state
        Assert-Equal @($state.Users).Count 2; Assert-Equal $state.Users[0].Enabled $false
        Assert-Equal @($state.Users[0].Groups).Count 0; Assert-Equal $state.Users[0].Location 'Disabled'
        Assert-True (-not (@(New-LifecyclePlan $leavers $state)[0].HasChanges))
    }
    Test 'a mover cannot re-enable a departed employee' {
        $state = Populated-Snapshot; $state.Users[1].Enabled = $false
        Assert-Throws { New-LifecyclePlan $movers $state } 'existing enabled user'
    }
    Test 'missing leaver is a validation error, not a claimed success' { Assert-Throws { New-LifecyclePlan $leavers (New-DemoSnapshot) } 'does not exist' }
    Test 'stale per-account state is refused' {
        $state = Populated-Snapshot; $p = @(New-LifecyclePlan $movers $state)[0]; $state.Users[1].Department = 'IT'
        Assert-Throws { Invoke-DemoChange $p $state } 'changed after planning'
    }
    Test 'unmanaged memberships require manual review' {
        $state = Populated-Snapshot; $state.Users[1].OtherGroups = @('CN=Outside,DC=supportlab,DC=test')
        Assert-Throws { New-LifecyclePlan $movers $state } 'unmanaged memberships'
    }
    Test 'demo adapter rejects a live-labelled snapshot' {
        $state = New-DemoSnapshot; $p = @(New-LifecyclePlan $joiners $state)[0]; $state.Source = 'ActiveDirectory'
        Assert-Throws { Invoke-DemoChange $p $state } 'only a Demo'
    }
    Test 'unknown snapshot versions are rejected' { $state = New-DemoSnapshot; $state.SchemaVersion = 9; Assert-Throws { Assert-LabSnapshot $state } 'Unsupported' }
    Test 'JSON creates then atomically replaces a persistent state file' {
        $file = Join-Path $temp 'persist/state.json'; Save-LabJson (New-DemoSnapshot) $file
        Save-LabJson (Populated-Snapshot) $file
        $read = Get-Content -LiteralPath $file -Encoding UTF8 -Raw | ConvertFrom-Json
        Assert-Equal @($read.Users).Count 2
        Assert-Equal @(Get-ChildItem -LiteralPath (Split-Path $file) -Filter '*.tmp').Count 0
    }
    Test 'default script preview writes reports but creates no state file' {
        $file = Join-Path $temp 'preview/state.json'
        $result = & (Join-Path $root 'scripts/Invoke-Lifecycle.ps1') -RequestFile (Join-Path $root 'samples/01-joiners.csv') -StatePath $file -OutputRoot (Join-Path $temp 'preview/reports') 6>$null
        Assert-True (-not (Test-Path $file)); Assert-Equal $result.RunType 'Preview'
        $report = Get-Content (Join-Path $result.ReportDirectory 'report.json') -Encoding UTF8 -Raw | ConvertFrom-Json
        Assert-Equal @($report.Users).Count 0; Assert-Equal $report.Source 'Demo'; Assert-Equal $report.LoginAndFileAccessTested $false
    }
    Test 'Apply with WhatIf performs no account mutation' {
        $file = Join-Path $temp 'whatif/state.json'
        $null = & (Join-Path $root 'scripts/Invoke-Lifecycle.ps1') -RequestFile (Join-Path $root 'samples/01-joiners.csv') -StatePath $file -OutputRoot (Join-Path $temp 'whatif/reports') -Apply -WhatIf 6>$null
        Assert-True (-not (Test-Path $file))
    }
    Test 'invalid row stops the whole CSV before a first account is created' {
        $file = Join-Path $temp 'invalid/state.json'
        $csv = Write-CsvFixture ($header + "`njoiner,lab.valid,Valid,User,IT,SD-1001`njoiner,lab.bad,Bad,User,Unknown,SD-1002")
        Assert-Throws { & (Join-Path $root 'scripts/Invoke-Lifecycle.ps1') -RequestFile $csv -StatePath $file -Apply } 'Department must'
        Assert-True (-not (Test-Path $file))
    }
    Test 'a lock owned by another run is neither ignored nor removed' {
        $file = Join-Path $temp 'locked.json'; $held = [IO.File]::Open($file + '.lock', 'CreateNew', 'Write', 'None')
        try {
            Assert-Throws { & (Join-Path $root 'scripts/Invoke-Lifecycle.ps1') -RequestFile (Join-Path $root 'samples/01-joiners.csv') -StatePath $file -Apply } 'locked'
            Assert-True (Test-Path ($file + '.lock'))
        } finally { $held.Dispose(); Remove-Item -LiteralPath ($file + '.lock') }
    }
    Test 'accented employee names survive saved state and a later script invocation' {
        $file = Join-Path $temp 'unicode/state.json'
        $csv = Write-CsvFixture ($header + "`njoiner,lab.accent,Amélie,O'Ríain,IT,SD-1005")
        $scriptPath = Join-Path $root 'scripts/Invoke-Lifecycle.ps1'
        $null = & $scriptPath -RequestFile $csv -StatePath $file -OutputRoot (Join-Path $temp 'unicode/reports') -Apply 6>$null
        $repeat = & $scriptPath -RequestFile $csv -StatePath $file -OutputRoot (Join-Path $temp 'unicode/reports') -Apply 6>$null
        Assert-Equal $repeat.Results[0].Status 'NoChange'
        $saved = Get-Content -LiteralPath $file -Encoding UTF8 -Raw | ConvertFrom-Json
        Assert-Equal $saved.Users[0].GivenName 'Amélie'; Assert-Equal $saved.Users[0].Surname "O'Ríain"
    }
    Test 'HTML text is escaped and spreadsheet formulas are neutralized' {
        $state = Populated-Snapshot; $state.Users[0].GivenName = '=1+1'; $state.Users[0].Surname = '<script>alert(1)</script>'
        $dir = Join-Path $temp 'report-escaping'
        Write-LabReport $state @() $dir 'Read-only test'
        $html = Get-Content (Join-Path $dir 'report.html') -Encoding UTF8 -Raw
        Assert-True ($html -match '&lt;script&gt;'); Assert-True ($html -notmatch '<script>alert')
        Assert-True ($html -match 'SIMULATED PRACTICE')
        $csv = @(Import-Csv (Join-Path $dir 'accounts.csv'))
        Assert-True ($csv[0].Name.StartsWith("'=1+1"))
    }
    Test 'the complete beginner demo persists its final outcome' {
        $demo = & (Join-Path $root 'scripts/Run-Demo.ps1') -OutputRoot (Join-Path $temp 'demo') 6>$null
        $state = Get-Content (Join-Path $demo.Folder 'state.json') -Encoding UTF8 -Raw | ConvertFrom-Json
        Assert-Equal @($state.Users).Count 2
        Assert-Equal $state.Users[0].Enabled $false; Assert-Equal $state.Users[1].Department 'Finance'
        Assert-True (Test-Path $demo.FinalReport)
        $report = Get-Content (Join-Path $demo.Folder 'summary/report.json') -Encoding UTF8 -Raw | ConvertFrom-Json
        Assert-Equal @($report.Results).Count 4
    }
    . (Join-Path $PSScriptRoot 'Test-ADGuards.ps1')
    . (Join-Path $PSScriptRoot 'Test-ADAdapter.ps1')
} finally { Remove-Item -LiteralPath $temp -Recurse -Force }
Write-Host "Tests: $($script:passed + $script:failed); passed: $script:passed; failed: $script:failed"
if ($script:failed) { exit 1 }
