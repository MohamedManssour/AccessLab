# Dot-sourced by Run-Tests.ps1. These are command-adapter tests with fake AD cmdlets,
# not live directory integration tests. No ActiveDirectory module is imported.
$adapter = Import-Module (Join-Path $root 'src/AccessLab.AD.psm1') -Force -PassThru
& $adapter {
    function script:Connect-LabDirectory { Get-LabSettings }
    function script:Get-LabGroupMap {
        param($Settings, [switch]$AllowMissing)
        $map = @{}; foreach ($g in $Settings.Groups.Values) { $map[$g] = "CN=$g,$($Settings.GroupsOU)" }; $map
    }
    function script:Get-LabADSnapshot { param([object[]]$Requests = @()); $script:FakeSnapshot }
    function script:Find-FakeUser($Id) { @($script:FakeSnapshot.Users | Where-Object Id -eq $Id)[0] }
    function script:New-ADUser {
        [CmdletBinding()]
        param($Name, $SamAccountName, $UserPrincipalName, $GivenName, $Surname, $DisplayName, $Department, $Description, $Path, $Enabled, $Server, [switch]$PassThru)
        $script:Calls.Add('Create:' + $Enabled)
        if ($Server -ne 'DC01.supportlab.test') { throw 'Wrong server routing.' }
        $id = [guid]::NewGuid()
        $script:FakeSnapshot.Users = @($script:FakeSnapshot.Users) + [pscustomobject]@{ Id = $id.ToString(); SamAccountName = $SamAccountName; GivenName = $GivenName; Surname = $Surname; Department = $Department; Enabled = [bool]$Enabled; Location = 'Users'; Groups = @(); OtherGroups = @() }
        [pscustomobject]@{ ObjectGUID = $id }
    }
    function script:Set-ADAccountPassword {
        [CmdletBinding()]param($Identity, [switch]$Reset, [Security.SecureString]$NewPassword, $Server)
        if ($null -eq $NewPassword) { throw 'Password missing.' }; $script:Calls.Add('Password')
    }
    function script:Set-ADUser {
        [CmdletBinding()]param($Identity, $Department, $ChangePasswordAtLogon, $PasswordNeverExpires, $Server)
        if ($PSBoundParameters.ContainsKey('Department')) { (Find-FakeUser $Identity).Department = $Department; $script:Calls.Add('Department') }
        else { $script:Calls.Add('RequireChange') }
    }
    function script:Add-ADGroupMember {
        [CmdletBinding()]param($Identity, $Members, $Server)
        $group = ($Identity -split ',')[0].Substring(3); $script:Calls.Add('Add:' + $group)
        if ($script:FailAdd) { throw 'Injected group write failure.' }
        $user = Find-FakeUser $Members; $user.Groups = @($user.Groups) + $group
    }
    function script:Remove-ADGroupMember {
        [CmdletBinding(SupportsShouldProcess)]param($Identity, $Members, $Server)
        $group = ($Identity -split ',')[0].Substring(3); $script:Calls.Add('Remove:' + $group)
        $user = Find-FakeUser $Members; $user.Groups = @($user.Groups | Where-Object { $_ -ne $group })
    }
    function script:Enable-ADAccount {
        [CmdletBinding()]param($Identity, $Server)
        $script:Calls.Add('Enable'); (Find-FakeUser $Identity).Enabled = $true
    }
    function script:Disable-ADAccount {
        [CmdletBinding()]param($Identity, $Server)
        $script:Calls.Add('Disable'); (Find-FakeUser $Identity).Enabled = $false
    }
    function script:Move-ADObject {
        [CmdletBinding()]param($Identity, $TargetPath, $Server)
        $script:Calls.Add('Move'); (Find-FakeUser $Identity).Location = 'Disabled'
    }
    function script:Unlock-ADAccount {
        [CmdletBinding()]param($Identity, $Server)
        $script:Calls.Add('Unlock')
    }
    function script:Get-ADUser {
        [CmdletBinding()]param($Identity, $Server, $Properties)
        [pscustomobject]@{ LockedOut = $false }
    }
}
function Reset-Adapter($State) {
    $State.Source = 'ActiveDirectory'
    & $adapter { param($Value); $script:FakeSnapshot = $Value; $script:Calls = New-Object 'System.Collections.Generic.List[string]'; $script:FailAdd = $false } $State
}
function Adapter-Calls { & $adapter { $script:Calls -join ',' } }
$secure = ConvertTo-SecureString 'Fictional-test-password-123!' -AsPlainText -Force
try {
    Test 'mocked AD joiner is disabled first and enabled only after group/password work' {
        $state = New-DemoSnapshot; Reset-Adapter $state
        $plan = @(New-LifecyclePlan $joiners $state)[0]
        Invoke-LabADChange $plan -TemporaryPassword $secure -JournalPath (Join-Path $temp 'ad-joiner.jsonl')
        Assert-Equal (Adapter-Calls) 'Create:False,Password,RequireChange,Add:AL-IT,Enable'
        Assert-True $state.Users[0].Enabled
    }
    Test 'mocked AD repeated joiner performs no writes or password reset' {
        $state = Populated-Snapshot; Reset-Adapter $state
        $plan = @(New-LifecyclePlan $joiners $state)[0]
        Invoke-LabADChange $plan -JournalPath (Join-Path $temp 'ad-nochange.jsonl')
        Assert-Equal (Adapter-Calls) ''
    }
    Test 'mocked AD WhatIf performs no writes and needs no password' {
        $state = New-DemoSnapshot; Reset-Adapter $state; $plan = @(New-LifecyclePlan $joiners $state)[0]
        Invoke-LabADChange $plan -JournalPath (Join-Path $temp 'ad-whatif.jsonl') -WhatIf
        Assert-Equal (Adapter-Calls) ''; Assert-Equal @($state.Users).Count 0
    }
    Test 'mocked AD provisioning failure leaves a disabled record and failed journal' {
        $state = New-DemoSnapshot; Reset-Adapter $state; $plan = @(New-LifecyclePlan $joiners $state)[0]
        & $adapter { $script:FailAdd = $true }
        $journal = Join-Path $temp 'ad-failure.jsonl'
        Assert-Throws { Invoke-LabADChange $plan -TemporaryPassword $secure -JournalPath $journal } 'Injected'
        Assert-Equal $state.Users[0].Enabled $false; Assert-True ((Adapter-Calls) -notmatch ',Enable')
        Assert-True ((Get-Content $journal -Encoding UTF8 -Raw) -match '"Status":"Failed"')
        Assert-True ((Get-Content $journal -Encoding UTF8 -Raw) -notmatch 'Fictional-test-password')
    }
    Test 'mocked AD mover removes the previous department before granting the new one' {
        $state = Populated-Snapshot; Reset-Adapter $state; $plan = @(New-LifecyclePlan $movers $state)[0]
        Invoke-LabADChange $plan -JournalPath (Join-Path $temp 'ad-mover.jsonl')
        Assert-Equal (Adapter-Calls) 'Remove:AL-Sales,Department,Add:AL-Finance'
    }
    Test 'mocked AD leaver is disabled before group removal and retained in Disabled OU' {
        $state = Populated-Snapshot; Reset-Adapter $state; $plan = @(New-LifecyclePlan $leavers $state)[0]
        Invoke-LabADChange $plan -JournalPath (Join-Path $temp 'ad-leaver.jsonl')
        Assert-Equal (Adapter-Calls) 'Disable,Remove:AL-IT,Move'; Assert-Equal @($state.Users).Count 2
    }
    Test 'mocked AD stale state stops before any directory writes' {
        $state = Populated-Snapshot; Reset-Adapter $state; $plan = @(New-LifecyclePlan $movers $state)[0]
        $state.Users[1].Department = 'IT'
        Assert-Throws { Invoke-LabADChange $plan -JournalPath (Join-Path $temp 'ad-stale.jsonl') } 'changed after planning'
        Assert-Equal (Adapter-Calls) ''
    }
    Test 'mocked AD failed mover exposes partial state for review' {
        $state = Populated-Snapshot; Reset-Adapter $state; $plan = @(New-LifecyclePlan $movers $state)[0]
        & $adapter { $script:FailAdd = $true }
        Assert-Throws { Invoke-LabADChange $plan -JournalPath (Join-Path $temp 'ad-movefail.jsonl') } 'Injected'
        Assert-Equal @($state.Users[1].Groups).Count 0; Assert-Equal $state.Users[1].Department 'Finance'
    }
    Test 'mocked AD password reset requires a new password then change-on-sign-in and unlock' {
        Reset-Adapter (Populated-Snapshot)
        $result = Reset-LabAccountAccess -SamAccountName lab.casey -NewPassword $secure
        Assert-Equal (Adapter-Calls) 'Password,RequireChange,Unlock'; Assert-Equal $result.SignInTested $false
    }
    Test 'mocked AD unlock-only makes no password change' {
        Reset-Adapter (Populated-Snapshot)
        $null = Reset-LabAccountAccess -SamAccountName lab.casey -UnlockOnly
        Assert-Equal (Adapter-Calls) 'Unlock'
    }
    Test 'mocked AD password recovery refuses departed accounts' {
        $state = Populated-Snapshot; $state.Users[1].Enabled = $false; Reset-Adapter $state
        Assert-Throws { Reset-LabAccountAccess -SamAccountName lab.casey -NewPassword $secure } 'enabled, scoped'
        Assert-Equal (Adapter-Calls) ''
    }
} finally { $secure.Dispose() }
