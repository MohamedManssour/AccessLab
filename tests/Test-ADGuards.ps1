# Mock only external AD reads and the Windows prerequisite. Exercise the real guards.
$guards = Import-Module (Join-Path $root 'src/AccessLab.AD.psm1') -Force -PassThru
& $guards {
    function script:Import-LabADPrerequisites {}
    function script:Get-ADDomain {
        [CmdletBinding()]param($Server)
        [pscustomobject]@{ DNSRoot = $script:GuardDomain; DistinguishedName = 'DC=supportlab,DC=test' }
    }
    function script:Get-ADOrganizationalUnit {
        [CmdletBinding()]param($Filter, $Server, $Properties)
        [pscustomobject]@{ Description = $script:GuardMarker }
    }
    function script:Get-ADGroup {
        [CmdletBinding()]param($Filter, $Server, $Properties)
        $name = ($Filter -split "'")[1]
        [pscustomobject]@{
            DistinguishedName = "CN=$name,OU=Groups,OU=AccessLab,DC=supportlab,DC=test"
            Description = (Get-LabSettings).Marker; GroupCategory = 'Security'; GroupScope = 'Global'; MemberOf = $script:GuardParentGroups
        }
    }
    function script:Get-ADUser {
        [CmdletBinding()]param($Filter, $LDAPFilter, $SearchBase, $Server, $Properties)
        if ($Filter -and $script:GuardOutside) { return [pscustomobject]@{ DistinguishedName = 'CN=lab.guard,OU=Outside,DC=supportlab,DC=test' } }
        $script:GuardUser
    }
}
function Reset-Guards {
    & $guards {
        $script:GuardDomain = 'supportlab.test'; $script:GuardMarker = (Get-LabSettings).Marker
        $script:GuardParentGroups = $null; $script:GuardOutside = $false
        $script:GuardUser = [pscustomobject]@{
            ObjectGUID = [guid]::NewGuid(); SamAccountName = 'lab.guard'; DistinguishedName = 'CN=lab.guard,OU=Users,OU=AccessLab,DC=supportlab,DC=test'
            GivenName = 'Guard'; Surname = 'Test'; Department = 'Sales'; Enabled = $true
            MemberOf = @('CN=AL-Sales,OU=Groups,OU=AccessLab,DC=supportlab,DC=test')
            adminCount = $null; primaryGroupID = 513; servicePrincipalName = $null
        }
    }
}
Test 'AD guards accept a correctly scoped read and empty optional AD properties' {
    Reset-Guards; $state = Get-LabADSnapshot
    Assert-Equal @($state.Users).Count 1; Assert-Equal $state.Users[0].Groups[0] 'AL-Sales'
}
Test 'AD guard refuses the wrong connected domain' {
    Reset-Guards; & $guards { $script:GuardDomain = 'production.example' }
    Assert-Throws { Get-LabADSnapshot } 'does not match'
}
Test 'AD guard refuses an unmarked existing root OU' {
    Reset-Guards; & $guards { $script:GuardMarker = 'Unrelated directory' }
    Assert-Throws { Get-LabADSnapshot } 'without the expected training marker'
}
Test 'AD guard refuses department groups nested in any other group' {
    Reset-Guards; & $guards { $script:GuardParentGroups = @('CN=Parent,DC=supportlab,DC=test') }
    Assert-Throws { Get-LabADSnapshot } 'belongs to another group'
}
Test 'AD guard catches a requested account outside the lab OU' {
    Reset-Guards; & $guards { $script:GuardOutside = $true }
    Assert-Throws { Get-LabADSnapshot -Requests @([pscustomobject]@{ SamAccountName = 'lab.guard' }) } 'outside the lab'
}
Test 'AD guard rejects protected and service accounts' {
    Reset-Guards; & $guards { $script:GuardUser.adminCount = 1 }
    Assert-Throws { Get-LabADSnapshot } 'Protected or service account'
    Reset-Guards; & $guards { $script:GuardUser.servicePrincipalName = @('HTTP/training') }
    Assert-Throws { Get-LabADSnapshot } 'Protected or service account'
}
Test 'AD guard rejects unexpected primary groups and account paths' {
    Reset-Guards; & $guards { $script:GuardUser.primaryGroupID = 512 }
    Assert-Throws { Get-LabADSnapshot } 'Protected or service account'
    Reset-Guards; & $guards { $script:GuardUser.DistinguishedName = 'CN=lab.guard,OU=Other,OU=AccessLab,DC=supportlab,DC=test' }
    Assert-Throws { Get-LabADSnapshot } 'Unexpected account path'
}
Test 'AD read preserves unmanaged memberships for the planner to reject' {
    Reset-Guards; & $guards { $script:GuardUser.MemberOf += 'CN=ExternalAccess,DC=supportlab,DC=test' }
    $state = Get-LabADSnapshot
    Assert-Equal @($state.Users[0].OtherGroups).Count 1
}
