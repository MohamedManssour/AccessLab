# Build the Windows lab on your computer

These steps are for your **32 GB RAM / Windows 10 Pro** host. They create a training environment; they do not establish that the live lab has already been installed or tested on your computer.

## 1. Check the host

Run `scripts/Test-HostReadiness.ps1` in Windows PowerShell on your normal PC. Read its RAM, processor, virtualization and Hyper-V results. If the feature check requires elevation, repeat that read-only check in an administrator terminal.

You need hardware virtualization enabled in firmware, the Hyper-V feature, enough free storage, and a processor compatible with the guest operating systems. Plan roughly **220 GB free** for two 100 GB dynamic disks, installers and growth; this is a practical allowance, not a Microsoft minimum. Store the VMs on a local NTFS drive with adequate room, not inside the project ZIP or a cloud-synced folder.

Windows 10 Pro supports Hyper-V. Its standard support ended on 14 October 2025; check the current support coverage of your host or use a supported Windows release. The lab does not extend the host's support lifecycle. See the Microsoft references in SOURCES.md.

## 2. Enable Hyper-V

On the **host**, open **Turn Windows features on or off**, enable **Hyper-V**, and restart when requested. Hyper-V is a Windows feature; there is no separate installer to fetch. If it cannot be enabled, check `systeminfo.exe` and firmware virtualization before continuing. Keep your normal PC outside the training domain.

## 3. Download the guest installers

Use Microsoft's Evaluation Center:

