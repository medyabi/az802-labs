# AZ-802: Administering Windows Server, hands-on labs

Step-by-step labs for the **AZ-802** course, built on **Windows Server 2025**. One lab per topic, module by module.

Every lab exists in two versions:

- **Trainee**: the scenario, the concepts in short, and every step.
- **Instructor**: the same steps, plus answers, real-world field examples, Windows Server 2025 changes and common errors.

## Course map

| Module | Topic | Labs |
|---|---|---|
| 0 | [Lab environment](environment/trainee/00-lab-environment.md) | 1 |
| 1 | [Deploy and manage Active Directory Domain Services](module-01-ad-ds/README.md) | 5 |
| 2 | Manage hybrid workloads and virtual machines | coming |
| 3 | Implement networking infrastructure and Azure File Sync | coming |
| 4 | Manage storage, file services, and secure Windows Server | coming |
| 5 | Monitor and troubleshoot Windows Server environments | coming |

## Lab environment

You build everything from scratch, inside your own pod VM, with **nested Hyper-V**:

- Pod VM: Windows Server 2025 Datacenter with the Hyper-V role, **16 GB RAM** recommended
- Windows Server 2025 ISO (the 180-day evaluation is fine)
- Script: [`scripts/New-AZ802LabVMs.ps1`](scripts/New-AZ802LabVMs.ps1) builds the network, a template disk and the VMs

![AZ-802 lab network](images/lab-network.svg)

Start with [Lab 00](environment/trainee/00-lab-environment.md).

## For maintainers

Lab sources live in `*/src/`. Text between `<!-- instructor -->` and `<!-- /instructor -->` only appears in the instructor version. After editing a source, regenerate both versions:

```bash
python3 tools/make-versions.py
```
