<#
    System Test Toolkit
    Server / Hyper-V cluster PoC, burn-in and acceptance testing for Windows Server.

    Online  (PowerShell as Administrator):
        irm https://raw.githubusercontent.com/rohittrimukhe/System-Test/main/SystemTest.ps1 | iex
    Offline (extract SystemTest-Offline.zip to C:\ then):
        C:\SystemTest\Start-SystemTest.cmd

    Output: C:\SystemTest\<HOST>_<yyyyMMdd_HHmm>\  (txt / csv / evtx / html + final zip)
    License: MIT
#>

$Global:ST_Version = '1.1.0'
$Global:ST_Url     = 'https://raw.githubusercontent.com/rohittrimukhe/System-Test/main/SystemTest.ps1'
$Global:ST_Root    = 'C:\SystemTest'
$Global:ST_Tools   = 'C:\SystemTest\tools'
$Global:ST_Offline = $false
$Global:ST_ScriptPath = $PSCommandPath
# Offline package: tools folder sits next to the script
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'tools'))) {
    $Global:ST_Tools   = Join-Path $PSScriptRoot 'tools'
    $Global:ST_Offline = $true
}

#region ---------- Basics ----------
function W([string]$t, [string]$c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Line { W ('-' * 78) DarkGray }
function Ask([string]$q, [string]$def) {
    $a = Read-Host ("{0} [{1}]" -f $q, $def)
    if ([string]::IsNullOrWhiteSpace($a)) { return $def } else { return $a.Trim() }
}
function AskInt([string]$q, [int]$def) {
    $a = Ask $q $def; $n = 0
    if ([int]::TryParse($a, [ref]$n) -and $n -ge 0) { return $n } else { return $def }
}
function YesNo([string]$q, [string]$def = 'Y') { return ((Ask "$q (Y/N)" $def) -match '^[Yy]') }

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Start-STSession {
    if ($Global:ST_Dir -and (Test-Path $Global:ST_Dir)) { return }
    $Global:ST_Dir = Join-Path $Global:ST_Root ("{0}_{1}" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd_HHmm'))
    New-Item -ItemType Directory -Force -Path $Global:ST_Dir, $Global:ST_Tools | Out-Null
    try { Start-Transcript -Path (Join-Path $Global:ST_Dir '00_transcript.txt') -Append | Out-Null } catch {}
    "System Test Toolkit v$Global:ST_Version  |  Host: $env:COMPUTERNAME  |  Started: $(Get-Date)" |
        Out-File (Join-Path $Global:ST_Dir '00_timeline.txt') -Encoding utf8
}

function Mark([string]$text) {
    "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $text | Add-Content (Join-Path $Global:ST_Dir '00_timeline.txt')
}

# Run a block, save output to <name>.txt, never stop the run on error
function Save([string]$name, [scriptblock]$sb) {
    W "   > $name" Cyan
    $file = Join-Path $Global:ST_Dir "$name.txt"
    try {
        $out = & $sb 2>&1 | Out-String -Width 4096
        ("##### {0}`r`n{1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $out) | Out-File $file -Append -Encoding utf8
    } catch {
        "ERROR: $($_.Exception.Message)" | Out-File $file -Append -Encoding utf8
        W "     (error captured in $name.txt)" DarkYellow
    }
}

function Has([string]$cmd) { return [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }
function IsCluster { return ((Has 'Get-Cluster') -and [bool](Get-Cluster -ErrorAction SilentlyContinue)) }
function IsHyperV  { return ((Has 'Get-VM') -and [bool](Get-Service vmms -ErrorAction SilentlyContinue)) }
#endregion

#region ---------- Tools (auto download) ----------
function Get-GHAssetUrl([string]$repo, [string]$pattern) {
    $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers @{ 'User-Agent' = 'SystemTest' }
    return ($rel.assets | Where-Object { $_.name -match $pattern } | Select-Object -First 1).browser_download_url
}

function Get-Tools {
    W "`n[ Tools ]" Yellow
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    New-Item -ItemType Directory -Force -Path $Global:ST_Tools | Out-Null
    Get-ChildItem $Global:ST_Tools -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue

    if ($Global:ST_Offline) {
        foreach ($t in 'diskspd.exe', 'ntttcp.exe', 'Coreinfo64.exe') {
            if (Test-Path (Join-Path $Global:ST_Tools $t)) { W ("   {0,-18} present (offline package)" -f $t) Green }
            else { W ("   {0,-18} not in tools folder - related test skipped" -f $t) DarkYellow }
        }
        return
    }

    # DiskSpd (Microsoft)
    $ds = Join-Path $Global:ST_Tools 'diskspd.exe'
    if (-not (Test-Path $ds)) {
        try {
            $u = Get-GHAssetUrl 'microsoft/diskspd' '(?i)\.zip$'
            $z = Join-Path $Global:ST_Tools 'diskspd.zip'
            Invoke-WebRequest -Uri $u -OutFile $z -UseBasicParsing
            $x = Join-Path $Global:ST_Tools 'diskspd_x'
            Expand-Archive -Path $z -DestinationPath $x -Force
            $exe = Get-ChildItem $x -Recurse -Filter diskspd.exe | Where-Object { $_.FullName -match '(?i)amd64|x64' } | Select-Object -First 1
            if (-not $exe) { $exe = Get-ChildItem $x -Recurse -Filter diskspd.exe | Select-Object -First 1 }
            Copy-Item $exe.FullName $ds -Force
            W "   DiskSpd ............ downloaded" Green
        } catch { W "   DiskSpd ............ NOT available ($($_.Exception.Message)) - disk tests will be skipped" Red }
    } else { W "   DiskSpd ............ present" Green }

    # NTttcp (Microsoft)
    $nt = Join-Path $Global:ST_Tools 'ntttcp.exe'
    if (-not (Test-Path $nt)) {
        try {
            $u = Get-GHAssetUrl 'microsoft/ntttcp' '(?i)ntttcp.*\.exe$'
            if ($u) { Invoke-WebRequest -Uri $u -OutFile $nt -UseBasicParsing }
            else {
                $u = Get-GHAssetUrl 'microsoft/ntttcp' '(?i)\.zip$'
                $z = Join-Path $Global:ST_Tools 'ntttcp.zip'; $x = Join-Path $Global:ST_Tools 'ntttcp_x'
                Invoke-WebRequest -Uri $u -OutFile $z -UseBasicParsing
                Expand-Archive -Path $z -DestinationPath $x -Force
                $exe = Get-ChildItem $x -Recurse -Filter ntttcp.exe | Where-Object { $_.FullName -match '(?i)amd64|x64' } | Select-Object -First 1
                if (-not $exe) { $exe = Get-ChildItem $x -Recurse -Filter ntttcp.exe | Select-Object -First 1 }
                Copy-Item $exe.FullName $nt -Force
            }
            W "   NTttcp ............. downloaded" Green
        } catch { W "   NTttcp ............. NOT available ($($_.Exception.Message)) - network test will be skipped" Red }
    } else { W "   NTttcp ............. present" Green }

    # Sysinternals Coreinfo
    $ci = Join-Path $Global:ST_Tools 'Coreinfo64.exe'
    if (-not (Test-Path $ci)) {
        try { Invoke-WebRequest -Uri 'https://live.sysinternals.com/Coreinfo64.exe' -OutFile $ci -UseBasicParsing; W "   Sysinternals Coreinfo downloaded" Green }
        catch { W "   Sysinternals Coreinfo NOT available" DarkYellow }
    } else { W "   Sysinternals Coreinfo present" Green }
}
#endregion

#region ---------- 1. Inventory & health ----------
function Invoke-Inventory {
    Start-STSession
    W "`n[ Inventory ]" Yellow; Mark 'Inventory START'
    Save '01_system'        { Get-ComputerInfo; systeminfo }
    Save '02_bios_board'    { Get-CimInstance Win32_BIOS | Format-List *; Get-CimInstance Win32_BaseBoard | Format-List Manufacturer, Product, SerialNumber, Version; Get-CimInstance Win32_ComputerSystemProduct | Format-List * }
    Save '03_cpu'           { Get-CimInstance Win32_Processor | Format-List Name, SocketDesignation, NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed, L2CacheSize, L3CacheSize, VirtualizationFirmwareEnabled, SecondLevelAddressTranslationExtensions }
    if (Test-Path (Join-Path $Global:ST_Tools 'Coreinfo64.exe')) {
        Save '03b_coreinfo_sysinternals' { & (Join-Path $Global:ST_Tools 'Coreinfo64.exe') -accepteula -nobanner }
    }
    Save '04_memory'        { Get-CimInstance Win32_PhysicalMemory | Format-Table BankLabel, DeviceLocator, @{n = 'GB'; e = { $_.Capacity / 1GB } }, Speed, ConfiguredClockSpeed, Manufacturer, PartNumber, SerialNumber -AutoSize; "Total GB: {0}" -f [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1) }
    Save '05_disks'         { Get-PhysicalDisk | Format-Table DeviceId, FriendlyName, SerialNumber, MediaType, BusType, @{n = 'SizeTB'; e = { [math]::Round($_.Size / 1TB, 2) } }, FirmwareVersion, HealthStatus, OperationalStatus -AutoSize; Get-Disk | Format-Table Number, FriendlyName, BusType, PartitionStyle, OperationalStatus, @{n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB) } } -AutoSize; Get-Volume | Format-Table DriveLetter, FileSystemLabel, FileSystem, HealthStatus, @{n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB) } }, @{n = 'FreeGB'; e = { [math]::Round($_.SizeRemaining / 1GB) } } -AutoSize }
    Save '05b_disk_reliability' { Get-PhysicalDisk | Get-StorageReliabilityCounter | Format-Table DeviceId, Temperature, Wear, PowerOnHours, ReadErrorsTotal, WriteErrorsTotal -AutoSize }
    Save '06_nics'          { Get-NetAdapter | Format-Table Name, InterfaceDescription, LinkSpeed, MacAddress, Status, DriverVersion, DriverDate -AutoSize; Get-NetAdapterHardwareInfo | Format-Table Name, Bus, Device, Function, Slot, PcieLinkSpeed, PcieLinkWidth -AutoSize; Get-NetAdapterRdma | Format-Table -AutoSize; Get-NetAdapterAdvancedProperty -RegistryKeyword '*JumboPacket' | Format-Table Name, DisplayValue -AutoSize; Get-NetIPConfiguration -Detailed }
    Save '07_fc_hba'        { Get-InitiatorPort | Format-Table NodeAddress, PortAddress, ConnectionType, OperationalStatus -AutoSize; Get-CimInstance -Namespace root\wmi -ClassName MSFC_FCAdapterHBAAttributes -ErrorAction SilentlyContinue | Format-List Manufacturer, Model, SerialNumber, FirmwareVersion, DriverVersion, NumberOfPorts }
    Save '08_mpio'          { if (Has 'mpclaim') { mpclaim -s -d }; if (Has 'Get-MPIOSetting') { Get-MPIOSetting; Get-MSDSMGlobalDefaultLoadBalancePolicy } }
    Save '09_drivers'       { Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceClass -in 'NET', 'SCSIADAPTER', 'HDC', 'SYSTEM', 'DISPLAY' } | Sort-Object DeviceClass | Format-Table DeviceClass, DeviceName, DriverVersion, DriverDate, DriverProviderName, IsSigned -AutoSize }
    Save '10_problem_devices' { Get-PnpDevice | Where-Object { $_.Status -ne 'OK' } | Format-Table Class, FriendlyName, Status, InstanceId -AutoSize }
    Save '11_os_features'   { Get-WindowsFeature -ErrorAction SilentlyContinue | Where-Object Installed | Format-Table Name, DisplayName -AutoSize; Get-HotFix | Sort-Object InstalledOn | Format-Table HotFixID, Description, InstalledOn -AutoSize }
    Save '12_security'      { "SecureBoot: " + (Confirm-SecureBootUEFI -ErrorAction SilentlyContinue); Get-Tpm; Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue | Format-List * }
    Save '13_power_plan'    { powercfg /getactivescheme }
    if (IsHyperV) {
        Save '14_hyperv'    { Get-VMHost | Format-List *; Get-VMSwitch | Format-List *; Get-VMSwitchTeam -ErrorAction SilentlyContinue | Format-List *; Get-VMNetworkAdapter -ManagementOS | Format-Table Name, SwitchName, MacAddress, IPAddresses, Status -AutoSize; Get-VMNetworkAdapterVlan -ManagementOS; Get-VM | Format-Table Name, State, ProcessorCount, @{n = 'MemGB'; e = { $_.MemoryAssigned / 1GB } }, Uptime, Path -AutoSize }
    }
    if (IsCluster) {
        Save '15_cluster'   { Get-Cluster | Format-List *; Get-ClusterNode | Format-Table Name, State, NodeWeight -AutoSize; Get-ClusterNetwork | Format-Table Name, Role, State, Address, Metric -AutoSize; Get-ClusterNetworkInterface | Format-Table Name, Node, Network, State -AutoSize; Get-ClusterSharedVolume | Format-List *; Get-ClusterSharedVolumeState | Format-Table -AutoSize; Get-ClusterQuorum | Format-List *; Get-ClusterGroup | Format-Table Name, OwnerNode, State -AutoSize; Get-ClusterResource | Format-Table Name, State, OwnerGroup, ResourceType -AutoSize }
    }
    Invoke-HealthCheck -Tag 'baseline'
    Mark 'Inventory END'
    W "   Inventory saved to $Global:ST_Dir" Green
}

