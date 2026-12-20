# Lab 01-03: Create and configure Group Policy Objects

**Time:** 60 minutes
**VMs:** CAS-DC1, CAS-DC2, CAS-SVR1, CAS-CL1
**Sign in as:** `CONTOSO\Administrator` unless a step says otherwise
**Before you start:** Lab 01-02 is complete (OUs, users, groups, `\\CAS-SVR1\Sales` share)

## Scenario

Contoso's security officer has a list:

1. Standard users mustn't open Control Panel. IT staff must.
2. Sales users get their team share as drive **S:** automatically.
3. Every server shows a legal notice at sign-in.
4. Passwords: 12 characters minimum, accounts lock after 5 bad attempts.
5. Admin accounts need **stronger** rules than everyone else.

One domain, one set of tools: **Group Policy**. Let's go through the list.

## Objectives

- Explore the default GPOs and the Group Policy Management Console (GPMC)
- Create GPOs with policies and preferences, and link them to OUs
- Control inheritance with **Block Inheritance**, **Enforced** and disabled links
- Configure the domain password and lockout policy
- Create **fine-grained password policies** and check which one wins
- Troubleshoot with `gpresult`, Group Policy Results and Group Policy Modeling

## Concepts in two minutes

**Where can a GPO apply?**
You **link** a GPO to a **site**, a **domain** or an **OU**. The link defines the maximum scope: every user or computer **below** it.

**In what order?**
**L**ocal, **S**ite, **D**omain, **O**U (remember **LSDOU**), then child OUs. Each one can overwrite the previous. So by default, the **closest** GPO wins.

**Policy or preference?**
A **policy** is enforced: the user can't change it, and it disappears when the GPO no longer applies. A **preference** sets a starting value (a mapped drive, a registry key); the user can change it and it stays ("tattoos") when the GPO goes away.

**Computer or user?**
Computer settings apply at **startup** and to the computers in the scope. User settings apply at **sign-in** and to the users in the scope. A GPO with only user settings linked to an OU that holds only computers does... nothing. (Lab 01-04 shows the exception: loopback.)

<!-- instructor -->
**The classic support ticket.** "I linked my GPO to the Workstations OU and the users don't get the setting." The settings were under **User Configuration**, the users live in another OU. Ask the class to spot this in Exercise 2 before it happens to them.

**Refresh:** computers and users refresh every **90 minutes ± 30**; DCs every **5 minutes**. Security settings are reapplied every 16 hours even without changes.
<!-- /instructor -->

## Exercise 1: Explore Group Policy

1. On CAS-DC1, open **Group Policy Management** (`gpmc.msc`).
2. Expand **Forest: contoso.com** > **Domains** > **contoso.com**. You see two GPOs:
   - **Default Domain Policy**, linked to the domain
   - **Default Domain Controllers Policy**, linked to the **Domain Controllers** OU
3. Select **Default Domain Policy** > **Settings** tab. Expand **Computer Configuration**. Note the **Account Policies**: password, lockout and Kerberos. These are the **domain-wide** password rules.
4. Select **Group Policy Objects** > **Default Domain Policy** > **Details** tab. Note the **Unique ID** (a GUID).
5. Open `\\contoso.com\SYSVOL\contoso.com\Policies`. A folder carries the same GUID. That's where the GPO's settings files live. (Lab 01-04 goes deeper.)

Question: why shouldn't you add your own settings to the Default Domain Policy? It holds the domain's password, lockout and Kerberos policy. If someone breaks or resets it (`dcgpofix`), your extra settings disappear too. Create **separate** GPOs.

## Exercise 2: Create and link GPOs

### Task 1: User restrictions for everyone in Contoso

1. In GPMC, right-click **Group Policy Objects** > **New**. Name: `CONTOSO - User Restrictions`. **OK**.
2. Right-click it > **Edit**. In the editor, go to **User Configuration** > **Policies** > **Administrative Templates** > **Control Panel**.
3. Open **Prohibit access to Control Panel and PC settings** > **Enabled** > **OK**.
4. Go to **User Configuration** > **Policies** > **Administrative Templates** > **Control Panel** > **Personalization**:
   - **Enable screen saver**: **Enabled**
   - **Password protect the screen saver**: **Enabled**
   - **Screen saver timeout**: **Enabled**, `600` seconds
