// This server receives search jobs over RMI, runs them, and reports their progress.

import java.rmi.RemoteException;
import java.rmi.registry.LocateRegistry;
import java.rmi.registry.Registry;
import java.rmi.server.ExportException;
import java.rmi.server.UnicastRemoteObject;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

// Start one copy of this class for each server process.
// The coordinator calls this server, which delegates candidate checks to SearchEngine.
public final class SearchServer extends UnicastRemoteObject
        implements DistributedMD5Search.SearchService {
    private static final long serialVersionUID = 1L; // Version marker for RMI serialization.
    // Give local worker threads time to stop after a cancellation request.
    private static final long CANCEL_WAIT_SECONDS = 15L;

    // Each server accepts jobs over RMI and keeps their current results by job ID.
    private final String serverId; // Name used to check that a task reached the right server.
    private final int servicePort; // Fixed port used by the RMI search service.
    private final ConcurrentHashMap<String, Job> jobs = new ConcurrentHashMap<>(); // Active and finished jobs by ID.
    private final ExecutorService jobExecutor = Executors.newCachedThreadPool(); // Runs jobs outside RMI request threads.

    private SearchServer(String serverId, int servicePort) throws RemoteException {
        // A fixed object port is useful when the server laptop has a firewall.
        super(servicePort); // Export this object so another JVM can call its RMI methods.
        this.serverId = serverId; // Remember this server's configured name.
        this.servicePort = servicePort; // Remember the port for the startup message.
    }

    // Save the job and begin searching in the background so this call can return quickly.
    @Override
    public String startSearch(DistributedMD5Search.SearchRequest request)
            throws RemoteException {
        // Check that this server can safely run the requested range and thread count.
        validateRequest(request);
        if (!serverId.equals(request.serverId)) { // Reject work addressed to another server ID.
            throw new RemoteException("Request is assigned to " + request.serverId
                    + " but this server is " + serverId + ".");
        }

        // Store the job before scheduling it so polling can find its initial RUNNING state.
        Job job = new Job(request); // Create a RUNNING record before starting background work.
        if (jobs.putIfAbsent(request.jobId, job) != null) { // Prevent duplicate job IDs on this server.
            throw new RemoteException("A job with this ID already exists on this server.");
        }

        try {
            job.future = jobExecutor.submit(() -> runJob(job)); // Run the search without blocking this call.
        } catch (RuntimeException e) {
            jobs.remove(request.jobId); // Remove the job if the executor could not start it.
            throw new RemoteException("Could not schedule search job.", e);
        }
        return request.jobId; // Let the coordinator know the request was accepted.
    }

    // Give the coordinator the latest status and candidate counters for this job.
    @Override
    public DistributedMD5Search.ServerResult getSearchResult(String jobId)
            throws RemoteException {
        Job job = jobs.get(jobId); // Find the saved state for this search.
        if (job == null) throw new RemoteException("Unknown job ID: " + jobId); // Reject unknown searches.
        return job.result; // Return the latest status and counters.
    }

    // Ask workers to stop and wait briefly for their final status and counters.
    @Override
    public DistributedMD5Search.ServerResult cancelSearch(String jobId)
            throws RemoteException {
        Job job = jobs.get(jobId); // Find the job the coordinator wants to stop.
        if (job == null) throw new RemoteException("Unknown job ID: " + jobId); // Reject unknown searches.
        if (job.result.status != DistributedMD5Search.SearchStatus.RUNNING) { // Nothing to cancel if it has finished.
            return job.result; // Return the result already available.
        }

        // SearchEngine workers check this flag and stop between candidate checks.
        job.cancelRequested.set(true); // Tell each worker loop to stop at its next check.
        Future<?> future = job.future; // Handle for waiting on the background search task.
        if (future != null) {
            try {
                    future.get(CANCEL_WAIT_SECONDS, TimeUnit.SECONDS); // Wait briefly for workers to stop.
            } catch (java.util.concurrent.TimeoutException e) { // The workers have not stopped yet.
                // Return the current RUNNING snapshot; coordinator can mark the
                // task incomplete if workers do not acknowledge in time.
            } catch (java.util.concurrent.ExecutionException e) { // Record errors from the background task.
                job.result = failed(job.request, e.getCause()); // Convert the cause into a FAILED result.
            } catch (InterruptedException e) { // The RMI thread was interrupted while waiting.
                Thread.currentThread().interrupt(); // Restore its interrupt flag before returning.
            }
        }
        return job.result; // Return final counters, or RUNNING if stopping took too long.
    }

    private void runJob(Job job) {
        try {
            // Search only this server's assigned portion of the full index range.
            SearchEngine.Result searchResult = SearchEngine.search( // Search only this job's assigned range.
                    job.request.startInclusive,
                    job.request.endExclusive,
                    job.request.targetHash,
                    job.request.passwordLength,
                    job.request.workerThreads,
                    serverId,
                    job.cancelRequested);

            // Translate the search engine's local status into the RMI result status.
            DistributedMD5Search.SearchStatus status;
            switch (searchResult.status) {
                case FOUND: // A local worker found the requested password.
                    status = DistributedMD5Search.SearchStatus.FOUND; // Preserve the found status for the client.
                    break;
                case CANCELLED: // The coordinator asked the local workers to stop.
                    status = DistributedMD5Search.SearchStatus.CANCELLED; // Report that they stopped early.
                    break;
                case EXHAUSTED: // No candidate in this server's range matched.
                default:
                    status = DistributedMD5Search.SearchStatus.EXHAUSTED;
                    break;
            }
            job.result = new DistributedMD5Search.ServerResult( // Save the completed server report.
                    job.request.jobId, serverId, status, searchResult.password,
                    searchResult.workerId, searchResult.threadId,
                    searchResult.candidatesChecked,
                    searchResult.processingNanos, null);
        } catch (InterruptedException e) { // SearchEngine stopped because its task was interrupted.
            Thread.currentThread().interrupt(); // Preserve the signal so the executor can see it.
            job.result = new DistributedMD5Search.ServerResult(
                    job.request.jobId, serverId,
                    DistributedMD5Search.SearchStatus.CANCELLED, null, -1,
                    -1L, 0, 0, "Server task was interrupted.");
        } catch (Throwable e) { // Convert any server-side search error into a FAILED result.
            // A worker failure must be reported as FAILED, never as NOT_FOUND.
            job.result = failed(job.request, e);
        }
    }

    private static DistributedMD5Search.ServerResult failed(
            DistributedMD5Search.SearchRequest request, Throwable error) {
        String message = error == null ? "Unknown server-side failure." // Use a fallback if no cause was supplied.
                : error.getClass().getSimpleName() + ": " + error.getMessage();
        return new DistributedMD5Search.ServerResult(
                request.jobId, request.serverId,
                DistributedMD5Search.SearchStatus.FAILED,
                null, -1, -1L, 0, 0, message);
    }

    private static void validateRequest(DistributedMD5Search.SearchRequest request)
            throws RemoteException {
        // Validate remote requests too; callers must not be trusted to send valid values.
        if (request == null || request.jobId == null || request.jobId.trim().isEmpty()) { // Every job needs an ID.
            throw new RemoteException("Search request and job ID are required.");
        }
        if (request.targetHash == null || !request.targetHash.matches("(?i)[0-9a-f]{32}")) { // Require a valid MD5 string.
            throw new RemoteException("Request contains an invalid MD5 hash.");
        }
        if (request.passwordLength < 2 || request.passwordLength > 6) { // Enforce supported password lengths.
            throw new RemoteException("Password length must be between 2 and 6.");
        }
        if (request.workerThreads < 1 || request.workerThreads > 10) { // Enforce the per-server thread limit.
            throw new RemoteException("Worker thread count must be between 1 and 10.");
        }
        long total = SearchEngine.calculateTotalCombinations(request.passwordLength); // Find the valid index limit.
        if (request.startInclusive < 0 || request.endExclusive < request.startInclusive
                || request.endExclusive > total) {
            throw new RemoteException("Request contains an invalid search range.");
        }
        if (request.serverId == null || request.serverId.trim().isEmpty()) { // Require a server identity.
            throw new RemoteException("Request must include a server ID.");
        }
    }

    // Store the request, stop flag, future, and latest result for one job.
    private static final class Job {
        final DistributedMD5Search.SearchRequest request; // Keep the parameters that describe this job.
        final AtomicBoolean cancelRequested = new AtomicBoolean(false); // Shared stop signal for local workers.
        volatile DistributedMD5Search.ServerResult result; // Volatile lets RMI calls see fresh status updates.
        volatile Future<?> future; // Handle used to wait for the background task to finish.

        Job(DistributedMD5Search.SearchRequest request) {
            this.request = request; // Keep the request for the search and any error report.
            // The coordinator can poll immediately after startSearch returns.
            this.result = new DistributedMD5Search.ServerResult(
                    request.jobId, request.serverId,
                    DistributedMD5Search.SearchStatus.RUNNING,
                    null, -1, -1L, 0, 0, null);
        }
    }

    // Start the registry and publish this server so the coordinator can find it.
    public static void main(String[] args) throws Exception {
        if (args.length < 3 || args.length > 4) { // Require ID, registry port, service port, and optional host.
            System.err.println("Usage: java SearchServer <serverId> <registryPort> "
                    + "<servicePort> [advertisedHost]");
            System.exit(2);
        }

        String serverId = args[0]; // Name this server so the request can be checked.
        int registryPort;
        int servicePort;
        try {
            registryPort = Integer.parseInt(args[1]); // Read the RMI registry port.
            servicePort = Integer.parseInt(args[2]); // Read the remote service's port.
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException("Registry and service ports must be integers.");
        }
        if (serverId.trim().isEmpty() || registryPort < 1 || registryPort > 65535
                || servicePort < 1 || servicePort > 65535
                || registryPort == servicePort) { // Require valid, distinct ports and a non-empty ID.
            throw new IllegalArgumentException("Provide a server ID and two distinct valid ports.");
        }
        if (args.length == 4) { // A remote client needs the server's reachable address in its RMI stub.
            System.setProperty("java.rmi.server.hostname", args[3]); // Advertise the supplied LAN address.
        }

        // Create the registry for this server, or use an existing one on this port.
        Registry registry;
        try {
            registry = LocateRegistry.createRegistry(registryPort); // Start an RMI registry on this port.
        } catch (ExportException e) {
            // A registry may already be running on this port.
            registry = LocateRegistry.getRegistry(registryPort); // Reuse an existing registry if present.
            registry.list(); // Check that the registry can be contacted.
        }

        // Register this server under a shared name so the coordinator can look it up.
        SearchServer server = new SearchServer(serverId, servicePort);
        registry.rebind(DistributedMD5Search.SearchService.BINDING_NAME, server); // Publish this service for the coordinator.
        System.out.println("RMI search server '" + serverId + "' ready.");
        System.out.println("Registry port: " + registryPort);
        System.out.println("Service port: " + server.servicePort);
        System.out.println("Binding: " + DistributedMD5Search.SearchService.BINDING_NAME);
    }
}
