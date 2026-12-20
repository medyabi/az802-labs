# Lab 01-02: Create and manage Active Directory objects

**Time:** 60 minutes
**VMs:** SEA-DC1, SEA-DC2, SEA-SVR1, SEA-CL1
**Sign in as:** `CONTOSO\Administrator` unless a step says otherwise
**Before you start:** Lab 01-01 is complete (two DCs, SVR1 and CL1 joined)

## Scenario

The forest works. Now it needs content. HR sent a list of 20 employees in Seattle and London. IT wants the helpdesk to reset Sales passwords without being Domain Admins. And the web team runs a service under an account whose password hasn't changed since 2019.

Let's fix all of that, the way you'd do it at a customer.

## Objectives

- Design and create an OU structure, and send new computers to the right OU
- Create users in ADAC and in bulk with PowerShell
- Build groups the **AGDLP** way and use them on a file share
- Handle account lifecycle: expiration, disable, reset, bulk move
- Delegate password resets to the helpdesk
- Run a task under a **group managed service account (gMSA)**
- Enable the **AD Recycle Bin** and restore a deleted user

## Concepts in two minutes

**OU or container?**
Both hold objects. Only an **OU** can have a **GPO linked** and **delegated** permissions. `CN=Users` and `CN=Computers` are **containers**. The only OU you get by default is **Domain Controllers**.

**What is AGDLP?**
**A**ccounts go into **G**lobal groups (by role: "Sales"), global groups go into **D**omain **L**ocal groups (by resource: "Sales data, Modify"), and you give **P**ermissions to the domain local group. When someone joins Sales, you change one group membership, not 40 ACLs.

**Why a gMSA?**
A normal service account has a password that a human set and nobody rotates. A **gMSA** has a 240-character password that **AD changes every 30 days**. Servers you allow retrieve it automatically. No human ever knows it.

## Exercise 1: Build the OU structure

### Task 1: Create the top OU in ADAC

1. On SEA-DC1, open **Active Directory Administrative Center** (ADAC).
2. Select **contoso (local)**. In **Tasks**, select **New** > **Organizational Unit**.
3. Name: `Contoso`. Note that **Protect from accidental deletion** is selected. Select **OK**.
4. At the bottom of ADAC, expand **WINDOWS POWERSHELL HISTORY**. ADAC wrote the `New-ADOrganizationalUnit` command for you. That's how ADAC works: it's a GUI on top of PowerShell.

### Task 2: Create the rest with PowerShell

```powershell
$root = "OU=Contoso,DC=contoso,DC=com"
"IT","Sales","Marketing","Servers","Workstations","Groups","Service Accounts" |
    ForEach-Object { New-ADOrganizationalUnit -Name $_ -Path $root }
New-ADOrganizationalUnit -Name London -Path "OU=Sales,$root"
Get-ADOrganizationalUnit -Filter * | Select-Object DistinguishedName
```

### Task 3: Try to delete an OU

1. In ADAC, refresh, right-click **Marketing** > **Delete** > **Yes**.
2. You get **Access is denied**. That's the accidental-deletion protection: a **Deny Delete** entry for Everyone.

Question: how do you delete it when you really mean it? Open its **Properties**, clear **Protect from accidental deletion**, then delete. Don't do it now.

### Task 4: Put the computers where GPOs can reach them

1. Move the two member computers:

   ```powershell
   Get-ADComputer SEA-SVR1 | Move-ADObject -TargetPath "OU=Servers,OU=Contoso,DC=contoso,DC=com"
   Get-ADComputer SEA-CL1  | Move-ADObject -TargetPath "OU=Workstations,OU=Contoso,DC=contoso,DC=com"
   ```

2. Make every **future** domain join land in Workstations instead of `CN=Computers`:

   ```powershell
   redircmp "OU=Workstations,OU=Contoso,DC=contoso,DC=com"
   ```

## Exercise 2: Users and groups

### Task 1: Create one user in ADAC

1. In ADAC, open **Contoso** > **IT**. In **Tasks**, select **New** > **User**.
2. Fill in:
   - First name `Lab`, Last name `Admin`
   - User UPN logon: `labadmin` @contoso.com
   - User SamAccountName logon: `contoso\labadmin`
   - Password: your lab password
