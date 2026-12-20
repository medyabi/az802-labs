# Lab 01-05: Manage advanced features of AD DS

**Time:** 75 minutes
**VMs:** SEA-DC1, SEA-DC2, SEA-SVR1, ADT-DC1 (new). Shut down SEA-CL1 to free memory.
**Sign in as:** `CONTOSO\Administrator` or `ADATUM\Administrator`, as each step says
**Before you start:** Labs 01-01 to 01-04 are complete

## Scenario

Contoso's security team wants admin accounts **out of the production forest**. The plan: a small, hardened forest, **adatum.com**, holds the administrators. Contoso trusts it, so Adatum admins can manage Contoso servers, but nothing in Contoso can touch Adatum.

At the same time, the AD team wants to know how healthy replication really is, and an application vendor asks for a **custom directory partition** that replicates only to the DCs that need it.

## Objectives

- Build a second forest and configure DNS between the forests
- Create a **one-way forest trust** with **selective authentication**
- Grant **Allowed to Authenticate** on one server and prove the others stay closed
- Relate the setup to **ESAE** and the **clean-source principle**
- Monitor DCs with performance counters, `repadmin`, `dcdiag` and PowerShell
- Break replication, find the cause and repair it
- Create, replicate and delete a custom **application partition** with `ntdsutil`

## Concepts in two minutes

**Which way does a trust go?**
Think of it as "who trusts whom". **Contoso trusts Adatum** means Contoso accepts Adatum's word about who a user is. So **Adatum users** can access **Contoso resources**. The trust direction and the access direction are **opposite**. In the wizard, that's an **outgoing** trust on the Contoso side and an **incoming** trust on the Adatum side.

**Transitive?**
A **forest trust** is transitive **inside** the two forests: every domain of Adatum is trusted by every domain of Contoso. It's **not** transitive to a third forest. If A trusts B and B trusts C, A doesn't trust C.

**Forest-wide or selective authentication?**
**Forest-wide**: every trusted user is treated as an **Authenticated User** in your forest, so he can authenticate to anything that allows Authenticated Users. **Selective**: nobody from the trusted forest can authenticate to a computer unless you grant **Allowed to Authenticate** on **that** computer.

<!-- instructor -->
**ESAE in 2026: be precise with customers.** ESAE ("red forest") was Microsoft's recommended admin design for years. Microsoft retired it as the **general** recommendation in favour of the **Enterprise Access Model** and **privileged access strategy** (tiering, PAWs, Microsoft Entra PIM, Defender for Identity). ESAE still fits specific cases: highly regulated or air-gapped environments, or recovery from a full compromise. The exam still tests it, and its building blocks (one-way trust, selective authentication, clean source) are exactly what this lab teaches.

**Field example.** After a ransomware incident, a manufacturer rebuilt a clean admin forest in 72 hours exactly like this lab: one-way trust, selective authentication, Allowed to Authenticate on a handful of Tier 0 servers only. The attacker's stolen production credentials were useless against the admin forest.
<!-- /instructor -->

## Exercise 1: Build the adatum.com forest

### Task 1: Create ADT-DC1

1. On SEA-CL1, shut it down: `Stop-Computer -Force`.
2. In your **pod**, in an elevated PowerShell:

   ```powershell
   Set-Location C:\AZ802-Scripts
   .\New-AZ802LabVMs.ps1 -IsoPath (Get-ChildItem C:\ISO\*.iso | Select-Object -First 1).FullName -VMName ADT-DC1
   ```

   The template already exists, so this takes a few minutes. Use the **same** lab password.

### Task 2: Promote ADT-DC1