5. Close the editor.
6. In GPMC, right-click the **Contoso** OU > **Link an Existing GPO** > `CONTOSO - User Restrictions` > **OK**.

### Task 2: Drive S: for Sales, with a preference

1. Create a GPO `CONTOSO - Sales Drive` and **Edit** it.
2. Go to **User Configuration** > **Preferences** > **Windows Settings** > **Drive Maps**. Right-click > **New** > **Mapped Drive**.
3. On **General**:
   - Action: **Update**
   - Location: `\\CAS-SVR1\Sales`
   - Label as: `Sales`
   - Drive Letter: **Use** `S`
4. On **Common**, select **Item-level targeting** > **Targeting** > **New Item** > **Security Group** > `CONTOSO\G_Sales` > **OK** > **OK**.
5. Link the GPO to the **Contoso** OU.

Question: why target the group instead of linking the GPO to the Sales OU? Because group membership follows the **job**, and OUs follow **administration**. A Marketing user who joins a Sales project gets S: by being added to G_Sales, without moving her account.

### Task 3: A sign-in notice on every server

1. Create a GPO `CONTOSO - Server Baseline` and **Edit** it.
2. Go to **Computer Configuration** > **Policies** > **Windows Settings** > **Security Settings** > **Local Policies** > **Security Options**:
   - **Interactive logon: Message title for users attempting to log on**: `Contoso - authorized use only`
   - **Interactive logon: Message text for users attempting to log on**: `This system is monitored. Sign in only if you are authorized.`
3. Link the GPO to the **Servers** OU.

### Task 4: Test as a Sales user

1. On **CAS-CL1**, sign in as `CONTOSO\abaker`.
2. Open PowerShell and run:

   ```powershell
   gpupdate /force
   gpresult /r /scope user
   ```

   Under **Applied Group Policy Objects**, you see **CONTOSO - User Restrictions** and **CONTOSO - Sales Drive**.

3. Sign out and sign in again (drive maps apply at sign-in). Check:
   - **File Explorer**: drive **S:** is there.
   - Run `control`: a message says the operation was cancelled due to restrictions.
4. Sign out.
5. On **CAS-SVR1**, sign out and sign in again. No notice yet. Why? Computer settings apply at startup or at the next background refresh.
6. On CAS-SVR1, run `gpupdate /force`, sign out and sign in. Now the **Contoso - authorized use only** notice appears.

<!-- instructor -->
**Why no notice the first time?** Computer settings apply at startup or at the next refresh (up to 120 minutes). `gpupdate /force` or a restart triggers it. In the field, explain this to customers who "linked a GPO 5 minutes ago and nothing happens".

**Remote refresh:** in GPMC, right-click an OU > **Group Policy Update** pushes `gpupdate` to every computer in it (needs remote scheduled task and WMI firewall rules). Good demo if time allows.
<!-- /instructor -->

## Exercise 3: Inheritance, precedence and overrides

### Task 1: Let IT use Control Panel

1. Create a GPO `IT - Allow Control Panel` and **Edit** it.
2. Set **User Configuration** > **Policies** > **Administrative Templates** > **Control Panel** > **Prohibit access to Control Panel and PC settings** to **Disabled**.
3. Link it to the **IT** OU.
4. Select the **IT** OU > **Group Policy Inheritance** tab. You see both GPOs:

   | Precedence | GPO | Location |
   |---|---|---|
   | 1 | IT - Allow Control Panel | IT |
   | 2 | CONTOSO - User Restrictions | Contoso |

   **Lower number = higher precedence.** The IT GPO is closer, so it wins.

5. On CAS-CL1, sign in as `CONTOSO\lmoreau` (IT), run `gpupdate /force`, then `control`. Control Panel opens. Sign out.

### Task 2: Block Inheritance

1. In GPMC, right-click the **IT** OU > **Block Inheritance**. A blue "!" appears on the OU.
2. Look at the **Group Policy Inheritance** tab again. **CONTOSO - User Restrictions** is gone. IT users lose the screen saver lock too.