3. Select **OK**. Then add the user to **Domain Admins**: right-click **Lab Admin** > **Add to group** > `Domain Admins` > **OK**.

Question: what's the difference between the **UPN** (`labadmin@contoso.com`) and the **pre-Windows 2000** name (`CONTOSO\labadmin`)? Both sign in the same user. The UPN looks like an email address and is what Microsoft Entra ID syncs; the old format is still used by many scripts and legacy apps.

### Task 2: Import 20 users from a CSV file

1. In your **pod**, copy `users.csv` (course repository, `module-01-ad-ds/files`) to `C:\AZ802-Scripts`, then push it to SEA-DC1:

   ```powershell
   Copy-VMFile -Name SEA-DC1 -SourcePath C:\AZ802-Scripts\users.csv `
     -DestinationPath C:\Labfiles\users.csv -CreateFullPath -FileSource Host
   ```

2. On SEA-DC1, look at the file: `Import-Csv C:\Labfiles\users.csv | Format-Table`
3. Create the users in the OU of their department:

   ```powershell
   $pwd = Read-Host "Initial password for the 20 users" -AsSecureString
   Import-Csv C:\Labfiles\users.csv | ForEach-Object {
       New-ADUser -Name "$($_.FirstName) $($_.LastName)" `
         -GivenName $_.FirstName -Surname $_.LastName `
         -SamAccountName $_.SamAccountName `
         -UserPrincipalName "$($_.SamAccountName)@contoso.com" `
         -Department $_.Department -City $_.City -Title $_.Title `
         -Path "OU=$($_.Department),OU=Contoso,DC=contoso,DC=com" `
         -AccountPassword $pwd -Enabled $true
   }
   Get-ADUser -Filter * -SearchBase "OU=Contoso,DC=contoso,DC=com" -Properties City, Department |
       Format-Table Name, Department, City
   ```

### Task 3: Build the groups with AGDLP

1. Create the groups:

   ```powershell
   $g = "OU=Groups,OU=Contoso,DC=contoso,DC=com"
   New-ADGroup -Name G_Sales      -GroupScope Global      -GroupCategory Security -Path $g
   New-ADGroup -Name G_Marketing  -GroupScope Global      -GroupCategory Security -Path $g
   New-ADGroup -Name G_HelpDesk   -GroupScope Global      -GroupCategory Security -Path $g
   New-ADGroup -Name DL_SalesData_Modify -GroupScope DomainLocal -GroupCategory Security -Path $g
   New-ADGroup -Name DL_SalesData_Read   -GroupScope DomainLocal -GroupCategory Security -Path $g
   ```

2. **A** into **G**:

   ```powershell
   Get-ADUser -Filter "Department -eq 'Sales'"     | ForEach-Object { Add-ADGroupMember G_Sales $_ }
   Get-ADUser -Filter "Department -eq 'Marketing'" | ForEach-Object { Add-ADGroupMember G_Marketing $_ }
   Add-ADGroupMember G_HelpDesk -Members lmoreau, mnowak
   ```

3. **G** into **DL**:

   ```powershell
   Add-ADGroupMember DL_SalesData_Modify -Members G_Sales
   Add-ADGroupMember DL_SalesData_Read   -Members G_Marketing
   ```

4. **DL** gets the **P**ermission. On **SEA-SVR1**, create the share:

   ```powershell
   New-Item C:\Data\Sales -ItemType Directory
   $acl = Get-Acl C:\Data\Sales
   $acl.SetAccessRuleProtection($true, $true)       # stop inheriting, keep a copy
   $acl.Access | Where-Object IdentityReference -like "*\Users" |
       ForEach-Object { $acl.RemoveAccessRule($_) } | Out-Null
   $flags = "ContainerInherit,ObjectInherit"
   $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule("CONTOSO\DL_SalesData_Modify","Modify",$flags,"None","Allow")))
   $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule("CONTOSO\DL_SalesData_Read","ReadAndExecute",$flags,"None","Allow")))
   Set-Acl C:\Data\Sales $acl
   New-SmbShare -Name Sales -Path C:\Data\Sales -FullAccess "Authenticated Users"
   ```

5. Test it. Sign in to **SEA-CL1** as `CONTOSO\abaker` (Sales). Run:

   ```powershell
   "Q1 forecast" | Out-File \\SEA-SVR1\Sales\forecast.txt
   Get-ChildItem \\SEA-SVR1\Sales
   ```

   It works. Sign out, then sign in as `CONTOSO\ghall` (Marketing). Try the same `Out-File`: **Access denied**. `Get-ChildItem` works. Sign out.

Question: Ada wasn't given any permission directly. Why could she write? Because Ada ∈ G_Sales ∈ DL_SalesData_Modify, which has Modify. Follow the chain: that's AGDLP.

## Exercise 3: Account lifecycle

### Task 1: A contractor with an end date

1. In ADAC, open **Contoso** > **Marketing** > **Jack Kim** > **Properties**.
2. In **Account**, set **Account expires** to **End of** the last day of next month. **OK**.
3. Check with PowerShell: `Get-ADUser jkim -Properties AccountExpirationDate | Select-Object Name, AccountExpirationDate`

### Task 2: Reset a password and force a change

1. In ADAC, right-click **Ben Carter** > **Reset password**.
2. Type a new password and select **User must change password at next logon**. **OK**.
3. The PowerShell way, for Emma Fischer:

   ```powershell
   Set-ADAccountPassword efischer -Reset -NewPassword (Read-Host "New password" -AsSecureString)
   Set-ADUser efischer -ChangePasswordAtLogon $true
   ```

### Task 3: Bulk move and disable the London sales team

Contoso is reorganizing London Sales. Their accounts go into the **Sales\London** OU, disabled until their new managers approve them.

1. In ADAC, select **contoso (local)**. In the search box at the top, select **Add criteria** > **City** > **is** `London`. Also add **Department** **is** `Sales`.
2. Select all results (Ctrl+A). Right-click > **Move** > **Contoso** > **Sales** > **London** > **OK**.
3. With the four users still selected, right-click > **Disable**.
4. Check:

   ```powershell
   Get-ADUser -Filter * -SearchBase "OU=London,OU=Sales,OU=Contoso,DC=contoso,DC=com" |
       Format-Table Name, Enabled
   ```

### Task 4: Re-enable them with a forced password change

The managers approved. Re-enable the accounts, all at once, and make each user pick a new password:

```powershell
Get-ADUser -Filter * -SearchBase "OU=London,OU=Sales,OU=Contoso,DC=contoso,DC=com" |
    ForEach-Object {
        Enable-ADAccount $_
        Set-ADUser $_ -ChangePasswordAtLogon $true
    }