1. Sign in to **ADT-DC1** as `Administrator`.
2. Run:

   ```powershell
   Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
   Install-ADDSForest -DomainName adatum.com -DomainNetbiosName ADATUM `
     -ForestMode Win2025 -DomainMode Win2025 -InstallDns
   ```

3. Enter the DSRM password, confirm with **A**. The server restarts.

### Task 3: Create the admin accounts

Sign in to ADT-DC1 as `ADATUM\Administrator`:

```powershell
Set-DnsServerForwarder -IPAddress 8.8.8.8
New-ADOrganizationalUnit Admins
New-ADGroup G_TierAdmins -GroupScope Global -Path "OU=Admins,DC=adatum,DC=com"
$pwd = Read-Host "Password for adm-alice" -AsSecureString
New-ADUser adm-alice -AccountPassword $pwd -Enabled $true -Path "OU=Admins,DC=adatum,DC=com"
Add-ADGroupMember G_TierAdmins -Members adm-alice
Add-ADGroupMember "Domain Admins" -Members adm-alice
```

Alice is an admin of the Adatum forest. Can she do anything in Contoso? Not yet: the forests don't know each other.

## Exercise 2: Name resolution between the forests

A trust needs each forest to find the other's DCs. Each side gets a **conditional forwarder**.

1. On **SEA-DC1**:

   ```powershell
   Add-DnsServerConditionalForwarderZone -Name adatum.com -MasterServers 172.16.10.40 `
     -ReplicationScope Forest
   Resolve-DnsName _ldap._tcp.dc._msdcs.adatum.com -Type SRV
   ```

   `-ReplicationScope Forest` stores the forwarder in AD, so SEA-DC2 gets it too.

