import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.atomic.LongAdder;

/**
 * Search implementation shared by the standalone program and RMI servers.
 * The search range is start-inclusive and end-exclusive in the same base-95
 * ordering used by MD5Search.
 */
public final class SearchEngine {
    public static final int CHAR_START = 32;
    public static final int CHAR_COUNT = 95;

    private SearchEngine() { }

    public enum Status {
        FOUND,
        EXHAUSTED,
        CANCELLED
    }

    /** Result for one local server's assigned range. */
    public static final class Result {
        public final Status status;
        public final String password;
        public final String serverId;
        public final int workerId;
        public final long candidatesChecked;
        public final long processingNanos;

        private Result(Status status, String password, String serverId,
                       int workerId, long candidatesChecked,
                       long processingNanos) {
            this.status = status;
            this.password = password;
            this.serverId = serverId;
            this.workerId = workerId;
            this.candidatesChecked = candidatesChecked;
            this.processingNanos = processingNanos;
        }
    }

    /**
     * Searches a caller-assigned subrange using the requested local thread
     * count. A caller can set cancelRequested when another server finds a
     * match or when a timeout/failure policy requires stopping this task.
     */
    public static Result search(long startInclusive, long endExclusive,
                                String targetHash, int passwordLength,
                                int threadCount, String serverId,
                                AtomicBoolean cancelRequested)
            throws InterruptedException {
        validate(startInclusive, endExclusive, targetHash, passwordLength,
                 threadCount, serverId, cancelRequested);

        long total = calculateTotalCombinations(passwordLength);
        if (endExclusive > total) {
            throw new IllegalArgumentException("Search range exceeds the password space.");
        }

        long startedAt = System.nanoTime();
        AtomicReference<Match> match = new AtomicReference<>();
        LongAdder candidatesChecked = new LongAdder();
        List<Thread> workers = new ArrayList<>();

        for (int i = 0; i < threadCount; i++) {
            final int workerId = i + 1;
            final long workerStart = startInclusive
                    + (endExclusive - startInclusive) * i / threadCount;
            final long workerEnd = startInclusive
                    + (endExclusive - startInclusive) * (i + 1) / threadCount;
            Thread worker = new Thread(() -> runRange(
                    workerStart, workerEnd, targetHash.toLowerCase(),
                    passwordLength, serverId, workerId, cancelRequested,
                    match, candidatesChecked),
                    serverId + "-worker-" + workerId);
            workers.add(worker);
        }

        for (Thread worker : workers) worker.start();
        for (Thread worker : workers) worker.join();

        long elapsed = System.nanoTime() - startedAt;
        Match found = match.get();
        Status status = found != null ? Status.FOUND
                : cancelRequested.get() ? Status.CANCELLED : Status.EXHAUSTED;
        return new Result(status, found == null ? null : found.password,
                serverId, found == null ? -1 : found.workerId,
                candidatesChecked.sum(), elapsed);
    }

    public static long calculateTotalCombinations(int passwordLength) {
        if (passwordLength < 2 || passwordLength > 6) {
            throw new IllegalArgumentException("Password length must be between 2 and 6.");
        }
        long total = 1;
        for (int i = 0; i < passwordLength; i++) total *= CHAR_COUNT;
        return total;
    }

    public static String passwordFromIndex(long index, int passwordLength) {
        long total = calculateTotalCombinations(passwordLength);
        if (index < 0 || index >= total) {
            throw new IllegalArgumentException("Index is outside the password space.");
        }
        char[] password = new char[passwordLength];
        for (int i = passwordLength - 1; i >= 0; i--) {
            password[i] = (char) (CHAR_START + index % CHAR_COUNT);
            index /= CHAR_COUNT;
        }
        return new String(password);
    }

    private static void runRange(long start, long end, String targetHash,
                                 int passwordLength, String serverId,
                                 int workerId, AtomicBoolean cancelRequested,
                                 AtomicReference<Match> match,
                                 LongAdder candidatesChecked) {
        final MessageDigest digest;
        try {
            digest = MessageDigest.getInstance("MD5");
        } catch (NoSuchAlgorithmException e) {
            // MD5 is required by the Java runtime; communicate an unexpected
            // local failure by interrupting the worker thread.
            Thread.currentThread().interrupt();
            throw new IllegalStateException("MD5 algorithm is unavailable.", e);
        }

        for (long index = start; index < end; index++) {
            if (cancelRequested.get() || match.get() != null
                    || Thread.currentThread().isInterrupted()) return;

            String candidate = passwordFromIndex(index, passwordLength);
            byte[] bytes = digest.digest(candidate.getBytes(StandardCharsets.UTF_8));
            candidatesChecked.increment();
            if (java.util.HexFormat.of().formatHex(bytes).equals(targetHash)) {
                match.compareAndSet(null, new Match(candidate, workerId));
                return;
            }
        }
    }

    private static void validate(long start, long end, String hash, int length,
                                 int threads, String serverId,
                                 AtomicBoolean cancelRequested) {
        if (start < 0 || end < start) {
            throw new IllegalArgumentException("Invalid search range.");
        }
        if (hash == null || !hash.matches("(?i)[0-9a-f]{32}")) {
            throw new IllegalArgumentException("Target must be a 32-character MD5 hash.");
        }
        calculateTotalCombinations(length);
        if (threads < 1 || threads > 10) {
            throw new IllegalArgumentException("Thread count must be between 1 and 10.");
        }
        if (serverId == null || serverId.trim().isEmpty()) {
            throw new IllegalArgumentException("Server ID is required.");
        }
        if (cancelRequested == null) {
            throw new IllegalArgumentException("Cancellation flag is required.");
        }
    }

    private static final class Match {
        final String password;
        final int workerId;

        Match(String password, int workerId) {
            this.password = password;
            this.workerId = workerId;
        }
    }
}
