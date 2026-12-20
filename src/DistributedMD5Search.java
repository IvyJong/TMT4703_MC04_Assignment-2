import java.io.Serializable;
import java.rmi.NotBoundException;
import java.rmi.Remote;
import java.rmi.RemoteException;
import java.rmi.registry.LocateRegistry;
import java.rmi.registry.Registry;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.UUID;

// This class accepts the command, divides the search, contacts servers, and prints results.
// RMI request, response, and service types are nested here so the project uses three source files.
public final class DistributedMD5Search {
    // The search tries all 95 printable ASCII characters at each password position.
    private static final int CHAR_COUNT = 95; // printable ASCII 32 through 126
    private static final int MAX_PASSWORD_LENGTH = 6; // Longest supported password.
    private static final int MAX_SERVERS = 2; // The client can coordinate at most two servers.
    private static final int MAX_THREADS_PER_SERVER = 10; // Limit worker threads on each server.
    private static final int DEFAULT_RMI_PORT = 1099; // First local RMI registry port.
    private static final long DEFAULT_SEARCH_TIMEOUT_MILLIS = 30L * 60L * 1000L; // Search deadline.
    private static final long POLL_INTERVAL_MILLIS = 200L; // Delay between server status checks.
    private static final long RMI_RESPONSE_TIMEOUT_MILLIS = 10_000L; // Maximum wait for an RMI call.

    private DistributedMD5Search() { } // Prevent creating an instance of this command-line class.

    public static void main(String[] args) {
        // Bound individual RMI calls; the overall search also has its own deadline.
        System.setProperty("sun.rmi.transport.connectionTimeout",
                Long.toString(RMI_RESPONSE_TIMEOUT_MILLIS));
        System.setProperty("sun.rmi.transport.tcp.responseTimeout",
                Long.toString(RMI_RESPONSE_TIMEOUT_MILLIS));

        // Reject bad input before contacting any server.
        final Config config; // Holds validated command values and server addresses.
        try {
            config = parseArguments(args);
        } catch (IllegalArgumentException e) {
            System.err.println("Input error: " + e.getMessage());
            printUsage();
            System.exit(2);
            return;
        }

        // The coordinator manages the remote work and prints one combined result.
        SearchCoordinator coordinator = new SearchCoordinator(config);
        SearchOutcome outcome = coordinator.run(); // Run the distributed search and collect results.
        printOutcome(outcome); // Display the combined status and timing information.

        // Failed/incomplete trials must be distinguishable to scripts and users.
        if (outcome.status == SearchStatus.INCOMPLETE) {
            System.exit(1); // Give scripts a nonzero exit code when the search was incomplete.
        }
    }

    // Check command values and build an address for every requested server.
    private static Config parseArguments(String[] args) {
        if (args == null || args.length < 4 || args.length > 6) {
            throw new IllegalArgumentException("Expected hash, length, server count, "
                    + "threads per server, and optionally one address per server.");
        }

        // Normalize the hash so comparisons work regardless of letter case.
        String hash = args[0].toLowerCase(Locale.ROOT);
        if (!hash.matches("[0-9a-f]{32}")) {
            throw new IllegalArgumentException("Hash must be exactly 32 hexadecimal characters.");
        }

        int length = parseInteger(args[1], "password length"); // Read the requested password size.
        int serverCount = parseInteger(args[2], "server count"); // Read how many servers to use.
        int threadCount = parseInteger(args[3], "threads per server"); // Read workers on each server.
        if (length < 2 || length > MAX_PASSWORD_LENGTH) {
            throw new IllegalArgumentException("Password length must be between 2 and 6.");
        }
        if (serverCount < 1 || serverCount > MAX_SERVERS) {
            throw new IllegalArgumentException("Server count must be 1 or 2.");
        }
        if (threadCount < 1 || threadCount > MAX_THREADS_PER_SERVER) {
            throw new IllegalArgumentException("Threads per server must be between 1 and 10.");
        }

        int providedAddresses = args.length - 4; // Count optional server address arguments.
        if (providedAddresses != 0 && providedAddresses != serverCount) {
            throw new IllegalArgumentException("Provide either no server addresses or "
                    + "exactly one address per server.");
        }

        // If addresses were omitted, use localhost and the default registry ports.
        List<ServerEndpoint> endpoints = new ArrayList<>();
        for (int i = 0; i < serverCount; i++) {
            // Distinct default ports allow two server JVMs on one machine.
            endpoints.add(providedAddresses == 0
                    ? new ServerEndpoint("localhost", DEFAULT_RMI_PORT + i)
                    : parseEndpoint(args[4 + i]));
        }
        return new Config(hash, length, serverCount, threadCount, endpoints); // Save the validated settings.
    }