That's the danger of Block Inheritance: it blocks **everything** from above, not just the setting you had in mind.

### Task 3: Enforced

The security officer insists: the screen saver lock applies to **everyone**.

1. Under the **Contoso** OU, right-click the **CONTOSO - User Restrictions** link > **Enforced**.
2. Look at the **IT** OU's **Group Policy Inheritance** tab:

   | Precedence | GPO | Location |
   |---|---|---|
   | 1 | CONTOSO - User Restrictions (Enforced) | Contoso |
   | 2 | IT - Allow Control Panel | IT |

   **Enforced** goes through Block Inheritance **and** gets the highest precedence. Now it even wins the Control Panel conflict.

3. On CAS-CL1 as `lmoreau`: `gpupdate /force`, then `control`. Blocked again.

Question: how do you give IT their Control Panel back while keeping the screen saver lock enforced? Move the Control Panel setting into its **own** GPO, not enforced, so the enforced GPO only holds the screen saver settings. One purpose per GPO.

### Task 4: Disable a link (the emergency brake)

1. Remove the overrides: right-click the **IT** OU > clear **Block Inheritance**. Right-click the **CONTOSO - User Restrictions** link > clear **Enforced**.
2. Imagine `CONTOSO - Sales Drive` causes problems in production. Under **Contoso**, right-click its link > clear **Link Enabled**.
3. The GPO still exists with all its settings, but it applies nowhere. Re-enable the link.

<!-- instructor -->
**Field advice.** Block Inheritance and Enforced make troubleshooting painful: nobody remembers they're there. Rule of thumb for customers: Enforced only for security baselines owned by the security team, Block Inheritance almost never.

Disabling a **link** is the fastest, safest rollback; deleting a GPO is not (you lose its settings, and deleting a GPO deletes all its links everywhere). Mention **Backup-GPO** before any big change.
<!-- /instructor -->

## Exercise 4: Domain password and lockout policy

1. In GPMC, right-click **Default Domain Policy** > **Edit**.
2. Go to **Computer Configuration** > **Policies** > **Windows Settings** > **Security Settings** > **Account Policies** > **Password Policy**:
   - **Minimum password length**: `12`
   - **Enforce password history**: `24`
   - Leave **Password must meet complexity requirements** enabled
3. Go to **Account Lockout Policy**:
   - **Account lockout threshold**: `5`
   - Accept the suggested values for duration and reset (15 minutes) with **OK**.
4. On CAS-DC1:

   ```powershell
   gpupdate /force
   Get-ADDefaultDomainPasswordPolicy
   ```

5. On CAS-CL1, run `net accounts` as any user. It shows the domain's rules.
6. Test the lockout: on CAS-CL1, try to sign in as `CONTOSO\hibarra` with a wrong password **6 times**. Then check on CAS-DC1:

   ```powershell
   Get-ADUser hibarra -Properties LockedOut, BadLogonCount | Select-Object Name, LockedOut, BadLogonCount
   Unlock-ADAccount hibarra
   ```

Question: why must the password policy be in a GPO linked to the **domain**? Because for domain accounts, a DC reads password and lockout settings only from the GPOs linked at the **domain** level. A password policy linked to an OU changes **local** accounts on the computers in that OU, not domain users.

<!-- instructor -->
**Current guidance to share.** NIST SP 800-63B and Microsoft's password guidance favour **length over complexity** and **no periodic expiry** unless there's evidence of compromise, combined with banned-password lists (Microsoft Entra Password Protection can enforce one on-premises). The 12/24/5 values here are lab values; discuss what the customer's auditors require.

**Lockout threshold caveat:** too low (3) and an attacker can lock out the whole company with a password-spray; too high and brute force gets more tries. 5–10 is the usual range.
<!-- /instructor -->

## Exercise 5: Fine-grained password policies

One domain policy isn't enough: admin accounts need longer passwords and faster lockout. **Fine-grained password policies (FGPP)** do this with **Password Settings Objects (PSOs)** applied to groups.