2. On **ADT-DC1**:

   ```powershell
   Add-DnsServerConditionalForwarderZone -Name contoso.com -MasterServers 172.16.10.10, 172.16.10.11 `
     -ReplicationScope Forest
   Resolve-DnsName _ldap._tcp.dc._msdcs.contoso.com -Type SRV
   ```

Both sides answer with SRV records. DNS is ready.

<!-- instructor -->
**Conditional forwarder or stub zone?** A stub zone copies the NS records of the other zone and follows changes when DCs are added; a conditional forwarder is static (you update the IPs yourself). Both work. Most customers use conditional forwarders because they're simpler and work across firewalls where zone transfers are blocked.

**Ports.** Between real forests, trusts need DNS (53), Kerberos (88), LDAP (389), SMB (445), RPC endpoint mapper (135) and the dynamic RPC range. "The trust can't be validated" is usually a firewall.
<!-- /instructor -->

## Exercise 3: Create the one-way forest trust

**Goal:** Contoso trusts Adatum. Adatum admins can reach Contoso, not the other way around.

1. On **SEA-DC1**, open **Active Directory Domains and Trusts**.
2. Right-click **contoso.com** > **Properties** > **Trusts** tab > **New Trust** > **Next**.
3. Trust Name: `adatum.com` > **Next**.
4. Trust Type: **Forest trust** > **Next**.
5. Direction of Trust: **One-way: outgoing** > **Next**.
   *Outgoing*: Contoso trusts Adatum. Users in Adatum can be authenticated in Contoso.
6. Sides of Trust: **Both this domain and the specified domain** > **Next**. Enter `ADATUM\Administrator` and its password.
7. Outgoing Trust Authentication Level: **Selective authentication** > **Next**.
8. Select **Next** on the summary, then **Next**.
9. Confirm Outgoing Trust: **Yes, confirm the outgoing trust** > **Next** > **Finish**.
10. On the **Trusts** tab, select the adatum.com trust > **Properties** > **Validate**. It succeeds.

Check from both sides:

```powershell
# on SEA-DC1
Get-ADTrust -Filter * | Select-Object Name, Direction, ForestTransitive, SelectiveAuthentication
```

```powershell
# on ADT-DC1
Get-ADTrust -Filter * | Select-Object Name, Direction, ForestTransitive
```

SEA-DC1 shows **Outbound** with **SelectiveAuthentication True**. ADT-DC1 shows **Inbound**.

<!-- instructor -->
**Direction quiz** to run with the class: "On which side would you see 'Domains that trust this domain (incoming trusts)'?" Answer: **ADT-DC1** lists contoso.com there, because Contoso trusts it.

**SID filtering** (domain quarantine) is on by default for forest trusts: SIDs in a user's SID-History that don't belong to the trusted forest are dropped. Never disable it except during a migration with ADMT, and re-enable it after.
<!-- /instructor -->

## Exercise 4: Selective authentication in action

### Task 1: Prepare a share on SEA-SVR1

On **SEA-SVR1** as `CONTOSO\Administrator`:

```powershell
New-Item C:\Tools -ItemType Directory -Force
"Admin tools" | Out-File C:\Tools\readme.txt
New-SmbShare -Name Tools -Path C:\Tools -FullAccess "ADATUM\G_TierAdmins", "CONTOSO\Domain Admins"
icacls C:\Tools /grant "ADATUM\G_TierAdmins:(OI)(CI)M"
```

Adatum's group already has share and NTFS permissions.

### Task 2: Try as Alice

1. Sign in to **ADT-DC1** as `ADATUM\adm-alice`.
2. Run:

   ```powershell
   Get-ChildItem \\SEA-SVR1.contoso.com\Tools
   ```

   **Access denied**, even though Alice's group has Full Control on the share. Why? With selective authentication, Alice can't even **authenticate** to SEA-SVR1. Permissions are never evaluated.

### Task 3: Grant Allowed to Authenticate on SEA-SVR1 only

1. On **SEA-DC1**, open **Active Directory Users and Computers** > **View** > **Advanced Features**.
2. Go to **Contoso** > **Servers** > **SEA-SVR1** > **Properties** > **Security** tab.
3. **Add** > **Locations** > **adatum.com** > **OK**. Type `G_TierAdmins` > **Check Names** > **OK**.
4. With G_TierAdmins selected, select **Allow** for **Allowed to authenticate**. **OK**.

### Task 4: Try again

1. On ADT-DC1 as `adm-alice`, clear the cached Kerberos tickets and retry:

   ```powershell
   klist purge
   Get-ChildItem \\SEA-SVR1.contoso.com\Tools
   Get-ChildItem \\SEA-DC2.contoso.com\SYSVOL
   ```

2. `\Tools` works now. `\\SEA-DC2\SYSVOL` is still **denied**: SEA-DC2 never granted Allowed to Authenticate. That's selective authentication: **one door at a time**.

<!-- instructor -->
**What students should say back:** two gates. Gate 1: Allowed to Authenticate on the **computer object** (only with selective authentication). Gate 2: the usual share + NTFS permissions on the **resource**. Both must say yes.

**Field tip.** On a DC, event 4625 with status **0xC0000413** ("the machine you are logging onto is protected by an authentication firewall") is the signature of a missing Allowed to Authenticate. Customers spend hours on NTFS before finding it.
<!-- /instructor -->

## Exercise 5: ESAE and the clean-source principle

What you just built is the core of an **ESAE** (Enhanced Security Administrative Environment) design:

| ESAE rule | In this lab |
|---|---|
| A dedicated, single-domain forest holds only admin accounts | adatum.com, `Admins` OU |
| One-way trust: production trusts the admin forest | Contoso trusts Adatum (outgoing on Contoso) |
| Selective authentication limits where admin credentials go | Allowed to Authenticate only on SEA-SVR1 |
| No applications, no mailboxes, no Internet in the admin forest | (lab shortcut: ADT-DC1 has a forwarder to 8.8.8.8) |
| Hardened hosts: Secure Boot, BitLocker, Credential Guard | Not done in the lab |

The **clean-source principle**: a system is only as trustworthy as everything it depends on. If an attacker controls a dependency, he controls what it protects. Your admin forest is only clean if its DCs, its admin workstations, and even its **installation media** are clean.

### Task: Check a dependency

1. On SEA-DC1, check that a system tool is genuinely signed by Microsoft:

   ```powershell
   Get-AuthenticodeSignature C:\Windows\System32\ntdsutil.exe |
       Select-Object Status, @{n="Signer";e={$_.SignerCertificate.Subject}}
   ```

   **Valid**, signed by Microsoft Windows.

2. In your **pod**, compute the hash of the ISO you built every VM from:

   ```powershell
   Get-FileHash (Get-ChildItem C:\ISO\*.iso | Select-Object -First 1).FullName -Algorithm SHA256
   ```

   In production, you compare this value with the hash Microsoft publishes for that ISO **before** you install a single DC.

Question: Alice signs in to Contoso servers from her everyday laptop, which also reads email. Is the design still clean? **No.** The laptop is a dependency of every server she manages. If it's compromised, her admin credentials are too. That's why admins use **privileged access workstations (PAWs)**.

## Exercise 6: Monitor domain controllers and replication

### Task 1: Performance counters

On **SEA-DC1**:

```powershell
Get-Counter -Counter @(
  "\NTDS\DRA Inbound Bytes Total/sec",
  "\NTDS\DRA Outbound Bytes Total/sec",
  "\NTDS\DRA Pending Replication Synchronizations",
  "\NTDS\LDAP Searches/sec",
  "\Security System-Wide Statistics\Kerberos Authentications",
  "\Security System-Wide Statistics\NTLM Authentications"
) -SampleInterval 2 -MaxSamples 3
```

Now sign in to SEA-SVR1 (forcing a Kerberos authentication) and run the command again. **Kerberos Authentications** increases.

Question: why watch **NTLM Authentications**? NTLM is the legacy protocol. Microsoft is phasing it out. A DC still doing lots of NTLM points to old apps or misconfigured SPNs, and NTLM is what pass-the-hash attacks abuse.

### Task 2: Health checks

```powershell
repadmin /replsummary
repadmin /showrepl SEA-DC2
dcdiag /s:SEA-DC1 /test:replications /test:topology /test:kccevent /test:dfsrevent
Get-ADReplicationPartnerMetadata -Target SEA-DC1, SEA-DC2 |
    Select-Object Server, Partner, LastReplicationSuccess, LastReplicationResult