function Invoke-HealthCheck([string]$Tag = 'now', [datetime]$Since = (Get-Date).AddDays(-1)) {
    Save "20_health_$Tag" {
        "--- WHEA hardware errors since $Since"
        Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $Since } -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, LevelDisplayName, Message -Wrap
        "--- System critical/errors since $Since"
        Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = $Since } -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, ProviderName, Message -Wrap
        "--- Physical disk health"
        Get-PhysicalDisk | Format-Table FriendlyName, SerialNumber, HealthStatus, OperationalStatus -AutoSize
        "--- NIC status"
        Get-NetAdapter | Format-Table Name, Status, LinkSpeed -AutoSize
    }
}

function Invoke-ClusterValidation {
    if (-not (IsCluster)) { W "   No cluster found - validation skipped" DarkYellow; return }
    Start-STSession
    W "`n[ Cluster validation - non-disruptive (storage tests excluded) ]" Yellow; Mark 'Cluster validation START'
    $nodes = (Get-ClusterNode).Name
    Save '16_cluster_validation' { Test-Cluster -Node $nodes -Ignore 'Storage' -ReportName (Join-Path $Global:ST_Dir '16_ClusterValidation') }
    Mark 'Cluster validation END'
}
#endregion

#region ---------- Auto sizing ----------
function Get-AutoSize {
    $os   = Get-CimInstance Win32_OperatingSystem
    $lp   = [Environment]::ProcessorCount
    $free = [math]::Floor($os.FreePhysicalMemory / 1MB)          # GB
    $mem  = [math]::Max(0, [math]::Floor($free * 0.85) - 4)       # keep 15% + 4 GB for OS / VMs
    # disk target: largest non-system fixed volume, else C:
    $vols = Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter -and $_.FileSystem -in 'NTFS', 'ReFS' } | Sort-Object SizeRemaining -Descending
    $data = $vols | Where-Object { $_.DriveLetter -ne 'C' -and $_.SizeRemaining -gt 20GB } | Select-Object -First 1
    if (-not $data) { $data = $vols | Where-Object { $_.DriveLetter -eq 'C' } | Select-Object -First 1 }
    $targets = @()
    if ($data) { $targets += [pscustomobject]@{ Name = "Local_$($data.DriveLetter)"; Path = "$($data.DriveLetter):\ST_diskspd"; FreeGB = [math]::Floor($data.SizeRemaining / 1GB) } }
    if (Test-Path 'C:\ClusterStorage') {
        $csvFree = @{}
        if (IsCluster) { Get-ClusterSharedVolume -ErrorAction SilentlyContinue | ForEach-Object { foreach ($i in $_.SharedVolumeInfo) { $csvFree[$i.FriendlyVolumeName] = [math]::Floor($i.Partition.FreeSpace / 1GB) } } }
        foreach ($d in (Get-ChildItem 'C:\ClusterStorage' -Directory -ErrorAction SilentlyContinue)) {
            $fg = 100; if ($csvFree.ContainsKey($d.FullName)) { $fg = $csvFree[$d.FullName] }
            $targets += [pscustomobject]@{ Name = "CSV_$($d.Name)"; Path = (Join-Path $d.FullName 'ST_diskspd'); FreeGB = $fg }
        }
    }
    foreach ($t in $targets) { $t | Add-Member -NotePropertyName FileGB -NotePropertyValue ([int][math]::Max(5, [math]::Min(50, [math]::Floor($t.FreeGB * 0.10)))) -Force }
    return [pscustomobject]@{
        LogicalCPU = $lp
        CpuThreads = $lp
        FreeMemGB  = $free
        LoadMemGB  = [int]$mem
        DiskThreads = [int][math]::Min(16, [math]::Max(2, [math]::Floor($lp / 4)))
        Targets    = $targets
    }
}
#endregion

#region ---------- Perf counters ----------
function Start-Perf([string]$tag) {
    $Global:ST_PerfName = "ST_Perf_$tag"
    $Global:ST_PerfBase = Join-Path $Global:ST_Dir "perf_$tag"
    $c = @(
        '\Hyper-V Hypervisor Logical Processor(_Total)\% Total Run Time',
        '\Hyper-V Hypervisor Root Virtual Processor(_Total)\% Total Run Time',
        '\Hyper-V Hypervisor Virtual Processor(_Total)\% Total Run Time',
        '\Processor Information(_Total)\% Processor Time',
        '\Processor Information(_Total)\% Processor Performance',
        '\Processor Information(_Total)\Processor Frequency',
        '\Memory\Available MBytes', '\Memory\% Committed Bytes In Use', '\Memory\Pages/sec',
        '\PhysicalDisk(_Total)\Disk Transfers/sec', '\PhysicalDisk(_Total)\Disk Bytes/sec',
        '\PhysicalDisk(*)\Avg. Disk sec/Read', '\PhysicalDisk(*)\Avg. Disk sec/Write',
        '\Network Adapter(*)\Bytes Total/sec',
        '\Cluster CSV File System(*)\*',
        '\Hyper-V Virtual Storage Device(*)\*'
    )
    # keep only counter sets that exist on this host (Hyper-V / cluster sets may be absent)
    $sets = @(Get-Counter -ListSet * -ErrorAction SilentlyContinue | ForEach-Object { $_.CounterSetName })
    $c = @($c | Where-Object { $sets -contains (($_ -split '\\')[1] -replace '\(.*$', '') })
    & logman stop $Global:ST_PerfName 2>$null | Out-Null
    & logman delete $Global:ST_PerfName 2>$null | Out-Null
    & logman create counter $Global:ST_PerfName -o $Global:ST_PerfBase -f csv -si 00:00:05 -c $c | Out-Null
    if ($LASTEXITCODE -ne 0) { W "   Perf collector could not be created (logman exit $LASTEXITCODE)" DarkYellow }
    & logman start $Global:ST_PerfName | Out-Null
    Mark "Perf collector START ($tag)"
}

function Stop-Perf {
    if (-not $Global:ST_PerfName) { return }
    & logman stop $Global:ST_PerfName 2>$null | Out-Null
    & logman delete $Global:ST_PerfName 2>$null | Out-Null
    Mark "Perf collector STOP"
    Start-Sleep -Seconds 2
    $f = Get-ChildItem "$Global:ST_PerfBase*.csv" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if (-not $f) { W "   Perf CSV not found" DarkYellow; return $null }
    $sum = Get-PerfSummary $f.FullName
    $name = 'perf_summary_' + [IO.Path]::GetFileNameWithoutExtension($f.Name)
    Save $name { $sum | Format-Table -AutoSize }
    $Global:ST_PerfName = $null
    return $sum
}

function Get-PerfSummary([string]$file) {
    $d = Import-Csv $file
    if (-not $d) { return @() }
    $cols = $d[0].PSObject.Properties.Name | Select-Object -Skip 1
    foreach ($n in $cols) {
        $v = [double[]]@($d.$n | Where-Object { $_ -match '^\s*-?[\d\.]+(E[\+\-]?\d+)?\s*$' })
        if ($v.Count) {
            $m = $v | Measure-Object -Average -Maximum -Minimum
            [pscustomobject]@{ Counter = ($n -replace '^\\\\[^\\]+', ''); Avg = [math]::Round($m.Average, 4); Min = [math]::Round($m.Minimum, 4); Max = [math]::Round($m.Maximum, 4); Samples = $m.Count }
        }
    }
}
#endregion

#region ---------- 2. Disk performance ----------
function Parse-DiskSpd([string]$file) {
    $t = @(Get-Content $file -ErrorAction SilentlyContinue)
    $r = [ordered]@{ IOPS = $null; MiBps = $null; AvgLatMs = $null; P99LatMs = $null }
    if ($t.Count -eq 0) { return [pscustomobject]$r }
    $i = [array]::IndexOf($t, ($t | Where-Object { $_ -match '^Total IO' } | Select-Object -First 1))
    if ($i -ge 0) {
        $tot = $t[$i..($t.Count - 1)] | Where-Object { $_ -match '^\s*total:' } | Select-Object -First 1
        if ($tot) { $p = $tot -split '\|'; $r.MiBps = [double]$p[2].Trim(); $r.IOPS = [double]$p[3].Trim(); $r.AvgLatMs = [double]$p[4].Trim() }
    }
    $p99 = $t | Where-Object { $_ -match '^\s*99th\s*\|' } | Select-Object -First 1
    if ($p99) { $r.P99LatMs = (($p99 -split '\|')[-1]).Trim() }
    return [pscustomobject]$r
}

