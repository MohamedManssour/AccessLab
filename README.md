# AccessLab

[![Checks](https://github.com/MohamedManssour/AccessLab/actions/workflows/check.yml/badge.svg)](https://github.com/MohamedManssour/AccessLab/actions/workflows/check.yml)

A PowerShell lab for employee onboarding, department changes and offboarding.

CSV requests become a preview of account and group changes. Applying a request produces a report and an operation journal. The default backend uses local JSON files, so the complete workflow can be practised without creating Windows accounts.

## What it covers

- Validate a batch of requests before making changes.
- Plan joiner, mover and leaver operations, linked to sample support-ticket references.
- Preview changes by default, with explicit `-Apply` and `-WhatIf` support.
- Handle repeated requests without creating duplicate accounts.
- Produce HTML, JSON and CSV reports, including partial-failure details.
- Use a separate Active Directory adapter inside a dedicated Windows lab.

The AD adapter is limited to the configured lab domain, marked organizational units and `lab.` users. It also includes scoped password-reset and unlock commands.

## Run the demo

Open a PowerShell terminal in the repository folder:

```powershell
.\scripts\Run-Demo.ps1
```

Open the final `report.html` path printed in the terminal. The demo creates two sample accounts, moves one to Finance and offboards the other. **It changes local practice files only.** It needs no VM or administrator access.

Windows PowerShell 5.1 is the target Windows runtime; PowerShell 7 can also run the practice mode. If downloaded scripts are blocked, see the execution-policy instructions in the [setup guide](docs/BUILD-AND-INTERVIEW-GUIDE.md).

## Follow a request

```powershell
# Preview the sample onboarding batch
.\scripts\Invoke-Lifecycle.ps1 -RequestFile .\samples\01-joiners.csv

# Apply it to the default local practice state
.\scripts\Invoke-Lifecycle.ps1 -RequestFile .\samples\01-joiners.csv -Apply
```

Review the planned changes before applying them. Each run keeps a journal and reports under `data/`, which is excluded from Git.

## Project structure

| Path | Purpose |
| --- | --- |
| `src/AccessLab.Core.psm1` | Validation, change planning, practice state and reports |
| `src/AccessLab.AD.psm1` | Scoped Active Directory commands |
| `scripts/` | Demo, lifecycle, reporting and optional VM setup commands |
| `samples/` | Fictional onboarding, transfer and offboarding requests |
| `tests/` | Functional tests and mocked AD checks |
| `docs/` | Windows lab setup, permissions checks and walkthroughs |

## Checks and Windows lab

```powershell
.\tests\Run-Tests.ps1
```

The test runner requires no Pester installation. Development checks cover the local workflow and the AD adapter using mocked commands. They do not establish that a real domain, workstation sign-in or file-share permissions work.

- [Verification record](docs/VERIFICATION.md)
- [Windows and Hyper-V lab setup](docs/02-WINDOWS-LAB.md)
- [Permissions and sign-in checks](docs/03-PERMISSIONS-AND-TESTS.md)
- [Build walkthrough](docs/BUILD-AND-INTERVIEW-GUIDE.md)

## Scope

This is a personal learning project developed with AI assistance. The live AD setup remains a separate verification stage. Reports show direct lab-group membership, not effective file access or the end of existing sessions. There is no M365 connection, approval service or automatic synchronization with SupportDesk. Use fictional accounts in an isolated lab.

Version 0.1.0. See [changes](CHANGELOG.md).