```

## Exercise 4: Delegate password resets to the helpdesk

### Task 1: Run the Delegation of Control wizard

1. On SEA-DC1, open **Active Directory Users and Computers**.
2. Expand **contoso.com** > **Contoso**. Right-click **Sales** > **Delegate Control** > **Next**.
3. **Add** > `G_HelpDesk` > **OK** > **Next**.
4. Select **Reset user passwords and force password change at next logon** > **Next** > **Finish**.

### Task 2: Test it as a helpdesk technician

1. On **SEA-CL1**, sign in as `CONTOSO\Administrator` and install the AD PowerShell module:

   ```powershell
   Install-WindowsFeature RSAT-AD-PowerShell
   ```

   (On Windows 11 you'd use **Settings** > **System** > **Optional features** > **RSAT: Active Directory Domain Services**.)

2. Sign out and sign in as `CONTOSO\lmoreau` (helpdesk).
3. Reset a **Sales** user: it works.

   ```powershell
   Set-ADAccountPassword pquinn -Reset -NewPassword (Read-Host -AsSecureString)
   ```

4. Reset an **IT** user: **Access is denied**.

   ```powershell
   Set-ADAccountPassword nokafor -Reset -NewPassword (Read-Host -AsSecureString)
   ```

Question: did the London users (in **Sales\London**) inherit the delegation? Try `cdumas`. Yes: permissions set on an OU flow down to child OUs.

## Exercise 5: Group managed service account

The web team needs a scheduled job on SEA-SVR1 that writes a report. It will run as a gMSA.

### Task 1: Create the KDS root key

gMSA passwords are derived from a forest-wide **KDS root key**. On SEA-DC1:

```powershell
Add-KdsRootKey -EffectiveTime ((Get-Date).AddHours(-10))
```

Why `-10 hours`? By default, a new key becomes usable after 10 hours, so that it has replicated to every DC. Backdating it is a **lab shortcut only**. In production, run `Add-KdsRootKey -EffectiveImmediately` and wait 10 hours.

### Task 2: Create the gMSA

```powershell
New-ADGroup -Name G_WebServers -GroupScope Global -Path "OU=Groups,OU=Contoso,DC=contoso,DC=com"
Add-ADGroupMember G_WebServers -Members (Get-ADComputer SEA-SVR1)
New-ADServiceAccount -Name gmsaWeb -DNSHostName gmsaWeb.contoso.com `
  -PrincipalsAllowedToRetrieveManagedPassword G_WebServers `
  -Path "OU=Service Accounts,OU=Contoso,DC=contoso,DC=com"