function Invoke-DiskPerf([int]$Seconds = 60) {
    Start-STSession
    $ds = Join-Path $Global:ST_Tools 'diskspd.exe'
    if (-not (Test-Path $ds)) { Get-Tools }
    if (-not (Test-Path $ds)) { W "   DiskSpd not available - skipped" Red; return }
    $sz = Get-AutoSize
    W "`n[ Disk performance - $Seconds s per profile ]" Yellow; Mark 'DiskPerf START'
    $t = $sz.DiskThreads
    $profiles = @(
        @{ N = '4K_RandRead';   A = "-r -w0   -b4K  -t$t -o32" },
        @{ N = '4K_RandWrite';  A = "-r -w100 -b4K  -t$t -o32" },
        @{ N = '8K_Rand70R30W'; A = "-r -w30  -b8K  -t$t -o32" },
        @{ N = '64K_SeqRead';   A = "-si -w0   -b64K -t4 -o16" },
        @{ N = '64K_SeqWrite';  A = "-si -w100 -b64K -t4 -o16" }
    )
    $res = @()
    foreach ($tg in $sz.Targets) {
        New-Item -ItemType Directory -Force -Path $tg.Path | Out-Null
        $dat = Join-Path $tg.Path 'test.dat'
        foreach ($p in $profiles) {
            $out = Join-Path $Global:ST_Dir ("30_diskspd_{0}_{1}.txt" -f $tg.Name, $p.N)
            W ("   {0,-14} {1,-15} ({2} GB file)" -f $tg.Name, $p.N, $tg.FileGB) Cyan
            $dsArgs = "-c$($tg.FileGB)G -d$Seconds -W10 -Sh -L $($p.A) `"$dat`""
            $proc = Start-Process -FilePath $ds -ArgumentList $dsArgs -RedirectStandardOutput $out -NoNewWindow -Wait -PassThru
            $x = Parse-DiskSpd $out
            $res += [pscustomobject]@{ Target = $tg.Name; Profile = $p.N; IOPS = $x.IOPS; 'MiB/s' = $x.MiBps; 'AvgLat ms' = $x.AvgLatMs; 'P99 ms' = $x.P99LatMs }
        }
        Remove-Item $tg.Path -Recurse -Force -ErrorAction SilentlyContinue
    }
    $Global:ST_DiskResults = $res
    Save '30_diskspd_SUMMARY' { $res | Format-Table -AutoSize; "Threads (random): $t | Queue depth 32 | Caching disabled (-Sh) | Warm-up 10 s" }
    $res | Format-Table -AutoSize | Out-Host
    Mark 'DiskPerf END'
}
#endregion

#region ---------- 3. Network ----------
function Invoke-Network {
    Start-STSession
    $nt = Join-Path $Global:ST_Tools 'ntttcp.exe'
    if (-not (Test-Path $nt)) { Get-Tools }
    if (-not (Test-Path $nt)) { W "   NTttcp not available - skipped" Red; return }
    W "`n[ Network throughput (NTttcp) ]" Yellow
    W "   Run RECEIVER on the other node first, then SENDER on this node." DarkGray
    Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '169.*' -and $_.IPAddress -ne '127.0.0.1' } | Format-Table InterfaceAlias, IPAddress -AutoSize | Out-Host
    $role = Ask "R = Receiver, S = Sender" 'S'
    $sec  = AskInt "Duration seconds per run" 60
    if ($role -match '^[Rr]') {
        $ip = Ask "Local IP to listen on (25G interface)" ''
        New-NetFirewallRule -DisplayName 'SystemTest NTttcp' -Direction Inbound -Program $nt -Action Allow -ErrorAction SilentlyContinue | Out-Null
        foreach ($m in 1, 16) {
            W "   Receiving: $m stream(s) - start sender now" Cyan; Mark "NTttcp RX $m START"
            & $nt -r -m "$m,*,$ip" -t $sec | Tee-Object -FilePath (Join-Path $Global:ST_Dir "40_ntttcp_RX_${m}streams.txt")
        }
    } else {
        $ip = Ask "Receiver IP" ''
        if (-not $ip) { W "   No receiver IP - skipped" DarkYellow; return }
        foreach ($m in 1, 16) {
            Read-Host "   Press Enter when receiver is listening for $m stream(s)" | Out-Null
            Mark "NTttcp TX $m START"
            & $nt -s -m "$m,*,$ip" -t $sec | Tee-Object -FilePath (Join-Path $Global:ST_Dir "40_ntttcp_TX_${m}streams.txt")
        }
    }
    Mark 'NTttcp END'
}
#endregion

#region ---------- 4. Combined load (auto-sized) ----------
$Global:ST_BurnCode = @'
using System; using System.Collections.Generic; using System.Threading;
public static class STBurn {
    public static void Run(int threads, int memGB, int seconds) {
        var hold = new List<byte[]>();
        for (int g = 0; g < memGB; g++) {
            try { var b = new byte[1 << 30]; for (int i = 0; i < b.Length; i += 4096) b[i] = 1; hold.Add(b); }
            catch (OutOfMemoryException) { break; }
        }
        Console.WriteLine("Memory held GB: " + hold.Count);
        DateTime end = DateTime.UtcNow.AddSeconds(seconds);
        var list = new List<Thread>();
        for (int t = 0; t < threads; t++) {
            var th = new Thread(() => { double x = 0; while (DateTime.UtcNow < end) { for (int k = 1; k < 200000; k++) x += Math.Sqrt(k); } });
            th.IsBackground = true; th.Start(); list.Add(th);
        }
        foreach (var th in list) th.Join();
        while (DateTime.UtcNow < end) Thread.Sleep(1000);
        for (int i = 0; i < hold.Count; i++) { hold[i][0] = 2; }
    }
}
'@

function Invoke-Load([int]$Minutes = 30, [switch]$NoPrompt) {
    Start-STSession
    $sz = Get-AutoSize
    W "`n[ Combined load - auto sized ]" Yellow
    W ("   Logical CPUs      : {0}  -> CPU load threads : {1}" -f $sz.LogicalCPU, $sz.CpuThreads)
    W ("   Free memory (GB)  : {0}  -> memory to occupy : {1} GB" -f $sz.FreeMemGB, $sz.LoadMemGB)
    W ("   Disk load targets : {0}" -f (($sz.Targets | ForEach-Object { $_.Name }) -join ', '))
    $cpu = $sz.CpuThreads; $mem = $sz.LoadMemGB
    if (-not $NoPrompt) {
        $Minutes = AskInt "Load duration (minutes)" $Minutes
        $cpu = AskInt "CPU threads" $cpu
        $mem = AskInt "Memory GB to occupy" $mem
    }
    $sec = $Minutes * 60
    $t0 = Get-Date; Mark "LOAD START cpu=$cpu mem=${mem}GB dur=${Minutes}min"
    Start-Perf 'load'

    # CPU + memory worker (separate process, stops by itself)
    $cmd = "Add-Type -TypeDefinition @'`n$Global:ST_BurnCode`n'@; [STBurn]::Run($cpu,$mem,$sec)"
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    $burnOut = Join-Path $Global:ST_Dir '50_load_worker.txt'
    $worker = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc" -WindowStyle Hidden -RedirectStandardOutput $burnOut -PassThru

    # Disk load on each target (8K random 70/30)
    $ds = Join-Path $Global:ST_Tools 'diskspd.exe'; $dproc = @()
    if (Test-Path $ds) {
        foreach ($tg in $sz.Targets) {
            New-Item -ItemType Directory -Force -Path $tg.Path | Out-Null
            $o = Join-Path $Global:ST_Dir ("50_load_diskspd_{0}.txt" -f $tg.Name)
            $a = "-c$($tg.FileGB)G -d$sec -r -w30 -b8K -t$($sz.DiskThreads) -o16 -Sh -L `"$(Join-Path $tg.Path 'load.dat')`""
            $dproc += Start-Process -FilePath $ds -ArgumentList $a -RedirectStandardOutput $o -WindowStyle Hidden -PassThru
        }
    } else { W "   DiskSpd missing - CPU + memory load only" DarkYellow }

    # Live view
    $cpuCtr = '\Processor Information(_Total)\% Processor Time'
    if (Get-Counter -ListSet 'Hyper-V Hypervisor Logical Processor' -ErrorAction SilentlyContinue) { $cpuCtr = '\Hyper-V Hypervisor Logical Processor(_Total)\% Total Run Time' }
    $end = $t0.AddSeconds($sec)
    $live = Join-Path $Global:ST_Dir '50_load_live.csv'
    'Time,HostCPU%,AvailMB,CPUPerf%' | Out-File $live -Encoding utf8
    $bmcCsv = Join-Path $Global:ST_Dir '50_load_bmc.csv'; $bmcS = @(); $n = 0
    if ($Global:ST_Bmc) { 'Time,PowerW,MaxTempC,InletC,Fans,PSU' | Out-File $bmcCsv -Encoding utf8 }
    W "   Running... (Ctrl+C stops the view only; load ends by itself at $($end.ToString('HH:mm:ss')))" DarkGray
    while ((Get-Date) -lt $end.AddSeconds(5)) {
        try {
            $s = (Get-Counter -Counter $cpuCtr, '\Memory\Available MBytes', '\Processor Information(_Total)\% Processor Performance' -SampleInterval 1 -MaxSamples 1).CounterSamples
            $c = [math]::Round($s[0].CookedValue, 1); $m = [math]::Round($s[1].CookedValue); $pf = [math]::Round($s[2].CookedValue, 1)
            "{0},{1},{2},{3}" -f (Get-Date -Format 'HH:mm:ss'), $c, $m, $pf | Add-Content $live
            $left = [math]::Max(0, [int]($end - (Get-Date)).TotalSeconds)
            Write-Host ("`r   CPU {0,6}%   Free {1,8} MB   CPU-Perf {2,6}%   remaining {3,5}s " -f $c, $m, $pf, $left) -NoNewline -ForegroundColor Green
        } catch {}
        if ($Global:ST_Bmc -and ($n++ % 3 -eq 0)) {
            $b = Get-BmcSensors; $bmcS += $b
            '{0},{1},{2},{3},{4},"{5}"' -f $b.Time, $b.PowerW, $b.MaxTempC, $b.InletC, $b.Fans, $b.PSU | Add-Content $bmcCsv
        }
        if ($worker.HasExited -and ($dproc | Where-Object { -not $_.HasExited }).Count -eq 0) { break }
        Start-Sleep -Seconds 9
    }
    Write-Host ''
    try { $worker.WaitForExit(60000) | Out-Null } catch {}
    foreach ($p in $dproc) { try { $p.WaitForExit(60000) | Out-Null } catch {} }
    foreach ($tg in $sz.Targets) { Remove-Item $tg.Path -Recurse -Force -ErrorAction SilentlyContinue }

    $sum = Stop-Perf
    $Global:ST_LoadSummary = $sum
    $Global:ST_LoadInfo = [pscustomobject]@{ Start = $t0; Minutes = $Minutes; CpuThreads = $cpu; MemGB = $mem }
    $Global:ST_LoadBmc = $null
    $pwv = @($bmcS | Where-Object { $null -ne $_.PowerW } | ForEach-Object { [double]$_.PowerW })
    $tpv = @($bmcS | Where-Object { $null -ne $_.MaxTempC } | ForEach-Object { [double]$_.MaxTempC })
    if ($pwv.Count -or $tpv.Count) {
        $Global:ST_LoadBmc = [pscustomobject]@{
            Samples = $bmcS.Count
            PowerAvg = $(if ($pwv.Count) { [math]::Round(($pwv | Measure-Object -Average).Average) } else { $null })
            PowerMax = $(if ($pwv.Count) { ($pwv | Measure-Object -Maximum).Maximum } else { $null })
            TempMax  = $(if ($tpv.Count) { ($tpv | Measure-Object -Maximum).Maximum } else { $null })
        }
    }
    $Global:ST_LoadDisk = @()
    foreach ($tg in $sz.Targets) {
        $f = Join-Path $Global:ST_Dir ("50_load_diskspd_{0}.txt" -f $tg.Name)
        if (Test-Path $f) { $x = Parse-DiskSpd $f; $Global:ST_LoadDisk += [pscustomobject]@{ Target = $tg.Name; IOPS = $x.IOPS; 'MiB/s' = $x.MiBps; 'AvgLat ms' = $x.AvgLatMs; 'P99 ms' = $x.P99LatMs } }
    }
    Invoke-HealthCheck -Tag 'after_load' -Since $t0
    Mark 'LOAD END'
    W "   Load finished. Summary saved." Green
}
#endregion

#region ---------- 5. Redundancy test helper ----------
$Global:ST_RedTests = [ordered]@{
    'PSU-1'  = 'Pull power cord of PSU-1 (node keeps running on PSU-2)'
    'PSU-2'  = 'Pull power cord of PSU-2'
    'PSU-HS' = 'Physically remove and reinsert a PSU module (hot-swap)'
    'DSK-OS' = 'Hot-pull one OS (RAID-1) disk, then reinsert and watch rebuild'
    'DSK-DATA' = 'Hot-pull one data disk under I/O, then reinsert / hot spare'
    'FC-A'   = 'Pull FC cable on HBA path A (MPIO failover)'
    'FC-B'   = 'Pull FC cable on HBA path B'
    'FC-CARD' = 'Pull all cables of one FC card (card failure)'
    'FC-ALL' = 'Pull ALL FC paths of this node (CSV redirected I/O)'
    'NIC-1'  = 'Pull one SET / team member cable'
    'NIC-CARD' = 'Pull all cables of one NIC card (card failure)'
    'NIC-SW' = 'Shut the switch port (link down from switch side)'
    'NIC-CLU' = 'Disconnect cluster network only'
    'NODE-DRAIN' = 'Drain roles and shut down the OTHER node (planned)'
    'NODE-OFF' = 'Hard power-off the OTHER node (pull both PSUs) - run this on the surviving node'
    'NODE-ISO' = 'Pull all Ethernet cables of the OTHER node (network isolation)'
    'WITNESS' = 'Take quorum witness offline, then restore'
    'BMC-RST' = 'Reboot BMC / iLO while VMs run'
}

function Save-State([string]$id, [datetime]$t0) {
    Save "60_RED_$id" {
        "==== $id   $t0  ->  $(Get-Date)"
        if (IsCluster) {
            "--- Cluster nodes"; Get-ClusterNode | Format-Table Name, State -AutoSize
            "--- Cluster groups"; Get-ClusterGroup | Format-Table Name, OwnerNode, State -AutoSize
            "--- CSV state"; Get-ClusterSharedVolumeState -ErrorAction SilentlyContinue | Format-Table Name, Node, StateInfo, FileSystemRedirectedIOReason, BlockRedirectedIOReason -AutoSize
            "--- Cluster events"; Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-FailoverClustering/Operational'; StartTime = $t0 } -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, LevelDisplayName, Message -Wrap
        }
        if (Has 'mpclaim') { "--- MPIO"; mpclaim -s -d }
        "--- NICs"; Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, LinkSpeed -AutoSize
        "--- Physical disks"; Get-PhysicalDisk | Format-Table FriendlyName, SerialNumber, HealthStatus, OperationalStatus -AutoSize
        "--- System events"; Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $t0 } -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, ProviderName, LevelDisplayName, Message -Wrap
        "--- WHEA"; Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $t0 } -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, Message -Wrap
    }
}

