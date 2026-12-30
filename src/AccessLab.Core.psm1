# PowerShell 5.1-compatible core. It never imports ActiveDirectory or changes Windows accounts.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-LabSettings {
    [pscustomobject]@{
        Domain = 'supportlab.test'
        Server = 'DC01.supportlab.test'
        BaseDN = 'DC=supportlab,DC=test'
        RootOU = 'OU=AccessLab,DC=supportlab,DC=test'
        UsersOU = 'OU=Users,OU=AccessLab,DC=supportlab,DC=test'
        DisabledOU = 'OU=Disabled,OU=AccessLab,DC=supportlab,DC=test'
        GroupsOU = 'OU=Groups,OU=AccessLab,DC=supportlab,DC=test'
        Marker = 'AccessLab training directory v1'
        Groups = [ordered]@{ Sales = 'AL-Sales'; Finance = 'AL-Finance'; IT = 'AL-IT' }
    }
}

function Assert-LabSam {
    param([Parameter(Mandatory)][string]$SamAccountName)
    if ($SamAccountName -cnotmatch '^lab\.[a-z][a-z0-9.]{0,14}$') {
        throw 'Use a lowercase lab. account name with 5-19 letters, digits or dots, for example lab.riley.'
    }
}

function Read-LifecycleCsv {
    param([Parameter(Mandatory)][string]$Path)
    $rows = @(Import-Csv -LiteralPath $Path -Encoding UTF8)
    if ($rows.Count -lt 1 -or $rows.Count -gt 100) { throw 'Supply 1-100 requests per CSV.' }
    $expected = @('Action', 'SamAccountName', 'GivenName', 'Surname', 'Department', 'Ticket')
    $headers = @($rows[0].PSObject.Properties.Name)
    if (@(Compare-Object $expected $headers).Count -ne 0) { throw 'CSV columns must be Action,SamAccountName,GivenName,Surname,Department,Ticket. Passwords do not belong in this file.' }
    $seen = @{}
    $settings = Get-LabSettings
    foreach ($row in $rows) {
        foreach ($field in $expected) { $row.$field = ([string]$row.$field).Trim() }
        $row.Action = $row.Action.ToLowerInvariant()
        $row.SamAccountName = $row.SamAccountName.ToLowerInvariant()
        Assert-LabSam $row.SamAccountName
        if ($seen.ContainsKey($row.SamAccountName)) { throw "Duplicate account in one batch: $($row.SamAccountName). Use a separate file for the next lifecycle stage." }
        $seen[$row.SamAccountName] = $true
        if ($row.Action -notin @('joiner', 'mover', 'leaver')) { throw "Unknown action: $($row.Action)." }
        if ($row.Ticket -notmatch '^SD-[0-9]{4,10}$') { throw 'Each request needs a ticket reference such as SD-1001.' }
        if ($row.Action -ne 'leaver' -and $row.Department -cnotin @($settings.Groups.Keys)) { throw 'Department must be Sales, Finance or IT (case-sensitive).' }
        if ($row.Action -eq 'joiner') {
            foreach ($field in @('GivenName', 'Surname')) {
                if ($row.$field.Length -lt 1 -or $row.$field.Length -gt 50 -or $row.$field -match '[\r\n\x00-\x1f]') { throw "Provide a 1-50 character $field without control characters." }
            }
        } elseif ($row.GivenName -or $row.Surname) { throw 'Leave GivenName and Surname empty for movers and leavers; these operations do not rename people.' }
        if ($row.Action -eq 'leaver' -and $row.Department) { throw 'Leave Department empty for a leaver.' }
        $row
    }
}

function New-DemoSnapshot {
    [pscustomobject]@{ SchemaVersion = 1; Source = 'Demo'; Users = @() }
}

function Assert-LabSnapshot {
    param([Parameter(Mandatory)]$Snapshot)
    if ($Snapshot.SchemaVersion -ne 1 -or $Snapshot.Source -notin @('Demo', 'ActiveDirectory')) { throw 'Unsupported directory snapshot.' }
    $seen = @{}
    $settings = Get-LabSettings
    foreach ($user in @($Snapshot.Users)) {
        Assert-LabSam $user.SamAccountName
        if ($seen.ContainsKey($user.SamAccountName)) { throw 'Snapshot contains duplicate account names.' }
        $seen[$user.SamAccountName] = $true
        if (-not $user.Id -or $user.Enabled -isnot [bool] -or $user.Location -notin @('Users', 'Disabled')) { throw 'Invalid account state in snapshot.' }
        if (@($user.Groups | Where-Object { $_ -notin @($settings.Groups.Values) }).Count) { throw 'Snapshot includes an unknown managed group.' }
        if (@($user.Groups | Select-Object -Unique).Count -ne @($user.Groups).Count) { throw 'Snapshot includes a duplicate group.' }
        # Require these fields even when their values are empty.
        $null = $user.OtherGroups; $null = $user.GivenName; $null = $user.Surname; $null = $user.Department
    }
}