    private static int parseInteger(String input, String name) {
        try {
            return Integer.parseInt(input); // Convert the text argument to a number.
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException(name + " must be an integer.");
        }
    }

    // Read a server host and optional registry port from one command argument.
    private static ServerEndpoint parseEndpoint(String input) {
        if (input == null || input.trim().isEmpty()) {
            throw new IllegalArgumentException("Server address cannot be empty.");
        }
        String[] parts = input.trim().split(":", -1); // Separate the host name and optional port.
        if (parts.length > 2 || parts[0].isEmpty()) {
            throw new IllegalArgumentException("Invalid server address: " + input);
        }
        int port = parts.length == 1 ? DEFAULT_RMI_PORT // Use the default if no port was typed.
                : parseInteger(parts[1], "RMI registry port");
        if (port < 1 || port > 65535) {
            throw new IllegalArgumentException("RMI port must be between 1 and 65535.");
        }
        return new ServerEndpoint(parts[0], port); // Store the parsed address for the coordinator.
    }

    private static void printUsage() {
        System.err.println("Usage: java DistributedMD5Search <hash> <length: 2-6> "
                + "<servers: 1-2> <threadsPerServer: 1-10> "
                + "[server1Host[:port] [server2Host[:port]]]");
    }

    // Print the final search status, found password, server details, and timing.
    private static void printOutcome(SearchOutcome outcome) {
        System.out.println("\n========== DISTRIBUTED SEARCH RESULT ==========");
        System.out.println("Status: " + outcome.status); // FOUND, EXHAUSTED, or INCOMPLETE.
        if (outcome.password != null) { // A password is present only when a server found a match.
            System.out.println("Password found: " + outcome.password);
            System.out.println("Found on server: " + outcome.foundServerId);
            System.out.println("Found by thread ID: " + outcome.foundThreadId);
            System.out.println("Worker number: " + outcome.foundWorkerId);
        }
        if (outcome.detail != null && !outcome.detail.isEmpty()) {
            System.out.println("Details: " + outcome.detail);
        }
        // Show each server's status and local work, followed by total client time.
        for (ServerResult result : outcome.serverResults) { // Print each server's final report.
            boolean hasFinalMeasurements = result.status == SearchStatus.FOUND
                    || result.status == SearchStatus.EXHAUSTED
                    || result.status == SearchStatus.CANCELLED;
            String measurements;
            if (hasFinalMeasurements) {
                measurements = String.format(Locale.ROOT,
                        "candidates=%d, processing=%.9f seconds",
                        result.candidatesChecked,
                        result.processingNanos / 1_000_000_000.0);
            } else {
                measurements = "candidates=N/A, processing=N/A";
            }
            System.out.printf(Locale.ROOT,
                    "%s: %s, threadId=%d, worker=%d, %s%n",
                    result.serverId, result.status, result.threadId, result.workerId,
                    measurements);
            if (result.errorMessage != null && !result.errorMessage.isEmpty()) {
                System.out.println(result.serverId + " details: " + result.errorMessage);
            }
        }
        if (outcome.endToEndNanos < 0) {
            System.out.println("End-to-end time: N/A (no search request was submitted)");
        } else {
            System.out.printf(Locale.ROOT, "End-to-end time: %.9f seconds%n",
                    outcome.endToEndNanos / 1_000_000_000.0);
        }
        if (outcome.resultLatencyNanos < 0) {
            System.out.println("Result latency: N/A (no match was found)");
        } else {
            System.out.printf(Locale.ROOT, "Result latency: %.9f seconds%n",
                    outcome.resultLatencyNanos / 1_000_000_000.0);
        }
        if (outcome.cancellationAckNanos < 0) {
            System.out.println("Cancellation acknowledgement time: N/A (no cancellation was required)");
        } else {
            String ackStatus = outcome.cancellationAcknowledged
                    ? "all reachable servers acknowledged"
                    : "not all reachable servers acknowledged";
            System.out.printf(Locale.ROOT,
                    "Cancellation acknowledgement time: %.9f seconds (%s)%n",
                    outcome.cancellationAckNanos / 1_000_000_000.0, ackStatus);
        }
        System.out.println("===============================================");
    }