### Task 1: Create a PSO for IT staff in ADAC

1. Create a global group for IT and add the IT users:

   ```powershell
   New-ADGroup -Name G_IT -GroupScope Global -Path "OU=Groups,OU=Contoso,DC=contoso,DC=com"
   Get-ADUser -Filter "Department -eq 'IT'" | ForEach-Object { Add-ADGroupMember G_IT $_ }
   Add-ADGroupMember G_IT -Members labadmin
   ```

2. In ADAC, open **contoso (local)** > **System** > **Password Settings Container**.
3. In **Tasks**, select **New** > **Password Settings**:
   - Name: `PSO-IT`
   - Precedence: `20`
   - Minimum password length: `14`
   - Enforce account lockout policy: selected, **Number of failed logon attempts allowed** `4`
   - **Directly Applies To**: **Add** > `G_IT`
4. Select **OK**.

### Task 2: Create a stricter PSO for admins with PowerShell

```powershell
New-ADFineGrainedPasswordPolicy -Name PSO-Admins -Precedence 10 `
  -MinPasswordLength 16 -PasswordHistoryCount 24 -ComplexityEnabled $true `
  -LockoutThreshold 3 -LockoutDuration "00:30:00" -LockoutObservationWindow "00:30:00" `
  -MaxPasswordAge "180.00:00:00" -MinPasswordAge "1.00:00:00" -ReversibleEncryptionEnabled $false
