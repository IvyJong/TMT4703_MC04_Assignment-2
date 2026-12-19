Distributed Multithreaded MD5 Search
====================================

WHAT THE PROGRAMS DO
--------------------

DistributedMD5Search.java is the client and coordinator. It divides the search
work and collects the results.

SearchServer.java receives and manages search jobs.

SearchEngine.java checks password candidates. Each server uses it to search
its assigned part of the work.


BEFORE RUNNING
--------------

Install a Java JDK on each laptop you will use. Copy the project folder to each
laptop. You and your friend do not need to start everything at exactly the
same time: start the server or servers first, then run the client.

Compile on each laptop that will run the program:

1. Open PowerShell in the project folder.
2. Go into `src` and compile the Java files:

       cd src
       javac SearchEngine.java DistributedMD5Search.java SearchServer.java

Run the server and client commands below from the `src` folder.

Find a laptop's LAN IP address for configuration C by running `ipconfig` and
looking for **IPv4 Address**. Replace the example IPs below with your actual
addresses.


WINDOWS FIREWALL
----------------

Allow the server ports through the firewall on each laptop running a server:

1. Open Start and search for `Windows Defender Firewall with Advanced Security`.
2. Select **Inbound Rules**, then **New Rule...**
3. Select **Port**, then **Next**.
4. Select **TCP**. Enter the ports used by the server in **Specific local
   ports**, then select **Next**.
5. Select **Allow the connection**, then **Next**.
6. Select **Private** and leave **Public** unchecked, then select **Next**.
7. Name the rule `MD5 search server`, then select **Finish**.

For configuration A or C, allow `1099,2001`. For configuration B, allow
`1099,2001,1100,2002`. Make sure Windows identifies the shared network as
Private.


CONFIGURATION A: ONE LAPTOP, ONE SERVER
---------------------------------------
1. **Laptop 1:** Open two VS Code terminals: 1 terminal for the server and 1 terminal for the
   client. Start the server first:

    cd src
    java SearchServer server-1 1099 2001 127.0.0.1

2. Keep the server terminal open. In the second terminal, run the client:

    cd src
    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 1 4

    2-char 67ef9f5f1d2cadd61620914ed32a2a19

3. Use only the four client arguments shown. The client uses the default local
   server address, so do not add `127.0.0.1:1099`.


CONFIGURATION B: ONE LAPTOP, TWO SERVERS
----------------------------------------
1. **Laptop 1:** Open three VS Code terminals: 2 terminal for each server and 1 for
   the client. The servers use different port pairs.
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
    java SearchServer server-1 1099 2001 192.168.1.25

On laptop 2:

    cd src
    java SearchServer server-2 1099 2001 192.168.1.26

5. Keep both server terminals open. From either laptop, run the client in its
   separate terminal, using both server addresses:

    cd src
    java DistributedMD5Search 6a3b3c12eb8c8ca1e51cc3e32855e9c0 4 2 4 192.168.1.25:1099 192.168.1.26:1099

For configuration C, the two `IP:port` addresses are required. Replace the
example IP addresses with the values found using `ipconfig`.


CLIENT ARGUMENTS AND ASSIGNED HASHES
------------------------------------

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


TIMEOUTS AND FAILURE HANDLING
-----------------------------------------------------------------------------------------------
1. The client allows up to 10 seconds for an individual RMI call. A search has a
30-minute overall deadline. When the deadline is reached, the client asks the
servers to stop and reports `INCOMPLETE` if it did not receive a match or finish
the full search. Each server waits up to 15 seconds for its local workers to
stop after a cancellation request.

2. The client also prints `Cancellation acknowledgement time` when it requests
servers to stop. This is measured by the coordinator from the start of the
cancellation requests until it has checked the participating servers' final
responses. The output states whether all reachable servers acknowledged. It
shows `N/A` when no cancellation was needed.

For a short timeout demonstration, set the overall deadline in milliseconds.
This example uses a 5-second limit and run in client terminal:

    java "-Dmd5search.timeoutMillis=5000" DistributedMD5Search 9031d22f97fae8eef8a331c11bae5ba4 5 2 10

Start both servers before running this command. The shortened deadline is for
demonstrating timeout handling; do not use it for performance measurements.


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

Keep the client command unchanged. The range format is `[start, end)`, where
`start` is included and `end` is excluded. Use this option for demonstrations;
leave it off during performance measurements because printing adds overhead.


BENCHMARK
------------------------------------------------------------------------------
`benchmark\run_benchmark.ps1` is still for the older standalone program. It
has not yet been updated for the distributed RMI program.