function Get-AccountToken {
    param($User)
    if ($null -eq $User) { return 'absent' }
    # A normalized state comparison, not a secret or a cryptographic credential.
    [ordered]@{
        Id = $User.Id; Sam = $User.SamAccountName; GivenName = $User.GivenName; Surname = $User.Surname
        Department = $User.Department; Enabled = $User.Enabled; Location = $User.Location
        Groups = @($User.Groups | Sort-Object); OtherGroups = @($User.OtherGroups | Sort-Object)
    } | ConvertTo-Json -Depth 5 -Compress
}

function New-LifecyclePlan {
    param([Parameter(Mandatory)][object[]]$Requests, [Parameter(Mandatory)]$Snapshot)
    Assert-LabSnapshot $Snapshot
    $settings = Get-LabSettings
    foreach ($request in $Requests) {
        $matches = @($Snapshot.Users | Where-Object { $_.SamAccountName -eq $request.SamAccountName })
        $before = $null
        if ($matches.Count) { $before = $matches[0] }
        if ($before -and @($before.OtherGroups).Count) { throw "$($request.SamAccountName) has unmanaged memberships. Review them manually before using this scoped lab workflow." }
        $changes = New-Object 'System.Collections.Generic.List[string]'
        $targetGroups = @()
        if ($request.Action -ne 'leaver') { $targetGroups = @($settings.Groups[$request.Department]) }
        switch ($request.Action) {
            'joiner' {
                if ($before) {
                    if (-not $before.Enabled -or $before.Location -ne 'Users' -or $before.GivenName -ne $request.GivenName -or $before.Surname -ne $request.Surname -or $before.Department -ne $request.Department -or (@($before.Groups | Sort-Object) -join ',') -ne ($targetGroups -join ',')) {
                        throw "$($request.SamAccountName) already exists with different state. Review the account; joiner requests never take over or re-enable existing accounts."
                    }
                } else {
                    $changes.Add('Create disabled account')
                    $changes.Add('Set temporary password; require change at next sign-in')
                    $changes.Add("Assign $($targetGroups[0])")
                    $changes.Add('Enable after provisioning succeeds')
                }
            }
            'mover' {
                if (-not $before -or -not $before.Enabled -or $before.Location -ne 'Users') { throw "$($request.SamAccountName) must be an existing enabled user for a department move." }
                foreach ($group in @($before.Groups)) { if ($group -notin $targetGroups) { $changes.Add("Remove $group") } }
                if ($before.Department -ne $request.Department) { $changes.Add("Set department to $($request.Department)") }
                foreach ($group in $targetGroups) { if ($group -notin @($before.Groups)) { $changes.Add("Assign $group") } }
            }
            'leaver' {
                if (-not $before) { throw "$($request.SamAccountName) does not exist; a leaver request cannot be verified." }
                if ($before.Enabled) { $changes.Add('Disable account first') }
                foreach ($group in @($before.Groups)) { $changes.Add("Remove $group") }
                if ($before.Location -ne 'Disabled') { $changes.Add('Move to Disabled OU; retain record') }
            }
            default { throw 'Unsupported lifecycle action.' }
        }
        [pscustomobject]@{
            Action = $request.Action; SamAccountName = $request.SamAccountName; Ticket = $request.Ticket
            BeforeToken = Get-AccountToken $before; Request = $request; TargetGroups = $targetGroups
            Changes = @($changes.ToArray()); HasChanges = ($changes.Count -gt 0)
        }
    }
}

