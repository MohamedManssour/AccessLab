# AccessLab — Build and Interview Guide

Version 0.1 · Prepared 29 December 2026 · For a 32 GB RAM, Windows 10 Pro host.

## 1. What you are building

Imagine a small company with Sales, Finance and IT departments. Someone joins, changes jobs or leaves. IT must make the correct account change, give only the intended access, record the request and check the result.

AccessLab provides a repeatable workflow for those tasks. SupportDesk is where you can record the request, your reasoning and the outcome. This project manages the account side. The link between them is a ticket reference you type into a CSV; no API integration is claimed.

There are two distinct environments:

| Mode            | What changes                                               | What it proves                                                         |
| --------------- | ---------------------------------------------------------- | ---------------------------------------------------------------------- |
| Demo            | Fictional account records in a JSON file                   | Validation, planning, repeat runs, reporting and the workflow's logic  |
| ActiveDirectory | Real training accounts inside your isolated Windows domain | Actual directory administration, once you run and verify it on Windows |

The supplied demo cannot prove that an employee can sign in or open a file. You will test those actions on the Windows workstation VM.

## 2. Run something before learning all the code

1. Extract the ZIP using **Extract All**. Open the inner `accesslab` folder in VS Code.
2. Select **Terminal → New Terminal**, with PowerShell as the shell.
3. Run:

```powershell
.\scripts\Run-Demo.ps1
```

4. Open the final `report.html` file printed in the terminal. You can paste its full path into a browser's address bar or find it through File Explorer.
5. Find two employees: Casey is enabled in Finance; Riley is disabled with no department groups.
6. In the same output folder, inspect `report.json` and `accounts.csv`. Each is labelled Demo.

Each demo run uses a new timestamped folder under `data/demos`. It does not overwrite an earlier run. The first report is a preview with zero accounts; later reports show each saved stage.

**If scripts are blocked:** first read the scripts. On your own computer, right-click the downloaded ZIP, choose Properties and Unblock if shown, then extract again. Alternatively, unblock only the reviewed `.ps1` and `.psm1` files. In the same PowerShell terminal, a session-only policy can be selected with `Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned`; then run the script again. This does not override an organisation's Group Policy. Do not change a school or employer's managed policy.

You do not need Java, Rust, Node.js or npm for AccessLab. Keep Java for your coursework. Learn the small amount of PowerShell used in each exercise as you go.

## 3. Understand the input

Open `samples/01-joiners.csv`:

```csv
Action,SamAccountName,GivenName,Surname,Department,Ticket
joiner,lab.riley,Riley,Patel,IT,SD-1001
joiner,lab.casey,Casey,Wong,Sales,SD-1002
```

`SamAccountName` is the Windows account name. This lab requires a `lab.` prefix to reduce accidental targeting. `Department` determines one of three groups: AL-Sales, AL-Finance or AL-IT. `Ticket` records why the operation was requested; it is not an approval check or a verified ticket lookup.

Passwords are never CSV fields. Live onboarding asks for a different temporary password for each new user using a masked prompt. The scripts do not write those passwords into the plan, journal or report. Demo mode stores no passwords at all.

A mover supplies an account, new department and ticket; names stay empty. A leaver supplies an account and ticket; names and department stay empty. Only one request per account is allowed in a batch. Use separate CSV files for consecutive lifecycle stages.

## 4. Preview and apply yourself

Unlike `Run-Demo.ps1`, the following commands use the persistent default state file `data/demo-state.json`:

```powershell
.\scripts\Invoke-Lifecycle.ps1 -RequestFile .\samples\01-joiners.csv
.\scripts\Invoke-Lifecycle.ps1 -RequestFile .\samples\01-joiners.csv -Apply -WhatIf
.\scripts\Invoke-Lifecycle.ps1 -RequestFile .\samples\01-joiners.csv -Apply
.\scripts\Invoke-Lifecycle.ps1 -RequestFile .\samples\01-joiners.csv -Apply
```

The first two runs create reports but no accounts. The third creates two fictional records. The fourth reports **NoChange**, because their state already matches. A repeated identical request does not reset passwords. If you run the joiner file again after moving or disabling these employees, the original requested state no longer matches; the script refuses to take over or re-enable the accounts.

Now run the mover and leaver files with `-Apply`. Open the reports and confirm the exact group changes. To start another experiment without deleting evidence, supply a new `-StatePath .\data\experiment-2.json`.

## 5. How it was built, step by step

1. **Define the boundary.** A fixed training domain, a marked OU tree, three department groups and prefixed users make the intended target explicit. The toolkit is not a general-purpose production provisioning service.
2. **Validate the CSV.** `Read-LifecycleCsv` rejects unknown columns, passwords, missing tickets, unsupported actions, duplicate accounts and invalid departments. The whole batch is validated before the first write.
3. **Read current state.** The demo reads a JSON file; the AD adapter reads the specified domain controller. Both return the same account shape so planning is separate from storage.
4. **Compare current and desired state.** `New-LifecyclePlan` lists only the required changes. A joiner with a conflicting existing account stops. A mover cannot re-enable a leaver. Unmanaged group memberships require manual review.
5. **Preview before applying.** The entry script defaults to preview. `-Apply` allows execution; `-WhatIf` still prevents account writes. Plans and local reports may be written during preview.
6. **Apply in a deliberate order.** Live onboarding creates a disabled account, sets a temporary password, requires its change, adds its department group and enables the account last. Offboarding disables first, then removes the managed memberships and moves the record to Disabled.
7. **Check the result.** The live adapter reads directory state back and rebuilds the plan. Remaining changes are treated as a failure. This is a state check, not an interactive sign-in or file-access test.
8. **Record evidence.** Each run writes a plan, before snapshot, results and report. Applied operations have a per-step journal. The report encodes text and protects exported spreadsheet cells from formula interpretation.
9. **Test failure paths.** The tests cover malformed requests, repeat runs, stale state, partial failures and report escaping. Mocked AD commands check operation order without pretending a Windows domain was available in the build environment.

