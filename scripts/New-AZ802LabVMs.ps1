<#
.SYNOPSIS
    Builds the AZ-802 lab environment INSIDE your pod VM (WS25-VMnn) with nested Hyper-V.

.DESCRIPTION
    Step 0 - Pre-checks : admin rights, Hyper-V role (installs it and asks for a reboot if missing),
                          free RAM and disk.
    Step 1 - Network    : internal switch "AZ802" + NAT (172.16.10.0/24, gateway 172.16.10.1).
                          The nested VMs reach the Internet through the pod.
    Step 2 - Template   : applies the Windows Server 2025 image from the ISO to a GPT/UEFI VHDX.
                          Built once, read-only, then used as parent for every VM.
    Step 3 - VMs        : differencing disk + unattend.xml (name, password, time zone, RDP)
                          then static IP and DNS through PowerShell Direct.

    Default VMs (Module 1):
        SEA-DC1   172.16.10.10   future first DC of contoso.com
        SEA-DC2   172.16.10.11   future second DC of contoso.com
        SEA-SVR1  172.16.10.21   member server (file server, gMSA, GPO tests)
        SEA-CL1   172.16.10.50   "client" (Windows Server Desktop Experience, stands in for Windows 11)
    Optional:
        ADT-DC1   172.16.10.40   DC of the second forest adatum.com (Lab 01-05, trusts)

    Run it in the pod VM, in an elevated PowerShell session.

.EXAMPLE
    .\New-AZ802LabVMs.ps1 -IsoPath C:\ISO\WS2025-Eval.iso
.EXAMPLE
    .\New-AZ802LabVMs.ps1 -IsoPath C:\ISO\WS2025-Eval.iso -VMName ADT-DC1
.EXAMPLE
    .\New-AZ802LabVMs.ps1 -Remove        # deletes every AZ-802 VM, the template, the switch and the NAT
#>

[CmdletBinding(DefaultParameterSetName = "Build")]
param(
    [Parameter(ParameterSetName = "Build", Mandatory)]
    [string]  $IsoPath,
    [Parameter(ParameterSetName = "Build")]
    [string[]]$VMName        = @("SEA-DC1", "SEA-DC2", "SEA-SVR1", "SEA-CL1"),
    [Parameter(ParameterSetName = "Build")]
    [string]  $ImagePattern  = "Datacenter.*Desktop",
    [Parameter(ParameterSetName = "Build")]
    [string]  $TimeZone      = "Morocco Standard Time",
    [Parameter(ParameterSetName = "Build")]
    [string]  $InputLocale   = "en-US",          # "fr-FR" for an AZERTY keyboard
    [Parameter(ParameterSetName = "Build")]
    [long]    $MemoryStartup = 2GB,
    [Parameter(ParameterSetName = "Build")]
    [long]    $MemoryMin     = 1GB,
    [Parameter(ParameterSetName = "Build")]
    [long]    $MemoryMax     = 2GB,

    [string]  $Root          = "C:\AZ802",
    [Parameter(ParameterSetName = "Remove", Mandatory)]
    [switch]  $Remove
)

$ErrorActionPreference = "Stop"

$SwitchName = "AZ802"
$NatName    = "AZ802-NAT"
$Prefix     = "172.16.10"
$Gateway    = "$Prefix.1"
$Template   = Join-Path $Root "Template\WS2025-Template.vhdx"

# Name -> IP and DNS server used before the domain exists
$Plan = [ordered]@{
    "SEA-DC1"  = @{ IP = "$Prefix.10"; DNS = "$Prefix.10" }
    "SEA-DC2"  = @{ IP = "$Prefix.11"; DNS = "$Prefix.10" }
    "SEA-SVR1" = @{ IP = "$Prefix.21"; DNS = "$Prefix.10" }
    "SEA-CL1"  = @{ IP = "$Prefix.50"; DNS = "$Prefix.10" }
    "ADT-DC1"  = @{ IP = "$Prefix.40"; DNS = "$Prefix.40" }
}

function Write-Step($m) { Write-Host "`n=== $m ===" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "  [OK] $m" -ForegroundColor Green }
function Write-Info($m) { Write-Host "  $m" -ForegroundColor Gray }

function Get-FreeDriveLetters([int]$Count) {
    $used = @((Get-PSDrive -PSProvider FileSystem).Name) + @((Get-Volume).DriveLetter | Where-Object { $_ })
    $free = [char[]](68..90) | Where-Object { $used -notcontains [string]$_ }
    if ($free.Count -lt $Count) { throw "Not enough free drive letters." }
    $free | Select-Object -Last $Count
}

