# Module 1: Deploy and manage Active Directory Domain Services

Five labs, one per topic of the module. Each lab builds on the previous one, so do them in order.

| Lab | Topic | Time |
|---|---|---|
| [01-01](trainee/lab-01-01-deploy-domain-controllers.md) | Deploy and manage AD DS domain controllers: new forest, second DC, sites and subnets, FSMO roles | 60 min |
| [01-02](trainee/lab-01-02-manage-ad-objects.md) | Create and manage AD objects: OUs, bulk users, AGDLP groups, delegation, gMSA, Recycle Bin | 60 min |
| [01-03](trainee/lab-01-03-create-configure-gpos.md) | Create and configure GPOs: policies and preferences, inheritance, password policy, FGPP, RSoP | 60 min |
| [01-04](trainee/lab-01-04-implement-gpos.md) | Implement GPOs: security and WMI filtering, loopback, GPO storage, Central Store, PowerShell | 60 min |
| [01-05](trainee/lab-01-05-advanced-ad-ds.md) | Advanced AD DS: forest trust, selective authentication, ESAE, replication monitoring, application partitions | 75 min |

Labs 01-01 to 01-03 together cover the official **Lab 01: Implementing identity services and Group Policy**.

**Instructor versions** (same steps, plus answers, field examples and Windows Server 2025 notes): [`instructor/`](instructor/)

**Lab files:** [`files/users.csv`](files/users.csv) (20 users for the bulk import in Lab 01-02)

## Environment

Build it first with [Lab 00](../environment/trainee/00-lab-environment.md). At the end of this module you have:

![AZ-802 lab network](../images/lab-network.svg)

| VM | IP | Role |
|---|---|---|
| CAS-DC1 | 172.16.10.10 | DC contoso.com, DNS, all FSMO roles |
| CAS-DC2 | 172.16.10.11 | DC contoso.com, DNS |
| CAS-SVR1 | 172.16.10.21 | Member server: Sales and Tools shares, gMSA task |
| CAS-CL1 | 172.16.10.50 | Member "client" for GPO tests |
| ADT-DC1 | 172.16.10.40 | DC adatum.com (admin forest), trusted by contoso.com |