    // ================= RMI INTERFACE AND SHARED DATA =================
    // These shared types define what the coordinator sends and receives over RMI.

    // These methods are the operations the coordinator can call remotely.
    public interface SearchService extends Remote {
        String BINDING_NAME = "DistributedMD5SearchService"; // Name used to find the service in RMI.

        String startSearch(SearchRequest request) throws RemoteException; // Submit work to a server.
        ServerResult getSearchResult(String jobId) throws RemoteException; // Ask for the latest status.
        ServerResult cancelSearch(String jobId) throws RemoteException; // Stop work and return its result.
    }

    // This object carries one server's assigned range and search settings.
    public static final class SearchRequest implements Serializable {
        private static final long serialVersionUID = 1L; // Version marker used when sending this object.
        public final String jobId; // Identifies this search across all servers.
        public final String targetHash; // MD5 value each worker must try to match.
        public final int passwordLength; // Number of characters in each candidate.
        // A server searches this index range: startInclusive <= index < endExclusive.
        public final long startInclusive;
        public final long endExclusive; // First index not included in this server's range.
        public final int workerThreads; // Number of local workers requested on this server.
        public final String serverId; // Ensures the job reaches the intended server.

        public SearchRequest(String jobId, String targetHash, int passwordLength,
                             long startInclusive, long endExclusive,
                             int workerThreads, String serverId) {
            this.jobId = jobId;
            this.targetHash = targetHash;
            this.passwordLength = passwordLength;
            this.startInclusive = startInclusive;
            this.endExclusive = endExclusive;
            this.workerThreads = workerThreads;
            this.serverId = serverId;
        }
    }

    // Keep complete results and incomplete results clearly distinct.
    public enum SearchStatus {
        RUNNING, FOUND, EXHAUSTED, CANCELLED, FAILED, TIMED_OUT, INCOMPLETE
    }

    // This object carries a server's current or final search report.
    public static final class ServerResult implements Serializable {
        private static final long serialVersionUID = 1L; // Version marker for RMI data transfer.
        public final String jobId; // Links this report to the submitted search.
        public final String serverId; // Identifies which server produced this report.
        public final SearchStatus status; // Says whether work is running, found, cancelled, or failed.
        public final String password; // Holds the matching candidate when status is FOUND.
        public final int workerId; // Number of the local worker that found the match.
        public final long threadId; // Java thread ID of the worker that found the match.
        // Counters and elapsed time are measured locally by this server.
        public final long candidatesChecked;
        public final long processingNanos;
        public final String errorMessage;

        public ServerResult(String jobId, String serverId, SearchStatus status,
                            String password, int workerId, long threadId,
                            long candidatesChecked,
                            long processingNanos, String errorMessage) {
            this.jobId = jobId;
            this.serverId = serverId;
            this.status = status;
            this.password = password;
            this.workerId = workerId;
            this.threadId = threadId;
            this.candidatesChecked = candidatesChecked;
            this.processingNanos = processingNanos;
            this.errorMessage = errorMessage;
        }
    }

    // ================= CLIENT/COORDINATOR IMPLEMENTATION =================
    // The coordinator assigns ranges, checks server progress, and handles termination.
    private static final class SearchCoordinator {
        private final Config config;

        SearchCoordinator(Config config) {
            this.config = config;
        }

