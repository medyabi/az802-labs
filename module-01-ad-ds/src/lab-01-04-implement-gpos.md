# Lab 01-04: Implement Group Policy Objects

**Time:** 60 minutes
**VMs:** CAS-DC1, CAS-DC2, CAS-SVR1, CAS-CL1
**Sign in as:** `CONTOSO\Administrator` unless a step says otherwise
**Before you start:** Lab 01-03 is complete (GPOs linked, no Block Inheritance or Enforced left)

## Scenario

Linking GPOs to OUs got Contoso 80% of the way. The last 20% needs precision:

- One setting must apply to **Marketing only**, but Marketing users are spread across OUs.
- One GPO must target **Windows 11** computers only, sitting in the same OU as servers.
- The lobby PC is a **kiosk**: whoever signs in gets a locked-down session.
- The admins argue about where GPO settings are "really" stored, and why a new Microsoft Edge setting doesn't show up in the editor.

## Objectives

- Narrow a GPO with **security filtering**, and understand the **MS16-072** read permission
- Exclude a user with **Deny Apply Group Policy**
- Target computers with a **WMI filter**
- Configure **loopback processing** in Replace and Merge modes
- Find a GPO's two halves: the **Group Policy container** and the **Group Policy template**
- Create the **Central Store** and add new administrative templates
- Manage GPOs with PowerShell, including backup and restore

## Concepts in two minutes

**What does security filtering do?**
A GPO applies to a user or computer only if that account has **Read** and **Apply group policy** on the GPO. By default, **Authenticated Users** has both. Replace it with a group, and only that group gets the GPO.

**What's the MS16-072 catch?**
Since the June 2016 security update, the **computer** reads user GPOs on the user's behalf. If you remove Authenticated Users and give Read only to a user group, the computer can't read the GPO: it silently stops applying. Fix: give **Domain Computers** (or Authenticated Users) **Read**, without Apply.

**What is loopback?**
Normally, user settings come from where the **user** sits. With loopback, they come from where the **computer** sits. **Replace**: only the computer's user settings. **Merge**: the user's settings first, then the computer's on top (computer wins conflicts).

<!-- instructor -->
**Field example.** After MS16-072 shipped, a hospital's "nurse station" GPOs stopped applying overnight: they used security filtering with a user group only. Thousands of calls in one morning. The fix was one Read permission for Domain Computers. Trainees will reproduce this in Exercise 1 so they recognize it.
<!-- /instructor -->

## Exercise 1: Security filtering

### Task 1: Block the registry editor for Marketing only

1. In GPMC, create a GPO `CONTOSO - Marketing No Regedit` and **Edit** it.
2. **User Configuration** > **Policies** > **Administrative Templates** > **System** > **Prevent access to registry editing tools** > **Enabled** > **OK**.
3. Link it to the **Contoso** OU.
4. Select the GPO under **Group Policy Objects**. On the **Scope** tab, in **Security Filtering**:
   - Select **Authenticated Users** > **Remove** > **OK**. Read the warning: GPMC itself reminds you of MS16-072. Select **OK**.
   - **Add** > `G_Marketing` > **OK**.

### Task 2: See it fail

1. On CAS-CL1, sign in as `CONTOSO\ghall` (Marketing). Run `gpupdate /force`, then `regedit`. **It opens.** The GPO didn't apply.
2. Run `gpresult /r /scope user`. The GPO isn't listed under **Applied**. You may see it under **The following GPOs were not applied because they were filtered out** with **Inaccessible**, or not at all.
3. Sign out.

Why? CAS-CL1's computer account reads the GPO on behalf of the user, and it has no Read permission any more.

### Task 3: Fix it with a Read permission

1. In GPMC, select the GPO > **Delegation** tab > **Add** > `Domain Computers` > **OK**. Permissions: **Read** > **OK**.
2. On CAS-CL1, sign in as `ghall`, run `gpupdate /force`, then `regedit`: **Registry editing has been disabled by your administrator.** Sign out.
3. Sign in as `abaker` (Sales) and run `regedit`: it opens. Sales isn't in the filter. Sign out.

### Task 4: Exclude one Marketing user with Deny

Victor Weber (Brand Manager) needs regedit for a tool.

1. In GPMC, select the GPO > **Delegation** tab > **Advanced**.
2. **Add** > `vweber` > **OK**. With Victor selected, under **Deny**, select **Apply group policy**. **OK** > **Yes**.
3. On CAS-CL1, sign in as `vweber`, run `gpupdate /force`, then `gpresult /r /scope user`. The GPO is listed as **Denied (Security)**. `regedit` opens.