Add-ADFineGrainedPasswordPolicySubject PSO-Admins -Subjects "Domain Admins"
Get-ADFineGrainedPasswordPolicy -Filter * | Format-Table Name, Precedence, MinPasswordLength, AppliesTo
```

### Task 3: Which policy wins?

`labadmin` is in **G_IT** (PSO-IT) **and** in **Domain Admins** (PSO-Admins). Two PSOs apply. Check:

```powershell
Get-ADUserResultantPasswordPolicy labadmin | Select-Object Name, Precedence, MinPasswordLength
Get-ADUserResultantPasswordPolicy lmoreau  | Select-Object Name, Precedence, MinPasswordLength
Get-ADUserResultantPasswordPolicy abaker
```

- labadmin gets **PSO-Admins**: the **lowest precedence number** wins.
- lmoreau gets **PSO-IT**.
- abaker gets nothing back: no PSO applies, so the **Default Domain Policy** rules apply.

<!-- instructor -->
**Rules to remember**

- A PSO applied **directly to a user** beats any PSO applied through a group, whatever the precedence.
- Among group-applied PSOs, the lowest precedence wins. Give every PSO a **unique** precedence.
- PSOs apply to **users** and **global security groups** only, not to OUs. To "apply to an OU", create a shadow group that mirrors the OU membership.
- FGPP needs the Windows Server 2008 domain functional level or higher: always true today.

**Field example.** A bank applied a 20-character PSO to "Domain Admins" and forgot that their break-glass account wasn't in it. The audit found the most powerful account had an 8-character password. `Get-ADUserResultantPasswordPolicy` on every privileged account is a 2-minute check worth doing at every customer.
<!-- /instructor -->

## Exercise 6: Troubleshoot GPO application

### Task 1: gpresult as an HTML report

1. On CAS-CL1, sign in as `CONTOSO\abaker` and run:

   ```powershell
   gpresult /h $env:USERPROFILE\Desktop\gp.html
   Start-Process $env:USERPROFILE\Desktop\gp.html
   ```

2. In the report, find **Denied GPOs** for the user. Why is **IT - Allow Control Panel** not listed at all? Because abaker isn't under the IT OU: it's not even in scope.
3. Sign out.

### Task 2: Group Policy Results wizard

1. On CAS-DC1, in GPMC, right-click **Group Policy Results** > **Group Policy Results Wizard** > **Next**.
2. Computer: **Another computer** > `CAS-CL1` > **Next**. User: `CONTOSO\abaker` > **Next** > **Next** > **Finish**.
3. On the **Settings** tab, find **Prohibit access to Control Panel**. The **Winning GPO** column tells you which GPO set it.

### Task 3: Group Policy Modeling ("what if?")

HR asks: "What happens if Ada moves to IT?"

1. Right-click **Group Policy Modeling** > **Group Policy Modeling Wizard** > **Next**.
2. User information: **User** > `CONTOSO\abaker`. Computer information: **Computer** > `CONTOSO\CAS-CL1` > **Next**.
3. Leave **Skip to the final page** cleared. Select **Next** until **User and Computer Containers**. Change the **User container** to `OU=IT,OU=Contoso,DC=contoso,DC=com`, then select **Next** until **Finish**.
4. On **Settings**, Control Panel is now set by **IT - Allow Control Panel**: Ada would get it back. Nothing was moved; you simulated it.

<!-- instructor -->
**Results vs Modeling.** Results reads what **really** applied (it needs the user to have signed in on that computer at least once). Modeling calculates what **would** apply, on the DC, without touching the client. Use Modeling before a reorganization; use Results when a user calls.
<!-- /instructor -->

## Optional challenge: starter GPOs

1. In GPMC, select **Starter GPOs** > **Create Starter GPOs Folder**.
2. Right-click **Starter GPOs** > **New** > `Contoso Desktop Baseline`. Edit it and set one **Administrative Templates** setting of your choice.
3. Right-click the starter GPO > **New GPO From Starter GPO** > `CONTOSO - Desktop Baseline`. Open it: the setting is already there.

Starter GPOs hold only **Administrative Templates** settings. They live in `SYSVOL\contoso.com\StarterGPOs` and can be exported as `.cab` files to reuse in another domain.

## Optional challenge: Folder Redirection

1. On CAS-SVR1: `New-Item C:\Redirect -ItemType Directory; New-SmbShare Redirect$ -Path C:\Redirect -FullAccess "Authenticated Users"`.
2. Create a GPO `CONTOSO - Folder Redirection`, link it to **Sales**. In **User Configuration** > **Policies** > **Windows Settings** > **Folder Redirection** > **Documents** > **Properties**: **Basic**, **Create a folder for each user under the root path**, root path `\\CAS-SVR1\Redirect$`.
3. Sign in on CAS-CL1 as `abaker` twice (Folder Redirection needs a foreground sign-in). Save a file in **Documents** and find it in `C:\Redirect\abaker\Documents` on CAS-SVR1.

<!-- instructor -->
**Folder Redirection permissions.** The lab uses wide share permissions for speed. Microsoft's documented NTFS permissions for the root folder are: CREATOR OWNER Full control (subfolders and files only), the users' group "Create folder / Append data" + "List folder / Read data" on **this folder only**, SYSTEM and Administrators Full control. Share it with the customer if they deploy it.

**Software deployment (deck slide 14)** isn't in the lab: GPO software installation only handles `.msi` packages and has no reporting. In the field, customers use Intune, Configuration Manager or winget scripts instead. Explain **Assign to computer** (installs at startup), **Assign to user** (advertised, installs on first use) and **Publish to user** (optional install).
<!-- /instructor -->

## Check yourself

- [ ] Sales users get drive S:, Marketing users don't
- [ ] Standard users can't open Control Panel; IT users can
- [ ] Servers show the sign-in notice
- [ ] `Get-ADDefaultDomainPasswordPolicy` shows 12 characters and lockout after 5
- [ ] labadmin's resultant policy is **PSO-Admins**, lmoreau's is **PSO-IT**
- [ ] No Block Inheritance and no Enforced link left in the domain

<!-- instructor -->
**Knowledge check answers (from the deck).**

1. Group Policy helps manage hundreds of computers by **defining and deploying settings centrally, at site, domain or OU level**.
2. Temporarily disable a GPO causing problems: **disable the GPO link** on the OU's Linked Group Policy Objects tab.
3. Make a GPO take the highest precedence: set the link to **Enforced**.
<!-- /instructor -->

## Key takeaway

Link where the objects are, remember **LSDOU** and "closest wins", and keep overrides rare. Domain password rules live in the domain-linked GPO; everything stricter for specific people goes into a **PSO**. When in doubt, `gpresult /r` tells you what really happened.