## 6. What happens if part of a live operation fails?

Active Directory changes here are separate commands, not one database transaction. A failed mover may have lost its old group without receiving its new group. The script stops the batch, records the failure and leaves the remaining requests unrun. Inspect the account and journal before retrying.

If onboarding fails after account creation, the script attempts to leave it disabled and records whether that action succeeded. It does not delete the record to conceal the failure. A rerun that finds this partial account refuses to adopt it automatically. Use the directory console to investigate and correct the lab state deliberately.

The state comparison catches changes observed between planning and application. It is not an atomic concurrency guarantee: another administrator could still change AD during the sequence. The local journal is an operational record, not an immutable or authenticated audit system.

## 7. Build the actual Windows lab

Follow `02-WINDOWS-LAB.md` before using ActiveDirectory mode. Your suggested allocations are 6 GB for DC01 and 8 GB for WS01, leaving memory for your host. The host readiness script checks relevant capabilities; 32 GB alone does not establish CPU compatibility or free disk space.

Do the first account manually in Active Directory Users and Computers so you understand what the script later automates. Then use the scripts with the two provided fictional employees. Configure the departmental folders and run the allow/deny checks in `03-PERMISSIONS-AND-TESTS.md`.

Keep these environments separate: Hyper-V scripts on the host, directory scripts inside DC01, sign-in and folder tests inside WS01. You do not domain-join your everyday host for this project.

## 8. Link the work to SupportDesk

Create a lab ticket for an employee join, a department move and an offboarding request. Use the actual resulting SD reference in your copied CSV. In the investigation worksheet record the requested access, the checks you made, the before/after group membership and the client test result. Store the AccessLab report path in your note. SupportDesk's diagnostic import expects its own diagnostic schema; do not upload an AccessLab report JSON into that field.

Only mark verification passed after the actual retest you describe. A Demo report supports a workflow exercise, not a claim that real Windows access was granted or removed.

## 9. A five-minute interview demonstration

1. **Explain the situation:** a fictional employee changes from Sales to Finance.
2. **Show the request:** the SupportDesk reference and CSV row.
3. **Show the plan:** remove AL-Sales, update department, add AL-Finance.
4. **Explain verification:** directory membership first, then a new workstation session and allowed/denied folder tests.
5. **Show a failure you reproduced:** invalid department, an account conflict or the test that exposes a partial mover failure.
6. **State your contribution:** the changes and Windows exercises you personally completed.

Example after your live checks:

> “I built an AI-assisted identity administration lab using Active Directory and PowerShell. I practised creating users, changing department access and disabling accounts. For a department move, I checked that the old group was removed and then signed in again on a separate workstation to test the new and old folders. I kept the request and results in my support portfolio.”

If you have only run Demo, say so: “I have tested the workflow and reporting in a simulation; I am setting up the Windows environment for live verification.”

## 10. Questions to prepare for

**What is Active Directory?** A directory service for accounts, computers and groups. Domain authentication and access permissions are related but different: logging in does not prove access to every resource.

**What is an OU?** A container used to organise objects and delegate administration/apply policy. A security group is what we use to assign departmental access. Moving an account to an OU by itself does not remove all access.

**Why use groups?** Membership expresses a role and lets permissions be assigned consistently. This small lab uses direct department groups. Larger environments may use layered global/domain-local group designs and stronger approval processes.

**Why disable before removing groups?** It reduces the opportunity for a new domain authentication during offboarding. It does not terminate every existing session, ticket, cached logon or cloud token. Those require separate checks and actions.

**Why not use Domain Admin for everyday helpdesk work?** Administrative rights should match the task. This isolated setup uses an administrator for initial configuration; delegated helpdesk permissions and their tests are a later milestone, not implemented here.

**What did you automate?** CSV validation, state comparison, scoped account changes, read-back and reports. Manager approval, service access and real sign-in tests are not automated.

**What is the next improvement?** Delegated password-reset permissions, Windows integration tests and a proper approval workflow. A later Entra/M365 extension needs its own tenant and licensing check.

## 11. Resume wording, after your own exercises

**AccessLab — Identity & Access Administration Lab | Personal project**

- Built and tested an AI-assisted PowerShell workflow for employee onboarding, department changes and offboarding, with input validation, previews and change journals.
- Administered fictional Active Directory users and security groups; verified departmental file access from a domain-joined workstation.
- Documented troubleshooting, account-state checks and access test results alongside support tickets.

Use the second bullet only after completing the live lab. Adjust “built and tested” to describe your actual contribution. Do not describe the fictional company as employment or claim business outcomes you have not measured.

## 12. Suggested order

Start with the demo and CSV exercises. Next set up Hyper-V and the two guest operating systems. Then build the domain and practise one account manually. Run the live joiner/mover/leaver workflow, configure and test the shares, and finish with your evidence log and interview practice. Treat these as learning sessions, not a promised completion time.

Primary product references are collected in `SOURCES.md`. The project's actual verification status is in `VERIFICATION.md`.