        SearchOutcome run() {
            String jobId = UUID.randomUUID().toString(); // Give this search a unique ID.
            List<SearchRange> ranges = partitionSearchSpace(
                    calculateTotalCombinations(config.passwordLength),
                    config.serverCount); // Split all possible candidates across the servers.
            List<PreparedTask> preparedTasks = new ArrayList<>(); // Servers resolved via RMI lookup.
            List<RemoteTask> tasks = new ArrayList<>(); // Keep track of servers that accepted the job.
            List<ServerResult> results = new ArrayList<>(); // Collect final reports from servers.
            boolean incomplete = false; // Track any failure or timeout during the search.
            String detail = null; // Hold an explanation if the search cannot finish normally.
            TerminationInfo terminationInfo = null; // Measure the time taken to receive stop acknowledgements.

            System.out.println("Target MD5: " + config.targetHash);
            System.out.println("Password length: " + config.passwordLength);
            System.out.println("Servers: " + config.serverCount);
            System.out.println("Threads per server: " + config.threadsPerServer);
            System.out.println("Total combinations: "
                    + calculateTotalCombinations(config.passwordLength));

            // Phase 1: Partition display and RMI lookup (excluded from request-submission E2E timer per B.7).
            for (int i = 0; i < config.serverCount; i++) {
                String serverId = "server-" + (i + 1); // Assign a readable ID to this server.
                ServerEndpoint endpoint = config.endpoints.get(i); // Get its host and registry port.
                SearchRange range = ranges.get(i); // Get the portion of the search it will check.
                System.out.printf(Locale.ROOT,
                        "%s at %s:%d assigned indexes [%d, %d)%n",
                        serverId, endpoint.host, endpoint.port,
                        range.startInclusive, range.endExclusive);
                try {
                    Registry registry = LocateRegistry.getRegistry(endpoint.host, endpoint.port); // Connect to its RMI registry.
                    SearchService service = (SearchService) registry.lookup(
                            SearchService.BINDING_NAME); // Find the search service registered there.
                    SearchRequest request = new SearchRequest(jobId, config.targetHash,
                            config.passwordLength, range.startInclusive,
                            range.endExclusive, config.threadsPerServer, serverId); // Package this server's task.
                    preparedTasks.add(new PreparedTask(serverId, service, request));
                } catch (RemoteException | NotBoundException | ClassCastException e) {
                    incomplete = true;
                    detail = "One or more servers could not be reached or did not "
                            + "provide the expected RMI service.";
                    results.add(failedResult(jobId, serverId,
                            SearchStatus.FAILED, e.getMessage()));
                }
            }

            if (preparedTasks.isEmpty()) {
                return new SearchOutcome(SearchStatus.INCOMPLETE, null, null, -1, -1L,
                        results, -1L, detail, -1L, false, -1L);
            }

            // Phase 2: Start E2E and result-latency timing right before the first search submission (B.7/B.8).
            long startedAt = System.nanoTime();
            for (PreparedTask prepared : preparedTasks) {
                try {
                    prepared.service.startSearch(prepared.request); // Tell the server to begin searching.
                    tasks.add(new RemoteTask(prepared.serverId, prepared.service)); // Save for polling.
                } catch (RemoteException e) {
                    incomplete = true;
                    detail = "One or more servers could not accept the search request.";
                    results.add(failedResult(jobId, prepared.serverId,
                            SearchStatus.FAILED, e.getMessage()));
                }
            }

            if (tasks.isEmpty()) {
                return new SearchOutcome(SearchStatus.INCOMPLETE, null, null, -1, -1L,
                        results, System.nanoTime() - startedAt, detail, -1L, false, -1L);
            }

            // A server failed to start, so stop any jobs accepted by the other servers.
            if (incomplete) {
                terminationInfo = cancelRunningTasks(tasks, jobId, -1L);
                if (!terminationInfo.acknowledged) {
                    detail = "A server could not start, and cancellation was not acknowledged by "
                            + terminationInfo.unacknowledgedServerId + ".";
                }
            }

            long timeoutMillis = Long.getLong("md5search.timeoutMillis",
                    DEFAULT_SEARCH_TIMEOUT_MILLIS); // Allow an override; otherwise use the default limit.
            long deadline = System.nanoTime() + timeoutMillis * 1_000_000L; // Convert timeout to a deadline.
            boolean matchFound = false; // Stop other work if any server finds the password.
            long matchDetectedAt = -1L; // Timestamp when coordinator first observed FOUND.
            long resultLatencyNanos = -1L; // Time from first submission until match was detected.

            // Poll all reachable servers until they finish, a match is found,
            // or the bounded overall search deadline is reached.
            while (!incomplete && hasRunningTask(tasks)) {
                if (System.nanoTime() >= deadline) { // Stop waiting when the search deadline passes.
                    incomplete = true;
                    detail = "Search timed out after " + timeoutMillis + " ms.";
                    terminationInfo = cancelRunningTasks(tasks, jobId, -1L);
                    if (!terminationInfo.acknowledged) {
                        detail += " Cancellation was not acknowledged by "
                                + terminationInfo.unacknowledgedServerId + ".";
                    }
                    break;
                }

                boolean serverFailureDetected = false; // Track failures found during this polling pass.

                // Read the latest status from every server that is still running.
                for (RemoteTask task : tasks) {
                    if (task.result != null && task.result.status != SearchStatus.RUNNING) {
                        continue;
                    }
                    try {
                        ServerResult current = task.service.getSearchResult(jobId); // Ask this server for progress.
                        task.result = current; // Keep its newest report locally.
                        task.reachable = true; // The server answered this RMI call.
                        task.terminationAcknowledged = current.status != SearchStatus.RUNNING;
                        if (current.status == SearchStatus.FOUND) { // A match ends the distributed search.
                            matchFound = true;
                            if (matchDetectedAt < 0) {
                                matchDetectedAt = System.nanoTime();
                                resultLatencyNanos = matchDetectedAt - startedAt;
                            }
                        } else if (current.status == SearchStatus.FAILED
                                || current.status == SearchStatus.TIMED_OUT) {
                            incomplete = true;
                            serverFailureDetected = true;
                        }
                    } catch (RemoteException e) {
                        task.result = failedResult(jobId, task.serverId,
                                SearchStatus.FAILED, e.getMessage());
                        task.reachable = false; // The server did not answer this RMI call.
                        task.terminationAcknowledged = false;
                        incomplete = true;
                        serverFailureDetected = true;
                        detail = "A server connection was lost while the search was active.";
                    }
                }

                if (matchFound) { // Ask any still-running servers to stop their workers.
                    // Notify every other participating server and collect its
                    // final counters after its local workers stop.
                    terminationInfo = cancelRunningTasks(tasks, jobId, matchDetectedAt);
                    if (!terminationInfo.acknowledged) {
                        detail = "A match was found, but cancellation was not acknowledged by "
                                + terminationInfo.unacknowledgedServerId + ".";
                    }
                    break;
                }

                if (serverFailureDetected) {
                    // Stop the remaining workers because the complete search can no longer finish.
                    terminationInfo = cancelRunningTasks(tasks, jobId, -1L);
                    if (!terminationInfo.acknowledged) {
                        detail = "A server failed, and cancellation was not acknowledged by "
                                + terminationInfo.unacknowledgedServerId + ".";
                    }
                    break;
                }

                if (hasRunningTask(tasks)) { // Wait briefly before asking for status again.
                    try {
                        Thread.sleep(POLL_INTERVAL_MILLIS); // Avoid continuously polling the servers.
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                        incomplete = true;
                        detail = "Coordinator was interrupted while waiting for servers.";
                        terminationInfo = cancelRunningTasks(tasks, jobId, -1L);
                        if (!terminationInfo.acknowledged) {
                            detail += " Cancellation was not acknowledged by "
                                    + terminationInfo.unacknowledgedServerId + ".";
                        }
                        break;
                    }
                }
            }

            for (RemoteTask task : tasks) { // Make sure every accepted task has a final report.
                if (task.result == null) {
                    task.result = failedResult(jobId, task.serverId,
                            SearchStatus.INCOMPLETE, "No final server result was received.");
                    incomplete = true;
                }
                results.add(task.result);
            }

            // Keep the matching server's details for the final client output.
            ServerResult found = null; // Store the report that contains the matching password, if any.
            for (ServerResult result : results) {
                if (result.status == SearchStatus.FOUND) {
                    found = result;
                    break;
                }
            }

            SearchStatus finalStatus = found != null ? SearchStatus.FOUND // A match was found.
                    : incomplete ? SearchStatus.INCOMPLETE : SearchStatus.EXHAUSTED;
            return new SearchOutcome(finalStatus,
                    found == null ? null : found.password,
                    found == null ? null : found.serverId,
                    found == null ? -1 : found.workerId,
                    found == null ? -1L : found.threadId,
                    results, System.nanoTime() - startedAt, detail,
                    terminationInfo == null ? -1L : terminationInfo.acknowledgementNanos,
                    terminationInfo != null && terminationInfo.acknowledged,
                    found == null ? -1L : resultLatencyNanos);
        }

