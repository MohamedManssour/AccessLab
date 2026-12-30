# Verification — AccessLab 0.1.0

Prepared 29 December 2026. These are implementation checks, not claims that the learner has completed Windows administration exercises.

## GitHub Actions update - 29 December 2026

[The corrected workflow run](https://github.com/MohamedManssour/AccessLab/actions/runs/52652945882) passed on Ubuntu with PowerShell 7 and on Windows with Windows PowerShell 5.1. The Windows log records 51 passed tests and zero failures. The initial workflow used a shell expression that GitHub rejected; explicit Linux and Windows jobs corrected the configuration. Tests continue to use the practice backend and mocked AD commands, not a live domain.

## Environment and result

The dependency-free test runner was executed with **PowerShell 7.6.6 on Linux**: **51 tests passed, zero failed**. All supplied PowerShell scripts/modules parsed successfully in that runtime. No Pester or external PowerShell package is required to run these tests.

The original build environment did not provide Windows PowerShell 5.1. The published GitHub Actions workflow subsequently passed under Windows PowerShell 5.1 and Linux PowerShell, as recorded above.

## What the tests exercise

- CSV shape, row limits, duplicate accounts, required ticket references and allowed lifecycle fields.
- Validation of an entire batch before the first account write.
- Joiner/mover/leaver planning, repeated identical requests, conflicting existing accounts and disabled-account protection.
- Per-account state comparisons and unmanaged-group rejection.
- Demo file creation, replacement, lock ownership and persistent state across separate lifecycle script invocations.
- Accented employee names surviving saved UTF-8 state and a later script invocation. PowerShell source files include a UTF-8 BOM for Windows PowerShell 5.1 decoding; saved JSON reads specify UTF-8 explicitly.
- Preview and `-Apply -WhatIf` leaving account state unchanged while permitting local report generation.
- HTML escaping, spreadsheet formula neutralization and visible simulation labels.
- The full beginner demo: two joiners, a department move and an offboarding, followed by a four-operation summary.
- Real guard logic with **mocked AD reads**: domain mismatch, unmarked OU, nested department groups, an account outside scope, protected/service accounts and unexpected paths/primary groups.
- The live command adapter with **fake AD commands**: disabled-first onboarding, enable-last ordering, disable-first offboarding, unchanged requests, password reset/unlock, stale-state refusal and partial failures.
- A failed onboarding retaining a disabled account and a failure journal without a password.

Mocked commands verify control flow and arguments in this test environment. They do not establish compatibility with a running domain controller, actual policy behaviour, correct effective permissions or Windows sign-in results.

## Report browser checks

A generated simulated summary was opened in headless Chromium with Playwright. Checks confirmed:

- The simulation banner and four lifecycle operations were visible.
- The final totals were two accounts, one enabled and one disabled.
- Casey's final department was Finance.
- Desktop and 390-pixel layouts rendered with no horizontal document overflow; wide tables scroll within their own containers.
- Print styling hid the print button.
- No uncaught browser JavaScript errors were recorded.

Internal test reports, screenshots and disposable state files are not included in the archive as the learner's evidence. `Run-Demo.ps1` generates fresh, clearly labelled practice output.

## Not yet verified

- Execution on the user's Windows 10 Pro host, including its Hyper-V, processor and storage configuration.
- Actual VM creation, guest installation/activation, private networking or domain join.
- Live ActiveDirectory module behaviour against Windows Server 2025.
- Effective SMB/NTFS access, password policies, real account lockout, new sign-ins and existing-session handling.
- Multi-admin race conditions, production approval/identity controls, disaster recovery or enterprise scale.
- Entra/M365 integration or automatic SupportDesk ticket synchronization.

The script boundary is explicit, but it is not proof of production safety or an authorisation system. The Windows setup guide and permissions checklist provide the next verification stage inside the isolated training environment.