Get-ADReplicationFailure -Target SEA-DC2
```

Everything passes, and `Get-ADReplicationFailure` returns nothing.

### Task 3: Break replication on purpose

1. Stop SEA-DC2 from **receiving** changes:

   ```powershell
   repadmin /options SEA-DC2 +DISABLE_INBOUND_REPL
   ```

2. On SEA-DC1, change something:

   ```powershell
   Set-ADUser abaker -Title "Senior Account Manager" -Server SEA-DC1
   ```

3. Compare the two DCs:

   ```powershell
   Get-ADUser abaker -Properties Title -Server SEA-DC1 | Select-Object Title
   Get-ADUser abaker -Properties Title -Server SEA-DC2 | Select-Object Title
   ```

   SEA-DC2 still shows the old title.

4. Diagnose it like you would at a customer:

   ```powershell
   repadmin /replsummary
   repadmin /showrepl SEA-DC2
   repadmin /options SEA-DC2
   ```

   `/showrepl` warns that **inbound replication is disabled**, and `/options` shows **DISABLE_INBOUND_REPL**.

5. Find out **where** the change came from:

   ```powershell
   repadmin /showobjmeta SEA-DC1 "CN=Ada Baker,OU=Sales,OU=Contoso,DC=contoso,DC=com"
   ```

   The **title** line shows the originating DC (SEA-DC1), the time, and a version number.

### Task 4: Repair it

```powershell
repadmin /options SEA-DC2 -DISABLE_INBOUND_REPL
repadmin /syncall SEA-DC2 /Ade
Get-ADUser abaker -Properties Title -Server SEA-DC2 | Select-Object Title
repadmin /replsummary
```

SEA-DC2 has the new title, and the summary is clean again.

<!-- instructor -->
**repadmin /syncall flags:** `/A` all partitions, `/d` identify servers by DN, `/e` across sites. Without `/P`, SEA-DC2 **pulls** from all its partners; with `/P` it **pushes** to them. To pull one partition from one partner: `repadmin /replicate SEA-DC2 SEA-DC1 "DC=contoso,DC=com"`.

**Real causes you'll meet:** DNS (a DC registered with the wrong IP), firewalls between sites, time skew > 5 minutes, a DC offline longer than the **tombstone lifetime** (lingering objects, event 2042: the DC must be demoted and rebuilt), and USN rollback after restoring a DC from a VM snapshot on an old hypervisor (modern Hyper-V and VM-GenerationID protect against this).

Monitoring at scale: SCOM AD DS management pack, or **Microsoft Defender for Identity** and Azure Monitor with the AD health workbook for hybrid customers.
<!-- /instructor -->

## Exercise 7: Custom application partitions

AD has four kinds of partitions (naming contexts):

| Partition | Holds | Replicates to |
|---|---|---|
| Schema | Object and attribute definitions | Every DC in the forest |
| Configuration | Sites, services, partitions list | Every DC in the forest |
| Domain | Users, groups, computers, OUs | Every DC of that domain |
| Application | App data, e.g. AD-integrated DNS zones | Only the DCs you choose |

### Task 1: Look at the existing application partitions

```powershell
Get-DnsServerDirectoryPartition -ComputerName SEA-DC1 | Select-Object DirectoryPartitionName, ReplicationScope
```

You see **DomainDnsZones** and **ForestDnsZones**: AD created them for DNS.

### Task 2: Create a partition

On SEA-DC1:

```powershell
ntdsutil "partition management" "connections" "connect to server SEA-DC1" "quit" `
  "create nc DC=AppData,DC=contoso,DC=com SEA-DC1.contoso.com" "quit" "quit"
```