function Invoke-DemoChange {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)]$Snapshot)
    if ($Snapshot.Source -ne 'Demo') { throw 'The demo adapter accepts only a Demo snapshot.' }
    Assert-LabSnapshot $Snapshot
    $matches = @($Snapshot.Users | Where-Object { $_.SamAccountName -eq $Plan.SamAccountName })
    $user = $null
    if ($matches.Count) { $user = $matches[0] }
    if ((Get-AccountToken $user) -cne $Plan.BeforeToken) { throw 'Account state changed after planning. Preview again.' }
    if (-not $Plan.HasChanges) { return }
    switch ($Plan.Action) {
        'joiner' {
            $Snapshot.Users = @($Snapshot.Users) + [pscustomobject]@{
                Id = [guid]::NewGuid().ToString(); SamAccountName = $Plan.SamAccountName
                GivenName = $Plan.Request.GivenName; Surname = $Plan.Request.Surname
                Department = $Plan.Request.Department; Enabled = $true; Location = 'Users'
                Groups = @($Plan.TargetGroups); OtherGroups = @()
            }
        }
        'mover' { $user.Department = $Plan.Request.Department; $user.Groups = @($Plan.TargetGroups) }
        'leaver' { $user.Enabled = $false; $user.Groups = @(); $user.Location = 'Disabled' }
        default { throw 'Unsupported action.' }
    }
}

