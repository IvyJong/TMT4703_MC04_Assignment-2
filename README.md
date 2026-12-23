# Distributed Multithreaded MD5 Search

A Java RMI application that distributes a printable-ASCII MD5 search across one or two search servers. Each server can use a configurable number of worker threads.

> Use only the synthetic test hashes assigned for this coursework.

## Components

| File | Responsibility |
| --- | --- |
| `src/DistributedMD5Search.java` | Client and coordinator: validates input, partitions work, contacts servers, collects results, and coordinates cancellation. |
| `src/SearchServer.java` | RMI server: accepts jobs, manages local workers, reports status, and handles cancellation. |
| `src/SearchEngine.java` | Searches a server's assigned range using worker threads. |

## Requirements

- JDK 19 or newer (`java` and `javac` available on `PATH`).
- Windows PowerShell 5.1 or PowerShell 7+ for benchmark scripts.
- For Configuration C, two networked physical computers and their LAN IPv4 addresses.

## Compile

Copy the project to each computer that will run a server or client. Open PowerShell or a VS Code terminal in the project folder and compile:

```powershell
cd src
javac SearchEngine.java DistributedMD5Search.java SearchServer.java
```

Start the server process or processes before starting the client. Keep server terminals open while searches run.

## Run manually

The client accepts four required arguments and, for remote servers, one endpoint per server:

```text
<hash> <passwordLength> <serverCount> <threadsPerServer> [server1Host:registryPort ...]
```

Valid values are password length 2–6, server count 1–2, and 1–10 threads per server. If endpoint arguments are omitted, the client uses `localhost` with registry ports 1099 and 1100.

### Configuration A: one computer, one server

Open two terminals on the same computer. In the first, start the server:

```powershell
cd src
java SearchServer server-1 1099 2001 127.0.0.1
```

In the second, run the client:

```powershell
cd src
java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 1 4
```

### Configuration B: one computer, two servers

Open three terminals. Start each server in its own terminal:

```powershell
# Server 1
cd src
java SearchServer server-1 1099 2001 127.0.0.1
```

```powershell
# Server 2
cd src
java SearchServer server-2 1100 2002 127.0.0.1
```

In the third terminal, run the client:

```powershell
cd src
java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 2 4
```

### Configuration C: two networked computers, one server each

On each computer, run `ipconfig` and note its **IPv4 Address**. Replace the example addresses below with the actual addresses. Both computers can use ports 1099 and 2001 because they are separate hosts.

On computer 1:

```powershell
cd src
java SearchServer server-1 1099 2001 192.168.1.25
```

On computer 2:

```powershell
cd src
java SearchServer server-2 1099 2001 192.168.1.26
```

After both servers have started, run the client from either computer:

```powershell
cd src
java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 2 4 192.168.1.25:1099 192.168.1.26:1099
```

The two server endpoint arguments are required for Configuration C.

## Windows Firewall for Configuration C

On each server computer, add an inbound TCP rule for the ports used by that configuration:

1. Open **Windows Defender Firewall with Advanced Security**.
2. Select **Inbound Rules** → **New Rule…** → **Port**.
3. Select **TCP** and enter the server ports under **Specific local ports**.
4. Choose **Allow the connection**. Apply the rule to **Private** networks and leave **Public** unchecked.
5. Name the rule `MD5 search server`.

Allow `1099,2001` for Configurations A or C. Allow `1099,2001,1100,2002` for Configuration B. Make sure the shared network is identified as Private.

## Assigned test hashes

Use the hash matching the requested password length:

| Password length | MD5 hash | Use |
| ---: | --- | --- |
| 2 | `67ef9f5f1d2cadd61620914ed32a2a19` | Functional verification |
| 3 | `cd7cca56f9d4a7d61c1430ea0364e43c` | Functional verification |
| 4 | `6a3b3c12eb8c8ca1e51cc3e32855e9c0` | Compulsory performance test |
| 5 | `9031d22f97fae8eef8a331c11bae5ba4` | Compulsory performance test |
| 6 | `cf577eae44eba7576499860c74ee45be` | Optional extended test |

## Timeouts and failure handling

- Each RMI call is bounded to 10 seconds.
- The default overall search deadline is 30 minutes.
- On timeout or a server failure, the client requests cancellation from reachable servers. If the search did not complete, it reports `INCOMPLETE` rather than `not found`.
- A server waits up to 15 seconds for local workers to stop after cancellation.
- `Result latency` measures from the first `startSearch` RMI call until polling detects a match. `Cancellation acknowledgement time` measures from match detection or cancellation start until final server responses are checked. It is `N/A` if cancellation was not needed.

For a short timeout demonstration, start both servers, then run this in the client terminal:

```powershell
java "-Dmd5search.timeoutMillis=5000" DistributedMD5Search 9031d22f97fae8eef8a331c11bae5ba4 5 2 10
```

Do not use the shortened deadline for performance measurements.

## Optional worker-range output

To print each worker's assigned index range, add `-Dmd5search.showWorkerRanges=true` to each **server** command. For Configuration B:

```powershell
java "-Dmd5search.showWorkerRanges=true" SearchServer server-1 1099 2001 127.0.0.1
java "-Dmd5search.showWorkerRanges=true" SearchServer server-2 1100 2002 127.0.0.1
```

Ranges use `[start, end)`: `start` is included and `end` is excluded. Leave this option off during benchmarks because console output adds overhead.

## Benchmarks

The benchmark script runs each configuration separately. Start the required server JVM or JVMs first and leave worker-range output disabled.

Run commands from the project root:

```powershell
# Quick functional smoke test (Configuration B)
powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B -QuickTest

# Configuration A: one computer, one server
powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config A -SameHardwareAsA1

# Configuration B: one computer, two servers
powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B

# Configuration C: two networked computers; substitute actual IP addresses
powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config C -Server1 192.168.1.25:1099 -Server2 192.168.1.26:1099

# Optional timeout demonstration
powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B -TimeoutMillis 5000 -WarmupRuns 0 -Repetitions 1 -ThreadCounts 10

# Merge session CSVs, such as results copied from Configuration C
powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -MergeOnly
```

The default benchmark runs the compulsory 4- and 5-character cases. Configuration A uses 1, 2, 4, 6, 8, and 10 threads per server. Configurations B and C use 1, 2, 3, 4, 5, 6, 8, and 10 threads per server. Each configuration has one warm-up run per password length, excluded from statistics, followed by three measured repetitions.

For baseline comparison, `benchmark\results\A1\a1_performance_runs.csv` must contain Assignment 1 raw results, or provide another file with `-BaselineCsv <path>`. Use `-SameHardwareAsA1` only when the hardware is genuinely equivalent. Do not overwrite the Assignment 1 data with Assignment 2 output.

### Benchmark output

Results are saved under `benchmark\results\`:

- Assignment 1 input: `A1\a1_performance_runs.csv`.
- Assignment 2 session run and server CSVs: `A2\Config_A\sessions\`, `A2\Config_B\sessions\`, or `A2\Config_C\sessions\`.
- Per-session summaries and failure reports: the matching configuration's `summaries\` folder.
- Client logs: the matching configuration's `logs\` folder.
- Combined reports: `Combined\performance_runs.csv`, `performance_server_results.csv`, `performance_failures.csv`, `performance_summary.csv`, and `assignment1_baseline_summary.csv`.

The reports include end-to-end time, result latency, cancellation acknowledgement time, candidate counts, and partition coverage checks. Do not open active CSV files in Excel while a benchmark is running; Excel may lock the file and cause `Export-Csv` to fail.