function Invoke-Redundancy {
    Start-STSession
    while ($true) {
        W "`n[ Redundancy test helper ]  (run ping monitor from another window/laptop - option 6)" Yellow
        $i = 1; $keys = @($Global:ST_RedTests.Keys)
        foreach ($k in $keys) { W ("   {0,2}. {1,-11} {2}" -f $i, $k, $Global:ST_RedTests[$k]); $i++ }
        W "    C. Custom test ID      Q. Back"
        $c = Read-Host "   Select"
        if ($c -match '^[Qq]$') { return }
        if ($c -match '^[Cc]$') { $id = Read-Host "   Test ID (e.g. RED-PSU-01)"; $desc = Read-Host "   Description" }
        elseif ($c -as [int] -and [int]$c -ge 1 -and [int]$c -le $keys.Count) { $id = $keys[[int]$c - 1]; $desc = $Global:ST_RedTests[$id] }
        else { continue }
        $n = Read-Host "   Node label for this run (e.g. Node-1)"
        $id = ($id + '_' + $n) -replace '[^\w\-]', '_'
        $t0 = Get-Date; Mark "RED $id START - $desc"
        W "`n   >>> START $id at $($t0.ToString('HH:mm:ss'))" Green
        W "   >>> Do now: $desc" Yellow
        Read-Host "   Press Enter when the action is done AND the system is stable / restored" | Out-Null
        $obs = Read-Host "   Quick observation (optional, e.g. 0 ping loss, BMC alert seen)"
        Mark "RED $id END - $obs"
        Save-State $id $t0
        if ($Global:ST_Bmc) { Get-BmcSnapshot -Tag "RED_$id" }
        W "   Saved 60_RED_$id.txt" Green
    }
}
#endregion

#region ---------- 6. Ping monitor ----------
function Invoke-PingMonitor {
    Start-STSession
    $list = (Ask "IPs / VM names to monitor (comma separated)" '') -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    if (-not $list) { return }
    $csv = Join-Path $Global:ST_Dir ("70_ping_{0}.csv" -f (Get-Date -Format 'HHmmss'))
    'Time,Host,OK,ms' | Out-File $csv -Encoding utf8
    $png = New-Object System.Net.NetworkInformation.Ping
    W "   Monitoring every 0.5 s ... press Q to stop" Yellow
    $stat = @{}; foreach ($h in $list) { $stat[$h] = @{ Sent = 0; Lost = 0; Run = 0; MaxRun = 0; FirstLoss = $null; LastLoss = $null } }
    while ($true) {
        $line = ''
        foreach ($h in $list) {
            $ok = $false; $ms = ''
            try { $r = $png.Send($h, 1000); if ($r.Status -eq 'Success') { $ok = $true; $ms = $r.RoundtripTime } } catch {}
            $ts = Get-Date -Format 'HH:mm:ss.fff'
            "$ts,$h,$ok,$ms" | Add-Content $csv
            $s = $stat[$h]; $s.Sent++
            if ($ok) { $s.Run = 0 } else { $s.Lost++; $s.Run++; if ($s.Run -gt $s.MaxRun) { $s.MaxRun = $s.Run }; if (-not $s.FirstLoss) { $s.FirstLoss = $ts }; $s.LastLoss = $ts }
            $line += ("{0}:{1}  " -f $h, $(if ($ok) { 'OK' } else { 'LOST' }))
        }
        Write-Host ("`r   " + $line.PadRight(70)) -NoNewline -ForegroundColor $(if ($line -match 'LOST') { 'Red' } else { 'Green' })
        if ([Console]::KeyAvailable) { $k = [Console]::ReadKey($true); if ($k.Key -eq 'Q') { break } }
        Start-Sleep -Milliseconds 500
    }
    Write-Host ''
    Save '70_ping_SUMMARY' {
        foreach ($h in $list) { $s = $stat[$h]; [pscustomobject]@{ Host = $h; Sent = $s.Sent; Lost = $s.Lost; 'Longest consecutive loss' = $s.MaxRun; 'First loss' = $s.FirstLoss; 'Last loss' = $s.LastLoss } }
    }
    Get-Content (Join-Path $Global:ST_Dir '70_ping_SUMMARY.txt') | Out-Host
}
#endregion

#region ---------- 7. Live migration timing ----------
function Invoke-Migration {
    if (-not (IsCluster)) { W "   No cluster on this node" DarkYellow; return }
    Start-STSession
    $me = $env:COMPUTERNAME
    $other = (Get-ClusterNode | Where-Object { $_.Name -ne $me -and $_.State -eq 'Up' } | Select-Object -First 1).Name
    $vms = Get-ClusterGroup | Where-Object { $_.GroupType -eq 'VirtualMachine' -and $_.OwnerNode.Name -eq $me -and $_.State -eq 'Online' }
    if (-not $other -or -not $vms) { W "   Need a second Up node and running clustered VMs on this node" DarkYellow; return }
    W "`n[ Live migration timing: $me <-> $other ]  VMs: $(($vms.Name) -join ', ')" Yellow
    if (-not (YesNo "Live-migrate each VM to $other and back?")) { return }
    $res = @()
    foreach ($v in $vms) {
        Mark "LM $($v.Name) START"
        $a = (Measure-Command { Move-ClusterVirtualMachineRole -Name $v.Name -Node $other -MigrationType Live | Out-Null }).TotalSeconds
        $b = (Measure-Command { Move-ClusterVirtualMachineRole -Name $v.Name -Node $me -MigrationType Live | Out-Null }).TotalSeconds
        $res += [pscustomobject]@{ VM = $v.Name; "To $other (s)" = [math]::Round($a, 1); "Back to $me (s)" = [math]::Round($b, 1) }
        Mark "LM $($v.Name) END"
    }
    if (YesNo "Also time a full drain of $me (all roles to $other) and failback?" 'N') {
        $d = (Measure-Command { Suspend-ClusterNode -Name $me -Drain -Wait | Out-Null }).TotalSeconds
        $f = (Measure-Command { Resume-ClusterNode -Name $me -Failback Immediate | Out-Null }).TotalSeconds
        $res += [pscustomobject]@{ VM = '[DRAIN ALL]'; "To $other (s)" = [math]::Round($d, 1); "Back to $me (s)" = [math]::Round($f, 1) }
    }
    $Global:ST_LMResults = $res
    Save '80_livemigration' { $res | Format-Table -AutoSize }
    $res | Format-Table -AutoSize | Out-Host
}
#endregion

#region ---------- A. Test VMs (disk-less, for migration / failover) ----------
function Get-UpNodes {
    if (IsCluster) { return @(Get-ClusterNode | Where-Object { $_.State -eq 'Up' } | ForEach-Object { $_.Name }) }
    return @($env:COMPUTERNAME)
}

function Get-DefaultVmPath {
    $csv = Get-ChildItem 'C:\ClusterStorage' -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($csv) { return (Join-Path $csv.FullName 'ST-TestVMs') }
    $v = Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter -and $_.DriveLetter -ne 'C' -and $_.SizeRemaining -gt 20GB } | Sort-Object SizeRemaining -Descending | Select-Object -First 1
    if ($v) { return "$($v.DriveLetter):\ST-TestVMs" }
    return 'C:\ST-TestVMs'
}