        private TerminationInfo cancelRunningTasks(List<RemoteTask> tasks, String jobId,
                                                   long startedAtOverride) {
            long startedAt = startedAtOverride >= 0
                    ? startedAtOverride
                    : System.nanoTime(); // Start timing at match detection or cleanup start.
            for (RemoteTask task : tasks) {
                task.expectedAcknowledgement = task.reachable; // Count servers reachable when cleanup begins.
            }
            for (RemoteTask task : tasks) {
                if (task.result == null || task.result.status == SearchStatus.RUNNING) {
                    task.result = cancelTask(task, jobId); // Ask this server to stop and return its final status.
                }
            }

            String unacknowledgedServerId = null;
            for (RemoteTask task : tasks) {
                if (task.expectedAcknowledgement && !task.terminationAcknowledged
                        && unacknowledgedServerId == null) {
                    unacknowledgedServerId = task.serverId; // Remember the first server with no final response.
                }
            }
            return new TerminationInfo(System.nanoTime() - startedAt,
                    unacknowledgedServerId == null, unacknowledgedServerId);
        }

        private ServerResult cancelTask(RemoteTask task, String jobId) {
            // Ask the server to stop its local workers and return its final counters.
            try {
                ServerResult result = task.service.cancelSearch(jobId); // Request a stop and final counters.
                task.reachable = true; // The remote call returned, even if its result was empty.
                if (result != null && result.status != SearchStatus.RUNNING) {
                    task.terminationAcknowledged = true; // The server returned a final status after the request.
                    return result;
                }
                task.terminationAcknowledged = false; // A missing or RUNNING result is not an acknowledgement.
                return result == null ? failedResult(jobId, task.serverId,
                        SearchStatus.FAILED, "Cancellation acknowledgement was empty.") : result;
            } catch (RemoteException e) {
                task.reachable = false; // The server could not be contacted for cancellation.
                task.terminationAcknowledged = false; // The coordinator did not receive a server response.
                return failedResult(jobId, task.serverId,
                        SearchStatus.FAILED,
                        "Cancellation call failed: " + e.getMessage());
            }
        }

