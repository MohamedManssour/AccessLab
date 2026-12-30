#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Apply)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../src/AccessLab.AD.psm1') -Force
if (-not $Apply -or $WhatIfPreference) { Initialize-LabDirectory -WhatIf }
elseif ($PSCmdlet.ShouldProcess('DC01.supportlab.test', 'Initialize the dedicated AccessLab OU tree and groups')) { Initialize-LabDirectory -Confirm:$false }