function New-TestVMs([int]$Count = 0, [int]$MemGB = 0, [string]$Path = '', [switch]$NoPrompt) {
    if (-not (IsHyperV)) { W "   Hyper-V is not available on this host" DarkYellow; return }
    Start-STSession
    $cl = IsCluster
    $nodes = @(Get-UpNodes)
    $freeGB = [math]::Floor((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB)
    if (-not $Count) { $Count = 2 * $nodes.Count }
    if (-not $MemGB) { $MemGB = [int][math]::Max(1, [math]::Min(16, [math]::Floor(($freeGB * 0.5) / [math]::Max(1, [math]::Ceiling($Count / $nodes.Count))))) }
    if (-not $Path) { $Path = Get-DefaultVmPath }
    W "`n[ Create test VMs ]" Yellow
    W "   Disk-less Generation 2 VMs with static memory - no OS, ISO or VHD needed." DarkGray
    W "   They run at the firmware screen: enough for live migration and failover timing (they do not answer ping)." DarkGray
    if (-not $NoPrompt) {
        $Count = AskInt "Number of test VMs (spread across $($nodes.Count) node(s))" $Count
        $MemGB = AskInt "Static memory per VM (GB)" $MemGB
        $Path  = Ask "VM storage path$(if ($cl) { ' (use a CSV so the VMs can be clustered)' })" $Path
    }
    $clusterIt = $cl -and ($Path -like 'C:\ClusterStorage\*')
    if ($cl -and -not $clusterIt) { W "   Path is not a CSV - VMs will be created but NOT clustered" DarkYellow }
    New-Item -ItemType Directory -Force -Path $Path | Out-Null
    Mark "TestVMs CREATE count=$Count mem=${MemGB}GB path=$Path"
    $made = @()
    for ($i = 1; $i -le $Count; $i++) {
        $name = 'ST-VM{0:D2}' -f $i
        $node = $nodes[($i - 1) % $nodes.Count]
        try {
            if (Get-VM -Name $name -ComputerName $node -ErrorAction SilentlyContinue) { W "   $name already exists on $node - skipped" DarkYellow; continue }
            $vm = New-VM -Name $name -ComputerName $node -Generation 2 -MemoryStartupBytes ([int64]$MemGB * 1GB) -Path $Path -NoVHD -ErrorAction Stop
            Set-VMMemory -VM $vm -DynamicMemoryEnabled $false -ErrorAction SilentlyContinue
            Set-VMProcessor -VM $vm -Count 2 -ErrorAction SilentlyContinue
            $sw = Get-VMSwitch -ComputerName $node -ErrorAction SilentlyContinue | Where-Object { $_.SwitchType -eq 'External' } | Select-Object -First 1
            if (-not $sw) { $sw = Get-VMSwitch -ComputerName $node -ErrorAction SilentlyContinue | Select-Object -First 1 }
            if ($sw) { Connect-VMNetworkAdapter -VMName $name -ComputerName $node -SwitchName $sw.Name -ErrorAction SilentlyContinue }
            if ($clusterIt) {
                Add-ClusterVirtualMachineRole -VMName $name -Name $name -ErrorAction Stop | Out-Null
                Start-ClusterGroup -Name $name -ErrorAction Stop | Out-Null
            } else {
                Start-VM -Name $name -ComputerName $node -ErrorAction Stop
            }
            $made += [pscustomobject]@{ VM = $name; Node = $node; MemoryGB = $MemGB; vCPU = 2; Clustered = $clusterIt; Switch = $(if ($sw) { $sw.Name } else { '-' }) }
            W ("   {0} created on {1} ({2} GB){3}" -f $name, $node, $MemGB, $(if ($clusterIt) { ' + clustered' } else { '' })) Green
        } catch { W "   $name on ${node}: $($_.Exception.Message)" Red }
    }
    $Global:ST_TestVMs = $made
    Save '55_test_vms' { $made | Format-Table -AutoSize; Get-VM -ComputerName $nodes -Name 'ST-VM*' -ErrorAction SilentlyContinue | Format-Table Name, ComputerName, State, @{n = 'MemGB'; e = { $_.MemoryAssigned / 1GB } }, Uptime -AutoSize }
}

function Remove-TestVMs([switch]$NoPrompt) {
    if (-not (IsHyperV)) { return }
    Start-STSession
    $nodes = @(Get-UpNodes)
    $vms = @(foreach ($n in $nodes) { Get-VM -ComputerName $n -Name 'ST-VM*' -ErrorAction SilentlyContinue })
    if (-not $vms) { W "   No ST-VM* test VMs found" DarkYellow; return }
    W ("   Found: " + (($vms | ForEach-Object { "$($_.Name)@$($_.ComputerName)" }) -join ', '))
    if (-not $NoPrompt -and -not (YesNo "Remove these test VMs and their folders?" 'N')) { return }
    foreach ($v in $vms) {
        try {
            if (IsCluster) {
                if (Get-ClusterGroup -Name $v.Name -ErrorAction SilentlyContinue) {
                    Stop-ClusterGroup -Name $v.Name -ErrorAction SilentlyContinue | Out-Null
                    Remove-ClusterGroup -Name $v.Name -RemoveResources -Force -ErrorAction SilentlyContinue
                }
            }
            Stop-VM -VM $v -TurnOff -Force -ErrorAction SilentlyContinue
            $p = $v.Path
            Remove-VM -VM $v -Force -ErrorAction Stop
            if ($p -and (Split-Path $p -Leaf) -like 'ST-VM*') { Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue }
            W "   removed $($v.Name)" Green
        } catch { W "   $($v.Name): $($_.Exception.Message)" Red }
    }
    Mark 'TestVMs REMOVED'
}

function Invoke-TestVMMenu {
    W "`n[ Test VMs ]" Yellow
    W "    1. Create test VMs"
    W "    2. Remove test VMs (ST-VM*)"
    $c = Read-Host "   Select"
    if ($c -eq '1') { New-TestVMs } elseif ($c -eq '2') { Remove-TestVMs }
}
#endregion

#region ---------- F. Failover timing monitor ----------
function Invoke-FailoverMonitor([int]$TimeoutMin = 20) {
    if (-not (IsCluster)) { W "   No cluster on this node" DarkYellow; return }
    Start-STSession
    W "`n[ Failover timing monitor ]" Yellow
    W "   Run this on the node that STAYS UP. Cluster state is polled every second." DarkGray
    $label = (Ask "Test label (e.g. NODE-OFF_Node1)" 'NODE-FAILOVER') -replace '[^\w\-]', '_'
    $groups = @(Get-ClusterGroup | Where-Object { $_.GroupType -eq 'VirtualMachine' })
    if (-not $groups) { W "   No clustered VMs found - create test VMs first (option A)" DarkYellow; return }
    $st = @{}
    foreach ($g in $groups) { $st[$g.Name] = @{ VM = $g.Name; From = $g.OwnerNode.Name; To = $null; Down = $null; Up = $null; Last = [string]$g.State } }
    $nodeState = @{}; foreach ($n in Get-ClusterNode) { $nodeState[$n.Name] = [string]$n.State }
    $log = Join-Path $Global:ST_Dir "62_failover_$label.csv"
    'Time,Object,Name,State,Owner' | Out-File $log -Encoding utf8
    W ("   Baseline: " + (($groups | ForEach-Object { "$($_.Name)@$($_.OwnerNode.Name)" }) -join ', '))
    W "   >>> Monitoring started. Press SPACE at the exact moment you pull power / cables, Q to stop." Yellow
    $t0 = Get-Date; $actionAt = $null; Mark "FAILOVER $label START"
    $anyDown = $false; $allBackAt = $null; $nodeEvents = @()
    while (((Get-Date) - $t0).TotalMinutes -lt $TimeoutMin) {
        $now = Get-Date; $ts = $now.ToString('HH:mm:ss.fff')
        try {
            foreach ($n in (Get-ClusterNode -ErrorAction Stop)) {
                $s = [string]$n.State
                if ($nodeState[$n.Name] -ne $s) {
                    "$ts,Node,$($n.Name),$s," | Add-Content $log
                    $nodeEvents += [pscustomobject]@{ Time = $ts; Node = $n.Name; State = $s }
                    W "   $ts  node $($n.Name) -> $s" Magenta
                    $nodeState[$n.Name] = $s
                }
            }
            foreach ($g in (Get-ClusterGroup -ErrorAction Stop | Where-Object { $_.GroupType -eq 'VirtualMachine' })) {
                if (-not $st.ContainsKey($g.Name)) { continue }
                $r = $st[$g.Name]; $s = [string]$g.State; $o = $g.OwnerNode.Name
                if ($s -ne $r.Last) {
                    "$ts,VM,$($g.Name),$s,$o" | Add-Content $log
                    W "   $ts  $($g.Name) -> $s on $o" Cyan
                    if ($s -ne 'Online' -and -not $r.Down) { $r.Down = $now; $anyDown = $true }
                    if ($s -eq 'Online' -and $r.Down -and -not $r.Up) { $r.Up = $now; $r.To = $o }
                    $r.Last = $s
                } elseif ($s -eq 'Online' -and $o -ne $r.From -and -not $r.To) {
                    $r.To = $o; if (-not $r.Down) { $r.Down = $now; $r.Up = $now }; $anyDown = $true
                    "$ts,VM,$($g.Name),Moved,$o" | Add-Content $log
                    W "   $ts  $($g.Name) moved to $o (live)" Cyan
                }
            }
        } catch { "$ts,Error,,$($_.Exception.Message -replace ',', ';')," | Add-Content $log }
        if ($anyDown) {
            $pending = @($st.Values | Where-Object { $_.Down -and -not $_.Up })
            if ($pending.Count -eq 0) {
                if (-not $allBackAt) { $allBackAt = $now; W "   All affected VMs are Online again - watching 30 s more" Green }
                elseif (($now - $allBackAt).TotalSeconds -ge 30) { break }
            } else { $allBackAt = $null }
        }
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Q') { break }
            if ($k.Key -eq 'Spacebar' -and -not $actionAt) { $actionAt = Get-Date; Mark "FAILOVER $label ACTION"; W "   $($actionAt.ToString('HH:mm:ss.fff'))  ACTION marked" Yellow }
        }
        Start-Sleep -Milliseconds 1000
    }
    Mark "FAILOVER $label END"
    $res = @(foreach ($r in $st.Values) {
        [pscustomobject]@{
            VM                       = $r.VM
            From                     = $r.From
            To                       = $(if ($r.To) { $r.To } else { $r.From })
            'Down (cluster)'         = $(if ($r.Down) { $r.Down.ToString('HH:mm:ss') } else { '-' })
            'Online again'           = $(if ($r.Up) { $r.Up.ToString('HH:mm:ss') } else { '-' })
            'Outage s (cluster)'     = $(if ($r.Down -and $r.Up) { [math]::Round(($r.Up - $r.Down).TotalSeconds, 1) } else { '' })
            'Outage s (from action)' = $(if ($actionAt -and $r.Up) { [math]::Round(($r.Up - $actionAt).TotalSeconds, 1) } else { '' })
        }
    }) | Sort-Object VM
    if (-not $Global:ST_Failover) { $Global:ST_Failover = @() }
    $Global:ST_Failover += [pscustomobject]@{ Label = $label; Action = $actionAt; Results = $res; Nodes = $nodeEvents }
    Save "62_failover_$label" {
        "Test: $label   Start: $t0   Action marked: $(if ($actionAt) { $actionAt.ToString('HH:mm:ss.fff') } else { 'not marked' })"
        "--- Node state changes"; $nodeEvents | Format-Table -AutoSize
        "--- VM results"; $res | Format-Table -AutoSize
    }
    $res | Format-Table -AutoSize | Out-Host
    Save-State "FAILOVER_$label" $t0
    if ($Global:ST_Bmc) { Get-BmcSnapshot -Tag "FAILOVER_$label" }
}
#endregion

