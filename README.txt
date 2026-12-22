Distributed Multithreaded MD5 Search
====================================

--------------------------
WHAT THE PROGRAMS DO
--------------------------
- DistributedMD5Search.java is the client and coordinator. It divides the search
  work and collects the results.

- SearchServer.java receives and manages search jobs.

- SearchEngine.java checks password candidates. Each server uses it to search
  its assigned part of the work.

========================================================================================================================
------------------------------------
HOW TO RUNNING THE PROGRAM?
------------------------------------
Copy the project folder to
each laptop. You and your teammate do not need to start everything at exactly
the same time: Start the server or servers first, then run the client.

Step to run the program:
1. Compile on each laptop that will run the program:
2. Open PowerShell/Terminal(VS Code) in the project folder.
3. Go into `src` and compile the Java files:

       cd src
       javac SearchEngine.java DistributedMD5Search.java SearchServer.java

4. Run the server from the `src` folder with "cd src". Then command for start server of each configuration:
    - Config A see line 64-65
    - Config B see line 85-86 for Server 1, & line 90-91 for Server 2
    - Config C see line 116-117 for Server 1, & 121-122 for Server 2

5. Run the client with "cd src" 1st then follow by: <! Must already started the server>
    Two ways to run:
    1. Manually type the 4 arguments
        <hash> <passwordLength> <serverCount> <threadsPerServer>
        see line 81 for A,  106 for B, 137 for C  

    2. Run the benchmark scripts. See Line:  <! Must already started the server>
        - line 258 for benchmark A
        - line 261 for benchmark B
        - line 264 for benchmark C 
========================================================================================================================

/* For Config C Connection between 2 laptop or PC */
1. Find a laptop's LAN IP address for configuration C by running `ipconfig` and
looking for **IPv4 Address**. Replace the example IPs below with your actual
addresses.
-----------------------------------
WINDOWS FIREWALL
-----------------------------------
Allow the server ports through the firewall on each laptop running a server:

1. Open Start and search for `Windows Defender Firewall with Advanced Security`.
2. Select **Inbound Rules**, then **New Rule...**
3. Select **Port**, then **Next**.
4. Select **TCP**. Enter the ports used by the server in **Specific local
   ports**, then select **Next**.
5. Select **Allow the connection**, then **Next**.
6. Select **Private** and leave **Domain** and**Public** unchecked, then select **Next**.
7. Name the rule `MD5 search server`, then select **Finish**.

    For configuration A or C, allow `1099,2001`. For configuration B, allow
    `1099,2001,1100,2002`. Make sure Windows identifies the shared network as
    Private.
8. Start Server in Terminal Laptop 1 as Server 1, Laptop 2 as Server 2 using the command at line 
    131 and 136



**The commnad below is for manually test the result**
----------------------------------------
CONFIGURATION A: ONE LAPTOP, ONE SERVER
---------------------------------------
1. **Laptop 1:** Open two VS Code terminals: 1 terminal for the server and 1
   terminal for the client. Start the server first:

    cd src
    java SearchServer server-1 1099 2001 127.0.0.1

2. Keep the server terminal open. In the second terminal, run the client:

    cd src
    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 1 4

3. Use only the four client arguments shown. The client uses the default local
   server address, so do not add `127.0.0.1:1099`.


CONFIGURATION B: ONE LAPTOP, TWO SERVERS
----------------------------------------
1. **Laptop 1:** Open three VS Code terminals: 2 terminals (one for each
   server) and 1 for the client. The servers use different port pairs.
2. Start both servers first and keep their terminals open.

Server 1:

    cd src
    java SearchServer server-1 1099 2001 127.0.0.1

Server 2:

    cd src
    java SearchServer server-2 1100 2002 127.0.0.1

3. In the third terminal, run the client:

    cd src
    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 2 4

4. Use only the four client arguments shown. The client uses local registry
   ports 1099 and 1100 by default, so do not add server addresses.


CONFIGURATION C: TWO LAPTOPS, ONE SERVER ON EACH
-------------------------------------------------
1. **Laptop 1:** Open one VS Code terminal for Server 1. If the client will run
   on Laptop 1, open a second terminal for the client.
2. **Laptop 2:** Open one VS Code terminal for Server 2.
3. Each laptop runs one server. Both can use ports 1099 and 2001 because they
   are separate machines. Use that laptop's LAN IP address in its server
   command.
4. Start both servers first. Run the client from either laptop, in a terminal
   separate from that laptop's server terminal.

On laptop 1:

    cd src
    java SearchServer server-1 1099 2001 192.168.1.25 <10.40.98.13>

        ** the 192.168.1.25 will needed to change to your actual IPV4 for laptop 1

On laptop 2:

    cd src
    java SearchServer server-2 1099 2001 192.168.1.26

        ** the 192.168.1.26 will needed to change to your actual IPV4 for laptop 2

5. Keep both server terminals open. From either laptop, run the client in its
   separate terminal, using both server addresses:

    cd src
    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 2 4 192.168.1.25:1099 192.168.1.26:1099

For configuration C, the two `IP:port` addresses are required. Replace the
example IP addresses with the values found using `ipconfig`.

-----------------------------------------
CLIENT ARGUMENTS AND ASSIGNED HASHES
-----------------------------------------
The client command takes these required values:

    <hash> <passwordLength> <serverCount> <threadsPerServer>

It can also take one server address per server:

    [server1Host:registryPort [server2Host:registryPort]]

IMPORTANT:

- Configurations A and B: run the client with only the four required
  arguments. The program uses localhost defaults for the server addresses.
- Configuration C: add both server addresses after the four required
  arguments, because the servers are on other laptops.

Configuration A example:

    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 1 4

Configuration B example:

    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 2 4

Configuration C example:

    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 2 4 192.168.1.25:1099 192.168.1.26:1099

