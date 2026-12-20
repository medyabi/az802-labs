# Lab 01-01: Deploy and manage AD DS domain controllers

**Time:** 60 minutes
**VMs:** SEA-DC1, SEA-DC2, SEA-SVR1, SEA-CL1
**Sign in as:** `Administrator` with your lab password (then `CONTOSO\Administrator` once the domain exists)

## Scenario

Contoso has no directory. Users have local accounts on every server, and nobody knows who can open what.

Your job today: build the **contoso.com** forest with two domain controllers, describe its physical layout with **sites**, and learn who holds the five **operations master** roles.

## Objectives

- Promote the first domain controller of a new forest
- Add a second domain controller
- Join member computers to the domain
- Create a site, map a subnet, and move a domain controller between sites
- Find, transfer and move back the FSMO roles

## Concepts in two minutes

**What's the difference between a forest and a domain?**
A **domain** is an administrative and replication unit: every DC in it holds a full copy of its users, groups and computers. A **forest** is one or more domains that share a **schema**, a **configuration** and a **global catalog**. The forest is the real **security boundary**. If someone owns one domain, assume they can reach the whole forest.

**Why two steps to build a DC?**
First you install the AD DS **binaries** (the role). Then you **promote** the server: this creates the database (`Ntds.dit`), the `SYSVOL` share and the DNS records.

**Logical vs physical?**
Domains, OUs and the forest are **logical**: they follow how you manage things. **Sites** and **subnets** are **physical**: they follow your network. A user in Paris should sign in against a DC in Paris, not across the WAN.

<!-- instructor -->
**Field example.** A retail customer with 120 shops had one site, "Default-First-Site-Name", for everything. Every morning at 9:00, all tills authenticated against whichever DC answered first, often in another country. Creating sites and subnets cut sign-in time from about 40 seconds to 3. Sites are boring until the WAN bill arrives.

**Windows Server 2025 changes to mention**

- New **Windows Server 2025 functional level** (DomainLevel/ForestLevel 10). New forests need at least the Windows Server 2016 level.
- New DCs are installed with a **32k page capable database**, running in 8k simulation mode until you enable the **Database 32k pages optional feature** (forest-wide, irreversible).
- SYSVOL must already use **DFSR**. FRS was removed in Windows Server 2019: a domain still on FRS can't accept a 2019/2022/2025 DC.
<!-- /instructor -->

## Exercise 1: Create the contoso.com forest

### Task 1: Install the AD DS role on SEA-DC1

1. Sign in to **SEA-DC1**.
2. In **Server Manager**, select **Manage** > **Add Roles and Features**.
3. Select **Next** until **Server Roles**. Select **Active Directory Domain Services**, then **Add Features**.
4. Select **Next** until **Confirmation**, then **Install**. Don't close the wizard.

Question: is SEA-DC1 a domain controller now? **No.** You only copied the binaries. Nothing is promoted yet.

### Task 2: Promote SEA-DC1

1. When the installation finishes, select **Promote this server to a domain controller**.
2. On **Deployment Configuration**, select **Add a new forest**. Root domain name: `contoso.com`. Select **Next**.
3. On **Domain Controller Options**:
   - Forest functional level: **Windows Server 2025**
   - Domain functional level: **Windows Server 2025**
   - Leave **DNS server** and **Global Catalog (GC)** selected. **Read only domain controller (RODC)** is greyed out. Why? The first DC of a forest can't be read-only: there's nothing to replicate from.
   - Type a **DSRM password**. Use your lab password.