function Get-WindowsPartitionLetter([int]$DiskNumber) {
    $basic = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'
    $part = Get-Partition -DiskNumber $DiskNumber | Where-Object GptType -eq $basic |
            Sort-Object Size -Descending | Select-Object -First 1
    if (-not $part.DriveLetter -or $part.DriveLetter -eq [char]0) {
        $part | Add-PartitionAccessPath -AssignDriveLetter
        $part = Get-Partition -DiskNumber $DiskNumber -PartitionNumber $part.PartitionNumber
    }
    $part.DriveLetter
}

# ---------------------------------------------------------------------
# REMOVE
# ---------------------------------------------------------------------
if ($Remove) {
    Write-Step "Removing the AZ-802 lab"
    foreach ($n in $Plan.Keys) {
        $vm = Get-VM -Name $n -ErrorAction SilentlyContinue
        if ($vm) {
            Stop-VM -Name $n -TurnOff -Force -ErrorAction SilentlyContinue
            Remove-VM -Name $n -Force
            Write-Ok "VM $n removed"
        }
    }
    Get-NetNat -Name $NatName -ErrorAction SilentlyContinue | Remove-NetNat -Confirm:$false
    Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue | Remove-VMSwitch -Force
    if (Test-Path $Root) {
        Get-ChildItem $Root -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }
        Remove-Item $Root -Recurse -Force
    }
    Write-Ok "Switch, NAT and $Root removed"
    return
}

# ---------------------------------------------------------------------
# STEP 0 - PRE-CHECKS
# ---------------------------------------------------------------------
Write-Step "Step 0 - Pre-checks"

$id = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $id.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "Run this script in an elevated PowerShell session."
}

$unknown = $VMName | Where-Object { -not $Plan.Contains($_) }
if ($unknown) { throw "Unknown VM name(s): $($unknown -join ', '). Valid names: $($Plan.Keys -join ', ')" }

$hv = Get-WindowsFeature -Name Hyper-V
if (-not $hv.Installed) {
    Write-Info "Hyper-V is not installed in this pod. Installing it now..."
    Install-WindowsFeature -Name Hyper-V -IncludeManagementTools | Out-Null
    Write-Host "`n  Hyper-V installed. Restart the pod (Restart-Computer), then run this script again." -ForegroundColor Yellow
    Write-Host "  If the install failed, ask your instructor to enable nested virtualization on your pod." -ForegroundColor Yellow
    return
}
Import-Module Hyper-V
Write-Ok "Hyper-V present"

if (-not (Test-Path $IsoPath)) { throw "ISO not found: $IsoPath" }
Write-Ok "ISO found"

$freeRam = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory * 1KB
$needRam = $MemoryStartup * ($VMName | Where-Object { -not (Get-VM -Name $_ -ErrorAction SilentlyContinue) }).Count
Write-Info ("Free RAM: {0:N1} GB - needed to start the new VMs: {1:N1} GB" -f ($freeRam/1GB), ($needRam/1GB))
if ($needRam -gt $freeRam) {
    Write-Warning "Not enough free RAM to start all VMs at once. They are created anyway; start them one by one, or ask your instructor to resize your pod to 16 GB."
}

$drive = (Split-Path $Root -Qualifier).TrimEnd(':')
$freeDisk = (Get-Volume -DriveLetter $drive).SizeRemaining
Write-Info ("Free space on {0}: {1:N0} GB" -f $drive, ($freeDisk/1GB))
if ($freeDisk -lt 40GB) { throw "Less than 40 GB free on $($drive):. Free some space or use -Root on another drive." }

$cred = Get-Credential -UserName "Administrator" -Message "Choose the lab Administrator password (used by every nested VM). Write it down."
$PlainPwd = $cred.GetNetworkCredential().Password
if ($PlainPwd.Length -lt 8) { throw "Use at least 8 characters, with upper case, lower case and a digit." }

# ---------------------------------------------------------------------
# STEP 1 - NETWORK
# ---------------------------------------------------------------------
Write-Step "Step 1 - Internal switch and NAT"

if (-not (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue)) {
    New-VMSwitch -Name $SwitchName -SwitchType Internal | Out-Null
    Write-Ok "Switch $SwitchName created"
} else { Write-Ok "Switch $SwitchName exists" }

