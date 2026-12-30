#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Run this read-only check on your Windows host.' }
$computer = Get-CimInstance Win32_ComputerSystem
$cpu = @(Get-CimInstance Win32_Processor)
$os = Get-CimInstance Win32_OperatingSystem
$edition = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID
$hyperV = 'Unavailable - run from an elevated Windows PowerShell for the feature check'
try { $hyperV = [string](Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All).State } catch {}
[pscustomobject]@{
    Windows = $os.Caption; Edition = $edition; RAM_GB = [math]::Round($computer.TotalPhysicalMemory / 1GB, 1)
    CPU = ($cpu.Name -join '; '); LogicalProcessors = $computer.NumberOfLogicalProcessors
    VirtualizationFirmwareEnabled = ($cpu.VirtualizationFirmwareEnabled -join ', ')
    SLAT = ($cpu.SecondLevelAddressTranslationExtensions -join ', ')
    HypervisorPresent = $computer.HypervisorPresent; HyperVFeature = $hyperV
} | Format-List
Get-PSDrive -PSProvider FileSystem | Select-Object Name, @{Name = 'FreeGB'; Expression = { [math]::Round($_.Free / 1GB, 1) }} | Format-Table
Write-Host 'Suggested allocation for your 32 GB host: DC01 6 GB, WS01 8 GB; two virtual CPUs each.'
Write-Host 'Also check Windows 11 processor eligibility. This script reports hardware; it does not certify Windows 11 compatibility.'
Write-Host 'No feature, network or account settings were changed.'

