#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param([Parameter(Mandatory)][string]$SamAccountName, [switch]$UnlockOnly, [switch]$Apply)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../src/AccessLab.AD.psm1') -Force
if (-not $Apply -or $WhatIfPreference) { Reset-LabAccountAccess -SamAccountName $SamAccountName -UnlockOnly:$UnlockOnly -WhatIf }
elseif ($PSCmdlet.ShouldProcess($SamAccountName, 'Reset/unlock this scoped training account')) {
    $password = $null
    try {
        if (-not $UnlockOnly) { $password = Read-Host 'New temporary password (not logged)' -AsSecureString }
        Reset-LabAccountAccess -SamAccountName $SamAccountName -NewPassword $password -UnlockOnly:$UnlockOnly -Confirm:$false
    } finally { if ($null -ne $password) { $password.Dispose() } }
}