#region ---------- B. BMC / Redfish ----------
function Initialize-BmcTls {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    if ($PSVersionTable.PSVersion.Major -lt 6 -and -not ('STTrustAll' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Net; using System.Security.Cryptography.X509Certificates;
public class STTrustAll : ICertificatePolicy { public bool CheckValidationResult(ServicePoint s, X509Certificate c, WebRequest r, int p) { return true; } }
'@
    }
}

# BMCs use self-signed certificates: certificate checks are relaxed ONLY for the duration of each BMC call
function Rf([string]$path) {
    if (-not $Global:ST_Bmc) { throw 'BMC not connected' }
    $uri = $(if ($path -match '^https?://') { $path } else { $Global:ST_Bmc.Base + $path })
    $p = @{ Uri = $uri; Headers = @{ Authorization = $Global:ST_Bmc.Auth; Accept = 'application/json' }; TimeoutSec = 20; ErrorAction = 'Stop' }
    if ($PSVersionTable.PSVersion.Major -ge 6) { $p.SkipCertificateCheck = $true; return (Invoke-RestMethod @p) }
    $old = [Net.ServicePointManager]::CertificatePolicy
    try { [Net.ServicePointManager]::CertificatePolicy = New-Object STTrustAll; return (Invoke-RestMethod @p) }
    finally { [Net.ServicePointManager]::CertificatePolicy = $old }
}

function Connect-Bmc([string]$Address, [string]$User, [string]$Password) {
    Initialize-BmcTls
    if (-not $Address) { $Address = Ask "BMC / iLO / iDRAC / IPMI IP (Enter to skip)" '' }
    if (-not $Address) { return $false }
    if (-not $User) { $User = Ask "BMC user" 'admin' }
    if (-not $Password) {
        $sec = Read-Host "BMC password" -AsSecureString
        $Password = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
    }
    $base = $(if ($Address -match '^https?://') { $Address.TrimEnd('/') } else { "https://$Address" })
    $Global:ST_Bmc = @{ Base = $base; Auth = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${User}:$Password")) }
    try {
        $root = Rf '/redfish/v1/'
        $Global:ST_Bmc.System  = (Rf $root.Systems.'@odata.id').Members[0].'@odata.id'
        $Global:ST_Bmc.Chassis = (Rf $root.Chassis.'@odata.id').Members[0].'@odata.id'
        $Global:ST_Bmc.Manager = (Rf $root.Managers.'@odata.id').Members[0].'@odata.id'
        $Global:ST_Bmc.Name    = "$($root.Vendor) $($root.Product)".Trim()
        W "   Connected to Redfish at $base  $($Global:ST_Bmc.Name)  (Redfish $($root.RedfishVersion))" Green
        Mark "BMC connected $base"
        return $true
    } catch { W "   Redfish connection failed: $($_.Exception.Message)" Red; $Global:ST_Bmc = $null; return $false }
}

function Get-BmcSensors {
    $o = [ordered]@{ Time = (Get-Date -Format 'HH:mm:ss'); PowerW = $null; MaxTempC = $null; InletC = $null; Fans = ''; PSU = '' }
    try {
        $pw = Rf "$($Global:ST_Bmc.Chassis)/Power"
        $o.PowerW = @($pw.PowerControl)[0].PowerConsumedWatts
        $o.PSU = (@($pw.PowerSupplies) | ForEach-Object { "$($_.Name):$($_.Status.State)/$($_.Status.Health)" }) -join '; '
    } catch {}
    try {
        $th = Rf "$($Global:ST_Bmc.Chassis)/Thermal"
        $t = @($th.Temperatures | Where-Object { $null -ne $_.ReadingCelsius })
        if ($t) {
            $o.MaxTempC = ($t | Measure-Object ReadingCelsius -Maximum).Maximum
            $in = $t | Where-Object { $_.Name -match '(?i)inlet|ambient|intake' } | Select-Object -First 1
            if ($in) { $o.InletC = $in.ReadingCelsius }
        }
        $f = @($th.Fans)
        if ($f) { $o.Fans = "$(@($f | Where-Object { $_.Status.Health -eq 'OK' }).Count)/$($f.Count) OK" }
    } catch {}
    return [pscustomobject]$o
}

function Get-BmcSnapshot([string]$Tag = 'now') {
    if (-not $Global:ST_Bmc) { if (-not (Connect-Bmc)) { return } }
    Start-STSession
    $Tag = $Tag -replace '[^\w\-]', '_'
    W "`n[ BMC / Redfish snapshot: $Tag ]" Yellow
    $raw = Join-Path $Global:ST_Dir "65_bmc_raw_$Tag"; New-Item -ItemType Directory -Force -Path $raw | Out-Null
    $get = { param($n, $p) try { $d = Rf $p; $d | ConvertTo-Json -Depth 8 | Out-File (Join-Path $raw "$n.json") -Encoding utf8; $d } catch { $null } }
    $sys = & $get 'system'  $Global:ST_Bmc.System
    $cha = & $get 'chassis' $Global:ST_Bmc.Chassis
    $mgr = & $get 'manager' $Global:ST_Bmc.Manager
    $pw  = & $get 'power'   "$($Global:ST_Bmc.Chassis)/Power"
    $th  = & $get 'thermal' "$($Global:ST_Bmc.Chassis)/Thermal"
    $entries = @()
    foreach ($ls in (@($mgr.LogServices.'@odata.id', $sys.LogServices.'@odata.id') | Where-Object { $_ })) {
        try {
            foreach ($m in @((Rf $ls).Members)) {
                try {
                    $svc = Rf $m.'@odata.id'
                    if ($svc.Entries) {
                        $e = Rf $svc.Entries.'@odata.id'
                        $e | ConvertTo-Json -Depth 6 | Out-File (Join-Path $raw ("log_" + ($svc.Id -replace '[^\w]', '_') + ".json")) -Encoding utf8
                        foreach ($x in @($e.Members)) { $entries += [pscustomobject]@{ Log = $svc.Id; Created = $x.Created; Severity = $x.Severity; Message = $x.Message } }
                    }
                } catch {}
            }
        } catch {}
    }
    $psu = @($pw.PowerSupplies)
    $temps = @($th.Temperatures | Where-Object { $null -ne $_.ReadingCelsius })
    $snap = [pscustomobject]@{
        Tag       = $Tag
        PowerW    = $(if ($pw) { @($pw.PowerControl)[0].PowerConsumedWatts } else { $null })
        MaxTempC  = $(if ($temps) { ($temps | Measure-Object ReadingCelsius -Maximum).Maximum } else { $null })
        PSU       = ($psu | ForEach-Object { "$($_.Name): $($_.Status.State)/$($_.Status.Health)" }) -join '; '
        Fans      = $(if ($th.Fans) { "$(@($th.Fans | Where-Object { $_.Status.Health -eq 'OK' }).Count)/$(@($th.Fans).Count) OK" } else { '' })
        LogCount  = $entries.Count
        LogWarnCrit = @($entries | Where-Object { $_.Severity -match '(?i)warn|crit' }).Count
        Health    = $sys.Status.Health
    }
    if (-not $Global:ST_BmcSnaps) { $Global:ST_BmcSnaps = @() }
    $Global:ST_BmcSnaps += $snap
    Save "65_bmc_$Tag" {
        "BMC: $($Global:ST_Bmc.Base)  $($Global:ST_Bmc.Name)"
        "--- System"
        $sys | Select-Object Manufacturer, Model, SerialNumber, BiosVersion, PowerState, @{n = 'Health'; e = { $_.Status.Health } }, @{n = 'CPU'; e = { $_.ProcessorSummary.Model } }, @{n = 'CPUs'; e = { $_.ProcessorSummary.Count } }, @{n = 'MemoryGiB'; e = { $_.MemorySummary.TotalSystemMemoryGiB } } | Format-List
        "--- BMC"
        $mgr | Select-Object Model, FirmwareVersion, @{n = 'Health'; e = { $_.Status.Health } } | Format-List
        "--- Power   (consumed now: $($snap.PowerW) W)"
        $psu | Select-Object Name, Model, SerialNumber, FirmwareVersion, PowerCapacityWatts, LineInputVoltage, LastPowerOutputWatts, @{n = 'State'; e = { $_.Status.State } }, @{n = 'Health'; e = { $_.Status.Health } } | Format-Table -AutoSize
        "--- Temperatures"
        $temps | Select-Object Name, ReadingCelsius, UpperThresholdCritical, @{n = 'Health'; e = { $_.Status.Health } } | Format-Table -AutoSize
        "--- Fans"
        @($th.Fans) | Select-Object @{n = 'Name'; e = { if ($_.Name) { $_.Name } else { $_.FanName } } }, Reading, ReadingUnits, @{n = 'State'; e = { $_.Status.State } }, @{n = 'Health'; e = { $_.Status.Health } } | Format-Table -AutoSize
        "--- Hardware event log: $($entries.Count) entries ($($snap.LogWarnCrit) warning/critical) - newest 200"
        $entries | Sort-Object Created -Descending | Select-Object -First 200 | Format-Table Log, Created, Severity, Message -Wrap
    }
    $snap | Format-List | Out-Host
}

function Invoke-BmcMenu {
    if (-not $Global:ST_Bmc) { if (-not (Connect-Bmc)) { return } }
    W "`n[ BMC / Redfish ]  $($Global:ST_Bmc.Base)" Yellow
    W "    1. Snapshot now (system, PSU, temps, fans, power, hardware event log)"
    W "    2. Live sensor watch (every 10 s, Q to stop)"
    W "    3. Connect to a different BMC"
    $c = Read-Host "   Select"
    switch ($c) {
        '1' { Get-BmcSnapshot -Tag (Ask "Snapshot label" 'manual') }
        '2' {
            Start-STSession
            $csv = Join-Path $Global:ST_Dir ("66_bmc_watch_{0}.csv" -f (Get-Date -Format 'HHmmss'))
            'Time,PowerW,MaxTempC,InletC,Fans,PSU' | Out-File $csv -Encoding utf8
            W "   Watching... Q to stop" DarkGray
            while ($true) {
                $s = Get-BmcSensors
                '{0},{1},{2},{3},{4},"{5}"' -f $s.Time, $s.PowerW, $s.MaxTempC, $s.InletC, $s.Fans, $s.PSU | Add-Content $csv
                W ("   {0}  Power {1,5} W   MaxTemp {2,4} C   Inlet {3,4} C   Fans {4}   {5}" -f $s.Time, $s.PowerW, $s.MaxTempC, $s.InletC, $s.Fans, $s.PSU) Green
                $end = (Get-Date).AddSeconds(10); $stop = $false
                while ((Get-Date) -lt $end) { if ([Console]::KeyAvailable -and [Console]::ReadKey($true).Key -eq 'Q') { $stop = $true; break }; Start-Sleep -Milliseconds 200 }
                if ($stop) { break }
            }
        }
        '3' { $Global:ST_Bmc = $null; [void](Connect-Bmc) }
    }
}
#endregion

#region ---------- S. Storage paths & CSV ----------
function Get-FcPortInfo {
    $speed = @{ 1 = '1 Gb'; 2 = '2 Gb'; 4 = '10 Gb'; 8 = '4 Gb'; 16 = '8 Gb'; 32 = '16 Gb'; 64 = '32 Gb' }
    $state = @{ 1 = 'Unknown'; 2 = 'Online'; 3 = 'Offline'; 4 = 'Bypassed'; 5 = 'Diagnostics'; 6 = 'LinkDown'; 7 = 'Error'; 8 = 'Loopback' }
    $hex = { param($b) (@($b) | ForEach-Object { '{0:X2}' -f $_ }) -join ':' }
    foreach ($p in @(Get-CimInstance -Namespace root\wmi -ClassName MSFC_FibrePortHBAAttributes -ErrorAction SilentlyContinue)) {
        $a = $p.Attributes
        [pscustomobject]@{
            WWPN       = & $hex $a.PortWWN
            Speed      = $(if ($speed.ContainsKey([int]$a.PortSpeed)) { $speed[[int]$a.PortSpeed] } else { "code $($a.PortSpeed)" })
            State      = $(if ($state.ContainsKey([int]$a.PortState)) { $state[[int]$a.PortState] } else { "code $($a.PortState)" })
            Fabric     = & $hex $a.FabricName
            'Discovered ports' = $a.NumberofDiscoveredPorts
            Instance   = $p.InstanceName
        }
    }
}

function Get-MpioPathInfo {
    $disks = @(Get-Disk -ErrorAction SilentlyContinue)
    foreach ($i in @(Get-CimInstance -Namespace root\wmi -ClassName MPIO_DISK_INFO -ErrorAction SilentlyContinue)) {
        foreach ($d in @($i.DriveInfo)) {
            $ser = "$($d.SerialNumber)".Trim()
            $od = $disks | Where-Object { $ser -and "$($_.SerialNumber)".Trim() -eq $ser } | Select-Object -First 1
            [pscustomobject]@{
                'MPIO disk' = $d.Name
                Paths       = $d.NumberPaths
                'Disk #'    = $(if ($od) { $od.Number } else { '' })
                Model       = $(if ($od) { $od.FriendlyName } else { '' })
                'Size GB'   = $(if ($od) { [math]::Round($od.Size / 1GB) } else { '' })
                Serial      = $ser
                Note        = $(if ($d.NumberPaths -lt 2) { 'single path' } else { '' })
            }
        }
    }
}

function Invoke-StoragePaths([switch]$NoMove) {
    Start-STSession
    W "`n[ Storage paths ]" Yellow
    $fc = @(Get-FcPortInfo)
    $mp = @(Get-MpioPathInfo)
    $csv = @()
    if (IsCluster) {
        foreach ($c in @(Get-ClusterSharedVolume -ErrorAction SilentlyContinue)) {
            $vi = @($c.SharedVolumeInfo)[0]
            $stt = @(Get-ClusterSharedVolumeState -Name $c.Name -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Node):$($_.StateInfo)" }) -join '  '
            $csv += [pscustomobject]@{ CSV = $c.Name; Path = $vi.FriendlyVolumeName; Owner = $c.OwnerNode.Name; State = [string]$c.State; 'Free GB' = [math]::Round($vi.Partition.FreeSpace / 1GB); 'Access per node' = $stt }
        }
    }
    $Global:ST_Storage = [pscustomobject]@{ FC = $fc; MPIO = $mp; CSV = $csv }
    Save '35_storage_paths' {
        "--- FC HBA ports ($($fc.Count))"; $fc | Format-Table -AutoSize
        "--- MPIO disks and path count ($($mp.Count))"; $mp | Format-Table -AutoSize
        "--- Cluster Shared Volumes ($($csv.Count))"; $csv | Format-Table -AutoSize
        if (Has 'mpclaim') {
            "--- mpclaim detail per MPIO disk"
            foreach ($m in $mp) { $n = ($m.'MPIO disk' -replace '\D', ''); if ($n -ne '') { "## $($m.'MPIO disk')"; mpclaim -s -d $n } }
        }
    }
    W ("   FC ports: {0}   MPIO disks: {1}   single-path disks: {2}   CSVs: {3}" -f $fc.Count, $mp.Count, @($mp | Where-Object { $_.Note }).Count, $csv.Count) Cyan
    if ($fc) { $fc | Format-Table WWPN, Speed, State, 'Discovered ports' -AutoSize | Out-Host }
    if ($mp) { $mp | Format-Table 'MPIO disk', Paths, 'Disk #', Model, 'Size GB', Note -AutoSize | Out-Host }
    if ($csv) { $csv | Format-Table CSV, Owner, State, 'Free GB', 'Access per node' -AutoSize | Out-Host }
    if ($NoMove -or -not $csv) { return }
    if (-not (YesNo "Time CSV ownership move to the other node and back?" 'N')) { return }
    $nodes = @(Get-UpNodes)
    $res = @()
    foreach ($c in @(Get-ClusterSharedVolume)) {
        $orig = $c.OwnerNode.Name; $tgt = $nodes | Where-Object { $_ -ne $orig } | Select-Object -First 1
        if (-not $tgt) { continue }
        Mark "CSV move $($c.Name) $orig -> $tgt"
        try {
            $a = (Measure-Command { Move-ClusterSharedVolume -Name $c.Name -Node $tgt -ErrorAction Stop | Out-Null }).TotalSeconds
            $b = (Measure-Command { Move-ClusterSharedVolume -Name $c.Name -Node $orig -ErrorAction Stop | Out-Null }).TotalSeconds
            $res += [pscustomobject]@{ CSV = $c.Name; "Move to other (s)" = [math]::Round($a, 1); 'Move back (s)' = [math]::Round($b, 1); 'Owner now' = (Get-ClusterSharedVolume -Name $c.Name).OwnerNode.Name; 'State' = [string](Get-ClusterSharedVolume -Name $c.Name).State }
        } catch { $res += [pscustomobject]@{ CSV = $c.Name; "Move to other (s)" = 'error'; 'Move back (s)' = $_.Exception.Message } }
    }
    $Global:ST_CsvMove = $res
    Save '36_csv_move' { $res | Format-Table -AutoSize; Get-ClusterSharedVolumeState | Format-Table Name, Node, StateInfo, FileSystemRedirectedIOReason, BlockRedirectedIOReason -AutoSize }
    $res | Format-Table -AutoSize | Out-Host
}
#endregion

#region ---------- Report & collect ----------
function Get-Ctr($sum, [string]$pattern) { return ($sum | Where-Object { $_.Counter -match $pattern } | Select-Object -First 1) }

function Write-Report {
    Start-STSession
    $cs = Get-CimInstance Win32_ComputerSystem; $bios = Get-CimInstance Win32_BIOS; $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor
    $pd = Get-PhysicalDisk
    $r = New-Object System.Collections.Generic.List[string]
    $r.Add('=' * 78); $r.Add("  SYSTEM TEST REPORT  -  $env:COMPUTERNAME"); $r.Add("  Generated: $(Get-Date)   Toolkit v$Global:ST_Version"); $r.Add('=' * 78)
    $r.Add(''); $r.Add('[ PLATFORM ]')
    $r.Add("  Manufacturer / Model : $($cs.Manufacturer) / $($cs.Model)")
    $r.Add("  Serial number        : $($bios.SerialNumber)")
    $r.Add("  BIOS                 : $($bios.SMBIOSBIOSVersion)  ($($bios.ReleaseDate))")
    $r.Add("  OS                   : $($os.Caption)  build $($os.BuildNumber)")
    $r.Add("  CPU                  : $(($cpu | Select-Object -First 1).Name.Trim())  x $(@($cpu).Count)")
    $r.Add("  Cores / Threads      : $(($cpu | Measure-Object NumberOfCores -Sum).Sum) / $(($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum)")
    $r.Add("  Memory               : $([math]::Round($cs.TotalPhysicalMemory / 1GB, 1)) GB  ($(@(Get-CimInstance Win32_PhysicalMemory).Count) DIMMs)")
    $r.Add("  Physical disks       : $(@($pd).Count)")
    foreach ($g in ($pd | Group-Object MediaType, BusType, { [math]::Round($_.Size / 1TB, 2) })) { $r.Add("     $($g.Count) x $($g.Name) TB") }
    $r.Add('  Network adapters     :')
    foreach ($n in (Get-NetAdapter | Sort-Object Name)) { $r.Add(("     {0,-22} {1,-45} {2,-10} {3}" -f $n.Name, $n.InterfaceDescription, $n.LinkSpeed, $n.Status)) }
    $fc = Get-InitiatorPort -ErrorAction SilentlyContinue | Where-Object { $_.ConnectionType -eq 'Fibre Channel' }
    if ($fc) { $r.Add('  FC ports (WWPN)      :'); foreach ($p in $fc) { $r.Add("     $($p.PortAddress)  $($p.OperationalStatus)") } }
    $prob = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' -and $_.Present })
    $r.Add("  Devices not OK       : $($prob.Count)")
    if (IsCluster) {
        $r.Add(''); $r.Add('[ CLUSTER ]')
        $r.Add("  Cluster              : $((Get-Cluster).Name)")
        foreach ($n in Get-ClusterNode) { $r.Add("     Node $($n.Name) : $($n.State)") }
        $r.Add("  CSVs                 : $(@(Get-ClusterSharedVolume -ErrorAction SilentlyContinue).Count)    VMs: $(@(Get-ClusterGroup | Where-Object GroupType -eq 'VirtualMachine').Count)")
    }
    if ($Global:ST_DiskResults) { $r.Add(''); $r.Add('[ DISK PERFORMANCE (DiskSpd) ]'); ($Global:ST_DiskResults | Format-Table -AutoSize | Out-String -Width 200).Split("`n") | Where-Object { $_.Trim() } | ForEach-Object { $r.Add('  ' + $_.TrimEnd()) } }
    if ($Global:ST_LoadSummary) {
        $s = $Global:ST_LoadSummary; $li = $Global:ST_LoadInfo
        $r.Add(''); $r.Add("[ COMBINED LOAD  -  $($li.Minutes) min, $($li.CpuThreads) CPU threads, $($li.MemGB) GB memory, disk 8K 70/30 ]")
        $hv = Get-Ctr $s 'Hypervisor Logical Processor.*Total Run Time'
        $pt = Get-Ctr $s 'Processor Information.*% Processor Time'
        $pp = Get-Ctr $s '% Processor Performance'
        $fr = Get-Ctr $s 'Processor Frequency'
        $am = Get-Ctr $s 'Available MBytes'
        $cm = Get-Ctr $s 'Committed Bytes In Use'
        if ($hv) { $r.Add(("  Host CPU (hypervisor) % : avg {0:N1}  max {1:N1}" -f $hv.Avg, $hv.Max)) }
        if ($pt) { $r.Add(("  CPU % (root partition)  : avg {0:N1}  max {1:N1}" -f $pt.Avg, $pt.Max)) }
        if ($pp) { $r.Add(("  CPU performance %       : avg {0:N1}  min {1:N1}   (below 100 = clock reduced / throttled)" -f $pp.Avg, $pp.Min)) }
        if ($fr) { $r.Add(("  CPU frequency MHz       : avg {0:N0}  min {1:N0}" -f $fr.Avg, $fr.Min)) }
        if ($am) { $r.Add(("  Available memory MB     : avg {0:N0}  min {1:N0}" -f $am.Avg, $am.Min)) }
        if ($cm) { $r.Add(("  Committed memory %      : avg {0:N1}  max {1:N1}" -f $cm.Avg, $cm.Max)) }
        if ($Global:ST_LoadDisk) { $r.Add('  Disk under load:'); ($Global:ST_LoadDisk | Format-Table -AutoSize | Out-String -Width 200).Split("`n") | Where-Object { $_.Trim() } | ForEach-Object { $r.Add('    ' + $_.TrimEnd()) } }
        $wh = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $li.Start } -ErrorAction SilentlyContinue)
        $r.Add("  WHEA hardware events during/after load : $($wh.Count)")
    }
    if ($Global:ST_Storage) {
        $sg = $Global:ST_Storage
        $r.Add(''); $r.Add('[ STORAGE PATHS ]')
        $r.Add("  FC ports: $(@($sg.FC).Count)   MPIO disks: $(@($sg.MPIO).Count)   single-path disks: $(@($sg.MPIO | Where-Object { $_.Note }).Count)   CSVs: $(@($sg.CSV).Count)")
        foreach ($f in @($sg.FC)) { $r.Add("     FC $($f.WWPN)  $($f.Speed)  $($f.State)") }
        foreach ($m in @($sg.MPIO)) { $r.Add(("     {0,-12} paths {1}  disk {2}  {3} GB  {4}" -f $m.'MPIO disk', $m.Paths, $m.'Disk #', $m.'Size GB', $m.Note)) }
        foreach ($c in @($sg.CSV)) { $r.Add(("     CSV {0}  owner {1}  {2}  free {3} GB" -f $c.CSV, $c.Owner, $c.State, $c.'Free GB')) }
    }
    if ($Global:ST_CsvMove) { $r.Add(''); $r.Add('[ CSV OWNERSHIP MOVE ]'); ($Global:ST_CsvMove | Format-Table -AutoSize | Out-String -Width 200).Split("`n") | Where-Object { $_.Trim() } | ForEach-Object { $r.Add('  ' + $_.TrimEnd()) } }
    if ($Global:ST_BmcSnaps -or $Global:ST_LoadBmc) {
        $r.Add(''); $r.Add("[ BMC / REDFISH  -  $($Global:ST_Bmc.Base) ]")
        if ($Global:ST_BmcSnaps) { ($Global:ST_BmcSnaps | Format-Table Tag, PowerW, MaxTempC, Fans, LogCount, LogWarnCrit, PSU -AutoSize | Out-String -Width 220).Split("`n") | Where-Object { $_.Trim() } | ForEach-Object { $r.Add('  ' + $_.TrimEnd()) } }
        if ($Global:ST_LoadBmc) { $lb = $Global:ST_LoadBmc; $r.Add("  During load ($($lb.Samples) samples): power avg $($lb.PowerAvg) W, max $($lb.PowerMax) W; highest temperature $($lb.TempMax) C") }
    }
    if ($Global:ST_TestVMs) { $r.Add(''); $r.Add('[ TEST VMs CREATED ]'); ($Global:ST_TestVMs | Format-Table -AutoSize | Out-String -Width 200).Split("`n") | Where-Object { $_.Trim() } | ForEach-Object { $r.Add('  ' + $_.TrimEnd()) } }
    foreach ($fo in @($Global:ST_Failover)) {
        if (-not $fo) { continue }
        $r.Add(''); $r.Add("[ FAILOVER: $($fo.Label) ]  action marked: $(if ($fo.Action) { $fo.Action.ToString('HH:mm:ss') } else { 'no' })")
        foreach ($ne in @($fo.Nodes)) { $r.Add("  $($ne.Time)  node $($ne.Node) -> $($ne.State)") }
        ($fo.Results | Format-Table -AutoSize | Out-String -Width 200).Split("`n") | Where-Object { $_.Trim() } | ForEach-Object { $r.Add('  ' + $_.TrimEnd()) }
    }
    if ($Global:ST_LMResults) { $r.Add(''); $r.Add('[ LIVE MIGRATION ]'); ($Global:ST_LMResults | Format-Table -AutoSize | Out-String -Width 200).Split("`n") | Where-Object { $_.Trim() } | ForEach-Object { $r.Add('  ' + $_.TrimEnd()) } }
    $red = Get-ChildItem $Global:ST_Dir -Filter '60_RED_*.txt' -ErrorAction SilentlyContinue
    if ($red) { $r.Add(''); $r.Add('[ REDUNDANCY TESTS CAPTURED ]'); Get-Content (Join-Path $Global:ST_Dir '00_timeline.txt') | Where-Object { $_ -match ' RED ' } | ForEach-Object { $r.Add('  ' + $_) } }
    $r.Add(''); $r.Add("  Detailed files: $Global:ST_Dir")
    $file = Join-Path $Global:ST_Dir ("REPORT_{0}.txt" -f $env:COMPUTERNAME)
    $r | Out-File $file -Encoding utf8
    W "`n   Report: $file" Green
    Get-Content $file | Out-Host
}

