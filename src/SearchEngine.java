// Checks password candidates in the index range assigned to one server.

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.atomic.LongAdder;

// Converts candidate indexes to passwords, hashes them, and compares them with the target.
public final class SearchEngine {
    // Candidate passwords use printable ASCII characters from space through '~'.
    public static final int CHAR_START = 32;
    public static final int CHAR_COUNT = 95; // Number of printable ASCII characters to try.
    private static final boolean SHOW_WORKER_RANGES =
            Boolean.getBoolean("md5search.showWorkerRanges"); // Enable range output for demonstrations.

    private SearchEngine() { } // Use the static search methods instead of creating an object.

    public enum Status {
        FOUND, // A worker found a password with the target hash.
        EXHAUSTED, // All indexes assigned to this server were checked.
        CANCELLED // The coordinator asked this server to stop before finishing.
    }

    // Store the final status and measurements for one server's assigned range.
    public static final class Result {
        public final Status status; // Final state of this server's search.
        public final String password; // Matching password, or null when none was found.
        public final String serverId; // Server that checked this range.
        public final int workerId; // Local worker number that found the match.
        public final long threadId; // Java thread ID that found the match.
        // These values describe the work completed by this server's workers.
        public final long candidatesChecked;
        public final long processingNanos; // Search duration measured on this server.

        private Result(Status status, String password, String serverId,
                       int workerId, long threadId, long candidatesChecked,
                       long processingNanos) {
            this.status = status;
            this.password = password;
            this.serverId = serverId;
            this.workerId = workerId;
            this.threadId = threadId;
            this.candidatesChecked = candidatesChecked;
            this.processingNanos = processingNanos;
        }
    }

    // Search this server's range using local workers; the shared flag lets the coordinator stop them.
    public static Result search(long startInclusive, long endExclusive,
                                String targetHash, int passwordLength,
                                int threadCount, String serverId,
                                AtomicBoolean cancelRequested)
            throws InterruptedException {
        validate(startInclusive, endExclusive, targetHash, passwordLength, // Check inputs before starting work.
                 threadCount, serverId, cancelRequested);

        long total = calculateTotalCombinations(passwordLength); // Calculate the largest valid range boundary.
        if (endExclusive > total) {
            throw new IllegalArgumentException("Search range exceeds the password space.");
        }

        long startedAt = System.nanoTime(); // Begin this server's local timing measurement.
        // Workers share the first match, any worker error, and the total candidate count.
        AtomicReference<Match> match = new AtomicReference<>(); // Share the first match between workers.
        AtomicReference<RuntimeException> workerFailure = new AtomicReference<>(); // Save the first worker error.
        LongAdder candidatesChecked = new LongAdder(); // Add candidate counts safely across workers.
        List<Thread> workers = new ArrayList<>(); // Keep threads so they can be started and joined.

        for (int i = 0; i < threadCount; i++) { // Create the requested number of local workers.
            final int workerId = i + 1; // Number workers from 1 instead of 0.
            // Split this server's range among its workers; integer division handles remainders.
            final long workerStart = startInclusive // Calculate this worker's first assigned index.
                    + (endExclusive - startInclusive) * i / threadCount;
            final long workerEnd = startInclusive // Calculate this worker's exclusive end index.
                    + (endExclusive - startInclusive) * (i + 1) / threadCount;
            if (SHOW_WORKER_RANGES) { // Print ranges only when the server was started in demo mode.
                System.out.println(serverId + " worker-" + workerId
                        + " assigned indexes [" + workerStart + ", " + workerEnd + ")");
            }
            Thread worker = new Thread(() -> { // Create a thread that checks this worker's range.
                try {
                    runRange(workerStart, workerEnd, targetHash.toLowerCase(), // Check candidates in this range.
                            passwordLength, serverId, workerId, cancelRequested,
                            match, candidatesChecked);
                } catch (RuntimeException e) {
                    // Propagate worker failures to the server so it reports
                    // FAILED instead of incorrectly reporting EXHAUSTED.
                    workerFailure.compareAndSet(null, e);
                }
            },
                    serverId + "-worker-" + workerId);
            workers.add(worker); // Keep this thread so it can be started below.
        }

        // Start all workers before waiting, so their searches run at the same time.
        for (Thread worker : workers) worker.start();
        // Wait for every local worker so the final counters and status are complete.
        for (Thread worker : workers) worker.join();

        if (workerFailure.get() != null) { // Do not report a normal result after a worker error.
            throw new IllegalStateException("A local search worker failed.", workerFailure.get());
        }

        long elapsed = System.nanoTime() - startedAt; // Stop the local timer after all workers finish.
        // A match takes priority; otherwise report cancellation or full range exhaustion.
        Match found = match.get();
        Status status = found != null ? Status.FOUND // A found password takes priority.
                : cancelRequested.get() ? Status.CANCELLED : Status.EXHAUSTED;
        return new Result(status, found == null ? null : found.password,
                serverId, found == null ? -1 : found.workerId,
                found == null ? -1L : found.threadId,
                candidatesChecked.sum(), elapsed);
    }