```

### Task 3: Install and test it on SEA-SVR1

1. SEA-SVR1 has to pick up its new group membership. Restart it: `Restart-Computer SEA-SVR1 -Force` (from SEA-DC1).
2. On SEA-SVR1, as CONTOSO\Administrator:

   ```powershell
   Install-WindowsFeature RSAT-AD-PowerShell
   Install-ADServiceAccount gmsaWeb
   Test-ADServiceAccount gmsaWeb
   ```

   `Test-ADServiceAccount` returns **True**: this server can retrieve the password.

### Task 4: Run a scheduled task as the gMSA

1. Give the gMSA the right to run batch jobs. Run `secpol.msc` > **Local Policies** > **User Rights Assignment** > **Log on as a batch job** > **Add User or Group** > **Object Types**, select **Service Accounts** > type `gmsaWeb` > **Check Names** > **OK** > **OK**.
2. Create the task:

   ```powershell
   New-Item C:\Reports -ItemType Directory -Force
   icacls C:\Reports /grant 'CONTOSO\gmsaWeb$:(OI)(CI)M'
   $action    = New-ScheduledTaskAction -Execute powershell.exe `
                  -Argument '-NoProfile -Command "whoami | Out-File C:\Reports\whoami.txt"'
   $principal = New-ScheduledTaskPrincipal -UserId 'CONTOSO\gmsaWeb$' -LogonType Password
   Register-ScheduledTask -TaskName WebReport -Action $action -Principal $principal
   Start-ScheduledTask WebReport
   Start-Sleep 5
   Get-Content C:\Reports\whoami.txt
   ```

   The file says `contoso\gmsaweb$`. No password was typed anywhere.

## Exercise 6: AD Recycle Bin

### Task 1: Enable it

1. In ADAC, select **contoso (local)**. In **Tasks**, select **Enable Recycle Bin** > **OK**. Read the warning: **you can't disable it** once it's on. Select **OK**, then refresh ADAC (F5).
2. The PowerShell equivalent, for reference:

   ```powershell
   Enable-ADOptionalFeature 'Recycle Bin Feature' -Scope ForestOrConfigurationSet -Target contoso.com
   ```

### Task 2: Delete and restore a user

1. Check Victor Weber's groups: `Get-ADPrincipalGroupMembership vweber | Select-Object Name`
2. Delete him:

   ```powershell
   Remove-ADUser vweber -Confirm:$false
   ```

3. In ADAC, open **contoso (local)** > **Deleted Objects**. Victor is there. Right-click > **Restore**.
4. Run the group check again. **G_Marketing** is back. The Recycle Bin restores the object **with all its attributes**, group memberships included.
5. Delete and restore one more, the PowerShell way:

   ```powershell
   Remove-ADUser rsaidi -Confirm:$false
   Get-ADObject -Filter "samAccountName -eq 'rsaidi'" -IncludeDeletedObjects | Restore-ADObject
   ```

## Check yourself

- [ ] The Contoso OU tree exists; SEA-SVR1 is in **Servers**, SEA-CL1 in **Workstations**
- [ ] 20 users in their department OUs, London Sales users in **Sales\London**, enabled
- [ ] Ada can write to `\\SEA-SVR1\Sales`; Grace can only read
- [ ] Liam (helpdesk) can reset Sales passwords but not IT passwords
- [ ] The **WebReport** task writes `contoso\gmsaweb$`
- [ ] The Recycle Bin is on and Victor and Rania are back

## Key takeaway

OUs are for **GPOs and delegation**, groups are for **permissions**. Put accounts into role groups, role groups into resource groups, and permissions on resource groups. Retire service account passwords with gMSAs, and turn on the Recycle Bin on day one.
