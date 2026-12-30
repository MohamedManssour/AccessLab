# Live adapter: run only inside the dedicated supportlab.test training domain.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AccessLab.Core.psm1')

function Import-LabADPrerequisites {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Live mode requires Windows and the ActiveDirectory module. Use Demo on this computer.' }
    Import-Module ActiveDirectory -ErrorAction Stop
}

function Connect-LabDirectory {
    param([switch]$AllowUninitialized)
    Import-LabADPrerequisites
    $s = Get-LabSettings
    $domain = Get-ADDomain -Server $s.Server -ErrorAction Stop
    if ($domain.DNSRoot -ne $s.Domain -or $domain.DistinguishedName -ne $s.BaseDN) { throw 'The connected directory does not match the dedicated supportlab.test lab.' }
    $roots = @(Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$($s.RootOU)'" -Server $s.Server -Properties Description -ErrorAction Stop)
    if ($roots.Count -gt 1 -or ($roots.Count -eq 1 -and $roots[0].Description -ne $s.Marker)) { throw 'The AccessLab OU exists without the expected training marker. Refusing to adopt it.' }
    if (-not $AllowUninitialized -and $roots.Count -ne 1) { throw 'The lab OU is missing. Run Initialize-Directory.ps1 in the training domain first.' }
    $s
}

function Get-LabGroupMap {
    param([Parameter(Mandatory)]$Settings, [switch]$AllowMissing)
    $map = @{}
    foreach ($name in $Settings.Groups.Values) {
        $matches = @(Get-ADGroup -Filter "SamAccountName -eq '$name'" -Server $Settings.Server -Properties Description, MemberOf -ErrorAction Stop)
        if (-not $matches.Count -and $AllowMissing) { continue }
        if ($matches.Count -ne 1) { throw "Missing or ambiguous lab group: $name." }
        $group = $matches[0]
        if ($group.DistinguishedName -ne "CN=$name,$($Settings.GroupsOU)" -or $group.Description -ne $Settings.Marker -or [string]$group.GroupCategory -ne 'Security' -or [string]$group.GroupScope -ne 'Global' -or @($group.MemberOf | Where-Object { $_ }).Count) {
            throw "$name is outside the lab, has unexpected properties, or belongs to another group. Review it manually."
        }
        $map[$name] = $group.DistinguishedName
    }
    $map
}

function Initialize-LabDirectory {
    [CmdletBinding(SupportsShouldProcess)]
    param()
    $s = Connect-LabDirectory -AllowUninitialized
    $null = Get-LabGroupMap $s -AllowMissing
    $ous = @(
        @{ Name = 'AccessLab'; Path = $s.BaseDN; DN = $s.RootOU },
        @{ Name = 'Users'; Path = $s.RootOU; DN = $s.UsersOU },
        @{ Name = 'Groups'; Path = $s.RootOU; DN = $s.GroupsOU },
        @{ Name = 'Disabled'; Path = $s.RootOU; DN = $s.DisabledOU }
    )
    $missing = @()
    foreach ($ou in $ous) {
        $found = @(Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$($ou.DN)'" -Server $s.Server -Properties Description -ErrorAction Stop)
        if ($found.Count -and $found[0].Description -ne $s.Marker) { throw 'An existing OU is not marked as part of this lab.' }
        if (-not $found.Count) { $missing += $ou }
    }
    if ($PSCmdlet.ShouldProcess($s.Server, 'Create missing AccessLab OUs and three department security groups')) {
        foreach ($ou in $missing) {
            New-ADOrganizationalUnit -Name $ou.Name -Path $ou.Path -Description $s.Marker -ProtectedFromAccidentalDeletion $true -Server $s.Server -ErrorAction Stop
        }
        $groups = Get-LabGroupMap $s -AllowMissing
        foreach ($name in $s.Groups.Values) {
            if (-not $groups.ContainsKey($name)) {
                New-ADGroup -Name $name -SamAccountName $name -Path $s.GroupsOU -GroupScope Global -GroupCategory Security -Description $s.Marker -Server $s.Server -ErrorAction Stop
            }
        }
        $null = Get-LabGroupMap $s
    }
}

function Get-LabADSnapshot {
    param([object[]]$Requests = @())
    $s = Connect-LabDirectory
    $groups = Get-LabGroupMap $s
    # A domain-wide exact-name read catches collisions outside the lab before a create.
    foreach ($request in $Requests) {
        Assert-LabSam $request.SamAccountName
        $found = @(Get-ADUser -Filter "SamAccountName -eq '$($request.SamAccountName)'" -Server $s.Server -ErrorAction Stop)
        foreach ($user in $found) {
            if (-not $user.DistinguishedName.EndsWith(',' + $s.RootOU, [StringComparison]::OrdinalIgnoreCase)) { throw "$($request.SamAccountName) exists outside the lab. No change is allowed." }
        }
    }
    $properties = @('GivenName', 'Surname', 'Department', 'MemberOf', 'adminCount', 'primaryGroupID', 'servicePrincipalName')
    $users = @(Get-ADUser -LDAPFilter '(sAMAccountName=lab.*)' -SearchBase $s.RootOU -Server $s.Server -Properties $properties -ErrorAction Stop | ForEach-Object {
        $u = $_
        if ($u.adminCount -eq 1 -or $u.primaryGroupID -ne 513 -or @($u.servicePrincipalName | Where-Object { $_ }).Count) { throw "Protected or service account in lab scope: $($u.SamAccountName). Review manually." }
        $location = ''
        if ($u.DistinguishedName -eq "CN=$($u.SamAccountName),$($s.UsersOU)") { $location = 'Users' }
        elseif ($u.DistinguishedName -eq "CN=$($u.SamAccountName),$($s.DisabledOU)") { $location = 'Disabled' }
        else { throw "Unexpected account path for $($u.SamAccountName). Keep managed accounts directly in Users or Disabled with their account name as CN." }
        $managed = @(); $other = @()
        foreach ($dn in @($u.MemberOf | Where-Object { $_ })) {
            $names = @($groups.Keys | Where-Object { $groups[$_] -eq $dn })
            if ($names.Count) { $managed += $names[0] } else { $other += $dn }
        }
        [pscustomobject]@{
            Id = $u.ObjectGUID.ToString(); SamAccountName = $u.SamAccountName
            GivenName = [string]$u.GivenName; Surname = [string]$u.Surname; Department = [string]$u.Department
            Enabled = [bool]$u.Enabled; Location = $location; Groups = @($managed); OtherGroups = @($other)
        }
    })
    $snapshot = [pscustomobject]@{ SchemaVersion = 1; Source = 'ActiveDirectory'; Users = $users }
    Assert-LabSnapshot $snapshot
    $snapshot
}

function Invoke-LabADChange {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)]$Plan, [Security.SecureString]$TemporaryPassword, [Parameter(Mandatory)][string]$JournalPath)
    $s = Connect-LabDirectory
    $groups = Get-LabGroupMap $s
    $current = Get-LabADSnapshot -Requests @($Plan.Request)
    $matches = @($current.Users | Where-Object { $_.SamAccountName -eq $Plan.SamAccountName })
    $user = $null
    if ($matches.Count) { $user = $matches[0] }
    if ((Get-AccountToken $user) -cne $Plan.BeforeToken) { throw 'Account state changed after planning. Preview again.' }
    if (-not $Plan.HasChanges) { return }
    if (-not $PSCmdlet.ShouldProcess($Plan.SamAccountName, ($Plan.Changes -join '; '))) { return }
    if ($Plan.Action -eq 'joiner' -and $null -eq $TemporaryPassword) { throw 'A temporary SecureString password is required for a new live account.' }
    $identity = $null
    if ($user) { $identity = $user.Id }
    function Record-Step([string]$Step, [scriptblock]$Work) {
        Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket $Step 'Started'
        & $Work | Out-Null
        Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket $Step 'Completed'
    }
    $created = $false
    try {
        switch ($Plan.Action) {
            'joiner' {
                Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket 'Create disabled account' 'Started'
                $newUser = New-ADUser -Name $Plan.SamAccountName -SamAccountName $Plan.SamAccountName -UserPrincipalName ($Plan.SamAccountName + '@' + $s.Domain) -GivenName $Plan.Request.GivenName -Surname $Plan.Request.Surname -DisplayName ($Plan.Request.GivenName + ' ' + $Plan.Request.Surname) -Department $Plan.Request.Department -Description ($s.Marker + '; ' + $Plan.Ticket) -Path $s.UsersOU -Enabled $false -Server $s.Server -PassThru -ErrorAction Stop
                $identity = $newUser.ObjectGUID.ToString(); $created = $true
                Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket 'Create disabled account' 'Completed'
                Record-Step 'Set temporary password' { Set-ADAccountPassword -Identity $identity -Reset -NewPassword $TemporaryPassword -Server $s.Server -ErrorAction Stop }
                Record-Step 'Require password change' { Set-ADUser -Identity $identity -ChangePasswordAtLogon $true -PasswordNeverExpires $false -Server $s.Server -ErrorAction Stop }
                Record-Step 'Assign department group' { Add-ADGroupMember -Identity $groups[$Plan.TargetGroups[0]] -Members $identity -Server $s.Server -ErrorAction Stop }
                Record-Step 'Enable provisioned account' { Enable-ADAccount -Identity $identity -Server $s.Server -ErrorAction Stop }
            }
            'mover' {
                foreach ($group in @($user.Groups)) {
                    if ($group -notin $Plan.TargetGroups) { Record-Step "Remove $group" { Remove-ADGroupMember -Identity $groups[$group] -Members $identity -Confirm:$false -Server $s.Server -ErrorAction Stop } }
                }
                if ($user.Department -ne $Plan.Request.Department) { Record-Step 'Change department' { Set-ADUser -Identity $identity -Department $Plan.Request.Department -Server $s.Server -ErrorAction Stop } }
                foreach ($group in @($Plan.TargetGroups)) {
                    if ($group -notin @($user.Groups)) { Record-Step "Assign $group" { Add-ADGroupMember -Identity $groups[$group] -Members $identity -Server $s.Server -ErrorAction Stop } }
                }
            }
            'leaver' {
                if ($user.Enabled) { Record-Step 'Disable account' { Disable-ADAccount -Identity $identity -Server $s.Server -ErrorAction Stop } }
                foreach ($group in @($user.Groups)) { Record-Step "Remove $group" { Remove-ADGroupMember -Identity $groups[$group] -Members $identity -Confirm:$false -Server $s.Server -ErrorAction Stop } }
                if ($user.Location -ne 'Disabled') { Record-Step 'Move to Disabled OU' { Move-ADObject -Identity $identity -TargetPath $s.DisabledOU -Server $s.Server -ErrorAction Stop } }
            }
            default { throw 'Unsupported action.' }
        }
        $after = Get-LabADSnapshot -Requests @($Plan.Request)
        $remaining = @(New-LifecyclePlan @($Plan.Request) $after)
        if ($remaining[0].HasChanges) { throw 'Read-back did not match the requested account state. Review the journal.' }
        Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket 'Read-back state check' 'Completed'
    } catch {
        $failure = $_
        if ($created) {
            try { Disable-ADAccount -Identity $identity -Server $s.Server -ErrorAction Stop; Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket 'Disable after provisioning failure' 'Completed' }
            catch { Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket 'Disable after provisioning failure; manual review required' 'Failed' }
        }
        Add-LabJournal $JournalPath $Plan.SamAccountName $Plan.Ticket 'Operation stopped; inspect partial state' 'Failed'
        throw $failure
    }
}

