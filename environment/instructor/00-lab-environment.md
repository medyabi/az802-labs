# Lab 00: Build the lab environment (instructor version)

**Time:** 45 minutes (most of it is waiting)
**Where:** inside your pod VM (WS25-VMnn)

## Scenario

You are a new administrator at **Contoso**. Before you can build Active Directory, you need servers.

In this course, you build everything yourself. Nothing is pre-installed. That's on purpose: when you meet a customer who says "our DC promotion failed", you'll know every step that comes before it.

## How the lab works

Here's the big picture. Your pod VM is a Hyper-V host **inside** a Hyper-V host. We call this **nested virtualization**.

![AZ-802 lab network: pod VM, NAT gateway, internal switch and nested VMs with their IP addresses](../../images/lab-network.svg)

| VM | IP | Role |
|---|---|---|
| CAS-DC1 | 172.16.10.10 | First domain controller of contoso.com |
| CAS-DC2 | 172.16.10.11 | Second domain controller |
| CAS-SVR1 | 172.16.10.21 | Member server |
| CAS-CL1 | 172.16.10.50 | "Client" computer |
| ADT-DC1 | 172.16.10.40 | DC of the second forest adatum.com (Lab 01-05 only) |

Every VM uses the mask **255.255.255.0** and the gateway **172.16.10.1** (your pod).

Why a NAT? The nested VMs live on a private network. The NAT lets them reach the Internet through your pod, but nothing outside can reach them. Your lab can't break anyone else's lab.

Why is CAS-CL1 a server and not Windows 11? One ISO, less RAM, and every Group Policy test in this course works the same on it. In the field, your clients run Windows 11; the GPO mechanics are identical.

> **🎓 Instructor notes**
>
> **Before the session**
>
> - Resize each pod to **16 GB RAM** (Lab-Manager option 9). With 8 GB, four nested VMs at 2 GB each don't fit next to the pod's own OS.
> - Check that nested virtualization is exposed: `Get-VMProcessor -VMName WS25-VM0* | ft VMName, ExposeVirtualizationExtensions`. It must be **True**, with MAC address spoofing on.
> - Save time: download the evaluation ISO once and copy it to `C:\ISO` in every pod. A 5 GB download in eight pods at once is slow.
> - Take a pod baseline **after** Lab 00 (Lab-Manager option 7). If a trainee breaks AD badly later, you can roll the pod back to "VMs built, no domain yet" in one minute.
>
> **Field note.** Customers often ask whether nested virtualization is supported in production. It is supported for specific scenarios (containers with Hyper-V isolation, labs, Azure Local evaluation), but don't put production DCs in nested VMs. Here it's a lab trick to give each engineer a full datacenter.

## Exercise 1: Get the Windows Server 2025 ISO

1. Connect to your pod VM.
2. Open **File Explorer** and check whether `C:\ISO` already contains a Windows Server 2025 ISO. If it does, skip to Exercise 2.
3. Otherwise, open Microsoft Edge and go to the **Microsoft Evaluation Center**: <https://www.microsoft.com/evalcenter/download-windows-server-2025>
4. Fill in the form and download the **ISO, 64-bit, English (United States)** edition.
5. Create the folder `C:\ISO` and move the ISO into it.

Question: why the evaluation edition? Because it runs 180 days without a product key. That's more than enough for the whole course.

## Exercise 2: Run the build script

1. Copy `New-AZ802LabVMs.ps1` from the course repository (`scripts` folder) to `C:\AZ802-Scripts` in your pod.
2. Open **Windows PowerShell as administrator** and run:

   ```powershell
   Set-Location C:\AZ802-Scripts
   Get-ChildItem *.ps1 | Unblock-File
   .\New-AZ802LabVMs.ps1 -IsoPath (Get-ChildItem C:\ISO\*.iso | Select-Object -First 1).FullName
   ```

   If you use an AZERTY keyboard, add `-InputLocale fr-FR`.

3. If the script says **Hyper-V installed, restart the pod**, run `Restart-Computer`, reconnect, and run the same command again.
4. When asked, choose the **lab Administrator password**. Every nested VM uses it. Write it down.
5. Wait. The script:
   - creates the **AZ802** internal switch and the NAT,
   - builds a **template disk** from the ISO (5–10 minutes),
   - creates four VMs on **differencing disks** of that template,
   - waits for each VM to finish setup and gives it its static IP address.

Why differencing disks? Each VM only stores what's **different** from the template. Four servers take about 20 GB instead of 60 GB.

> **🎓 Instructor notes**
>
> **Common problems**
>
> | Symptom | Cause | Fix |
> |---|---|---|
> | `Install-WindowsFeature Hyper-V` fails | Virtualization extensions not exposed to the pod | On the R740: stop the pod, `Set-VMProcessor -ExposeVirtualizationExtensions $true`, start it |
> | VMs have no Internet | Another NAT exists in the pod (only one is supported) | `Get-NetNat`, remove the old one, run the script again |
> | "did not answer in 15 minutes" | Not enough RAM, VM stuck in setup | Check RAM in Task Manager, start VMs one at a time |
> | Wrong keyboard layout at sign-in | InputLocale left at en-US | Use the on-screen keyboard once, then change it in Settings, or rebuild with `-InputLocale fr-FR` |

## Exercise 3: Check your VMs

1. In the pod, open **Hyper-V Manager**. You see CAS-DC1, CAS-DC2, CAS-SVR1 and CAS-CL1, all **Running**.
2. Double-click **CAS-DC1** and sign in as `Administrator` with your lab password.
3. In PowerShell on CAS-DC1, run:

   ```powershell
   Get-NetIPConfiguration
   Test-Connection 172.16.10.1 -Count 2
   Resolve-DnsName learn.microsoft.com -Server 8.8.8.8
   ```

   You should see the IP **172.16.10.10**, a reply from the gateway, and an answer from the Internet.

4. Repeat the IP check on CAS-DC2, CAS-SVR1 and CAS-CL1.

Question: why does `Resolve-DnsName learn.microsoft.com` without `-Server` fail on CAS-DC1 right now? Because its DNS server is itself (172.16.10.10), and the DNS role isn't installed yet. You'll fix that in Lab 01-01 when it becomes a domain controller.

> **🎓 Instructor notes**
>
> **Answer check.** If a trainee's `Resolve-DnsName ... -Server 8.8.8.8` fails, the NAT isn't working; if only the version without `-Server` fails, that's expected.

## Check yourself

- [ ] Four VMs running, each with its planned IP
- [ ] Each VM reaches 172.16.10.1 and the Internet
- [ ] You know the lab Administrator password

## Key takeaway

You now have a private datacenter: four servers on an isolated network with Internet access through NAT. Every lab in this module starts from here.

## Starting over

To delete everything and start again:

```powershell
.\New-AZ802LabVMs.ps1 -Remove
```