        private boolean hasRunningTask(List<RemoteTask> tasks) {
            for (RemoteTask task : tasks) {
                if (task.result == null || task.result.status == SearchStatus.RUNNING) {
                    return true;
                }
            }
            return false;
        }
    }

    // Divide every candidate index into contiguous server ranges without overlap.
    private static List<SearchRange> partitionSearchSpace(long total, int parts) {
        List<SearchRange> ranges = new ArrayList<>();
        for (int i = 0; i < parts; i++) { // Create one consecutive range for each server.
            // Integer division also handles uneven totals without gaps or overlap.
            long start = total * i / parts; // First candidate index assigned to this server.
            long end = total * (i + 1L) / parts; // End index is excluded from this server's range.
            ranges.add(new SearchRange(start, end)); // Save the range for task submission.
        }
        return ranges;
    }

    private static long calculateTotalCombinations(int length) {
        // There are 95 choices for each character position.
        long total = 1;
        for (int i = 0; i < length; i++) total *= CHAR_COUNT; // Multiply once for each password character.
        return total; // Return the full number of indexes to search.
    }

    private static ServerResult failedResult(String jobId, String serverId,
                                             SearchStatus status, String message) {
        // A server that did not return a result has no measured candidate count or time.
        return new ServerResult(jobId, serverId, status, null, -1, -1L,
                0, 0, message);
    }

    private static final class Config {
        final String targetHash; // MD5 value the workers will search for.
        final int passwordLength; // Required character count for candidates.
        final int serverCount; // Number of servers selected by the user.
        final int threadsPerServer; // Worker count requested on each server.
        final List<ServerEndpoint> endpoints; // Host and registry port for each server.

