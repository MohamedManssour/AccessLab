#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess)]
param([Parameter(Mandatory)][string]$ServerIso, [Parameter(Mandatory)][string]$ClientIso, [string]$VMRoot = 'C:\AccessLabVMs', [switch]$Apply)
$ErrorActionPreference = 'Stop'
Import-Module Hyper-V -ErrorAction Stop
foreach ($iso in @($ServerIso, $ClientIso)) {
    if (-not (Test-Path -LiteralPath $iso -PathType Leaf) -or [IO.Path]::GetExtension($iso) -ne '.iso') { throw 'Provide paths to the two official evaluation ISO files you downloaded.' }
}
$VMRoot = [IO.Path]::GetFullPath($VMRoot)
$specs = @(
    @{ Name = 'AL-DC01'; Memory = 6GB; Iso = (Resolve-Path -LiteralPath $ServerIso).ProviderPath },
    @{ Name = 'AL-WS01'; Memory = 8GB; Iso = (Resolve-Path -LiteralPath $ClientIso).ProviderPath }
)
foreach ($spec in $specs) {
    if (Get-VM -Name $spec.Name -ErrorAction SilentlyContinue) { throw "VM $($spec.Name) already exists. No existing VM will be replaced." }
    if (Test-Path -LiteralPath (Join-Path $VMRoot $spec.Name)) { throw "The target folder for $($spec.Name) already exists. Inspect it before choosing an empty VMRoot." }
}
$switch = Get-VMSwitch -Name 'AccessLab-Private' -ErrorAction SilentlyContinue
if ($switch -and $switch.SwitchType -ne 'Private') { throw 'AccessLab-Private exists but is not a private switch.' }
$description = "Create AL-DC01 (6 GB) and AL-WS01 (8 GB), two CPUs and a 100 GB dynamic disk each, on a private virtual switch. VMs remain off."
if (-not $Apply) { Write-Host "PREVIEW: $description"; return }
if ($PSCmdlet.ShouldProcess($VMRoot, $description)) {
    if (-not $switch) { $null = New-VMSwitch -Name 'AccessLab-Private' -SwitchType Private }
    foreach ($spec in $specs) {
        $folder = Join-Path $VMRoot $spec.Name
        $null = New-Item -ItemType Directory -Path $folder
        $null = New-VM -Name $spec.Name -Generation 2 -MemoryStartupBytes $spec.Memory -NewVHDPath (Join-Path $folder 'system.vhdx') -NewVHDSizeBytes 100GB -Path $folder -SwitchName 'AccessLab-Private'
        Set-VMProcessor -VMName $spec.Name -Count 2
        Set-VMMemory -VMName $spec.Name -DynamicMemoryEnabled $false
        Set-VM -Name $spec.Name -AutomaticStartAction Nothing
        Set-VMKeyProtector -VMName $spec.Name -NewLocalKeyProtector
        Enable-VMTPM -VMName $spec.Name
        Add-VMDvdDrive -VMName $spec.Name -Path $spec.Iso
        $dvd = Get-VMDvdDrive -VMName $spec.Name
        Set-VMFirmware -VMName $spec.Name -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows -FirstBootDevice $dvd
    }
    Get-VM -Name 'AL-DC01', 'AL-WS01' | Select-Object Name, State, Generation, MemoryStartup
    Write-Host 'VM shells created. Install the guest operating systems using docs/02-WINDOWS-LAB.md.'
}