function Reset-LabAccountAccess {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$SamAccountName, [Security.SecureString]$NewPassword, [switch]$UnlockOnly)
    Assert-LabSam $SamAccountName
    $s = Connect-LabDirectory
    $snapshot = Get-LabADSnapshot
    $users = @($snapshot.Users | Where-Object { $_.SamAccountName -eq $SamAccountName })
    if ($users.Count -ne 1 -or -not $users[0].Enabled -or $users[0].Location -ne 'Users' -or @($users[0].OtherGroups).Count) { throw 'Choose an enabled, scoped lab account with only department memberships.' }
    $action = 'Reset password, require change at next sign-in, and unlock'
    if ($UnlockOnly) { $action = 'Unlock account without changing its password' }
    if ($PSCmdlet.ShouldProcess($SamAccountName, $action)) {
        if (-not $UnlockOnly) {
            if ($null -eq $NewPassword) { throw 'Provide a SecureString password.' }
            Set-ADAccountPassword -Identity $users[0].Id -Reset -NewPassword $NewPassword -Server $s.Server -ErrorAction Stop
            Set-ADUser -Identity $users[0].Id -ChangePasswordAtLogon $true -Server $s.Server -ErrorAction Stop
        }
        Unlock-ADAccount -Identity $users[0].Id -Server $s.Server -ErrorAction Stop
        $result = Get-ADUser -Identity $users[0].Id -Server $s.Server -Properties LockedOut -ErrorAction Stop
        if ($result.LockedOut) { throw 'The account is still locked; investigate the source of repeated failed logons.' }
        [pscustomobject]@{ Account = $SamAccountName; LockedOut = $result.LockedOut; SignInTested = $false }
    }
}

Export-ModuleMember -Function Connect-LabDirectory, Initialize-LabDirectory, Get-LabADSnapshot, Invoke-LabADChange, Reset-LabAccountAccess