function Invoke-Collect {
    Start-STSession
    W "`n[ Collect logs & zip ]" Yellow
    if (IsCluster) { Save '90_clusterlog' { Get-ClusterLog -Destination $Global:ST_Dir -TimeSpan 720 -UseLocalTime } }
    foreach ($l in 'System', 'Application', 'Microsoft-Windows-FailoverClustering/Operational', 'Microsoft-Windows-Hyper-V-VMMS-Admin') {
        $n = ($l -replace '[\\/ ]', '_')
        try { wevtutil epl $l (Join-Path $Global:ST_Dir "91_$n.evtx") 2>$null } catch {}
    }
    Write-Report
    try { Stop-Transcript | Out-Null } catch {}
    $zip = "$Global:ST_Dir.zip"
    Compress-Archive -Path (Join-Path $Global:ST_Dir '*') -DestinationPath $zip -Force
    W "   ZIP: $zip" Green
    try { Start-Transcript -Path (Join-Path $Global:ST_Dir '00_transcript.txt') -Append | Out-Null } catch {}
    if (-not $env:ST_NOMENU) { try { Start-Process explorer.exe $Global:ST_Root } catch {} }
}
#endregion

#region ---------- Full test ----------
function Invoke-FullTest {
    Start-STSession
    W "`n[ FULL TEST ]" Yellow
    $sz = Get-AutoSize
    $diskSec = AskInt "DiskSpd seconds per profile (5 profiles x $(@($sz.Targets).Count) target(s))" 60
    $loadMin = AskInt "Combined load duration (minutes)" 30
    $doVal   = $false; if (IsCluster) { $doVal = YesNo "Run cluster validation (non-disruptive)?" 'Y' }
    $doNet   = YesNo "Run network test? (needs option 3 RECEIVER running on the other node)" 'N'
    $doBmc   = $false
    if (-not $Global:ST_Bmc) { $doBmc = Connect-Bmc } else { $doBmc = $true }
    $eta = [math]::Ceiling((5 * @($sz.Targets).Count * ($diskSec + 15)) / 60) + $loadMin + 5 + $(if ($doVal) { 5 } else { 0 })
    W "   Estimated time: ~$eta min. Output: $Global:ST_Dir" Cyan
    if (-not (YesNo "Start?")) { return }
    $t0 = Get-Date; Mark 'FULL TEST START'
    Get-Tools
    Invoke-Inventory
    if ($doVal) { Invoke-ClusterValidation }
    Invoke-StoragePaths -NoMove
    if ($doBmc) { Get-BmcSnapshot -Tag 'before_load' }
    Invoke-DiskPerf -Seconds $diskSec
    if ($doNet) { Invoke-Network }
    Invoke-Load -Minutes $loadMin -NoPrompt
    if ($doBmc) { Get-BmcSnapshot -Tag 'after_load' }
    Invoke-HealthCheck -Tag 'final' -Since $t0
    Mark 'FULL TEST END'
    Invoke-Collect
    W "`n   FULL TEST COMPLETE in $([math]::Round(((Get-Date) - $t0).TotalMinutes)) min" Green
}
#endregion