$ifIndex = (Get-NetAdapter | Where-Object Name -eq "vEthernet ($SwitchName)").ifIndex
if (-not (Get-NetIPAddress -IPAddress $Gateway -ErrorAction SilentlyContinue)) {
    New-NetIPAddress -IPAddress $Gateway -PrefixLength 24 -InterfaceIndex $ifIndex | Out-Null
}
Write-Ok "Pod gateway address $Gateway"

if (-not (Get-NetNat -Name $NatName -ErrorAction SilentlyContinue)) {
    if (Get-NetNat -ErrorAction SilentlyContinue) {
        Write-Warning "Another NAT already exists in this pod. Windows supports only one; remove it if the nested VMs have no Internet."
    }
    New-NetNat -Name $NatName -InternalIPInterfaceAddressPrefix "$Prefix.0/24" | Out-Null
}
Write-Ok "NAT $NatName ($Prefix.0/24)"

# ---------------------------------------------------------------------
# STEP 2 - TEMPLATE
# ---------------------------------------------------------------------
Write-Step "Step 2 - Template disk"

if (Test-Path $Template) {
    Write-Ok "Template exists - reusing $Template"
} else {
    New-Item -ItemType Directory -Path (Split-Path $Template) -Force | Out-Null
    $iso = Mount-DiskImage -ImagePath $IsoPath -PassThru
    try {
        $isoLetter = ($iso | Get-Volume).DriveLetter
        $wim = "$($isoLetter):\sources\install.wim"
        if (-not (Test-Path $wim)) { $wim = "$($isoLetter):\sources\install.esd" }

        $images = Get-WindowsImage -ImagePath $wim
        $images | ForEach-Object { Write-Info ("   [{0}] {1}" -f $_.ImageIndex, $_.ImageName) }
        $img = $images | Where-Object ImageName -match $ImagePattern | Select-Object -First 1
        if (-not $img) { throw "No edition matches '$ImagePattern'. Pick a name above and pass part of it with -ImagePattern." }
        Write-Ok "Using [$($img.ImageIndex)] $($img.ImageName)"

        New-VHD -Path $Template -SizeBytes 80GB -Dynamic | Out-Null
        $disk = Mount-VHD -Path $Template -Passthru | Get-Disk
        try {
            $S, $W = Get-FreeDriveLetters 2
            $dp = @"
select disk $($disk.Number)
clean
convert gpt
create partition efi size=260
format quick fs=fat32 label="System"
assign letter=$S
create partition msr size=16
create partition primary
format quick fs=ntfs label="Windows"
assign letter=$W
exit
"@
            $dpFile = Join-Path $env:TEMP "az802-diskpart.txt"
            $dp | Set-Content -Path $dpFile -Encoding ASCII
            diskpart /s $dpFile | Out-Null
            Remove-Item $dpFile -Force

            Write-Info "Applying the image (5-10 minutes)..."
            Expand-WindowsImage -ImagePath $wim -Index $img.ImageIndex -ApplyPath "$($W):\" | Out-Null
            bcdboot "$($W):\Windows" /s "$($S):" /f UEFI | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "bcdboot failed ($LASTEXITCODE)" }
        } finally { Dismount-VHD -Path $Template }
    } finally { Dismount-DiskImage -ImagePath $IsoPath | Out-Null }

    Set-ItemProperty -Path $Template -Name IsReadOnly -Value $true
    Write-Ok "Template ready (read-only)"
}

# ---------------------------------------------------------------------
# STEP 3 - VMs
# ---------------------------------------------------------------------
Write-Step "Step 3 - Virtual machines"