Use the assigned hash that matches the password length:

    Length  Hash
    2       67ef9f5f1d2cadd61620914ed32a2a19
    3       cd7cca56f9d4a7d61c1430ea0364e43c
    4       6a3b3c12eb8c8ca1e51cc3e32855e9c0
    5       9031d22f97fae8eef8a331c11bae5ba4
    6       cf577eae44eba7576499860c74ee45be (optional)

The password length must be 2 through 6, server count must be 1 or 2, and
threads per server must be 1 through 10.

-----------------------------------------------------------------------------------------------
TIMEOUTS AND FAILURE HANDLING
-----------------------------------------------------------------------------------------------
1. The client allows up to 10 seconds for an individual RMI call. A search has a
   30-minute overall deadline. When the deadline is reached, the client asks the
   servers to stop and reports `INCOMPLETE` if it did not receive a match or
   finish the full search. Each server waits up to 15 seconds for its local
   workers to stop after a cancellation request.

2. The client also prints `Result latency` (from first `startSearch` RMI call
   until polling detects a match) and `Cancellation acknowledgement time` when
   it requests servers to stop. Cancellation time is measured by the coordinator
   from match detection or cancellation start until final server responses are
   checked, stating whether all reachable servers acknowledged (or `N/A` when no
   cancellation was needed).

For a short timeout demonstration, set the overall deadline in milliseconds.
This example uses a 5-second limit and runs in the client terminal:

    java "-Dmd5search.timeoutMillis=5000" DistributedMD5Search 9031d22f97fae8eef8a331c11bae5ba4 5 2 10

Start both servers before running this command. The shortened deadline is for
demonstrating timeout handling; do not use it for performance measurements.

--------------------------------------------------------------------------------------
OPTIONAL WORKER RANGE OUTPUT
--------------------------------------------------------------------------------------
To display the index range assigned to each worker, start each server with
`-Dmd5search.showWorkerRanges=true`. Add this option to the server command,
not the client command, because the workers run inside the server process.
The range lines will appear in each server's terminal. For configuration B:

Server 1:

    java "-Dmd5search.showWorkerRanges=true" SearchServer server-1 1099 2001 127.0.0.1

Server 2:

    java "-Dmd5search.showWorkerRanges=true" SearchServer server-2 1100 2002 127.0.0.1

Keep the client command unchanged. The range format is `[start, end]`, where
`start` is included and `end` is excluded. Use this option for demonstrations;
leave it off during performance measurements because printing adds overhead.



-----------------------------------------------------------------------------------------------------------------
** 
IMPORTANT : Once compiled the java program, must start the server 1st before can run the benchmark command**
** But benchmark is not runnning the A,B and C configuration all in once with one commnand, different with Asg1
** It must run benchmark separately for different types of configuration

BENCHMARK
----------------------------------------------------------------------------------------------------------------
`benchmark\run_benchmark.ps1` runs the distributed RMI performance experiments
for Assignment 2 (Configurations A, B and C).

Prerequisites:
1. JDK 19 or newer (`java` and `javac` available in PATH; `SearchEngine.java`
   uses `Thread.threadId()`).
2. Windows PowerShell 5.1 or PowerShell 7+.
3. Start the required `SearchServer` JVM process(es) BEFORE running the script,
   and keep them running throughout warm-up and measured runs. Keep
   `-Dmd5search.showWorkerRanges=true` OFF during official benchmarks.
4. For speedup, thread efficiency and architecture overhead calculations, place
   the Assignment 1 raw CSV at `benchmark\results\A1\a1_performance_runs.csv` (or pass
   `-BaselineCsv <path>`). Do not overwrite A1 raw data with A2 output files.

Run from the project root directory:

Quick functional smoke test (2-char hash, saved to `benchmark\quicktest_output\`):
    powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B -QuickTest

Configuration A (1 laptop, 1 server; add `-SameHardwareAsA1` only if hardware matches A1):
    powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config A -SameHardwareAsA1

Configuration B (1 laptop, 2 servers):
    powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B

Configuration C (2 networked physical machines, run from client laptop with actual LAN IPs):
    powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config C -Server1 192.168.1.25:1099 -Server2 192.168.1.26:1099

Optional timeout demo (saved under `benchmark\timeout_demo_output\`):
    powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B -TimeoutMillis 5000 -WarmupRuns 0 -Repetitions 1 -ThreadCounts 10

Merge session CSVs (e.g. after copying Config C results from another laptop):
    powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -MergeOnly

Default settings run compulsory 4- and 5-character cases (Config A: 1,2,4,6,8,10
threads/server; Config B/C: 1,2,3,4,5,6,8,10 threads/server), 3 repetitions each,
with 1 warm-up run per password length excluded from statistics. Official raw
results, per-server data, failure records, logs and summary metrics (including
end-to-end time, result latency, cancellation acknowledgement time and partition
coverage validation) are written under `benchmark\results\`:
- Assignment 1 input: `A1\a1_performance_runs.csv`.
- Assignment 2 per-session run and server CSVs: `A2\Config_A\sessions\`,
  `A2\Config_B\sessions\` or `A2\Config_C\sessions\`.
- Assignment 2 per-session summaries and failure reports: the matching config's
  `summaries\` folder.
- Client output logs: the matching config's `logs\` folder.
- Combined reports across all A2 sessions: `Combined\performance_runs.csv`,
  `performance_server_results.csv`, `performance_failures.csv`,
  `performance_summary.csv` (A2 results with comparison metrics) and
  `assignment1_baseline_summary.csv` (A1 baseline means and standard deviations
  used in those comparisons).

Notes:
- Do NOT open active CSV files in Excel while the benchmark is running; Excel
  locks the file and causes `Export-Csv` to fail.