<!-- instructor -->
**Deny is a scalpel.** It's visible only in the Advanced permissions dialog, so it's easy to forget. Prefer an exclusion **group** (`G_Exempt_NoRegedit`) with Deny on it: documented, reviewable, and the GPO's purpose stays readable.
<!-- /instructor -->

## Exercise 2: WMI filters

The **Workstations** OU will soon hold Windows 11 laptops **and** a few Windows Server machines used as jump boxes. A setting must apply to Windows 11 only.

### Task 1: Create the filter

1. In GPMC, right-click **WMI Filters** > **New**.
2. Name: `Windows 11 clients`. **Add**:
   - Namespace: `root\CIMv2`
   - Query: `SELECT * FROM Win32_OperatingSystem WHERE Version LIKE "10.0.2%" AND ProductType = "1"`
3. **OK** > **Save**.

Question: what's **ProductType**? `1` = workstation (Windows 10/11), `2` = domain controller, `3` = member server. Windows 11 versions start at `10.0.22000`.

### Task 2: Use the filter

1. Create a GPO `CONTOSO - Win11 Settings`. **Edit** it: **Computer Configuration** > **Policies** > **Administrative Templates** > **System** > **Logon** > **Show first sign-in animation** > **Disabled**.
2. Link it to the **Workstations** OU.
3. Select the GPO. At the bottom of the **Scope** tab, in **WMI Filtering**, select **Windows 11 clients** > **Yes**.
4. On CAS-CL1, run as administrator:

   ```powershell
   gpupdate /force
   gpresult /r /scope computer
   ```

   Under **The following GPOs were not applied because they were filtered out**, you see **CONTOSO - Win11 Settings**, **Filtering: Denied (WMI Filter)**. Right: CAS-CL1 runs Windows Server.

5. To check a WMI query before using it, run it on the target: `Get-CimInstance -Query 'SELECT * FROM Win32_OperatingSystem WHERE ProductType = "3"'`. If something comes back, the filter would be **true**.

<!-- instructor -->
**Rules.** One WMI filter per GPO, but one filter can be shared by many GPOs. If the query errors or the WMI class doesn't exist on the client, the filter is **false**: the GPO doesn't apply. WMI filters cost processing time at every refresh, so prefer OU design and security filtering, and keep queries simple.

**Classic example from the deck:** laptops only, with `SELECT * FROM Win32_SystemEnclosure WHERE ChassisTypes = 9 OR ChassisTypes = 10 OR ChassisTypes = 14`. Mention that with Intune, the equivalent is a **dynamic device group** or a **filter**.
<!-- /instructor -->

## Exercise 3: Loopback processing for a kiosk

### Task 1: Create the kiosk OU and GPO

1. Create the OU at the **root of the domain**, outside the Contoso OU, and move CAS-CL1 into it:

   ```powershell
   New-ADOrganizationalUnit Kiosks -Path "DC=contoso,DC=com"
   Get-ADComputer CAS-CL1 | Move-ADObject -TargetPath "OU=Kiosks,DC=contoso,DC=com"
   ```

   Why outside Contoso? With loopback, the user settings come from **every** GPO in the computer's path. If the kiosk sat under Contoso, the Contoso GPOs would still apply through the computer, and you couldn't see the difference between Replace and Merge.

2. Create a GPO `CONTOSO - Kiosk` and **Edit** it:
   - **Computer Configuration** > **Policies** > **Administrative Templates** > **System** > **Group Policy** > **Configure user Group Policy loopback processing mode** > **Enabled**, Mode: **Replace**.
   - **User Configuration** > **Policies** > **Administrative Templates** > **Desktop** > **Hide and disable all items on the desktop** > **Enabled**.
3. Link it to the **Kiosks** OU.
4. Restart CAS-CL1 (the loopback setting is a computer setting).

### Task 2: Test Replace mode

1. Sign in to CAS-CL1 as `abaker`. The desktop is **empty**: the kiosk user setting applies even though Ada's account isn't in the Kiosks OU.
2. Run `control`. **Control Panel opens!** In Replace mode, the GPOs linked where **Ada** sits (CONTOSO - User Restrictions on the Contoso OU) are **ignored**. Only the user settings of GPOs in the **computer's** path count (the domain and Kiosks). And drive **S:** is gone too.
3. Run `gpresult /r /scope user` and compare the applied GPOs with Lab 01-03. Sign out.

### Task 3: Switch to Merge mode