#region ---------- Menu ----------
function Show-Menu {
    Clear-Host
    W ''
    W '   ============================================================' DarkCyan
    W "              SYSTEM TEST TOOLKIT  v$Global:ST_Version" White
    W '      Server  |  Storage  |  Network  |  Hyper-V Cluster  PoC' DarkGray
    W '   ============================================================' DarkCyan
    W ("   Host: {0}    Mode: {1}    Output: {2}" -f $env:COMPUTERNAME, $(if ($Global:ST_Offline) { 'OFFLINE' } else { 'ONLINE' }), $(if ($Global:ST_Dir) { $Global:ST_Dir } else { $Global:ST_Root })) DarkGray
    W ''
    W '    [1]  FULL TEST  (inventory > validation > storage paths > BMC > disk perf > auto load > report > zip)' Green
    W '    [2]  Inventory & health only'
    W '    [3]  Network throughput (NTttcp sender / receiver)'
    W '    [4]  Disk performance (DiskSpd, local + CSV)'
    W '    [5]  Combined CPU + memory + disk load (auto sized)'
    W '    [6]  Ping monitor (outage timing during failover tests)'
    W '    [7]  Redundancy test helper (PSU / disk / FC / NIC / node)'
    W '    [8]  Live migration / drain timing'
    W '    [9]  Cluster validation (non-disruptive)'
    W '    [A]  Test VMs - create / remove (disk-less, for migration & failover tests)'
    W '    [F]  Failover timing monitor (run on the node that stays up)'
    W '    [B]  BMC / Redfish - hardware event log, PSU, fans, temperatures, power'
    W '    [S]  Storage paths - FC ports, MPIO paths per LUN, CSV move timing'
    W '    [R]  Report now      [Z]  Collect logs & zip      [T]  Download tools'
    W '    [0]  Exit'
    W ''
}

function Start-SystemTest {
    if (-not (Test-Admin)) {
        W "`n   Administrator rights required - relaunching elevated..." Yellow
        try {
            if ($Global:ST_ScriptPath) { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$Global:ST_ScriptPath`"" }
            else { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -Command `"irm $Global:ST_Url | iex`"" }
        }
        catch { W "   Please open PowerShell as Administrator and run again." Red }
        return
    }
    try { Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force } catch {}
    while ($true) {
        Show-Menu
        $c = Read-Host '   Choose'
        switch -Regex ($c) {
            '^1$' { Invoke-FullTest }
            '^2$' { Get-Tools; Invoke-Inventory }
            '^3$' { Invoke-Network }
            '^4$' { Invoke-DiskPerf -Seconds (AskInt "Seconds per profile" 60) }
            '^5$' { Get-Tools; Invoke-Load }
            '^6$' { Invoke-PingMonitor }
            '^7$' { Invoke-Redundancy }
            '^8$' { Invoke-Migration }
            '^9$' { Invoke-ClusterValidation }
            '^[Aa]$' { Invoke-TestVMMenu }
            '^[Ff]$' { Invoke-FailoverMonitor }
            '^[Bb]$' { Invoke-BmcMenu }
            '^[Ss]$' { Invoke-StoragePaths }
            '^[Rr]$' { Write-Report }
            '^[Zz]$' { Invoke-Collect }
            '^[Tt]$' { Get-Tools }
            '^0$' { try { Stop-Transcript | Out-Null } catch {}; W "   Output: $Global:ST_Dir" Green; return }
        }
        Read-Host "`n   Press Enter for menu" | Out-Null
    }
}
#endregion

if (-not $env:ST_NOMENU) { Start-SystemTest }