- [Windows Server 2025 evaluation](https://www.microsoft.com/en-us/evalcenter/evaluate-windows-server-2025) — 180 days; activate the evaluation over the internet within its first 10 days.
- [Windows 11 Enterprise evaluation](https://www.microsoft.com/en-us/evalcenter/evaluate-windows-11-enterprise) — 90 days.

Choose x64 ISO media that matches your hardware. The trial periods are different; track both installation dates. Registration may be required. Do not purchase a cloud subscription for this local lab. The ISO files and operating-system licenses are not included in the project ZIP.

## 4. Create the VM shells

The suggested layout leaves 18 GB of your 32 GB for the host and other work:

| Hyper-V VM name | Guest computer name | RAM  | Virtual CPUs | Dynamic disk |
| --------------- | ------------------- | ---- | ------------ | ------------ |
| AL-DC01         | DC01                | 6 GB | 2            | 100 GB       |
| AL-WS01         | WS01                | 8 GB | 2            | 100 GB       |

Both use Generation 2, Secure Boot and virtual TPM. Windows 11's host-processor compatibility still applies; do not bypass its requirements. The supplied script creates a **private** virtual switch so the final lab network contains the two VMs only.

In an **administrator Windows PowerShell terminal on the host**, from the project folder, substitute the real downloaded ISO paths and your chosen storage drive:

```powershell
.\scripts\New-LabVMs.ps1 -ServerIso 'H:\ISOs\server-evaluation.iso' -ClientIso 'H:\ISOs\windows11-evaluation.iso' -VMRoot 'H:\AccessLabVMs'
```

This previews and validates the inputs. Review the output, then run the same command with `-Apply`. The script creates new VM shells only and leaves them turned off. It refuses existing VM names or target folders. If a VM creation step fails partway, inspect Hyper-V Manager and the target folders; it does not delete partial VMs automatically.

You can also create the VMs manually in Hyper-V Manager using the table. For a Generation 2 VM, use the Security settings for Secure Boot and TPM. Do not replace your host's Windows installation with either ISO.

## 5. Install and patch the guest operating systems

Before installing, temporarily connect each VM's **single network adapter** to Hyper-V's **Default Switch** using VM Settings. This allows installation, activation and updates. Do not add a second adapter to the future domain controller.

Start AL-DC01 through Hyper-V Manager, connect to its console and boot from the attached ISO. Select **Windows Server 2025 Standard Evaluation (Desktop Experience)** so you have the graphical management tools. Install to its virtual disk, set a unique local administrator password, complete activation and Windows Update, and rename the guest computer **DC01**. Restart the guest.

Install Windows 11 Enterprise in AL-WS01 and complete Microsoft's setup/activation prompts. Create a separate local lab administrator where the installation flow permits it; keep those credentials available for recovery. Rename the guest **WS01**, update it and restart. Windows edition and OOBE screens can vary; follow the legitimate choices shown by your installer.

If a VM says no operating system was found, confirm the ISO is attached, the DVD is first in firmware boot order and you pressed a key when the ISO requested it. If Windows 11 rejects the hardware, review Generation 2, Secure Boot, TPM, RAM, CPUs and host processor eligibility.

Shut down both guests. Switch their single adapters back to **AccessLab-Private**, then start them. This final private network has no internet or host route. Later update windows require a deliberate temporary network change; do not leave an internet adapter attached to DC01 while learning domain networking.

## 6. Give the guests fixed private addresses

Inside each guest, open the Ethernet adapter's IPv4 properties. Use:

| Guest | Address    | Subnet mask   | Gateway | Preferred DNS |
| ----- | ---------- | ------------- | ------- | ------------- |
| DC01  | 10.77.0.10 | 255.255.255.0 | blank   | 10.77.0.10    |
| WS01  | 10.77.0.20 | 255.255.255.0 | blank   | 10.77.0.10    |

These settings belong to the VM adapters, **not your host's Wi-Fi or Ethernet adapter**. The private switch isolates this subnet. No DHCP server is configured, so leaving a guest on automatic addressing will not give it this intended address.

DNS on DC01 is installed in the next step. WS01 must use that DNS server to find the domain. Do not add a public DNS server as an alternate for this exercise. Internet browsing is not expected on the isolated network.

## 7. Create the training domain on DC01

Inside **DC01**, sign in as its local administrator:

1. Open **Server Manager → Add roles and features**.
2. Select the local server and add **Active Directory Domain Services**, including management tools.
3. After installation, use the notification flag to **Promote this server to a domain controller**.
4. Choose **Add a new forest** and enter exactly **supportlab.test**.
5. Keep DNS selected and set a unique Directory Services Restore Mode password. Store it privately. Keep the functional levels offered for your chosen server version.
6. Use **SUPPORTLAB** as the NetBIOS name. Keep the default database/log/SYSVOL locations for this small lab.
7. Review the prerequisite check. A DNS-delegation warning is expected for a new isolated test namespace with no parent DNS delegation; other errors still need investigation.
8. Complete installation and allow the guest to restart. Sign in as **SUPPORTLAB\Administrator**.

This is a new forest inside a disposable lab VM. Do not run a domain-promotion wizard on your everyday host or an existing company server.

On DC01, check:

```powershell
Get-ADDomain | Select-Object DNSRoot, NetBIOSName
Resolve-DnsName DC01.supportlab.test
Get-Service ADWS, DNS, Netlogon
```

Expected domain: supportlab.test; expected host address: 10.77.0.10. Investigate services that are stopped before using the scripts.

## 8. Join the employee workstation

Inside **WS01**, confirm its DNS server is 10.77.0.10. Test:

```powershell
Resolve-DnsName DC01.supportlab.test
Test-NetConnection DC01.supportlab.test -Port 389
```

Open `sysdm.cpl`, select **Computer Name → Change**, choose **Domain**, enter **supportlab.test**, and supply the lab administrator credentials. Restart WS01 after the domain-join confirmation. On its sign-in screen, **Other user** allows a domain account such as `SUPPORTLAB\lab.casey` after it is created.

A TCP check alone does not prove a successful domain join. If joining fails, check the virtual switch, IPv4/DNS settings, date/time, the domain name and the relevant error message. Keep the firewall enabled and investigate the actual service or rule needed.

## 9. Transfer the project into DC01

Copy the reviewed `accesslab` folder into DC01. One built-in route is Hyper-V guest file copy. On the host, inspect `Get-VMIntegrationService -VMName AL-DC01`; if **Guest Service Interface** is available, enable that named integration service. `Copy-VMFile` can then copy a file into the guest without opening a network share. For example, copy the project ZIP to `C:\Lab\AccessLab.zip`, then extract it inside the guest. If the guest service is unavailable, use a supported file-transfer method you already have; do not expose an administrative share publicly.

For the English guest setup above, run these on the **host** in an administrator terminal, substituting your actual ZIP location:

```powershell
Enable-VMIntegrationService -VMName AL-DC01 -Name 'Guest Service Interface'
Copy-VMFile -Name AL-DC01 -SourcePath 'H:\Downloads\AccessLab-Identity-and-Access-Lab.zip' -DestinationPath 'C:\Lab\AccessLab.zip' -FileSource Host -CreateFullPath
```

DC01 must be running with its guest service available. This copies one ZIP; it does not install or run it. Inside DC01, extract that ZIP and open its `accesslab` directory.

From the project folder **inside DC01**, open an elevated Windows PowerShell terminal:

```powershell
.\scripts\Initialize-Directory.ps1
.\scripts\Initialize-Directory.ps1 -Apply
```

The first previews. The second creates the marked AccessLab OU, its Users/Groups/Disabled children and three department security groups. Open **Active Directory Users and Computers** (`dsa.msc`) and inspect them. No employees are created by this initialization.

## 10. Create one account manually

In **AccessLab → Users**, create `lab.manual` with fictional first/last names and require a password change at next sign-in. Use **lab.manual** as its full object name (CN) as well as its account name; the live adapter deliberately expects this naming convention. In its properties set Department to Sales, and add AL-Sales through Member Of. Keep it out of privileged groups.

Sign in to WS01 as this user and change the temporary password. Record the result. Keep `lab.manual` separate from the sample CSV employees. Its default Domain Users primary group is expected and is not one of the three managed department groups.

## 11. Run the live joiners, then the access exercises

Inside DC01, preview the joiner CSV:

```powershell
.\scripts\Invoke-Lifecycle.ps1 -Mode ActiveDirectory -RequestFile .\samples\01-joiners.csv
```

Review the plans. Apply by adding `-Apply`. Enter a different temporary password for each new employee when prompted. Passwords must meet the domain policy; weak passwords may leave a disabled partial account requiring manual review.

Inspect each account in the directory console and open the generated report. Then follow **03-PERMISSIONS-AND-TESTS.md** for folder configuration, workstation checks, the move and the departure. Complete your evidence log with what actually happened.

## 12. Reset/unlock practice

While Casey remains an enabled lab user, preview and then apply:

```powershell
.\scripts\Reset-LabPassword.ps1 -SamAccountName lab.casey
.\scripts\Reset-LabPassword.ps1 -SamAccountName lab.casey -Apply
```

The applied command prompts for a temporary password, requires a change at next sign-in and unlocks the account. Test a new sign-in from WS01. Use `-UnlockOnly` to avoid changing the password when practising an actual lockout.

A lockout occurs only if the domain has an applicable lockout policy. Do not report a successful lockout exercise unless the account was actually locked. Creating and testing a dedicated fine-grained password/lockout policy is an optional later exercise.

## Recoverable lab habits

Keep the CSV, reports and your notes. Avoid repeatedly rolling only one domain machine back to an old checkpoint: the workstation's machine-account state may no longer match the domain. If you reset this disposable environment, restore a consistent lab state or rebuild the pair and rejoin WS01. Checkpoints are not a production domain-backup strategy.