    public static long calculateTotalCombinations(int passwordLength) {
        if (passwordLength < 2 || passwordLength > 6) { // Reject unsupported password lengths.
            throw new IllegalArgumentException("Password length must be between 2 and 6.");
        }
        // The number of candidates is 95 multiplied by itself once per character.
        long total = 1; // Start with one possible combination.
        for (int i = 0; i < passwordLength; i++) total *= CHAR_COUNT; // Multiply by 95 choices per position.
        return total; // Return how many candidate indexes exist.
    }

    public static String passwordFromIndex(long index, int passwordLength) {
        long total = calculateTotalCombinations(passwordLength); // Get the upper limit for valid indexes.
        if (index < 0 || index >= total) { // Reject indexes outside the candidate space.
            throw new IllegalArgumentException("Index is outside the password space.");
        }
        // This uses the same right-to-left base-95 conversion as Assignment 1.
        char[] password = new char[passwordLength];
        for (int i = passwordLength - 1; i >= 0; i--) {
            password[i] = (char) (CHAR_START + index % CHAR_COUNT); // Map a base-95 digit to a character.
            index /= CHAR_COUNT; // Shift to the next digit for the preceding character.
        }
        return new String(password); // Join the characters to form this candidate password.
    }

    private static void runRange(long start, long end, String targetHash,
                                 int passwordLength, String serverId,
                                 int workerId, AtomicBoolean cancelRequested,
                                 AtomicReference<Match> match,
                                 LongAdder candidatesChecked) {
        // Each worker owns its digest because MessageDigest is not shared between threads.
        final MessageDigest digest;
        try {
            digest = MessageDigest.getInstance("MD5"); // Give this worker its own MD5 calculator.
        } catch (NoSuchAlgorithmException e) {
            // MD5 is required by the Java runtime; communicate an unexpected
            // local failure by interrupting the worker thread.
            Thread.currentThread().interrupt();
            throw new IllegalStateException("MD5 algorithm is unavailable.", e);
        }

        // Check candidates until this worker's range ends, a match appears, or cancellation is requested.
        for (long index = start; index < end; index++) {
            if (cancelRequested.get() || match.get() != null // Stop when a cancel or match is visible.
                    || Thread.currentThread().isInterrupted()) return;

            String candidate = passwordFromIndex(index, passwordLength); // Convert the index into a candidate.
            byte[] bytes = digest.digest(candidate.getBytes(StandardCharsets.UTF_8)); // Hash its UTF-8 bytes.
            candidatesChecked.increment(); // Count this candidate after calculating its hash.
            if (java.util.HexFormat.of().formatHex(bytes).equals(targetHash)) { // Compare against the target.
                match.compareAndSet(null, new Match(candidate, workerId, // Store the first match found.
                        Thread.currentThread().threadId()));
                return;
            }
        }
    }

    private static void validate(long start, long end, String hash, int length,
                                 int threads, String serverId,
                                 AtomicBoolean cancelRequested) {
        // Reject invalid ranges and settings before creating any worker threads.
        if (start < 0 || end < start) { // The range must be ordered and cannot start below zero.
            throw new IllegalArgumentException("Invalid search range.");
        }
        if (hash == null || !hash.matches("(?i)[0-9a-f]{32}")) { // Require a valid 32-character MD5 value.
            throw new IllegalArgumentException("Target must be a 32-character MD5 hash.");
        }
        calculateTotalCombinations(length); // Also checks that the length is supported.
        if (threads < 1 || threads > 10) { // Enforce the supported worker-count limit.
            throw new IllegalArgumentException("Thread count must be between 1 and 10.");
        }
        if (serverId == null || serverId.trim().isEmpty()) { // Require a name for this server.
            throw new IllegalArgumentException("Server ID is required.");
        }
        if (cancelRequested == null) { // Workers need a shared signal they can check for cancellation.
            throw new IllegalArgumentException("Cancellation flag is required.");
        }
    }

    private static final class Match {
        final String password; // Candidate whose hash matched.
        final int workerId; // Local worker number that found it.
        final long threadId; // Java thread ID that found it.

        Match(String password, int workerId, long threadId) {
            this.password = password; // Save the matching candidate.
            this.workerId = workerId; // Save which worker found the candidate.
            this.threadId = threadId; // Save its Java thread ID for the final report.
        }
    }
}
