# Prove access from the employee workstation

Use this after the domain, lab OU/groups, WS01 domain join and live sample joiners are complete. These tests are **not pre-completed**. Record your observed results in MY-EVIDENCE-LOG.md.

## 1. Create three departmental folders

Inside DC01, create three new, empty folders:

```text
C:\AccessLabShares\Sales
C:\AccessLabShares\Finance
C:\AccessLabShares\IT
```

For this two-VM teaching lab, DC01 also hosts these small fictional shares. A production design would normally separate file services from the domain controller. Do not place personal documents here.

For each folder, open **Properties → Security → Advanced**. Disable inheritance on that **new departmental folder**, and configure explicit permissions:

| Principal                                                     | NTFS permission | Applies to                        |
| ------------------------------------------------------------- | --------------- | --------------------------------- |
| SYSTEM                                                        | Full control    | This folder, subfolders and files |
| Administrators                                                | Full control    | This folder, subfolders and files |
| SUPPORTLAB\AL-Sales, AL-Finance or AL-IT, matching the folder | Modify          | This folder, subfolders and files |

Remove broader user access inherited from the parent only on these new lab folders. Keep SYSTEM and Administrators access. Do not edit the ACL on C:\, Windows, Users or an existing data folder. Confirm the selected folder's full path before applying.

Under **Sharing → Advanced Sharing**, share each folder as **AL-Sales**, **AL-Finance** or **AL-IT**. Set share permissions to Administrators: Full Control, and the matching department group: Change and Read. Remove the default Everyone grant if present. Review both the share permissions and NTFS permissions after saving.

The resulting paths are `\\DC01\AL-Sales`, `\\DC01\AL-Finance` and `\\DC01\AL-IT`. Both permission layers matter; group membership alone is not an effective-access test. If file sharing is blocked, inspect the Windows Firewall **File and Printer Sharing (SMB-In)** rule for the Domain profile and enable only the required lab rule. Keep the firewall enabled.

Use these read-only commands on DC01 to inspect your setup:

```powershell
Get-SmbShareAccess -Name AL-Sales
(Get-Acl 'C:\AccessLabShares\Sales').Access | Format-Table IdentityReference,FileSystemRights,AccessControlType
```

Repeat for Finance and IT. Write your observed permissions into the evidence log.

## 2. Joiner tests

On WS01, sign in as `SUPPORTLAB\lab.casey`, change its temporary password, and create a text file in `\\DC01\AL-Sales`. Try opening `\\DC01\AL-Finance`; access should be denied.

Sign out fully. Sign in as `SUPPORTLAB\lab.riley`; create a test file in `\\DC01\AL-IT`, and confirm the Sales folder is denied. These are expected results, not a statement that your setup already works.

If a forbidden folder opens, inspect both permission layers, broad grants and all group memberships. Capture that failure and the correction; it is useful troubleshooting evidence.

## 3. Move Casey from Sales to Finance

On DC01, update the sample CSV ticket reference to your real lab request if you are connecting this exercise to SupportDesk. Preview, then apply:

```powershell
.\scripts\Invoke-Lifecycle.ps1 -Mode ActiveDirectory -RequestFile .\samples\02-movers.csv
.\scripts\Invoke-Lifecycle.ps1 -Mode ActiveDirectory -RequestFile .\samples\02-movers.csv -Apply
```

Inspect Casey's department and direct groups. AL-Sales should be removed and AL-Finance present. On WS01, **sign out and sign back in** as Casey, then test both folders: Finance should allow file creation and Sales should deny access. A lock/unlock of an existing session is not the same as obtaining a new sign-in token.

If an old SMB session remains, record it and close/retest that specific session using the Windows administrative tools in the lab. Do not interpret the report's group list as proof that every open session has changed access.

## 4. Offboard Riley

On DC01, preview and apply `03-leavers.csv` in ActiveDirectory mode. Confirm:

- Riley's account is disabled.
- Its managed department groups are empty.
- Its record remains under the Disabled OU.
- The journal records disable before membership removal.

Sign Riley out of WS01 completely. Confirm WS01 can still resolve and reach DC01, then attempt a **fresh online domain sign-in** as Riley. It should be refused. The existing local/other domain administrator account remains available for administering WS01.

Disabling an AD account is not equivalent to immediately revoking every existing session, cached offline logon, Kerberos ticket or cloud token. These scripts do not manage those items. Inspect active SMB sessions separately on DC01 and document whether any Riley session still exists. This project's leaver result is scoped account-state verification; a real organisation needs a broader offboarding process.

## 5. Results table to fill yourself

| Exercise                                  | Expected result                  | Actual result | Evidence path/date |
| ----------------------------------------- | -------------------------------- | ------------- | ------------------ |
| Casey, Sales before move                  | Create file allowed              | Not tested    |                    |
| Casey, Finance before move                | Access denied                    | Not tested    |                    |
| Riley, IT before leaving                  | Create file allowed              | Not tested    |                    |
| Riley, Sales                              | Access denied                    | Not tested    |                    |
| Casey, Finance after new sign-in          | Create file allowed              | Not tested    |                    |
| Casey, Sales after new sign-in            | Access denied                    | Not tested    |                    |
| Riley after leaving, fresh online sign-in | Refused                          | Not tested    |                    |
| Existing Riley sessions reviewed          | Record and handle actual state   | Not tested    |                    |
| Casey password reset                      | New password/change prompt works | Not tested    |                    |

## 6. A deliberate input failure

Copy a sample CSV, change the department to `Finanec`, and run a preview. It should reject the batch. Correct the value to `Finance`, preview again, and explain why validating the whole input is useful. Use a separate demo state or a suitable live account; don't reset completed employee scenarios just to make a screenshot.

## 7. Stop/retry discipline

If a live command fails, open its `journal.jsonl` and the directory console. Identify the last completed step and actual account state. A mover can temporarily have no department membership if the new group write failed. Decide what to correct before issuing another reviewed request. There is no automatic deletion, rollback or claim that an entire batch is transactional.