$created = @()
foreach ($name in $VMName) {
    if (Get-VM -Name $name -ErrorAction SilentlyContinue) {
        Write-Ok "$name already exists - skipped"
        continue
    }
    Write-Host "`n--- $name ---" -ForegroundColor Yellow
    $vmDir = Join-Path $Root $name
    $vhd   = Join-Path $vmDir "$name-OS.vhdx"
    New-Item -ItemType Directory -Path $vmDir -Force | Out-Null
    New-VHD -Path $vhd -ParentPath $Template -Differencing | Out-Null

    $pwdXml = [System.Security.SecurityElement]::Escape($PlainPwd)
    $unattend = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <ComputerName>$name</ComputerName>
      <TimeZone>$TimeZone</TimeZone>
    </component>
    <component name="Microsoft-Windows-TerminalServices-LocalSessionManager" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <fDenyTSConnections>false</fDenyTSConnections>
    </component>
    <component name="Microsoft-Windows-Networking-MPSSVC-Svc" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <FirewallGroups>
        <FirewallGroup wcm:action="add" wcm:keyValue="RemoteDesktop">
          <Active>true</Active>
          <Group>Remote Desktop</Group>
          <Profile>all</Profile>
        </FirewallGroup>
      </FirewallGroups>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <InputLocale>$InputLocale</InputLocale>
      <SystemLocale>en-US</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <UserAccounts>
        <AdministratorPassword>
          <Value>$pwdXml</Value>
          <PlainText>true</PlainText>
        </AdministratorPassword>
      </UserAccounts>
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
    </component>
  </settings>
</unattend>
"@
    $disk = Mount-VHD -Path $vhd -Passthru | Get-Disk
    try {
        $W = Get-WindowsPartitionLetter $disk.Number
        New-Item -ItemType Directory -Path "$($W):\Windows\Panther" -Force | Out-Null
        $unattend | Set-Content -Path "$($W):\Windows\Panther\unattend.xml" -Encoding UTF8
        # The answer file holds the password: delete it when setup completes
        New-Item -ItemType Directory -Path "$($W):\Windows\Setup\Scripts" -Force | Out-Null
        "@echo off`r`ndel /q /f %WINDIR%\Panther\unattend.xml`r`n" |
            Set-Content -Path "$($W):\Windows\Setup\Scripts\SetupComplete.cmd" -Encoding ASCII
    } finally { Dismount-VHD -Path $vhd }

    New-VM -Name $name -Generation 2 -MemoryStartupBytes $MemoryStartup -VHDPath $vhd `
           -SwitchName $SwitchName -Path $Root | Out-Null
    Set-VM -Name $name -ProcessorCount 2 -DynamicMemory -MemoryMinimumBytes $MemoryMin `
           -MemoryMaximumBytes $MemoryMax -AutomaticCheckpointsEnabled $false `
           -AutomaticStartAction Nothing -AutomaticStopAction ShutDown
    Enable-VMIntegrationService -VMName $name -Name "Guest Service Interface"
    Start-VM -Name $name
    Write-Ok "$name created and started"
    $created += $name
}

if ($created.Count -eq 0) { Write-Ok "Nothing new to configure."; return }

Write-Step "Step 4 - IP addresses (PowerShell Direct)"
foreach ($name in $created) {
    Write-Info "Waiting for $name to finish setup (2-5 minutes)..."
    $deadline = (Get-Date).AddMinutes(15)
    do {
        Start-Sleep -Seconds 15
        $ok = $false
        try {
            $ok = Invoke-Command -VMName $name -Credential $cred -ScriptBlock { $true } -ErrorAction Stop
        } catch { }
    } until ($ok -or (Get-Date) -gt $deadline)
    if (-not $ok) { Write-Warning "$name did not answer in 15 minutes. Open it in Hyper-V Manager and check."; continue }

    $ip  = $Plan[$name].IP
    $dns = $Plan[$name].DNS
    Invoke-Command -VMName $name -Credential $cred -ArgumentList $ip, $dns, $Gateway -ScriptBlock {
        param($ip, $dns, $gw)
        $nic = Get-NetAdapter | Where-Object Status -eq Up | Select-Object -First 1
        Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
        Get-NetRoute -InterfaceIndex $nic.ifIndex -DestinationPrefix 0.0.0.0/0 -ErrorAction SilentlyContinue |
            Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
        New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress $ip -PrefixLength 24 -DefaultGateway $gw | Out-Null
        Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $dns
        Rename-NetAdapter -Name $nic.Name -NewName "Lab" -ErrorAction SilentlyContinue
        # Allow ping, used by the connectivity checks in the labs
        Enable-NetFirewallRule -Name FPS-ICMP4-ERQ-In -ErrorAction SilentlyContinue
    }
    Write-Ok "$name -> $ip (DNS $dns)"
}

Write-Step "Done"
Get-VM -Name $VMName | Format-Table Name, State, @{n="RAM(GB)";e={[math]::Round($_.MemoryAssigned/1GB,1)}}, Uptime -AutoSize
Write-Host "Connect with Hyper-V Manager (vmconnect) as .\Administrator and the password you chose." -ForegroundColor Cyan