1. Edit `CONTOSO - Kiosk` and change the loopback mode to **Merge**.
2. On CAS-CL1: sign in as administrator, `gpupdate /force`, sign out.
3. Sign in as `abaker`. The desktop is still empty (kiosk GPO) **and** Control Panel is blocked again, drive **S:** is back (Ada's own GPOs). Sign out.

| Mode | User's own GPOs | Computer OU's user settings | Typical use |
|---|---|---|---|
| Replace | Ignored | Applied | Kiosks, public terminals |
| Merge | Applied first | Applied last, win conflicts | Remote Desktop Session Hosts, training rooms |

### Task 4: Clean up

```powershell
Get-ADComputer CAS-CL1 | Move-ADObject -TargetPath "OU=Workstations,OU=Contoso,DC=contoso,DC=com"
```

Restart CAS-CL1.

<!-- instructor -->
**Field example.** RDS farms are the most common loopback use: users must get the "server" lockdown (no shutdown button, redirected folders, no Store) only when they're on the session hosts, never on their laptops. Merge mode on the session host OU does exactly that.

**Common mistake:** putting the user settings in a GPO linked to the **users'** OU and expecting loopback to pick them up. Loopback reads user settings from GPOs in the **computer's** scope.
<!-- /instructor -->

## Exercise 4: Where does a GPO live?

A GPO has two halves:

| Half | Stored in | Replicates with | Contains |
|---|---|---|---|
| Group Policy **container** (GPC) | AD DS, `CN=Policies,CN=System` | AD replication | Name, GUID, version, links to extensions |
| Group Policy **template** (GPT) | SYSVOL, `Policies\{GUID}` | DFS Replication (DFSR) | The actual settings files |

### Task 1: Find both halves

On CAS-DC1:

```powershell
$gpo = Get-GPO "CONTOSO - Sales Drive"
$gpo | Select-Object DisplayName, Id, UserVersion, ComputerVersion

# The container, in AD
Get-ADObject "CN={$($gpo.Id)},CN=Policies,CN=System,DC=contoso,DC=com" `
  -Properties displayName, versionNumber, gPCFileSysPath

# The template, in SYSVOL
Get-ChildItem "\\contoso.com\SYSVOL\contoso.com\Policies\{$($gpo.Id)}" -Recurse | Select-Object FullName
Get-Content "\\contoso.com\SYSVOL\contoso.com\Policies\{$($gpo.Id)}\GPT.INI"
```

Note the `versionNumber` in AD and the `Version=` line in `GPT.INI`. They match.

### Task 2: Watch the version change

1. Edit `CONTOSO - Sales Drive`, change the drive label to `Sales Team`, close the editor.
2. Run the same commands again. Both version numbers went up.

Question: how does a client know a GPO changed? It compares the version it applied last time with the version in AD and SYSVOL. Same version, nothing to do. That's why a GPO edit outside GPMC (copying files into SYSVOL) often isn't picked up.

### Task 3: Check replication between DCs

1. In GPMC, select the **contoso.com** domain > **Status** tab > **Detect Now**.
2. GPMC compares every GPO on every DC. Both DCs should be **in sync**.

<!-- instructor -->
**The version number trick.** `versionNumber` packs two counters: user version in the high 16 bits, computer version in the low 16 bits. `65536` = 1 user change, 0 computer changes. Good trivia, and useful when reading `GPT.INI` by hand.

**Why GPO edits go to the PDC emulator by default:** to avoid two admins editing the same GPO on two DCs. When the GPC (fast, AD replication) arrives before the GPT (DFSR), clients can log event 1058/1030 errors for a few minutes. If it persists, check DFSR health: `dfsrdiag replicationstate` or the DFS Replication event log.
<!-- /instructor -->

## Exercise 5: The Central Store

### Task 1: See where templates come from today

1. Edit any GPO. In the editor, select **Computer Configuration** > **Policies** > **Administrative Templates**.
2. The title says: **Policy definitions (ADMX files) retrieved from the local computer.** Every admin's editor reads its own `C:\Windows\PolicyDefinitions`. Different admins, different templates.
3. Close the editor.

### Task 2: Create the Central Store

```powershell
Copy-Item C:\Windows\PolicyDefinitions `
  -Destination \\contoso.com\SYSVOL\contoso.com\Policies\PolicyDefinitions -Recurse
```

Edit a GPO again. The title now says **retrieved from the central store**. Every editor in the domain uses these files.

### Task 3: Add Microsoft Edge templates

1. On CAS-DC1, open Microsoft Edge and go to <https://www.microsoft.com/edge/business/download>.
2. Select **Download Windows 64-bit Policy** and save the `.cab`. Open it, extract `MicrosoftEdgePolicyTemplates.zip`, then extract that zip to `C:\Labfiles\Edge`.
3. Copy the templates into the Central Store:

   ```powershell
   $cs = "\\contoso.com\SYSVOL\contoso.com\Policies\PolicyDefinitions"
   Copy-Item C:\Labfiles\Edge\windows\admx\*.admx $cs
   Copy-Item C:\Labfiles\Edge\windows\admx\en-US\*.adml "$cs\en-US"
   ```

4. Edit a GPO: **Computer Configuration** > **Policies** > **Administrative Templates** now has a **Microsoft Edge** folder.

Question: what's the difference between the `.admx` and the `.adml` file? The `.admx` defines the settings (registry keys, values) and is language-neutral. The `.adml` holds the text you read, one per language folder.

<!-- instructor -->
**Field advice.** The Central Store isn't created automatically, and it isn't updated automatically. After each Windows feature update or new Office/Edge release, someone must copy the new templates. Customers often have a Central Store from 2016: newer settings simply don't appear in the editor. Ask "who owns the Central Store?" in every AD assessment.

If the download is blocked in the lab, skip Task 3: the Central Store itself is the key point.
<!-- /instructor -->

## Exercise 6: Group Policy with PowerShell

Everything you did in GPMC has a cmdlet. Create, configure, link, report, back up and restore a GPO in one go:

```powershell
# Create and link
New-GPO -Name "CONTOSO - PowerShell Logging" -Comment "Script block logging for all servers" |
    New-GPLink -Target "OU=Servers,OU=Contoso,DC=contoso,DC=com"

# Configure a registry-based setting
Set-GPRegistryValue -Name "CONTOSO - PowerShell Logging" `
  -Key "HKLM\Software\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging" `
  -ValueName EnableScriptBlockLogging -Type DWord -Value 1

# Inspect
Get-GPInheritance -Target "OU=Servers,OU=Contoso,DC=contoso,DC=com"
Get-GPOReport -Name "CONTOSO - PowerShell Logging" -ReportType Html -Path C:\Labfiles\pslogging.html

# Back up every GPO, break one, restore it
New-Item C:\GPOBackup -ItemType Directory -Force | Out-Null
Backup-GPO -All -Path C:\GPOBackup
Set-GPRegistryValue -Name "CONTOSO - PowerShell Logging" `
  -Key "HKLM\Software\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging" `
  -ValueName EnableScriptBlockLogging -Type DWord -Value 0
Restore-GPO -Name "CONTOSO - PowerShell Logging" -Path C:\GPOBackup
(Get-GPRegistryValue -Name "CONTOSO - PowerShell Logging" `
  -Key "HKLM\Software\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging" `
  -ValueName EnableScriptBlockLogging).Value
```

The last line returns **1**: the restore brought the setting back.

<!-- instructor -->
**Restore-GPO doesn't restore links.** Links are stored on the OU (the `gPLink` attribute), not in the GPO. A deleted GPO restored from backup must be re-linked by hand. Many customers learn this during an incident: export `Get-GPInheritance` for all OUs alongside the GPO backups.

**Microsoft Security Baselines.** The Security Compliance Toolkit ships GPO backups you import with `Import-GPO`. Good next step for customers who ask "what should we configure?"
<!-- /instructor -->

## Check yourself

- [ ] `ghall` can't open regedit, `vweber` and `abaker` can
- [ ] `CONTOSO - Win11 Settings` is **Denied (WMI Filter)** on CAS-CL1
- [ ] You can explain what Replace and Merge changed for Ada on the kiosk
- [ ] CAS-CL1 is back in the **Workstations** OU
- [ ] The editor reads templates from the **central store**
- [ ] `C:\GPOBackup` holds a backup of every GPO

<!-- instructor -->
**Knowledge check answers (from the deck).**

1. Several GPOs apply and the Default Domain Policy is **Enforced**: the **Default Domain GPO** takes precedence.
2. The component that contains the actual settings: the **Group Policy template** (SYSVOL).
3. New Office settings in GPOs: **download and install the new administrative template files** (.admx **and** .adml) into the Central Store.
<!-- /instructor -->

## Key takeaway

Links set the **maximum** scope; security filters and WMI filters **narrow** it. Keep **Read** for computers when you filter on users. Loopback changes **where user settings come from**. A GPO lives in two places, AD and SYSVOL, and the Central Store keeps every admin on the same templates.
