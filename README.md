# System Test Toolkit

**One-command server, storage, network and Hyper-V cluster test suite for Windows Server.**

## ▶ Run it

Open **PowerShell as Administrator** and paste:

```powershell
irm https://raw.githubusercontent.com/rohittrimukhe/System-Test/main/SystemTest.ps1 | iex
```

No internet on the server? Use the **[offline package](https://github.com/rohittrimukhe/System-Test/releases/latest/download/SystemTest-Offline.zip)** – extract to `C:\` and double-click `C:\SystemTest\Start-SystemTest.cmd`.

---

## Screenshots

Captured from a real run on Windows Server 2025 Datacenter (sample outputs in [`docs/samples`](docs/samples)).

**Main menu**

![Main menu](docs/samples/01_menu.png)

**Tools download and inventory**

![Tools and inventory](docs/samples/02_tools_and_inventory.png)

**Disk performance (DiskSpd) and auto-sized load**

![Disk performance](docs/samples/03_disk_performance.png)

**Combined CPU + memory + disk load – live view**

![Combined load live view](docs/samples/04_combined_load_live.png)

**Summary report**

![Report](docs/samples/05_report.png)

**Redundancy test helper**

![Redundancy helper](docs/samples/06_redundancy_helper.png)

**BMC / Redfish snapshot** (self-test against a simulated Redfish BMC – a real server shows its own iLO / iDRAC / BMC data)

![BMC Redfish](docs/samples/07_redfish_bmc.png)

**Test VMs created automatically** (disk-less, no ISO needed)

![Test VMs](docs/samples/08_test_vms.png)

Sample files: [REPORT_sample.txt](docs/samples/REPORT_sample.txt) · [BMC snapshot](docs/samples/65_bmc_idle.txt) · [Storage paths](docs/samples/35_storage_paths.txt) · [DiskSpd summary](docs/samples/30_diskspd_SUMMARY.txt) · [Perf counter summary](docs/samples/perf_summary_perf_load_000001.txt) · [Full output zip](docs/samples/sample_output.zip)

---

System Test Toolkit is a single PowerShell script for proof-of-concept (PoC), burn-in and acceptance testing of new server hardware. It is built for evaluating servers before a production rollout, for example a Hyper-V failover cluster for a SOC or data-centre workload. It collects complete hardware and configuration details, measures disk and network performance, applies a full CPU + memory + disk load sized automatically to the machine, helps record redundancy (failover) tests, and writes everything to text/CSV files with a summary report and a zip archive.

No installation, no USB drive: run one line in PowerShell and pick an option from the menu.

---

## Quick start

Choose the option that fits the server.

### Option 1 – Online (one command)

Open **PowerShell as Administrator** on the server and run:

```powershell
irm https://raw.githubusercontent.com/rohittrimukhe/System-Test/main/SystemTest.ps1 | iex
```

The script relaunches itself elevated if needed and downloads DiskSpd, NTttcp and Sysinternals Coreinfo automatically.

### Option 2 – Offline (no internet on the server)

1. Download the offline package (script + all tools):
   **[SystemTest-Offline.zip](https://github.com/rohittrimukhe/System-Test/releases/latest/download/SystemTest-Offline.zip)**
   (also listed under [Releases](https://github.com/rohittrimukhe/System-Test/releases))
2. Copy it to the server and extract it to **`C:\`** – you get **`C:\SystemTest\`**
3. Double-click **`C:\SystemTest\Start-SystemTest.cmd`** (it asks for Administrator rights), or in an elevated PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File C:\SystemTest\SystemTest.ps1
```

The menu shows **Mode: OFFLINE** and uses the tools from `C:\SystemTest\tools` – nothing is downloaded.

**Offline package contents**

```
C:\SystemTest\
├── Start-SystemTest.cmd      double-click launcher (auto-elevates)
├── SystemTest.ps1            the toolkit
├── README.md, LICENSE
└── tools\
    ├── diskspd.exe           Microsoft DiskSpd (MIT)
    ├── ntttcp.exe            Microsoft NTttcp (MIT)
    ├── LICENSE-DiskSpd.txt, LICENSE-NTttcp.txt, VERSIONS.txt
    └── README.txt
```

> Sysinternals Coreinfo is not bundled because its license does not allow redistribution. For the offline package, download `Coreinfo64.exe` from [Microsoft Sysinternals](https://learn.microsoft.com/sysinternals/downloads/coreinfo) and drop it into `C:\SystemTest\tools` – it is picked up automatically. Everything else works without it.

The offline package is rebuilt and published automatically on every update to the script.

Then choose **[1] FULL TEST** for the complete automatic run, or any individual test.

---

## Menu

| Option | What it does |
|---|---|
| **1 – FULL TEST** | Downloads tools → full inventory & health → cluster validation (non-disruptive) → storage paths → BMC snapshot → disk performance on local and CSV volumes → optional network test → auto-sized combined load with performance counters and BMC power/temperature sampling → BMC snapshot after load → final health check → report → zip |
| 2 – Inventory & health | BIOS/BMC board, CPU (incl. Sysinternals Coreinfo), memory DIMMs, physical disks + reliability counters, NICs + PCIe slots, FC HBA WWPNs, MPIO, drivers, problem devices, OS features/updates, Secure Boot / TPM / VBS, power plan, Hyper-V and cluster configuration, WHEA & system errors |
| 3 – Network throughput | Microsoft NTttcp sender/receiver, 1 and 16 streams, between two nodes |
| 4 – Disk performance | Microsoft DiskSpd: 4K random read, 4K random write, 8K random 70/30, 64K sequential read, 64K sequential write – on the largest local data volume and every Cluster Shared Volume |
| 5 – Combined load | CPU + memory + disk load at the same time, auto-sized, with a live view and a 5-second performance counter log |
| 6 – Ping monitor | Timestamped ping (every 0.5 s) to VMs/IPs; reports lost pings, first/last loss and longest outage – use during failover tests |
| 7 – Redundancy helper | Guided start/stop capture for PSU, internal disk, FC path/card, NIC/card, switch port, node drain/power-off/isolation, quorum witness and BMC reset tests. Saves cluster, CSV, MPIO, NIC, disk state and all events between start and stop |
| 8 – Live migration timing | Live-migrates each clustered VM to the other node and back and times it; optional full node drain + failback timing |
| 9 – Cluster validation | `Test-Cluster` with storage tests excluded (safe on a running cluster) |
| **A – Test VMs** | Creates disk-less Generation 2 VMs with static memory on a CSV, spread across nodes and added to the cluster – no ISO, VHD or OS needed (works offline). They run at the firmware screen, which is enough for live-migration and failover tests. Removes them again when done |
| **F – Failover timing monitor** | Run on the node that stays up. Polls the cluster every second, records node Down/Up and every VM's offline/online moment and new owner. Press SPACE at the instant you pull power to also get outage measured from the physical action. Ends automatically when all VMs are back |
| **B – BMC / Redfish** | Connects to iLO / iDRAC / XClarity / IPMI BMC over Redfish. Captures system and BMC firmware, PSU status / capacity / input voltage, temperatures, fans, power consumption and the hardware event log (SEL). Live sensor watch every 10 s. Power and temperature are sampled automatically during the combined load |
| **S – Storage paths** | FC HBA ports (WWPN, speed, state, fabric), MPIO disks with path count per LUN (single-path LUNs flagged), CSV owner / state / redirected access per node, and optional CSV ownership move timing between nodes |
| R / Z / T | Write report now / collect logs (cluster log, evtx) and zip / download tools only |

---

## Automatic load sizing

| Resource | How it is sized |
|---|---|
| CPU | One load thread per logical processor (≈100 % CPU) |
| Memory | 85 % of currently free memory minus 4 GB (leaves headroom for the OS and running VMs) |
| Disk | 8K random 70 % read / 30 % write on the largest local data volume and each CSV; test file = 10 % of free space (5–50 GB) |
| Duration | Asked at start (default 30 min) |

All values can be changed at the prompt when running option 5. The load stops by itself at the end of the duration, even if the console window is closed.

Host CPU on a Hyper-V host is read from **Hyper-V Hypervisor Logical Processor – % Total Run Time** (the standard Processor counter only shows the parent partition). **% Processor Performance** below 100 under load shows reduced clock or thermal throttling.

---

## Tools used

Downloaded automatically into `C:\SystemTest\tools` from official sources:

| Tool | Source | Used for |
|---|---|---|
| DiskSpd | github.com/microsoft/diskspd | Storage performance and disk load |
| NTttcp | github.com/microsoft/ntttcp | Network throughput |
| Coreinfo (Sysinternals) | live.sysinternals.com | CPU topology, virtualization features |

Everything else uses built-in Windows Server PowerShell modules (Storage, NetAdapter, Hyper-V, FailoverClusters, MPIO) and Performance Monitor (`logman`).

Online mode downloads them on first use; the offline package already contains DiskSpd and NTttcp.

---

## Output

Everything is written to `C:\SystemTest\<HOST>_<yyyyMMdd_HHmm>\` and zipped at the end.

| File | Content |
|---|---|
| `REPORT_<HOST>.txt` | One-page summary: platform, CPU, memory, disks, NICs, FC WWPNs, cluster state, disk results, load results, WHEA count, live migration and redundancy timeline |
| `00_transcript.txt` / `00_timeline.txt` | Full console transcript / timestamped start-end of every test |
| `01`–`15_*.txt` | Inventory and configuration |
| `16_ClusterValidation.htm` | Cluster validation report |
| `20_health_*.txt` | WHEA, system errors, disk and NIC health (baseline, after load, final) |
| `30_diskspd_*.txt` | Raw DiskSpd output per target/profile + `30_diskspd_SUMMARY.txt` |
| `40_ntttcp_*.txt` | Network throughput results |
| `50_load_*` + `perf_load*.csv` + `perf_summary_*.txt` | Load worker, disk-under-load results, live CSV, full counter log and avg/min/max summary |
| `35_storage_paths.txt` / `36_csv_move.txt` | FC ports, MPIO path count per LUN, CSV state, CSV move timings |
| `55_test_vms.txt` | Test VMs created |
| `60_RED_*.txt` | State and events captured for each redundancy test |
| `62_failover_*.txt` / `.csv` | Failover timeline: node state changes, per-VM offline/online time, outage seconds |
| `65_bmc_*.txt` + `65_bmc_raw_*\` / `50_load_bmc.csv` / `66_bmc_watch_*.csv` | BMC snapshots (readable + raw Redfish JSON), power/temperature during load, live sensor watch |
| `70_ping_*.csv` / `70_ping_SUMMARY.txt` | Ping log and outage summary |
| `80_livemigration.txt` | Migration timings |
| `90_*` / `91_*.evtx` | Cluster log and exported event logs |

---

## Recommended PoC flow (2-node Hyper-V cluster)

1. Run **[1] FULL TEST** on each node (one node at a time if both share the same CSV, to keep storage results clean).
2. Use **[S] Storage paths** to confirm every LUN has 2+ paths, and **[B] BMC** for a hardware baseline.
3. If no VMs exist, create them with **[A] Test VMs**.
4. Start **[6] Ping monitor** from a laptop or the other node against real VMs (test VMs do not answer ping).
5. For node power-off / isolation tests, run **[F] Failover timing monitor** on the surviving node and press SPACE when you pull power.
6. Use **[7] Redundancy helper** for each component test: power supplies, internal disks, FC cables/cards, NIC cables/cards, switch ports, node drain, node hard power-off, network isolation, quorum witness.
7. Run **[8] Live migration timing**, ideally while **[5] Combined load** runs inside the VMs.
8. Remove test VMs (**[A]**), then **[Z] Collect logs & zip** on each node and copy the zip.

The report lists measured values only; pass/fail is decided by the tester against the agreed acceptance criteria.

---

## Requirements

- Windows Server 2016 / 2019 / 2022 / 2025 (Windows 10/11 for inventory, disk and load tests)
- Windows PowerShell 5.1, run as Administrator
- Internet access for Option 1, or the offline package for Option 2
- Hyper-V and Failover Clustering features for cluster-specific options

## Safety notes

- Menu options 1, 4 and 5 generate heavy CPU, memory and disk load. Use them on systems under test, not on production servers carrying live workload.
- Disk tests write temporary files only (`ST_diskspd` folder) and delete them afterwards; no volumes are formatted or modified.
- Cluster validation excludes storage tests so that online CSVs are not taken offline.
- Redundancy tests are physical actions performed by the tester; the script only records state and timing.
- BMC credentials are asked at runtime, kept in memory only and never written to disk. Certificate checks are relaxed only for BMC calls (BMCs use self-signed certificates).
- Test VMs are named `ST-VM01…` and are removed only through option A.

---

## License

Released under the [MIT License](LICENSE).