### Task 3: Add a replica on SEA-DC2

```powershell
ntdsutil "partition management" "connections" "connect to server SEA-DC1" "quit" `
  "add nc replica DC=AppData,DC=contoso,DC=com SEA-DC2.contoso.com" "list" "quit" "quit"
```

`list` shows the new partition next to the built-in ones. Check where it replicates:

```powershell
Get-ADObject -SearchBase "CN=Partitions,CN=Configuration,DC=contoso,DC=com" `
  -Filter "nCName -eq 'DC=AppData,DC=contoso,DC=com'" -Properties msDS-NC-Replica-Locations |
  Select-Object -ExpandProperty msDS-NC-Replica-Locations
repadmin /syncall SEA-DC2 /Ade
repadmin /showrepl SEA-DC2 | Select-String AppData
```

Both DCs host **DC=AppData**. A third DC wouldn't, unless you add it.

### Task 4: Delete the partition

```powershell
ntdsutil "partition management" "connections" "connect to server SEA-DC1" "quit" `
  "delete nc DC=AppData,DC=contoso,DC=com" "list" "quit" "quit"
```

<!-- instructor -->
**Why custom partitions are rare today.** Most apps that needed them (old telephony and middleware products) have moved to their own databases or cloud services. The most common "custom" application partition you'll see is a **custom DNS partition**, created with `Add-DnsServerDirectoryPartition`, to replicate a zone to a chosen subset of DCs. Mention that `ntdsutil` is also the tool for: DSRM password reset (`set dsrm password`), database integrity and offline defragmentation (`files`), IFM media for staged DC installs, and metadata cleanup.

If `create nc` fails with "insufficient rights", the account isn't in **Enterprise Admins**, or the **domain naming master** (SEA-DC1) is offline.
<!-- /instructor -->

## Clean up

- Keep ADT-DC1 and the trust if you have the memory; otherwise shut ADT-DC1 down: `Stop-Computer -Force`.
- Start SEA-CL1 again for the next module.

<!-- instructor -->
**End of module.** Take a new pod baseline (Lab-Manager option 7) so Module 2 starts from a known, healthy contoso.com.
<!-- /instructor -->

## Check yourself

- [ ] Each forest resolves the other's SRV records
- [ ] SEA-DC1 shows an **outbound**, forest-transitive trust to adatum.com with selective authentication
- [ ] adm-alice reaches `\\SEA-SVR1\Tools` but not `\\SEA-DC2\SYSVOL`
- [ ] You broke and repaired inbound replication on SEA-DC2
- [ ] `repadmin /replsummary` is clean
- [ ] DC=AppData was created, replicated to SEA-DC2, and deleted

<!-- instructor -->
**Knowledge check answers (from the deck).**

1. Transitivity of a two-way forest trust: **all domains in both forests trust each other** (and nothing beyond the two forests).
2. ESAE forest trust: **one-way with selective authentication, production trusts ESAE**.
3. Tool to monitor and troubleshoot AD DS replication: **Dcdiag.exe** (with repadmin).
<!-- /instructor -->

## Key takeaway

Trust direction is the **opposite** of access direction. Forest trusts stop at two forests, and selective authentication makes you open each server explicitly. Keep admin identities in places as clean as what they protect. And when replication misbehaves, `repadmin /replsummary`, `/showrepl` and `dcdiag` tell you where to look.
