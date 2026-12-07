# System Test Toolkit

**One-command server, storage, network and Hyper-V cluster test suite for Windows Server.**

System Test Toolkit is a single PowerShell script for proof-of-concept (PoC), burn-in and acceptance testing of new server hardware. It is built for evaluating servers before a production rollout, for example a Hyper-V failover cluster for a SOC or data-centre workload. It collects complete hardware and configuration details, measures disk and network performance, applies a full CPU + memory + disk load sized automatically to the machine, helps record redundancy (failover) tests, and writes everything to text/CSV files with a summary report and a zip archive.

No installation, no USB drive: run one line in PowerShell and pick an option from the menu.

---

## Quick start

Open **PowerShell as Administrator** on the server and run:

```powershell
irm https://raw.githubusercontent.com/rohittrimukhe/System-Test/main/SystemTest.ps1 | iex
```

If the window is not elevated, the script relaunches itself as Administrator.

Then choose **[1] FULL TEST** for the complete automatic run, or any individual test.

---

## Menu

| Option | What it does |
|---|---|
| **1 – FULL TEST** | Downloads tools → full inventory & health → cluster validation (non-disruptive) → disk performance on local and CSV volumes → optional network test → auto-sized combined load with performance counters → final health check → report → zip |
| 2 – Inventory & health | BIOS/BMC board, CPU (incl. Sysinternals Coreinfo), memory DIMMs, physical disks + reliability counters, NICs + PCIe slots, FC HBA WWPNs, MPIO, drivers, problem devices, OS features/updates, Secure Boot / TPM / VBS, power plan, Hyper-V and cluster configuration, WHEA & system errors |
| 3 – Network throughput | Microsoft NTttcp sender/receiver, 1 and 16 streams, between two nodes |
| 4 – Disk performance | Microsoft DiskSpd: 4K random read, 4K random write, 8K random 70/30, 64K sequential read, 64K sequential write – on the largest local data volume and every Cluster Shared Volume |
| 5 – Combined load | CPU + memory + disk load at the same time, auto-sized, with a live view and a 5-second performance counter log |
| 6 – Ping monitor | Timestamped ping (every 0.5 s) to VMs/IPs; reports lost pings, first/last loss and longest outage – use during failover tests |
| 7 – Redundancy helper | Guided start/stop capture for PSU, internal disk, FC path/card, NIC/card, switch port, node drain/power-off/isolation, quorum witness and BMC reset tests. Saves cluster, CSV, MPIO, NIC, disk state and all events between start and stop |
| 8 – Live migration timing | Live-migrates each clustered VM to the other node and back and times it; optional full node drain + failback timing |
| 9 – Cluster validation | `Test-Cluster` with storage tests excluded (safe on a running cluster) |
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

**No internet on the server?** Copy `diskspd.exe`, `ntttcp.exe` and `Coreinfo64.exe` into `C:\SystemTest\tools` and save `SystemTest.ps1` locally, then run:

```powershell
powershell -ExecutionPolicy Bypass -File .\SystemTest.ps1
```

Inventory, CPU/memory load, redundancy capture, ping monitor and live-migration timing work without the downloaded tools.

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
| `60_RED_*.txt` | State and events captured for each redundancy test |
| `70_ping_*.csv` / `70_ping_SUMMARY.txt` | Ping log and outage summary |
| `80_livemigration.txt` | Migration timings |
| `90_*` / `91_*.evtx` | Cluster log and exported event logs |

---

## Recommended PoC flow (2-node Hyper-V cluster)

1. Run **[1] FULL TEST** on each node (one node at a time if both share the same CSV, to keep storage results clean).
2. Start **[6] Ping monitor** from a laptop or the other node against the test VMs.
3. Use **[7] Redundancy helper** for each physical test: power supplies, internal disks, FC cables/cards, NIC cables/cards, switch ports, node drain, node hard power-off, network isolation, quorum witness.
4. Run **[8] Live migration timing**, ideally while **[5] Combined load** runs inside the VMs.
5. Finish with **[Z] Collect logs & zip** on each node and copy the zip.

The report lists measured values only; pass/fail is decided by the tester against the agreed acceptance criteria.

---

## Requirements

- Windows Server 2016 / 2019 / 2022 / 2025 (Windows 10/11 for inventory, disk and load tests)
- Windows PowerShell 5.1, run as Administrator
- Internet access for the one-line start and tool download (or the offline method above)
- Hyper-V and Failover Clustering features for cluster-specific options

## Safety notes

- Options 1, 4 and 5 generate heavy CPU, memory and disk load. Use them on systems under test, not on production servers carrying live workload.
- Disk tests write temporary files only (`ST_diskspd` folder) and delete them afterwards; no volumes are formatted or modified.
- Cluster validation excludes storage tests so that online CSVs are not taken offline.
- Redundancy tests are physical actions performed by the tester; the script only records state and timing.

---

## License

Released under the [MIT License](LICENSE).