        Config(String hash, int length, int servers, int threads,
               List<ServerEndpoint> endpoints) {
            this.targetHash = hash; // Save the validated target hash.
            this.passwordLength = length; // Save the candidate length.
            this.serverCount = servers; // Save how many servers to contact.
            this.threadsPerServer = threads; // Save worker count for each server.
            this.endpoints = Collections.unmodifiableList(new ArrayList<>(endpoints)); // Keep addresses read-only.
        }
    }

    private static final class ServerEndpoint {
        final String host; // Machine name or IP address for the server.
        final int port; // RMI registry port on that machine.

        ServerEndpoint(String host, int port) {
            this.host = host; // Save the server machine address.
            this.port = port; // Save the registry port.
        }
    }

    private static final class SearchRange {
        final long startInclusive; // First candidate index included in this range.
        final long endExclusive; // First candidate index outside this range.

        SearchRange(long start, long end) {
            this.startInclusive = start; // Save the range's first index.
            this.endExclusive = end; // Save the range's ending boundary.
        }
    }

    private static final class PreparedTask {
        final String serverId;
        final SearchService service;
        final SearchRequest request;

        PreparedTask(String serverId, SearchService service, SearchRequest request) {
            this.serverId = serverId;
            this.service = service;
            this.request = request;
        }
    }

    private static final class RemoteTask {
        final String serverId; // Name used in progress and error reports.
        final SearchService service; // RMI connection used to contact this server.
        ServerResult result; // Most recent report received from this server.
        boolean reachable = true; // Whether the coordinator can currently receive an RMI response.
        boolean terminationAcknowledged; // True after a final status is received from this server.
        boolean expectedAcknowledgement; // Whether the server was reachable when cleanup began.

        RemoteTask(String serverId, SearchService service) {
            this.serverId = serverId; // Remember which server this task represents.
            this.service = service; // Keep its remote service connection for polling/canceling.
        }
    }

    private static final class SearchOutcome {
        final SearchStatus status; // Final status combined from all participating servers.
        final String password; // Matching password, or null if none was found.
        final String foundServerId; // Server that found the password.
        final int foundWorkerId; // Worker number that found it.
        final long foundThreadId; // Java thread ID that found it.
        final List<ServerResult> serverResults; // Final report from each server.
        final long endToEndNanos; // Total time measured by the coordinator.
        final String detail; // Optional explanation for an incomplete result.
        final long cancellationAckNanos; // Time from match detection/cleanup start until final responses arrive.
        final boolean cancellationAcknowledged; // Whether every participating server returned a final status.
        final long resultLatencyNanos; // Time from first submission until coordinator observed FOUND.

        SearchOutcome(SearchStatus status, String password, String foundServerId,
                      int foundWorkerId, long foundThreadId,
                      List<ServerResult> results,
                      long elapsedNanos, String detail,
                      long cancellationAckNanos, boolean cancellationAcknowledged,
                      long resultLatencyNanos) {
            this.status = status; // Save the combined final state.
            this.password = password; // Save the matching candidate if there is one.
            this.foundServerId = foundServerId; // Save the server that found it.
            this.foundWorkerId = foundWorkerId; // Save the winning local worker number.
            this.foundThreadId = foundThreadId; // Save the winning Java thread ID.
            this.serverResults = results; // Keep all server counters and statuses for output.
            this.endToEndNanos = elapsedNanos; // Save total coordinator elapsed time.
            this.detail = detail; // Save any failure or timeout explanation.
            this.cancellationAckNanos = cancellationAckNanos; // Save the termination acknowledgement duration.
            this.cancellationAcknowledged = cancellationAcknowledged; // Save whether all servers responded.
            this.resultLatencyNanos = resultLatencyNanos; // Save time to first match detection.
        }
    }

    private static final class TerminationInfo {
        final long acknowledgementNanos; // Time spent waiting for final server responses.
        final boolean acknowledged; // True only when every participating server replied with a final status.
        final String unacknowledgedServerId; // First server that did not provide a final response, if any.

        TerminationInfo(long acknowledgementNanos, boolean acknowledged,
                        String unacknowledgedServerId) {
            this.acknowledgementNanos = acknowledgementNanos; // Save the measured duration.
            this.acknowledged = acknowledged; // Save whether all servers replied.
            this.unacknowledgedServerId = unacknowledgedServerId; // Save the server needing attention.
        }
    }
}