function Save-LabJson {
    param([Parameter(Mandatory)]$Value, [Parameter(Mandatory)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full))
    $temp = $full + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temp, ($Value | ConvertTo-Json -Depth 15), (New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($full)) { [IO.File]::Replace($temp, $full, [NullString]::Value) }
        else { [IO.File]::Move($temp, $full) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Add-LabJournal {
    param([Parameter(Mandatory)][string]$Path, [string]$Account, [string]$Ticket, [string]$Step, [string]$Status)
    $event = [ordered]@{ TimeUtc = [DateTime]::UtcNow.ToString('o'); Account = $Account; Ticket = $Ticket; Step = $Step; Status = $Status }
    [IO.File]::AppendAllText($Path, (($event | ConvertTo-Json -Compress) + [Environment]::NewLine), (New-Object Text.UTF8Encoding($false)))
}

function Write-LabReport {
    param([Parameter(Mandatory)]$Snapshot, [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Results, [Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][string]$RunType)
    Assert-LabSnapshot $Snapshot
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($Directory))
    $users = @($Snapshot.Users)
    $label = 'LIVE DIRECTORY SNAPSHOT - sign-in and file access still require separate tests'
    if ($Snapshot.Source -eq 'Demo') { $label = 'SIMULATED PRACTICE - no Windows accounts or permissions were changed' }
    $data = [pscustomobject]@{
        SchemaVersion = 1; Source = $Snapshot.Source; RunType = $RunType; GeneratedAtUtc = [DateTime]::UtcNow.ToString('o')
        Scope = 'AccessLab users and direct department-group memberships only'
        LoginAndFileAccessTested = $false; Results = @($Results); Users = $users
    }
    Save-LabJson $data (Join-Path $Directory 'report.json')
    $csvRows = @($users | ForEach-Object {
        $u = $_
        $row = [ordered]@{ Account = $u.SamAccountName; Name = ($u.GivenName + ' ' + $u.Surname); Department = $u.Department; Enabled = $u.Enabled; Location = $u.Location; Groups = (@($u.Groups) -join '; '); Source = $Snapshot.Source }
        foreach ($key in @($row.Keys)) { if ([string]$row[$key] -match '^[\s]*[=+@-]') { $row[$key] = "'" + $row[$key] } }
        [pscustomobject]$row
    })
    if ($csvRows.Count) { $csvRows | Export-Csv -LiteralPath (Join-Path $Directory 'accounts.csv') -NoTypeInformation -Encoding UTF8 }
    else { [IO.File]::WriteAllText((Join-Path $Directory 'accounts.csv'), '"Account","Name","Department","Enabled","Location","Groups","Source"' + [Environment]::NewLine) }
    function Encode($value) { [Net.WebUtility]::HtmlEncode([string]$value) }
    $accountRows = foreach ($u in $users) {
        $status = 'Disabled'; if ($u.Enabled) { $status = 'Enabled' }
        "<tr><td><strong>$(Encode $u.SamAccountName)</strong><small>$(Encode ($u.GivenName + ' ' + $u.Surname))</small></td><td>$(Encode $u.Department)</td><td>$status</td><td>$(Encode $u.Location)</td><td>$(Encode (@($u.Groups) -join ', '))</td></tr>"
    }
    if (-not $users.Count) { $accountRows = '<tr><td colspan="5">No lab accounts in this snapshot. A preview does not create accounts.</td></tr>' }
    $resultRows = foreach ($r in $Results) { "<tr><td>$(Encode $r.Ticket)</td><td>$(Encode $r.SamAccountName)</td><td>$(Encode $r.Action)</td><td>$(Encode $r.Status)</td><td>$(Encode $r.Detail)</td></tr>" }
    if (-not $Results.Count) { $resultRows = '<tr><td colspan="5">Read-only inventory report. No lifecycle requests were run.</td></tr>' }
    $enabled = @($users | Where-Object Enabled).Count
    $html = @"
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>AccessLab | Account lifecycle report</title>
<style>*{box-sizing:border-box}body{margin:0;background:#f4f7f6;color:#183a36;font:15px/1.6 system-ui,sans-serif}main{max-width:1100px;margin:0 auto;padding:48px 24px}header{display:flex;justify-content:space-between;gap:20px;align-items:start}.brand{font-size:13px;font-weight:750;letter-spacing:2px;text-transform:uppercase;color:#52746b}h1{font-size:36px;line-height:1.15;margin:14px 0}h2{font-size:19px;margin:0 0 18px}.muted,small{color:#627971}small{display:block}.badge{background:#f8ebce;border:1px solid #e8d397;border-radius:8px;padding:12px 16px;margin:28px 0}.cards{display:grid;grid-template-columns:repeat(3,1fr);gap:16px;margin:28px 0}.card,section{background:white;border:1px solid #dae5e0;border-radius:14px;padding:24px}.card strong{display:block;font-size:34px}.card span{color:#627971}section{margin:20px 0}.table-wrap{overflow:auto}table{border-collapse:collapse;width:100%;text-align:left}th{font-size:12px;text-transform:uppercase;color:#627971}th,td{padding:13px 10px;border-bottom:1px solid #e5ece8;vertical-align:top}td{overflow-wrap:break-word}table{min-width:680px}.requests-table th:not(:last-child),.requests-table td:not(:last-child){white-space:nowrap}footer{margin-top:30px;font-size:13px;color:#627971}.tag{border:1px solid #dae5e0;background:white;border-radius:30px;padding:8px 14px;white-space:nowrap}button{padding:10px 18px;background:#18493e;color:white;border:0;border-radius:8px;cursor:pointer}@media(max-width:600px){main{padding:24px 14px}header{display:block}h1{font-size:29px}.tag{display:inline-block;margin-top:10px}.cards{gap:8px}.card{padding:14px}.card strong{font-size:28px}section{padding:16px}}@media print{body{background:white}main{padding:0}button{display:none}.card,section{break-inside:avoid}}</style></head><body><main>
<header><div><div class="brand">AccessLab / Identity operations</div><h1>Account lifecycle, documented.</h1><div class="muted">$(Encode $RunType) · $(Encode $data.GeneratedAtUtc)</div></div><div class="tag">Local training project · v0.1</div></header>
<div class="badge">$(Encode $label)</div><div class="cards"><div class="card"><span>Accounts in scope</span><strong>$($users.Count)</strong></div><div class="card"><span>Enabled</span><strong>$enabled</strong></div><div class="card"><span>Disabled</span><strong>$($users.Count - $enabled)</strong></div></div>
<section><h2>Lifecycle requests</h2><div class="table-wrap"><table class="requests-table"><thead><tr><th>Ticket</th><th>Account</th><th>Action</th><th>Result</th><th>Detail</th></tr></thead><tbody>$($resultRows -join '')</tbody></table></div></section>
<section><h2>Directory snapshot</h2><div class="table-wrap"><table><thead><tr><th>Account</th><th>Department</th><th>Status</th><th>OU</th><th>Direct lab groups</th></tr></thead><tbody>$($accountRows -join '')</tbody></table></div></section>
<section><h2>What this report verifies</h2><p>This report records scoped account state and requested operations. It does not test effective file permissions, nested access, active sessions, cloud applications, or successful workstation sign-in.</p><p>For a leaver, test a fresh online sign-in and review existing sessions separately. Ticket references are entered by the operator; no SupportDesk API integration or manager approval is implied.</p><button onclick="window.print()">Print / save PDF</button></section>
<footer>Use fictional records. Keep your own test results separate from supplied demonstrations. JSON and CSV versions are saved beside this report.</footer></main></body></html>
"@
    [IO.File]::WriteAllText((Join-Path $Directory 'report.html'), $html, (New-Object Text.UTF8Encoding($false)))
}

Export-ModuleMember -Function Get-LabSettings, Assert-LabSam, Read-LifecycleCsv, New-DemoSnapshot, Assert-LabSnapshot, Get-AccountToken, New-LifecyclePlan, Invoke-DemoChange, Save-LabJson, Add-LabJournal, Write-LabReport