4. On **DNS Options**, ignore the delegation warning and select **Next**. (There's no parent `com` zone you control.)
5. Keep the NetBIOS name **CONTOSO**.
6. On **Paths**, note the defaults: `C:\Windows\NTDS` and `C:\Windows\SYSVOL`.
7. On **Review Options**, select **View script**. This is the PowerShell the wizard runs. Keep it open in Notepad: you'll use the same cmdlets for SEA-DC2.
8. Select **Next**, wait for the prerequisite check, then **Install**. The server restarts.

<!-- instructor -->
The equivalent PowerShell is:

```powershell
Install-ADDSForest -DomainName contoso.com -DomainNetbiosName CONTOSO `
  -ForestMode Win2025 -DomainMode Win2025 -InstallDns
```

**Common error.** "The local Administrator account password does not meet requirements" at the prerequisite check: the local Administrator password becomes the domain Administrator password, so it must be complex. Make sure the lab password has upper case, lower case and digits.

**DSRM password.** Ask the class: what is it for? It's the local administrator password used when you boot the DC into **Directory Services Restore Mode** to restore AD. In real life, store it in your password vault; people forget it and discover the problem during a disaster.
<!-- /instructor -->

### Task 3: Explore the new domain

1. Sign in to SEA-DC1 as **CONTOSO\Administrator**.
2. Open PowerShell and run:

   ```powershell
   Get-ADForest | Select-Object Name, ForestMode, SchemaMaster, DomainNamingMaster, GlobalCatalogs
   Get-ADDomain | Select-Object DNSRoot, DomainMode, PDCEmulator, RIDMaster, InfrastructureMaster
   Get-ChildItem C:\Windows\NTDS
   Get-SmbShare | Where-Object Name -in 'SYSVOL','NETLOGON'
   Resolve-DnsName _ldap._tcp.dc._msdcs.contoso.com -Type SRV
   ```

   Answer these questions from the output:
   - Which server holds all five FSMO roles?
   - What file in `C:\Windows\NTDS` is the AD database?
   - What does the SRV record tell a client?

3. Add a DNS forwarder so the domain can resolve Internet names:

   ```powershell
   Set-DnsServerForwarder -IPAddress 8.8.8.8, 1.1.1.1
   Resolve-DnsName learn.microsoft.com
   ```

4. Check the database page size state:

   ```powershell
   Get-ADOptionalFeature -Filter * | Select-Object Name, EnabledScopes
   ```

   The **Database 32k pages feature** is listed but not enabled. Leave it that way.

<!-- instructor -->
**Answers.** SEA-DC1 holds all five roles (first DC of the forest). `ntds.dit` is the database; the `.log`/`.jrs` files are transaction logs. The SRV record says "for LDAP in contoso.com, talk to sea-dc1.contoso.com on port 389": that's how clients **find** DCs. No SRV records, no domain sign-in.

**Why not enable 32k pages now?** It's forest-wide and **can't be undone**, and old 8k backups become unusable. In the field, enable it only after every DC is Windows Server 2025, replication is healthy, and you have verified that the backup software supports it.
<!-- /instructor -->

## Exercise 2: Add a second domain controller

One DC is a single point of failure. Microsoft's guidance: **at least two DCs per domain**, and usually two per site.

### Task 1: Promote SEA-DC2 with PowerShell

1. Sign in to **SEA-DC2** as the local `Administrator`.
2. Its DNS server is already 172.16.10.10 (SEA-DC1). Check that it can find the domain:

   ```powershell
   Resolve-DnsName contoso.com
   ```

3. Install the role and promote the server:

   ```powershell
   Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
   Install-ADDSDomainController -DomainName contoso.com -InstallDns `
     -Credential (Get-Credential CONTOSO\Administrator)
   ```

4. Enter the DSRM password when asked and confirm with **A** (Yes to All). The server restarts.

### Task 2: Check replication

1. Sign in to SEA-DC2 as **CONTOSO\Administrator**.
2. Set each DC to use the other one as its first DNS server, and itself second:

   ```powershell
   # on SEA-DC2
   Set-DnsClientServerAddress -InterfaceAlias Lab -ServerAddresses 172.16.10.10, 127.0.0.1
   ```

   ```powershell
   # on SEA-DC1
   Set-DnsClientServerAddress -InterfaceAlias Lab -ServerAddresses 172.16.10.11, 127.0.0.1
   ```

3. On SEA-DC1, run:

   ```powershell
   repadmin /replsummary
   repadmin /showrepl SEA-DC2
   ```

   You want **0 failures**. `/showrepl` lists each **naming context** (partition) replicated from SEA-DC1: domain, configuration, schema, and the two DNS application partitions.

4. Prove it works. On SEA-DC1, create a test user:

   ```powershell
   New-ADUser -Name ReplTest -Enabled $false
   ```

   On SEA-DC2, run `Get-ADUser ReplTest`. It appears within seconds. Delete it: `Remove-ADUser ReplTest -Confirm:$false`.

<!-- instructor -->
**Why point each DC to its partner for DNS?** If a DC points only to itself and its DNS zone is empty after a restore or a long outage, it can't find its partners to replicate the zone back: an "island". Pointing first to a partner and second to loopback is the common best practice.

**Upgrading existing DCs (deck slide).** Customers on 2016/2019 ask "in-place upgrade or new DCs?" The recommended path is what you just did: add new 2025 DCs, move the FSMO roles, check replication, demote the old DCs, then raise the functional levels. In-place upgrade is supported from Windows Server 2012 R2 onward, but a clean DC is easier to support and keeps the full 32k-capable database.
<!-- /instructor -->

### Task 3: Join the member computers

1. On **SEA-SVR1**, run:

   ```powershell
   Add-Computer -DomainName contoso.com -Credential (Get-Credential CONTOSO\Administrator) -Restart
   ```

2. Do the same on **SEA-CL1**.
3. On SEA-DC1, check:

   ```powershell
   Get-ADComputer -Filter * | Select-Object Name, DistinguishedName
   ```

Question: in which container did SEA-SVR1 and SEA-CL1 land? In **CN=Computers**. Remember this: it's a **container**, not an OU. You can't link a GPO to it. You'll fix that in Lab 01-02.

## Exercise 3: Sites and subnets

Contoso is opening a branch in **Paris** on the network 172.16.20.0/24.

### Task 1: Rename the default site and map the Casablanca subnet

1. On SEA-DC1, open **Active Directory Sites and Services**.
2. Expand **Sites**. Right-click **Default-First-Site-Name** > **Rename** > `Casablanca`.
3. Right-click **Subnets** > **New Subnet**. Prefix `172.16.10.0/24`, site **Casablanca**, **OK**.

### Task 2: Create the Paris site with PowerShell

```powershell
New-ADReplicationSite -Name Paris
New-ADReplicationSubnet -Name 172.16.20.0/24 -Site Paris
New-ADReplicationSiteLink -Name "Casablanca-Paris" -SitesIncluded Casablanca, Paris `
  -Cost 100 -ReplicationFrequencyInMinutes 15 -InterSiteTransportProtocol IP
Get-ADReplicationSite -Filter * | Select-Object Name
```

Refresh the console. Paris appears with its subnet and the new site link under **Inter-Site Transports** > **IP**.

Question: why does a site link have a **cost**? When several paths exist between sites, replication and DC location prefer the **lowest total cost**. A fast fibre link gets a low cost; a backup VPN gets a high one.

### Task 3: Move SEA-DC2 to Paris and back

1. In **Sites and Services**, expand **Casablanca** > **Servers**. Right-click **SEA-DC2** > **Move** > **Paris** > **OK**.
2. On SEA-DC2, run:

   ```powershell
   Restart-Service Netlogon
   nltest /dsgetsite
   repadmin /showrepl SEA-DC2
   ```

   `nltest` answers **Paris**. `repadmin` now shows replication from SEA-DC1 coming through the **inter-site** topology.

3. In the field, you would also give SEA-DC2 an IP in 172.16.20.0/24. Our lab has only one network, so move it back:

   ```powershell
   Move-ADDirectoryServer -Identity SEA-DC2 -Site Casablanca
   ```

<!-- instructor -->
**Key point.** A **client** finds its site from its IP address and the subnet objects. A **DC** gets its site from where its **server object** sits in Sites and Services. That's why you move the server object, not the IP, to change a DC's site. If a DC's IP doesn't match its site's subnets, clients may authenticate against the "wrong" DC and you'll see event 5807 (clients from unmapped subnets) in the Netlogon log.

**Field check that always pays off:** look at `C:\Windows\debug\netlogon.log` on a DC for `NO_CLIENT_SITE` entries. Each one is a subnet nobody added to AD.
<!-- /instructor -->

## Exercise 4: Operations masters (FSMO roles)

Most of AD is **multi-master**: any DC accepts changes. Five jobs can't be shared. One DC does each:

| Role | Scope | What it does |
|---|---|---|
| Schema master | Forest | The only DC that can change the schema |
| Domain naming master | Forest | Adds and removes domains |
| RID master | Domain | Gives each DC blocks of RIDs to build SIDs |
| PDC emulator | Domain | Time source, urgent password changes, default target for GPO edits |
| Infrastructure master | Domain | Updates references to objects in other domains |

### Task 1: Find the role holders

On SEA-DC1:

```powershell
netdom query fsmo
```

All five are on SEA-DC1.

### Task 2: Transfer roles to SEA-DC2

1. Transfer the **RID master** and **PDC emulator** with PowerShell:

   ```powershell
   Move-ADDirectoryServerOperationsMasterRole -Identity SEA-DC2 `
     -OperationMasterRole RIDMaster, PDCEmulator -Confirm:$false
   ```

2. Transfer the **Infrastructure master** with the GUI:
   1. Open **Active Directory Users and Computers**.
   2. Right-click **contoso.com** > **Change Domain Controller** > select **SEA-DC2** > **OK**.
   3. Right-click **contoso.com** > **Operations Masters** > **Infrastructure** tab > **Change** > **Yes**.

3. Run `netdom query fsmo` again. Three roles are now on SEA-DC2.
4. On **SEA-SVR1**, run `w32tm /query /source`. Wait a minute and run it again (or run `w32tm /resync`). Which DC does the domain time hierarchy end at? The **PDC emulator**.

<!-- instructor -->
**Why "Change Domain Controller" first?** The GUI transfers the role **to the DC it's connected to**. Trainees often get "The current operations master cannot be transferred to another computer" because they're still connected to the current holder.

**Time.** Only the PDC emulator of the forest root domain should sync with an external source (`w32tm /config /manualpeerlist:... /syncfromflags:manual /reliable:yes`). When you move the PDC role in production, move that configuration too. Kerberos tolerates 5 minutes of clock skew; beyond that, sign-ins fail with confusing errors.
<!-- /instructor -->

### Task 3: Transfer vs seize

You **transfer** a role when both DCs are online: a clean handover.

You **seize** a role only when the holder is **dead for good**. The command is the same with `-Force`, or `ntdsutil` > `roles` > `seize`. After a seize, the old DC must **never** come back online. Rebuild it.

Don't seize anything in this lab. Instead, move every role back to SEA-DC1 with one command:

```powershell
Move-ADDirectoryServerOperationsMasterRole -Identity SEA-DC1 `
  -OperationMasterRole SchemaMaster, DomainNamingMaster, RIDMaster, PDCEmulator, InfrastructureMaster `
  -Confirm:$false
netdom query fsmo
```

<!-- instructor -->
**Field example of a seize gone wrong.** A customer seized the RID master after a DC "died", then a technician repaired the server and powered it on. Two DCs handed out the same RID pool: duplicate SIDs, users accessing each other's files. Rule: seize = the old DC is formatted, or at least its metadata is cleaned with `ntdsutil metadata cleanup` (or by deleting it in ADUC/Sites and Services, which does the cleanup for you).
<!-- /instructor -->

## Optional challenge: pre-create an RODC account

A **read-only DC (RODC)** suits a branch with weak physical security. Its database is read-only and caches only the passwords you allow.

Pre-create the account for a future RODC in Paris, without building it:

```powershell
Add-ADDSReadOnlyDomainControllerAccount -DomainControllerAccountName PAR-RODC1 `
  -DomainName contoso.com -SiteName Paris
Get-ADDomainController -Filter { IsReadOnly -eq $true } | Select-Object Name, Site
```

Open **Active Directory Users and Computers** > **Domain Controllers** > **PAR-RODC1** (unoccupied DC account) > **Properties** > **Password Replication Policy**. Note the default **Allowed** and **Denied RODC Password Replication Group** entries.

Clean up: delete the PAR-RODC1 account from the **Domain Controllers** OU.

<!-- instructor -->
**Field note.** "Staged" RODC installation lets a branch technician with no domain rights finish the promotion: you delegate the account in `-DelegatedAdministratorAccountName`. Ask the class who should be in the Allowed group: the branch users and their computers, never admins.
<!-- /instructor -->

## Check yourself

- [ ] `Get-ADForest` shows **Windows2025Forest** and two global catalogs
- [ ] `repadmin /replsummary` shows 0 failures
- [ ] SEA-SVR1 and SEA-CL1 are domain members
- [ ] Sites **Casablanca** and **Paris** exist with their subnets and a site link
- [ ] SEA-DC2 is back in Casablanca
- [ ] All five FSMO roles are on SEA-DC1

<!-- instructor -->
**Knowledge check answers (from the deck).**

1. First DC of a forest, enabled by default: **Global catalog** (DNS is also selected by default in the wizard; RODC isn't possible).
2. The global catalog contains **all objects and some attributes** from all domains (the partial attribute set).
3. Forest-level operations master: **Domain naming** (and schema master).
<!-- /instructor -->

## Key takeaway

A forest is your security boundary, a domain is your replication and admin unit, sites follow the network. Five FSMO roles live on single DCs: know where they are before a DC fails, transfer them while you can, and seize only as a last resort.
