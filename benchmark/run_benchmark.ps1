# Purpose: Consolidated distributed RMI benchmark for Assignment 2 (B.3, B.4, B.6, B.7, B.8).
# Compatible with Windows PowerShell 5.1 and PowerShell 7+ (pure ASCII).
#
# IMPORTANT:
#   Start the required SearchServer JVM process(es) BEFORE running this script, and
#   keep them running throughout warm-up and measured runs. This script starts only
#   the DistributedMD5Search client process.
#
# Quick examples (run from project root):
#   powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B -QuickTest
#   powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B -TimeoutMillis 5000 -WarmupRuns 0 -Repetitions 1 -ThreadCounts 10
#   powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config A -SameHardwareAsA1
#   powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config B
#   powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -Config C -Server1 192.168.1.25:1099 -Server2 192.168.1.26:1099
#   powershell -ExecutionPolicy Bypass -File .\benchmark\run_benchmark.ps1 -MergeOnly


# ------------------------------------------------------------
# Command-line parameters
# ------------------------------------------------------------
[CmdletBinding()]
param(
    [ValidateSet('A', 'B', 'C')]
    [string]$Config = 'A',

    # Required only for Config C. Accepts "host:port" or "host" (defaults to port 1099).
    [string]$Server1 = '',
    [string]$Server2 = '',

    # Optional path to Assignment 1 raw CSV (for T1 and Ta(N) means).
    # If omitted, checks benchmark\results\A1\a1_performance_runs.csv.
    [string]$BaselineCsv = '',

    # Explicitly confirm that Config A ran on hardware equivalent to Assignment 1.
    # Observed architecture overhead Td(1,N) - Ta(N) is ONLY calculated when this is set.
    [switch]$SameHardwareAsA1,

    # Number of measured repetitions per (length, threadCount) configuration.
    # B.7 requires at least 3 for official runs; 1 is allowed for timeout demos.
    [ValidateRange(1, 50)]
    [int]$Repetitions = 3,

    # JVM warm-up settings (labeled WARMUP and excluded from statistics).
    [ValidateRange(0, 10)]
    [int]$WarmupRuns = 1,

    # PerLength: warm up once per password length (fast, recommended).
    # PerConfig: warm up before every (length, threadCount) configuration.
    # Once:      warm up once at the start of the script invocation.
    [ValidateSet('PerLength', 'PerConfig', 'Once')]
    [string]$WarmupMode = 'PerLength',

    # Optional thread count to use during PerLength/Once warm-up (0 = auto-pick).
    [ValidateRange(0, 10)]
    [int]$WarmupThreads = 0,

    # Optional override for password lengths (default: compulsory 4 and 5).
    [int[]]$PasswordLengths = @(),

    # Optional override for threads per server (e.g. -ThreadCounts 1,2,4).
    # Default per B.6: Config A = 1,2,4,6,8,10; Config B/C = 1,2,3,4,5,6,8,10.
    [string[]]$ThreadCounts = @(),

    # Optional overall timeout override in ms (for timeout demos ONLY, e.g. 5000).
    # Leave at 0 for real performance measurements (uses Java's 30-minute default).
    [ValidateRange(0, 86400000)]
    [int64]$TimeoutMillis = 0,

    # Fast functional test using the 2-char hash (saved under benchmark\quicktest_output\).
    [switch]$QuickTest,

    # Merge all timestamped CSVs in <OutputDir>\results\ into master CSVs without running Java.
    [switch]$MergeOnly,

    # Force recompilation of Java source files even if .class files are up to date.
    [switch]$ForceCompile,

    # Optional custom output directory (defaults to benchmark\, or isolated subdir for tests/demos).
    [string]$OutputDir = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$InvCulture = [System.Globalization.CultureInfo]::InvariantCulture

# ============================================================
# SECTION 1: CONSTANTS AND SCHEMAS
# ============================================================

# Folder layout: <project>\benchmark\run_benchmark.ps1 and <project>\src\*.java
$ScriptRoot = $PSScriptRoot
$ProjectRoot = Split-Path $ScriptRoot -Parent
$SrcDir = Join-Path $ProjectRoot 'src'

$AssignedHashes = @{
    2 = '67ef9f5f1d2cadd61620914ed32a2a19'
    3 = 'cd7cca56f9d4a7d61c1430ea0364e43c'
    4 = '6a3b3c12eb8c8ca1e51cc3e32855e9c0'
    5 = '9031d22f97fae8eef8a331c11bae5ba4'
    6 = 'cf577eae44eba7576499860c74ee45be'
}

# Column order of the per-run CSV (one row per client execution, WARMUP and MEASURED).
$RunCsvColumns = @(
    'SessionId',
    'Timestamp',
    'Config',
    'RunType',
    'ExperimentTags',
    'Hash',
    'PasswordLength',
    'TotalCombinations',
    'Servers',
    'ThreadsPerServer',
    'TotalThreads',
    'Repetition',
    'ExitCode',
    'ClientStatus',
    'MeasurementStatus',
    'IsSuccess',
    'PasswordHashVerified',
    'Password',
    'FoundServer',
    'FoundThreadId',
    'FoundWorker',
    'EndToEndTimeSeconds',
    'ResultLatencySeconds',
    'CancellationAckSeconds',
    'CancellationAckStatus',
    'CancellationAcknowledged',
    'TotalCandidates',
    'ThroughputCandidatesPerSec',
    'AllServersCompleted',
    'AllRangesValid',
    'RangeValidationError',
    'AllCountsAvailable',
    'AllProcessingAvailable',
    'Server1Endpoint',
    'Server1Range',
    'Server1RangeSize',
    'Server1Status',
    'Server1Candidates',
    'Server1ProcessingSeconds',
    'Server1Error',
    'Server2Endpoint',
    'Server2Range',
    'Server2RangeSize',
    'Server2Status',
    'Server2Candidates',
    'Server2ProcessingSeconds',
    'Server2Error',
    'FailureDetail',
    'TimeoutMillisOverride',
    'SameHardwareConfirmed',
    'LogFile'
)

# Column order of the per-server CSV (one row per server per client execution).
$ServerCsvColumns = @(
    'SessionId',
    'Timestamp',
    'Config',
    'RunType',
    'ExperimentTags',
    'Hash',
    'PasswordLength',
    'Servers',
    'ThreadsPerServer',
    'TotalThreads',
    'Repetition',
    'ServerId',
    'Host',
    'RegistryPort',
    'AssignedRange',
    'AssignedRangeStart',
    'AssignedRangeEndExclusive',
    'AssignedRangeSize',
    'ServerStatus',
    'FindingThreadId',
    'FindingWorker',
    'CandidatesChecked',
    'ProcessingTimeSeconds',
    'ErrorMessage',
    'ClientStatus',
    'MeasurementStatus',
    'LogFile'
)

# Column order of the summary CSV (one row per configuration, built from SUCCESS runs only).
$SummaryCsvColumns = @(
    'Config',
    'ExperimentTags',
    'PasswordLength',
    'Hash',
    'Servers',
    'ThreadsPerServer',
    'TotalThreads',
    'MeasuredRuns',
    'SuccessfulRuns',
    'UnsuccessfulRuns',
    'EndToEndMeanSeconds',
    'EndToEndStdDevSeconds',
    'EndToEndMinSeconds',
    'EndToEndMaxSeconds',
    'StdDevMethod',
    'A1SingleThreadMeanT1',
    'A1SameThreadMeanTaN',
    'OverallSpeedup',
    'ThreadEfficiencyPercent',
    'ObservedOverheadSeconds',
    'ObservedOverheadPercent',
    'SameHardwareConfirmed',
    'OverheadNote',
    'MeanTotalCandidates',
    'MeanRunThroughputCandidatesPerSec',
    'PooledThroughputCandidatesPerSec',
    'Server1AssignedRangeSize',
    'Server1MeanCandidates',
    'Server1MeanProcessingSeconds',
    'Server2AssignedRangeSize',
    'Server2MeanCandidates',
    'Server2MeanProcessingSeconds',
    'ResultLatencyMeanSeconds',
    'ResultLatencyStdDevSeconds',
    'MeanCancelAckSeconds',
    'CancelAckStdDevSeconds',
    'ThroughputTimeBasis',
    'ResultLatencyNote',
    'CancelAckNote',
    'TimingBoundaryNote'
)

# Column order of the Assignment 1 baseline summary CSV.
$BaselineSummaryColumns = @(
    'PasswordLength',
    'Threads',
    'RunCount',
    'MeanExecutionTimeSeconds',
    'SampleStdDevSeconds',
    'Statistic'
)

# Fixed text notes copied into every summary row so the CSV documents its own timing boundaries.
$ThroughputBasisNote = 'End-to-end time through termination (aligned with counts incl. cancellation work)'
$ResultLatencyBasisNote = 'Coordinator timer from first startSearch RMI call until FOUND is detected via 200ms polling'
$CancelAckBasisNote = 'Coordinator timer starts when match is detected via 200ms polling and ends on final server acknowledgements'
$TimingBoundaryNote = 'Coordinator timer starts right before first startSearch RMI call (excludes partitioning and RMI lookup) and ends after final responses'

# ============================================================
# SECTION 2: HELPER FUNCTIONS
# ============================================================

# Total number of candidate passwords for a given length: 95 ^ Length
# (95 printable ASCII characters per position, same as the Java code).
function Get-TotalCombinations {
    param([int]$Length)
    [int64]$total = 1
    for ($i = 0; $i -lt $Length; $i++) {
        $total *= 95
    }
    return $total
}

# Verifies that the server ranges printed by the client cover [0, TotalCombinations)
# completely, with no gaps and no overlaps (B.2 requirement).
# Returns @{ Valid = $true/$false; Error = 'reason' }.
function Test-PartitionCoverage {
    param(
        [hashtable]$RangeInfo,
        [int]$ServerCount,
        [int64]$TotalCombinations,
        [string[]]$ParseErrors
    )
     # Any problem found while parsing the range lines already makes the partition invalid.
    if ($null -ne $ParseErrors -and $ParseErrors.Count -gt 0) {
        return @{ Valid = $false; Error = ($ParseErrors -join '; ') }
    }
    # Step 1: collect and sanity-check each server's [start, end) range.
    $items = New-Object System.Collections.Generic.List[object]
    for ($si = 1; $si -le $ServerCount; $si++) {
        $sid = "server-$si"
        if (-not $RangeInfo.ContainsKey($sid)) {
            return @{ Valid = $false; Error = "Missing assigned range for $sid" }
        }
        $ri = $RangeInfo[$sid]
        $startVal = Try-ParseInt64 $ri.RangeStart
        $endVal = Try-ParseInt64 $ri.RangeEnd
        if ($null -eq $startVal -or $null -eq $endVal) {
            return @{ Valid = $false; Error = "Unparseable range bounds for $sid" }
        }
        if ($startVal -lt 0) {
            return @{ Valid = $false; Error = "Negative range start for ${sid}: [$startVal, $endVal)" }
        }
        if ($endVal -le $startVal) {
            return @{ Valid = $false; Error = "Empty or reversed range for ${sid}: [$startVal, $endVal)" }
        }
        $items.Add([PSCustomObject]@{ ServerId = $sid; Start = $startVal; End = $endVal })
    }
    # Step 2: sort by start index and walk through. Each range must start exactly where
    # the previous one ended (start < expected = overlap, start > expected = gap).
    $sorted = @($items.ToArray() | Sort-Object Start, End)
    [int64]$expectedStart = 0
    foreach ($it in $sorted) {
        if ($it.Start -lt $expectedStart) {
            return @{ Valid = $false; Error = "Overlapping range at $($it.ServerId): start $($it.Start) < expected $expectedStart" }
        }
        if ($it.Start -gt $expectedStart) {
            return @{ Valid = $false; Error = "Gap in range before $($it.ServerId): start $($it.Start) > expected $expectedStart" }
        }
        $expectedStart = $it.End
    }
    # Step 3: the last range must end exactly at the total number of combinations.
    if ($expectedStart -ne $TotalCombinations) {
        return @{ Valid = $false; Error = "Incomplete coverage: ended at $expectedStart != total combinations $TotalCombinations" }
    }
    return @{ Valid = $true; Error = '' }
}

# Labels a run with the experiment(s) it belongs to (B.6):
# Verification = 2/3-char cases, Extended = 6-char case,
# Exp1 = increasing resources, Exp2 = equal total thread count comparison.
function Get-ExperimentTags {
    param(
        [string]$Cfg,
        [int]$Threads,
        [int]$Length
    )
    if ($Length -eq 2 -or $Length -eq 3) { return 'Verification' }
    if ($Length -eq 6) { return 'Extended' }
    # Config A (one server): Exp2 needs 1x2, 1x4, 1x6, 1x8, 1x10.
    if ($Cfg -eq 'A') {
        if ($Threads -eq 1) { return 'Exp1' }
        if (@(2, 4, 6, 8, 10) -contains $Threads) { return 'Exp1;Exp2' }
        return 'Custom'
    }
    # Config B/C (two servers): Exp1 uses 1,2,4,6,8,10; Exp2 uses 2x1..2x5 (here 1..5).
    $inExp1 = @(1, 2, 4, 6, 8, 10) -contains $Threads
    $inExp2 = @(1, 2, 3, 4, 5) -contains $Threads
    if ($inExp1 -and $inExp2) { return 'Exp1;Exp2' }
    if ($inExp1) { return 'Exp1' }
    if ($inExp2) { return 'Exp2' }
    return 'Custom'
}

# Converts a number (or numeric text) to a string with a fixed number of decimals.
# Returns 'N/A' when the value is missing, NaN or infinite.
function Format-Decimal {
    param(
        $Value,
        [string]$Format = 'F9'
    )
    if ($null -eq $Value) { return 'N/A' }
    $d = 0.0
    if ($Value -is [double] -or $Value -is [float] -or $Value -is [decimal] -or $Value -is [int] -or $Value -is [int64]) {
        $d = [double]$Value
    } else {
        if (-not [double]::TryParse("$Value", [System.Globalization.NumberStyles]::Float, $InvCulture, [ref]$d)) {
            return 'N/A'
        }
    }
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return 'N/A' }
    return $d.ToString($Format, $InvCulture)
}

# Safe text: double conversion. Returns $null for empty text, 'N/A' or invalid numbers.
function Try-ParseDouble {
    param($Text)
    if ($null -eq $Text) { return $null }
    $s = "$Text".Trim()
    if ($s -eq '' -or $s -eq 'N/A') { return $null }
    $val = 0.0
    if ([double]::TryParse($s, [System.Globalization.NumberStyles]::Float, $InvCulture, [ref]$val)) {
        return $val
    }
    return $null
}

# Safe text: int64 conversion. Returns $null for empty text, 'N/A' or invalid numbers.
function Try-ParseInt64 {
    param($Text)
    if ($null -eq $Text) { return $null }
    $s = "$Text".Trim()
    if ($s -eq '' -or $s -eq 'N/A') { return $null }
    [int64]$val = 0
    if ([int64]::TryParse($s, [System.Globalization.NumberStyles]::Integer, $InvCulture, [ref]$val)) {
        return $val
    }
    return $null
}

# Arithmetic mean. Returns $null for an empty list.
function Get-Mean {
    param([double[]]$Values)
    if ($null -eq $Values -or $Values.Count -eq 0) { return $null }
    $sum = 0.0
    foreach ($v in $Values) { $sum += $v }
    return ($sum / $Values.Count)
}

# Sample standard deviation (divides by n-1). Needs at least 2 values, otherwise $null.
function Get-SampleStdDev {
    param([double[]]$Values)
    if ($null -eq $Values -or $Values.Count -lt 2) { return $null }
    $mean = Get-Mean -Values $Values
    $sumSq = 0.0
    foreach ($v in $Values) {
        $diff = $v - $mean
        $sumSq += ($diff * $diff)
    }
    return [math]::Sqrt($sumSq / ($Values.Count - 1))
}

# Computes the MD5 of a text (lowercase hex). Used to double-check that the password
# printed by the client really hashes to the assigned hash.
function Get-Md5Hex {
    param([string]$Text)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
        $hashBytes = $md5.ComputeHash($bytes)
        return ([BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant())
    } finally {
        $md5.Dispose()
    }
}

# Flattens multi-line text into one line (line breaks become ' | ') and truncates it,
# so error messages fit in a single CSV cell.
function ConvertTo-SingleLine {
    param([string]$Text, [int]$MaxLen = 300)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $flat = ($Text -replace '[\r\n]+', ' | ').Trim()
    if ($flat.Length -gt $MaxLen) {
        return $flat.Substring(0, $MaxLen) + '...'
    }
    return $flat
}

# Reads a column from a CSV row safely. Returns $Default if the column is missing or null
# (important under StrictMode, where reading a missing property would throw).
function Get-RowProp {
    param(
        [object]$Row,
        [string]$Name,
        [string]$Default = ''
    )
    if ($null -eq $Row) { return $Default }
    $prop = $Row.PSObject.Properties[$Name]
    if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
    return "$($prop.Value)"
}

# Writes rows to a CSV using a fixed column order. If there are no rows, it still writes
# the header line so the file is never empty/headerless. Creates the folder if needed.
function Export-CsvWithHeader {
    param(
        [object[]]$Rows,
        [string[]]$Columns,
        [string]$Path
    )
    $parent = Split-Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    if ($null -ne $Rows -and $Rows.Count -gt 0) {
        $Rows | Select-Object -Property $Columns | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8
    } else {
        ($Columns -join ',') | Set-Content -Path $Path -Encoding UTF8
    }
}

# Splits "host:port" (or "host", or "[ipv6]:port") into Host and Port.
# If no port is given, DefaultPort (1099) is used. Throws on an invalid format.
function Split-HostAndPort {
    param(
        [string]$Endpoint,
        [int]$DefaultPort = 1099
    )
    $raw = $Endpoint.Trim()
    # IPv6 form: [addr]:port
    if ($raw -match '^\[([^\]]+)\]:(\d+)$') {
        return @{ Host = $Matches[1]; Port = [int]$Matches[2]; Normalized = $raw }
    }
    # Normal form: host:port
    if ($raw -match '^([^:\s]+):(\d+)$') {
        return @{ Host = $Matches[1]; Port = [int]$Matches[2]; Normalized = "$($Matches[1]):$($Matches[2])" }
    }
    # Host only: use the default port.
    if ($raw -match '^[^:\s]+$') {
        return @{ Host = $raw; Port = $DefaultPort; Normalized = "${raw}:${DefaultPort}" }
    }
    throw "Invalid server endpoint format: '$Endpoint'. Use host:port (e.g. 192.168.1.25:1099)."
}

# True if the host name is a loopback/local address (not usable for Config C).
function Test-IsLoopbackHost {
    param([string]$HostName)
    $h = $HostName.Trim().ToLowerInvariant()
    return ($h -eq 'localhost' -or $h -eq '127.0.0.1' -or $h -eq '::1' -or $h -eq '0.0.0.0')
}

# Loads the Assignment 1 raw runs CSV and returns a hashtable keyed by "length|threads".
# Each entry holds the mean and sample std dev of the A1 execution time for that case.
# These means are T1 (1 thread) and Ta(N) (N threads) in the B.8 formulas.
function Load-A1Baseline {
    param([string]$Path)
    $map = @{}
    # No baseline file: return an empty map (speedup/overhead will then be N/A).
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) {
        return $map
    }

    # Detect whether the file is comma- or tab-separated (e.g. copied from Excel).
    $headerLine = Get-Content -LiteralPath $Path -TotalCount 1
    if ([string]::IsNullOrWhiteSpace($headerLine)) { return $map }
    $commaCount = ([regex]::Matches($headerLine, ',')).Count
    $tabCount = ([regex]::Matches($headerLine, "`t")).Count
    $delimiter = if ($tabCount -gt $commaCount) { "`t" } else { ',' }

    $rows = @(Import-Csv -LiteralPath $Path -Delimiter $delimiter)
    if ($rows.Count -eq 0) { return $map }

    # Safety checks: refuse to use an A2 output file by mistake, and require the A1 columns.
    $headers = @($rows[0].PSObject.Properties.Name)
    if (($headers -contains 'Config') -or ($headers -contains 'Deployment')) {
        Write-Warning "Skipping '$Path' as A1 baseline because it contains Config/Deployment columns (looks like A2 output)."
        return $map
    }
    foreach ($req in @('PasswordLength', 'Threads', 'ExecutionTimeSeconds')) {
        if (-not ($headers -contains $req)) {
            Write-Warning "Skipping '$Path' as A1 baseline because required column '$req' is missing."
            return $map
        }
    }

    # Group the valid execution times by "length|threads".
    $hasStatus = $headers -contains 'Status'
    $buckets = @{}
    foreach ($r in $rows) {
        # If a Status column exists, only keep FOUND/EXHAUSTED rows (skip failed runs).
        if ($hasStatus) {
            $st = (Get-RowProp $r 'Status').Trim().ToUpperInvariant()
            if ($st -ne '' -and $st -ne 'FOUND' -and $st -ne 'EXHAUSTED') { continue }
        }
        $lenVal = Try-ParseInt64 (Get-RowProp $r 'PasswordLength')
        $thrVal = Try-ParseInt64 (Get-RowProp $r 'Threads')
        $tVal = Try-ParseDouble (Get-RowProp $r 'ExecutionTimeSeconds')
        # Skip rows with unparseable values or non-positive times.
        if ($null -eq $lenVal -or $null -eq $thrVal -or $null -eq $tVal -or $tVal -le 0) {
            continue
        }
        $key = "$lenVal|$thrVal"
        if (-not $buckets.ContainsKey($key)) {
            $buckets[$key] = New-Object System.Collections.Generic.List[double]
        }
        $buckets[$key].Add($tVal)
    }

    # Turn each group into mean / std dev.
    foreach ($k in $buckets.Keys) {
        $parts = $k -split '\|'
        $vals = $buckets[$k].ToArray()
        $map[$k] = [PSCustomObject]@{
            PasswordLength = [int]$parts[0]
            Threads        = [int]$parts[1]
            RunCount       = $vals.Count
            MeanSeconds    = (Get-Mean -Values $vals)
            StdDevSeconds  = (Get-SampleStdDev -Values $vals)
        }
    }
    return $map
}

# ------------------------------------------------------------
# Invoke-DistributedTrial: the core function.
# Runs ONE client execution (java DistributedMD5Search ...), saves its full output to a
# log file, parses the output, classifies the run and returns:
#   RunRow           - one object for the per-run CSV
#   ServerRows       - one object per server for the per-server CSV
#   HasResultLatLine - whether the "Result latency:" line was present
# ------------------------------------------------------------
function Invoke-DistributedTrial {
    param(
        [string]$SessionId,
        [string]$Cfg,
        [string]$RunType,
        [int]$Repetition,
        [string]$TargetHash,
        [int]$PasswordLength,
        [int]$ServerCount,
        [int]$ThreadsPerServer,
        [string[]]$Endpoints,
        [hashtable[]]$DefaultServerMeta,
        [int64]$TimeoutOverrideMs,
        [bool]$SameHwConfirmed,
        [string]$LogsDir
    )

    # ---- Build the java command line ----
    # Format: [-Dtimeout] -cp src DistributedMD5Search <hash> <length> <servers> <threads> [addr...]
    $javaArgs = New-Object System.Collections.Generic.List[string]
    if ($TimeoutOverrideMs -gt 0) {
        $javaArgs.Add("-Dmd5search.timeoutMillis=$TimeoutOverrideMs")
    }
    $javaArgs.Add('-cp')
    $javaArgs.Add('src')
    $javaArgs.Add('DistributedMD5Search')
    $javaArgs.Add($TargetHash)
    $javaArgs.Add("$PasswordLength")
    $javaArgs.Add("$ServerCount")
    $javaArgs.Add("$ThreadsPerServer")
    # Server addresses are only passed for Config C (Endpoints is empty for A and B).
    foreach ($ep in $Endpoints) {
        $javaArgs.Add($ep)
    }

    # ---- Run the client and capture stdout + stderr ----
    # PowerShell 5.1 safe stderr capture: temporarily switch ErrorActionPreference to Continue
    # (otherwise stderr text from java would be turned into a terminating error).
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $exitCode = -999
    $rawLines = @()
    $invokeError = ''
    try {
        $rawLines = @(& java @($javaArgs.ToArray()) 2>&1)
        $exitCode = $LASTEXITCODE
    } catch {
        $invokeError = "Failed to execute java: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prevEAP
    }

    # Join all output lines into one text block and normalise line endings to "\n".
    $rawOutput = ($rawLines | ForEach-Object { "$_" }) -join "`n"
    if ($invokeError -ne '') {
        if ($rawOutput -ne '') { $rawOutput += "`n" }
        $rawOutput += $invokeError
    }
    $output = ($rawOutput -replace "\r\n", "`n") -replace "\r", "`n"

    # ---- Save the full client output to a per-run log file ----
    $timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $safeRunType = $RunType.ToLowerInvariant()
    $logFileName = "{0}_{1}_{2}ch_N{3}_{4}_r{5}.txt" -f $SessionId, $Cfg, $PasswordLength, $ThreadsPerServer, $safeRunType, $Repetition
    $logPath = Join-Path $LogsDir $logFileName
    Set-Content -LiteralPath $logPath -Value $output -Encoding UTF8

    # ---- Parse assigned ranges ----
    # Matches client lines like: "server-1 at localhost:1099 assigned indexes [0, 40725312)"
    # Strict: flag duplicates, unexpected server IDs, and negative bounds.
    $rangeInfo = @{}
    $rangeParseErrors = New-Object System.Collections.Generic.List[string]
    $expectedServerIds = @(for ($si = 1; $si -le $ServerCount; $si++) { "server-$si" })
    $rangeMatches = [regex]::Matches(
        $output,
        '(?m)^(server-\d+)\s+at\s+([^\r\n]+):(\d+)\s+assigned indexes\s+\[(-?\d+),\s*(-?\d+)\)$'
    )
    foreach ($m in $rangeMatches) {
        $sid = $m.Groups[1].Value
        if ($expectedServerIds -notcontains $sid) {
            $rangeParseErrors.Add("Unexpected server ID in range output: $sid")
            continue
        }
        if ($rangeInfo.ContainsKey($sid)) {
            $rangeParseErrors.Add("Duplicate range assignment line for $sid")
            continue
        }
        $startIdx = Try-ParseInt64 $m.Groups[4].Value
        $endIdx = Try-ParseInt64 $m.Groups[5].Value
        # Range size = end - start (the end index is exclusive).
        $sizeVal = if ($null -ne $startIdx -and $null -ne $endIdx -and $endIdx -ge $startIdx) { $endIdx - $startIdx } else { $null }
        $rangeInfo[$sid] = @{
            Host       = $m.Groups[2].Value.Trim()
            Port       = $m.Groups[3].Value
            Endpoint   = "$($m.Groups[2].Value.Trim()):$($m.Groups[3].Value)"
            Range      = "[$($m.Groups[4].Value), $($m.Groups[5].Value))"
            RangeStart = if ($null -ne $startIdx) { "$startIdx" } else { 'N/A' }
            RangeEnd   = if ($null -ne $endIdx) { "$endIdx" } else { 'N/A' }
            RangeSize  = if ($null -ne $sizeVal) { "$sizeVal" } else { 'N/A' }
        }
    }

    # ---- Parse per-server error lines ("server-1 details: ...") ----
    $srvErrors = @{}
    $srvErrMatches = [regex]::Matches($output, '(?m)^(server-\d+)\s+details:\s*([^\r\n]*)$')
    foreach ($m in $srvErrMatches) {
        $srvErrors[$m.Groups[1].Value] = ConvertTo-SingleLine $m.Groups[2].Value 250
    }

    # ---- Parse per-server result lines ----
    # Matches: "server-1: FOUND, threadId=93, worker=1, candidates=55201946, processing=9.539 seconds"
    # (candidates and processing can be N/A if the server failed).
    $srvResults = @{}
    $srvResMatches = [regex]::Matches(
        $output,
        '(?m)^(server-\d+):\s+(RUNNING|FOUND|EXHAUSTED|CANCELLED|FAILED|TIMED_OUT|INCOMPLETE),\s+threadId=(-?\d+),\s+worker=(-?\d+),\s+candidates=(\d+|N/A),\s+processing=(N/A|[0-9]+(?:\.[0-9]+)?\s+seconds)$'
    )
    foreach ($m in $srvResMatches) {
        $sid = $m.Groups[1].Value
        $procRaw = $m.Groups[6].Value
        $procSec = 'N/A'
        if ($procRaw -ne 'N/A') {
            $parsedProc = Try-ParseDouble (($procRaw -replace '\s+seconds$', '').Trim())
            if ($null -ne $parsedProc) {
                $procSec = Format-Decimal $parsedProc 'F9'
            }
        }
        $srvResults[$sid] = @{
            Status     = $m.Groups[2].Value.ToUpperInvariant()
            ThreadId   = $m.Groups[3].Value
            WorkerId   = $m.Groups[4].Value
            Candidates = $m.Groups[5].Value
            Processing = $procSec
        }
    }

    # ---- Parse overall coordinator status and details ----
    $statusMatch = [regex]::Match($output, '(?m)^Status:\s*([A-Z_]+)$')
    $clientStatus = if ($statusMatch.Success) { $statusMatch.Groups[1].Value.ToUpperInvariant() } else { 'NO_STATUS_PARSED' }

    $detailMatch = [regex]::Match($output, '(?m)^Details:\s*([^\r\n]*)$')
    $failureDetail = if ($detailMatch.Success) { ConvertTo-SingleLine $detailMatch.Groups[1].Value 250 } else { '' }
    # If the client printed no status at all (e.g. crash / usage error), keep the raw output as detail.
    if (-not $statusMatch.Success -and $failureDetail -eq '') {
        $failureDetail = ConvertTo-SingleLine $output 250
    }

    # ---- Parse and independently verify the recovered password ----
    # Preserve leading and trailing spaces in recovered password (ASCII 32 is valid!)
    $pwMatch = [regex]::Match($output, '(?m)^Password found: ([^\r\n]*)$')
    $password = if ($pwMatch.Success) { $pwMatch.Groups[1].Value } else { 'N/A' }
    $hashVerified = 'N/A'
    if ($clientStatus -eq 'FOUND') {
        if (-not $pwMatch.Success) {
            $hashVerified = 'false'
            if ($failureDetail -eq '') { $failureDetail = 'Status was FOUND but password line was missing.' }
        } elseif ($password.Length -ne $PasswordLength) {
            $hashVerified = 'false'
            if ($failureDetail -eq '') { $failureDetail = "Recovered password length $($password.Length) != expected $PasswordLength." }
        } else {
            $actualHash = Get-Md5Hex -Text $password
            if ($actualHash -eq $TargetHash.ToLowerInvariant()) {
                $hashVerified = 'true'
            } else {
                $hashVerified = 'false'
                if ($failureDetail -eq '') { $failureDetail = "MD5 mismatch: got $actualHash, expected $($TargetHash.ToLowerInvariant())." }
            }
        }
    }

    # Which server / thread / worker found the password.
    $foundSrvMatch = [regex]::Match($output, '(?m)^Found on server:\s*(server-\d+)$')
    $foundTidMatch = [regex]::Match($output, '(?m)^Found by thread ID:\s*(-?\d+)$')
    $foundWidMatch = [regex]::Match($output, '(?m)^Worker number:\s*(-?\d+)$')

    # ---- Parse the three timing lines printed by the client ----
    # End-to-end time (accepts N/A when no request was submitted).
    $e2eMatch = [regex]::Match($output, '(?m)^End-to-end time:\s*(N/A|[0-9]+(?:\.[0-9]+)?\s*seconds)(?:\s*\([^)\r\n]*\))?$')
    $e2eDouble = $null
    if ($e2eMatch.Success -and $e2eMatch.Groups[1].Value -ne 'N/A') {
        $e2eDouble = Try-ParseDouble (($e2eMatch.Groups[1].Value -replace '\s+seconds$', '').Trim())
    }
    $e2eStr = if ($null -ne $e2eDouble) { Format-Decimal $e2eDouble 'F9' } else { 'N/A' }

    # Result latency (time from first submission until coordinator observed FOUND).
    $resLatMatch = [regex]::Match($output, '(?m)^Result latency:\s*(N/A|[0-9]+(?:\.[0-9]+)?\s*seconds)(?:\s*\([^)\r\n]*\))?$')
    $resLatDouble = $null
    if ($resLatMatch.Success -and $resLatMatch.Groups[1].Value -ne 'N/A') {
        $resLatDouble = Try-ParseDouble (($resLatMatch.Groups[1].Value -replace '\s+seconds$', '').Trim())
    }
    $resLatStr = if ($null -ne $resLatDouble) { Format-Decimal $resLatDouble 'F9' } else { 'N/A' }
    # Remember if the line existed at all (used to warn about an outdated Java client).
    $hasResLatLine = $resLatMatch.Success

    # Cancellation acknowledgement time (termination delay) and whether all servers acknowledged.
    $cancelMatch = [regex]::Match(
        $output,
        '(?m)^Cancellation acknowledgement time:\s*(N/A|[0-9]+(?:\.[0-9]+)?\s*seconds)\s*\(([^)\r\n]+)\)$'
    )
    $cancelSecStr = 'N/A'
    $cancelStatusText = 'N/A'
    $cancelAckBool = 'N/A'
    if ($cancelMatch.Success) {
        $rawCancelVal = $cancelMatch.Groups[1].Value
        $cancelStatusText = $cancelMatch.Groups[2].Value.Trim()
        if ($rawCancelVal -ne 'N/A') {
            $parsedCancel = Try-ParseDouble (($rawCancelVal -replace '\s+seconds$', '').Trim())
            if ($null -ne $parsedCancel) {
                $cancelSecStr = Format-Decimal $parsedCancel 'F9'
            }
        }
        if ($cancelStatusText -eq 'all reachable servers acknowledged') {
            $cancelAckBool = 'true'
        } elseif ($cancelStatusText -eq 'not all reachable servers acknowledged') {
            $cancelAckBool = 'false'
        }
    }

    # ---- Validate partitions and build one record per server ----
    # Verify per-server completeness across ALL configured servers.
    # A server counts as "completed" only if it ended as FOUND, EXHAUSTED or CANCELLED.
    $allowedServerStatuses = @('FOUND', 'EXHAUSTED', 'CANCELLED')
    $totalCombinations = Get-TotalCombinations -Length $PasswordLength
    $rangeCheck = Test-PartitionCoverage -RangeInfo $rangeInfo -ServerCount $ServerCount -TotalCombinations $totalCombinations -ParseErrors ($rangeParseErrors.ToArray())
    $allRangesValid = [bool]$rangeCheck.Valid
    $rangeValidationError = $rangeCheck.Error

    $allServersCompleted = $true
    $allCountsAvailable = $true
    $allProcessingAvailable = $true
    $hasFoundServer = $false
    [int64]$totalCand = 0

    $perServerRecords = New-Object System.Collections.Generic.List[object]
    $srvMap = @{}
    $expTags = Get-ExperimentTags -Cfg $Cfg -Threads $ThreadsPerServer -Length $PasswordLength

    for ($si = 1; $si -le $ServerCount; $si++) {
        $sid = "server-$si"
        $meta = $DefaultServerMeta[$si - 1]
        # If the range line was not printed, fall back to the expected host/port and N/A range.
        $rInfo = if ($rangeInfo.ContainsKey($sid)) { $rangeInfo[$sid] } else {
            @{
                Host       = $meta.Host
                Port       = "$($meta.Port)"
                Endpoint   = "$($meta.Host):$($meta.Port)"
                Range      = 'N/A'
                RangeStart = 'N/A'
                RangeEnd   = 'N/A'
                RangeSize  = 'N/A'
            }
        }
        # If the server result line is missing, mark it NO_FINAL_RESPONSE with N/A measurements.
        $sRes = if ($srvResults.ContainsKey($sid)) { $srvResults[$sid] } else {
            @{
                Status     = 'NO_FINAL_RESPONSE'
                ThreadId   = 'N/A'
                WorkerId   = 'N/A'
                Candidates = 'N/A'
                Processing = 'N/A'
            }
        }
        $sErr = if ($srvErrors.ContainsKey($sid)) { $srvErrors[$sid] } else { '' }

        if ($allowedServerStatuses -notcontains $sRes.Status) { $allServersCompleted = $false }
        if ($sRes.Status -eq 'FOUND') { $hasFoundServer = $true }
        # Full coverage, ordering, non-overlap and uneven split verified by Test-PartitionCoverage.

        # Add up candidate counts across servers; N/A means the total is unavailable.
        $cVal = Try-ParseInt64 $sRes.Candidates
        if ($null -eq $cVal) {
            $allCountsAvailable = $false
        } else {
            $totalCand += $cVal
        }
        if ($null -eq (Try-ParseDouble $sRes.Processing)) {
            $allProcessingAvailable = $false
        }

        # Keep this server's values for the wide per-run row (Server1*/Server2* columns).
        $srvMap[$sid] = @{
            Endpoint   = $rInfo.Endpoint
            Range      = $rInfo.Range
            RangeSize  = $rInfo.RangeSize
            Status     = $sRes.Status
            Candidates = $sRes.Candidates
            Processing = $sRes.Processing
            Error      = $sErr
        }

        # One row for the per-server CSV (MeasurementStatus is filled in after classification below).
        $perServerRecords.Add([PSCustomObject]@{
            SessionId                 = $SessionId
            Timestamp                 = $timestamp
            Config                    = $Cfg
            RunType                   = $RunType
            ExperimentTags            = $expTags
            Hash                      = $TargetHash.ToLowerInvariant()
            PasswordLength            = $PasswordLength
            Servers                   = $ServerCount
            ThreadsPerServer          = $ThreadsPerServer
            TotalThreads              = ($ServerCount * $ThreadsPerServer)
            Repetition                = $Repetition
            ServerId                  = $sid
            Host                      = $rInfo.Host
            RegistryPort              = $rInfo.Port
            AssignedRange             = $rInfo.Range
            AssignedRangeStart        = $rInfo.RangeStart
            AssignedRangeEndExclusive = $rInfo.RangeEnd
            AssignedRangeSize         = $rInfo.RangeSize
            ServerStatus              = $sRes.Status
            FindingThreadId           = $sRes.ThreadId
            FindingWorker             = $sRes.WorkerId
            CandidatesChecked         = $sRes.Candidates
            ProcessingTimeSeconds     = $sRes.Processing
            ErrorMessage              = $sErr
            ClientStatus              = $clientStatus
            MeasurementStatus         = 'PENDING'
            LogFile                   = $logPath
        })
    }

    # Total candidates is only reported if every server gave a count.
    $totalCandStr = if ($allCountsAvailable) { "$totalCand" } else { 'N/A' }

    # ---- Classify the run (decides whether it counts as a successful measurement) ----
    # Strict measurement classification:
    # - EXHAUSTED on known coursework hashes is COMPLETED_NO_MATCH (excluded from averages).
    # - FOUND with any failed/missing server or missing counters is PARTIAL_FAILURE (excluded from averages).
    # SUCCESS requires EVERYTHING to be fine: FOUND, verified hash, all servers done,
    # valid partitions, all counts and times available, exit code 0 and a positive E2E time.
    $measurementStatus = 'FAILED'
    if ($clientStatus -eq 'FOUND' -and $hashVerified -eq 'true' -and $hasFoundServer -and
        $allServersCompleted -and $allRangesValid -and $allCountsAvailable -and
        $allProcessingAvailable -and $exitCode -eq 0 -and $null -ne $e2eDouble -and $e2eDouble -gt 0) {
        $measurementStatus = 'SUCCESS'
    } elseif ($clientStatus -eq 'FOUND' -and $hashVerified -eq 'false') {
        # Client said FOUND but the password does not hash to the target.
        $measurementStatus = 'INVALID_RECOVERED_PASSWORD'
    } elseif ($clientStatus -eq 'FOUND' -and -not $allRangesValid) {
        # Server ranges had a gap or overlap.
        $measurementStatus = 'INVALID_PARTITION'
        if ($failureDetail -eq '') {
            $failureDetail = "Partition validation failed: $rangeValidationError"
        }
    } elseif ($clientStatus -eq 'FOUND' -and (
        -not $hasFoundServer -or -not $allServersCompleted -or
        -not $allCountsAvailable -or -not $allProcessingAvailable)) {
        # Password found, but some server failed or did not report its numbers.
        $measurementStatus = 'PARTIAL_FAILURE'
        if ($failureDetail -eq '') {
            $failureDetail = 'Client reported FOUND, but one or more servers failed or missed final measurements.'
        }
    } elseif ($clientStatus -eq 'EXHAUSTED') {
        # Whole space searched without a match; impossible for the assigned hashes.
        $measurementStatus = 'COMPLETED_NO_MATCH'
        if ($failureDetail -eq '') {
            $failureDetail = 'Search exhausted without recovering the assigned test password.'
        }
    } elseif ($clientStatus -eq 'INCOMPLETE' -or $clientStatus -eq 'TIMED_OUT') {
        # Server failure or timeout (not reported as "not found").
        $measurementStatus = 'INCOMPLETE'
    } elseif ($clientStatus -eq 'NO_STATUS_PARSED') {
        # No "Status:" line in the output: java crashed or the output format changed.
        $measurementStatus = 'PARSE_OR_PROCESS_ERROR'
    }
    if ($measurementStatus -ne 'SUCCESS' -and $failureDetail -eq '' -and $exitCode -ne 0) {
        $failureDetail = "Java process exit code: $exitCode"
    }

    # Copy the final classification into every per-server record.
    foreach ($sr in $perServerRecords) {
        $sr.MeasurementStatus = $measurementStatus
    }

    # ---- Throughput (B.8) ----
    # Throughput = total candidates / end-to-end time (time through termination, so it matches
    # the candidate counts that include cancellation work). Only for SUCCESS runs.
    $isSuccess = ($measurementStatus -eq 'SUCCESS')
    $throughputStr = 'N/A'
    if ($isSuccess -and $allCountsAvailable -and $null -ne $e2eDouble -and $e2eDouble -gt 0) {
        $throughputStr = Format-Decimal ($totalCand / $e2eDouble) 'F2'
    }

    # Server 2 columns are N/A when only one server is used (Config A).
    $s1 = $srvMap['server-1']
    $s2 = if ($ServerCount -ge 2) { $srvMap['server-2'] } else {
        @{ Endpoint = 'N/A'; Range = 'N/A'; RangeSize = 'N/A'; Status = 'N/A'; Candidates = 'N/A'; Processing = 'N/A'; Error = '' }
    }

    # ---- Build the wide per-run row (matches $RunCsvColumns) ----
    $runRow = [PSCustomObject]@{
        SessionId                  = $SessionId
        Timestamp                  = $timestamp
        Config                     = $Cfg
        RunType                    = $RunType
        ExperimentTags             = $expTags
        Hash                       = $TargetHash.ToLowerInvariant()
        PasswordLength             = $PasswordLength
        TotalCombinations          = "$totalCombinations"
        Servers                    = $ServerCount
        ThreadsPerServer           = $ThreadsPerServer
        TotalThreads               = ($ServerCount * $ThreadsPerServer)
        Repetition                 = $Repetition
        ExitCode                   = $exitCode
        ClientStatus               = $clientStatus
        MeasurementStatus          = $measurementStatus
        IsSuccess                  = if ($isSuccess) { 'true' } else { 'false' }
        PasswordHashVerified       = $hashVerified
        Password                   = $password
        FoundServer                = if ($foundSrvMatch.Success) { $foundSrvMatch.Groups[1].Value } else { 'N/A' }
        FoundThreadId              = if ($foundTidMatch.Success) { $foundTidMatch.Groups[1].Value } else { 'N/A' }
        FoundWorker                = if ($foundWidMatch.Success) { $foundWidMatch.Groups[1].Value } else { 'N/A' }
        EndToEndTimeSeconds        = $e2eStr
        ResultLatencySeconds       = $resLatStr
        CancellationAckSeconds     = $cancelSecStr
        CancellationAckStatus      = $cancelStatusText
        CancellationAcknowledged   = $cancelAckBool
        TotalCandidates            = $totalCandStr
        ThroughputCandidatesPerSec = $throughputStr
        AllServersCompleted        = if ($allServersCompleted) { 'true' } else { 'false' }
        AllRangesValid             = if ($allRangesValid) { 'true' } else { 'false' }
        RangeValidationError       = $rangeValidationError
        AllCountsAvailable         = if ($allCountsAvailable) { 'true' } else { 'false' }
        AllProcessingAvailable     = if ($allProcessingAvailable) { 'true' } else { 'false' }
        Server1Endpoint            = $s1.Endpoint
        Server1Range               = $s1.Range
        Server1RangeSize           = $s1.RangeSize
        Server1Status              = $s1.Status
        Server1Candidates          = $s1.Candidates
        Server1ProcessingSeconds   = $s1.Processing
        Server1Error               = $s1.Error
        Server2Endpoint            = $s2.Endpoint
        Server2Range               = $s2.Range
        Server2RangeSize           = $s2.RangeSize
        Server2Status              = $s2.Status
        Server2Candidates          = $s2.Candidates
        Server2ProcessingSeconds   = $s2.Processing
        Server2Error               = $s2.Error
        FailureDetail              = $failureDetail
        TimeoutMillisOverride      = if ($TimeoutOverrideMs -gt 0) { "$TimeoutOverrideMs" } else { 'default' }
        SameHardwareConfirmed      = if ($SameHwConfirmed) { 'true' } else { 'false' }
        LogFile                    = $logPath
    }

    return @{
        RunRow           = $runRow
        ServerRows       = $perServerRecords.ToArray()
        HasResultLatLine = $hasResLatLine
    }
}

# ------------------------------------------------------------
# Build-SummaryRows: turns the raw per-run rows into one summary row per configuration.
# Only MEASURED + SUCCESS rows go into the means; failed rows are only counted.
# Also computes speedup, efficiency, observed overhead and throughput (B.8).
# ------------------------------------------------------------
function Build-SummaryRows {
    param(
        [object[]]$RunRows,
        [hashtable]$BaselineMap
    )
    # WARMUP rows are dropped here, so warm-up never affects the statistics.
    $measuredRows = @($RunRows | Where-Object { (Get-RowProp $_ 'RunType').ToUpperInvariant() -eq 'MEASURED' })
    $summaryList = New-Object System.Collections.Generic.List[object]

    # Group rows with the same Config / length / hash / servers / threads.
    $groups = @($measuredRows | Group-Object -Property {
        "$(Get-RowProp $_ 'Config')|$(Get-RowProp $_ 'PasswordLength')|$(Get-RowProp $_ 'Hash')|$(Get-RowProp $_ 'Servers')|$(Get-RowProp $_ 'ThreadsPerServer')|$(Get-RowProp $_ 'TotalThreads')"
    })

    foreach ($g in $groups) {
        $groupRows = @($g.Group)
        $first = $groupRows[0]
        $cfgVal = Get-RowProp $first 'Config'
        $lenVal = [int](Try-ParseInt64 (Get-RowProp $first 'PasswordLength'))
        $srvVal = [int](Try-ParseInt64 (Get-RowProp $first 'Servers'))
        $thrVal = [int](Try-ParseInt64 (Get-RowProp $first 'ThreadsPerServer'))
        $totThr = [int](Try-ParseInt64 (Get-RowProp $first 'TotalThreads'))
        $hashVal = Get-RowProp $first 'Hash'
        $expTags = Get-RowProp $first 'ExperimentTags'

        # Split into successful and unsuccessful runs.
        $succRows = @($groupRows | Where-Object { (Get-RowProp $_ 'MeasurementStatus') -eq 'SUCCESS' })
        $failCount = $groupRows.Count - $succRows.Count

        # Require ALL successful rows in Config A group to have confirmed same hardware as A1.
        $sameHwConfirmed = $false
        if ($cfgVal -eq 'A' -and $srvVal -eq 1 -and $succRows.Count -gt 0) {
            $unconfirmed = @($succRows | Where-Object { (Get-RowProp $_ 'SameHardwareConfirmed').ToLowerInvariant() -ne 'true' })
            $sameHwConfirmed = ($unconfirmed.Count -eq 0)
        }

        # Lists that will collect values from the successful runs only.
        $e2eVals = New-Object System.Collections.Generic.List[double]
        $totCandVals = New-Object System.Collections.Generic.List[double]
        $tputVals = New-Object System.Collections.Generic.List[double]
        $s1CandVals = New-Object System.Collections.Generic.List[double]
        $s1ProcVals = New-Object System.Collections.Generic.List[double]
        $s2CandVals = New-Object System.Collections.Generic.List[double]
        $s2ProcVals = New-Object System.Collections.Generic.List[double]
        $resLatVals = New-Object System.Collections.Generic.List[double]
        $cancelVals = New-Object System.Collections.Generic.List[double]
        # Pooled throughput = sum(candidates) / sum(time) over all successful runs.
        $pooledCandSum = 0.0
        $pooledTimeSum = 0.0
        $pooledCount = 0

        foreach ($r in $succRows) {
            $e = Try-ParseDouble (Get-RowProp $r 'EndToEndTimeSeconds')
            if ($null -ne $e) { $e2eVals.Add($e) }
            $tc = Try-ParseDouble (Get-RowProp $r 'TotalCandidates')
            if ($null -ne $tc) { $totCandVals.Add($tc) }
            if ($null -ne $e -and $null -ne $tc -and $e -gt 0) {
                $pooledCandSum += $tc
                $pooledTimeSum += $e
                $pooledCount++
            }
            $tp = Try-ParseDouble (Get-RowProp $r 'ThroughputCandidatesPerSec')
            if ($null -ne $tp) { $tputVals.Add($tp) }
            $c1 = Try-ParseDouble (Get-RowProp $r 'Server1Candidates')
            if ($null -ne $c1) { $s1CandVals.Add($c1) }
            $p1 = Try-ParseDouble (Get-RowProp $r 'Server1ProcessingSeconds')
            if ($null -ne $p1) { $s1ProcVals.Add($p1) }
            $c2 = Try-ParseDouble (Get-RowProp $r 'Server2Candidates')
            if ($null -ne $c2) { $s2CandVals.Add($c2) }
            $p2 = Try-ParseDouble (Get-RowProp $r 'Server2ProcessingSeconds')
            if ($null -ne $p2) { $s2ProcVals.Add($p2) }
            $rl = Try-ParseDouble (Get-RowProp $r 'ResultLatencySeconds')
            if ($null -ne $rl) { $resLatVals.Add($rl) }
            $ca = Try-ParseDouble (Get-RowProp $r 'CancellationAckSeconds')
            if ($null -ne $ca) { $cancelVals.Add($ca) }
        }

        # Execution time statistics: Td(S,N) mean and sample std dev, plus min/max.
        $meanE2E = Get-Mean -Values ($e2eVals.ToArray())
        $sdE2E = Get-SampleStdDev -Values ($e2eVals.ToArray())
        $minE2E = if ($e2eVals.Count -gt 0) { ($e2eVals | Measure-Object -Minimum).Minimum } else { $null }
        $maxE2E = if ($e2eVals.Count -gt 0) { ($e2eVals | Measure-Object -Maximum).Maximum } else { $null }
        $pooledTput = if ($pooledCount -gt 0 -and $pooledTimeSum -gt 0) { $pooledCandSum / $pooledTimeSum } else { $null }

        # Look up Assignment 1 baselines: T1 (1 thread) and Ta(N) (same thread count N).
        $t1Key = "$lenVal|1"
        $taKey = "$lenVal|$thrVal"
        $t1Val = if ($BaselineMap.ContainsKey($t1Key)) { $BaselineMap[$t1Key].MeanSeconds } else { $null }
        $taVal = if ($BaselineMap.ContainsKey($taKey)) { $BaselineMap[$taKey].MeanSeconds } else { $null }

        # Overall speedup = T1 / Td(S,N);  efficiency = speedup / (S x N) x 100%.
        $speedupVal = $null
        $effVal = $null
        if ($null -ne $t1Val -and $null -ne $meanE2E -and $meanE2E -gt 0) {
            $speedupVal = $t1Val / $meanE2E
            $effVal = ($speedupVal / ($srvVal * $thrVal)) * 100.0
        }

        # Observed architecture overhead strictly gated on Config A + S=1 + Ta(N) + SameHardwareAsA1
        # overhead = Td(1,N) - Ta(N), and percentage = overhead / Ta(N) x 100.
        # The OverheadNote column explains why it is N/A when it is not calculated.
        $ovSec = $null
        $ovPct = $null
        $ovNote = 'N/A (Config A only)'
        if ($cfgVal -eq 'A' -and $srvVal -eq 1) {
            if (-not $sameHwConfirmed) {
                $ovNote = 'Not calculated (-SameHardwareAsA1 not confirmed)'
            } elseif ($null -eq $taVal -or $taVal -le 0) {
                $ovNote = 'Not calculated (A1 Ta(N) missing for this thread count)'
            } elseif ($null -ne $meanE2E) {
                $ovSec = $meanE2E - $taVal
                $ovPct = ($ovSec / $taVal) * 100.0
                $ovNote = 'Observed Td(1,N) - Ta(N) on equivalent hardware; not direct network latency'
            }
        }

        # Assemble the summary row (matches $SummaryCsvColumns).
        $summaryList.Add([PSCustomObject]@{
            Config                            = $cfgVal
            ExperimentTags                    = $expTags
            PasswordLength                    = $lenVal
            Hash                              = $hashVal
            Servers                           = $srvVal
            ThreadsPerServer                  = $thrVal
            TotalThreads                      = $totThr
            MeasuredRuns                      = $groupRows.Count
            SuccessfulRuns                    = $succRows.Count
            UnsuccessfulRuns                  = $failCount
            EndToEndMeanSeconds               = Format-Decimal $meanE2E 'F9'
            EndToEndStdDevSeconds             = Format-Decimal $sdE2E 'F9'
            EndToEndMinSeconds                = Format-Decimal $minE2E 'F9'
            EndToEndMaxSeconds                = Format-Decimal $maxE2E 'F9'
            StdDevMethod                      = 'sample (n-1)'
            A1SingleThreadMeanT1              = Format-Decimal $t1Val 'F9'
            A1SameThreadMeanTaN               = if ($cfgVal -eq 'A' -and $srvVal -eq 1) { Format-Decimal $taVal 'F9' } else { 'N/A' }
            OverallSpeedup                    = Format-Decimal $speedupVal 'F4'
            ThreadEfficiencyPercent           = Format-Decimal $effVal 'F2'
            ObservedOverheadSeconds           = Format-Decimal $ovSec 'F9'
            ObservedOverheadPercent           = Format-Decimal $ovPct 'F2'
            SameHardwareConfirmed             = if ($cfgVal -eq 'A' -and $srvVal -eq 1) { if ($sameHwConfirmed) { 'true' } else { 'false' } } else { 'N/A' }
            OverheadNote                      = $ovNote
            MeanTotalCandidates               = Format-Decimal (Get-Mean ($totCandVals.ToArray())) 'F2'
            MeanRunThroughputCandidatesPerSec = Format-Decimal (Get-Mean ($tputVals.ToArray())) 'F2'
            PooledThroughputCandidatesPerSec  = Format-Decimal $pooledTput 'F2'
            Server1AssignedRangeSize          = Get-RowProp $first 'Server1RangeSize' 'N/A'
            Server1MeanCandidates             = Format-Decimal (Get-Mean ($s1CandVals.ToArray())) 'F2'
            Server1MeanProcessingSeconds      = Format-Decimal (Get-Mean ($s1ProcVals.ToArray())) 'F9'
            Server2AssignedRangeSize          = if ($srvVal -ge 2) { Get-RowProp $first 'Server2RangeSize' 'N/A' } else { 'N/A' }
            Server2MeanCandidates             = if ($srvVal -ge 2) { Format-Decimal (Get-Mean ($s2CandVals.ToArray())) 'F2' } else { 'N/A' }
            Server2MeanProcessingSeconds      = if ($srvVal -ge 2) { Format-Decimal (Get-Mean ($s2ProcVals.ToArray())) 'F9' } else { 'N/A' }
            ResultLatencyMeanSeconds          = Format-Decimal (Get-Mean ($resLatVals.ToArray())) 'F9'
            ResultLatencyStdDevSeconds        = Format-Decimal (Get-SampleStdDev ($resLatVals.ToArray())) 'F9'
            MeanCancelAckSeconds              = Format-Decimal (Get-Mean ($cancelVals.ToArray())) 'F9'
            CancelAckStdDevSeconds            = Format-Decimal (Get-SampleStdDev ($cancelVals.ToArray())) 'F9'
            ThroughputTimeBasis               = $ThroughputBasisNote
            ResultLatencyNote                 = $ResultLatencyBasisNote
            CancelAckNote                     = $CancelAckBasisNote
            TimingBoundaryNote                = $TimingBoundaryNote
        })
    }

    return @($summaryList.ToArray() | Sort-Object Config, PasswordLength, Servers, ThreadsPerServer)
}

# ------------------------------------------------------------
# Update-MasterReports: reads ALL session CSVs in results\A2\Config_*\sessions\
# every machine), merges them and rewrites the master files:
#   performance_runs.csv, performance_server_results.csv,
#   performance_failures.csv, performance_summary.csv, assignment1_baseline_summary.csv
# ------------------------------------------------------------
function Update-MasterReports {
    param(
        [string]$CombinedDir,
        [string]$A2Dir,
        [hashtable]$BaselineMap
    )

    # Collect every per-run session file.
    $allRunRows = New-Object System.Collections.Generic.List[object]
    $runFiles = @(Get-ChildItem -LiteralPath $A2Dir -Filter 'performance_runs_*.csv' -File -Recurse | Where-Object { $_.Directory.Name -eq 'sessions' } | Sort-Object FullName)
    foreach ($f in $runFiles) {
        $imported = @(Import-Csv -LiteralPath $f.FullName)
        foreach ($r in $imported) { $allRunRows.Add($r) }
    }

    # Collect every per-server session file.
    $allSrvRows = New-Object System.Collections.Generic.List[object]
    $srvFiles = @(Get-ChildItem -LiteralPath $A2Dir -Filter 'performance_server_results_*.csv' -File -Recurse | Where-Object { $_.Directory.Name -eq 'sessions' } | Sort-Object FullName)
    foreach ($f in $srvFiles) {
        $imported = @(Import-Csv -LiteralPath $f.FullName)
        foreach ($r in $imported) { $allSrvRows.Add($r) }
    }

    # Master output file paths.
    $masterRunsFile = Join-Path $CombinedDir 'performance_runs.csv'
    $masterSrvFile = Join-Path $CombinedDir 'performance_server_results.csv'
    $masterFailedFile = Join-Path $CombinedDir 'performance_failures.csv'
    $masterSummaryFile = Join-Path $CombinedDir 'performance_summary.csv'
    $masterBaselineFile = Join-Path $CombinedDir 'assignment1_baseline_summary.csv'

    # Raw master files (all runs, including WARMUP, clearly labelled by RunType).
    $runArray = $allRunRows.ToArray()
    $srvArray = $allSrvRows.ToArray()
    Export-CsvWithHeader -Rows $runArray -Columns $RunCsvColumns -Path $masterRunsFile
    Export-CsvWithHeader -Rows $srvArray -Columns $ServerCsvColumns -Path $masterSrvFile

    # Failures file: MEASURED runs that are not SUCCESS (reported separately per B.7).
    $failedRows = @($runArray | Where-Object {
        (Get-RowProp $_ 'RunType').ToUpperInvariant() -eq 'MEASURED' -and
        (Get-RowProp $_ 'MeasurementStatus') -ne 'SUCCESS'
    })
    Export-CsvWithHeader -Rows $failedRows -Columns $RunCsvColumns -Path $masterFailedFile

    # Summary file: statistics from the successful measured runs.
    $summaryRows = @(Build-SummaryRows -RunRows $runArray -BaselineMap $BaselineMap)
    Export-CsvWithHeader -Rows $summaryRows -Columns $SummaryCsvColumns -Path $masterSummaryFile

    # Baseline summary file: the A1 means/SDs actually used for speedup and overhead.
    if ($BaselineMap.Count -gt 0) {
        $bRows = @($BaselineMap.Values | Sort-Object PasswordLength, Threads | ForEach-Object {
            [PSCustomObject]@{
                PasswordLength           = $_.PasswordLength
                Threads                  = $_.Threads
                RunCount                 = $_.RunCount
                MeanExecutionTimeSeconds = Format-Decimal $_.MeanSeconds 'F9'
                SampleStdDevSeconds      = Format-Decimal $_.StdDevSeconds 'F9'
                Statistic                = 'Mean and sample SD (n-1) recalculated from Assignment 1 raw runs'
            }
        })
        Export-CsvWithHeader -Rows $bRows -Columns $BaselineSummaryColumns -Path $masterBaselineFile
    }

    return @{
        RunsFile        = $masterRunsFile
        ServerFile      = $masterSrvFile
        FailedFile      = $masterFailedFile
        SummaryFile     = $masterSummaryFile
        BaselineFile    = $masterBaselineFile
        SummaryRows     = $summaryRows
        RunFileCount    = $runFiles.Count
        AllCount        = $runArray.Count
        ServerRowCount  = $srvArray.Count
        FailedCount     = $failedRows.Count
    }
}

# ============================================================
# SECTION 3: VALIDATE INPUTS, PATHS AND BASELINE
# ============================================================

# ---- Decide where output files go ----
# Resolve output directory BEFORE changing directory.
# Priority: -OutputDir > quicktest_output > timeout_demo_output > benchmark\ (official runs).
# Tests and demos are kept in separate folders so they never pollute the official results.
if (-not [string]::IsNullOrWhiteSpace($OutputDir)) {
    if ([System.IO.Path]::IsPathRooted($OutputDir)) {
        $BaseOutDir = [System.IO.Path]::GetFullPath($OutputDir)
    } else {
        $BaseOutDir = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).ProviderPath $OutputDir))
    }
} elseif ($QuickTest -and -not $MergeOnly) {
    $BaseOutDir = Join-Path $ScriptRoot 'quicktest_output'
} elseif ($TimeoutMillis -gt 0 -and -not $MergeOnly) {
    $BaseOutDir = Join-Path $ScriptRoot 'timeout_demo_output'
} else {
    $BaseOutDir = $ScriptRoot
}
$ResultsDir = Join-Path $BaseOutDir 'results'
$A1Dir = Join-Path (Join-Path $ScriptRoot 'results') 'A1'
$A2Dir = Join-Path $ResultsDir 'A2'
$CombinedDir = Join-Path $ResultsDir 'Combined'
$ConfigDir = Join-Path $A2Dir "Config_$Config"
$SessionDir = Join-Path $ConfigDir 'sessions'
$SummaryDir = Join-Path $ConfigDir 'summaries'
$LogsDir = Join-Path $ConfigDir 'logs'
if (-not (Test-Path -LiteralPath $ResultsDir)) {
    New-Item -ItemType Directory -Path $ResultsDir -Force | Out-Null
}
foreach ($dir in @($A1Dir, $CombinedDir, (Join-Path $A2Dir 'Config_A/sessions'), (Join-Path $A2Dir 'Config_A/summaries'), (Join-Path $A2Dir 'Config_A/logs'), (Join-Path $A2Dir 'Config_B/sessions'), (Join-Path $A2Dir 'Config_B/summaries'), (Join-Path $A2Dir 'Config_B/logs'), (Join-Path $A2Dir 'Config_C/sessions'), (Join-Path $A2Dir 'Config_C/summaries'), (Join-Path $A2Dir 'Config_C/logs'))) {
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
}

# ---- Locate and load the Assignment 1 baseline ----
# Resolve Assignment 1 baseline CSV (default: results\A1\a1_performance_runs.csv)
$ResolvedBaseline = ''
if (-not [string]::IsNullOrWhiteSpace($BaselineCsv)) {
    if (-not (Test-Path -LiteralPath $BaselineCsv)) {
        throw "Baseline CSV not found: $BaselineCsv"
    }
    $ResolvedBaseline = (Resolve-Path -LiteralPath $BaselineCsv).Path
} else {
    $autoBaseline = Join-Path $A1Dir 'a1_performance_runs.csv'
    if (Test-Path -LiteralPath $autoBaseline) {
        $ResolvedBaseline = (Resolve-Path -LiteralPath $autoBaseline).Path
    }
}
$BaselineMap = Load-A1Baseline -Path $ResolvedBaseline

# ---- -MergeOnly mode: rebuild master CSVs and exit (no Java is run) ----
# Merge-only mode: combine all session CSVs in results\ (useful across physical machines)
if ($MergeOnly) {
    $merged = Update-MasterReports -CombinedDir $CombinedDir -A2Dir $A2Dir -BaselineMap $BaselineMap
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host ' MERGED MASTER BENCHMARK REPORTS' -ForegroundColor Cyan
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host "Source folder   : $ResultsDir ($($merged.RunFileCount) run file(s))"
    Write-Host "Master raw CSV  : $($merged.RunsFile) ($($merged.AllCount) rows)"
    Write-Host "Per-server CSV  : $($merged.ServerFile) ($($merged.ServerRowCount) rows)"
    Write-Host "Failures CSV    : $($merged.FailedFile) ($($merged.FailedCount) rows)"
    Write-Host "Summary CSV     : $($merged.SummaryFile)"
    if ($BaselineMap.Count -gt 0) {
        Write-Host "A1 baseline CSV : $($merged.BaselineFile) ($($BaselineMap.Count) config mean(s))"
    }
    if (@($merged.SummaryRows).Count -gt 0) {
        $merged.SummaryRows | Format-Table `
            Config, PasswordLength, TotalThreads, SuccessfulRuns, UnsuccessfulRuns, `
            EndToEndMeanSeconds, EndToEndStdDevSeconds, OverallSpeedup, `
            ThreadEfficiencyPercent, PooledThroughputCandidatesPerSec -AutoSize
    }
    exit 0
}

# ---- Work out the server topology from -Config ----
# Validate server topology and endpoint arguments.
# A = 1 server, B/C = 2 servers.
$ServerCount = if ($Config -eq 'A') { 1 } else { 2 }
$Endpoints = @()
$DefaultServerMeta = @()
if ($Config -eq 'C') {
    # Config C: two different physical machines; addresses are mandatory.
    if ([string]::IsNullOrWhiteSpace($Server1) -or [string]::IsNullOrWhiteSpace($Server2)) {
        throw 'Config C requires both -Server1 and -Server2 (e.g. -Server1 192.168.1.25:1099 -Server2 192.168.1.26:1099).'
    }
    $ep1 = Split-HostAndPort -Endpoint $Server1 -DefaultPort 1099
    $ep2 = Split-HostAndPort -Endpoint $Server2 -DefaultPort 1099
    if ($ep1.Host.ToLowerInvariant() -eq $ep2.Host.ToLowerInvariant()) {
        throw 'Config C requires two different physical machine IP addresses (two JVMs on one host is Config B).'
    }
    if ((Test-IsLoopbackHost $ep1.Host) -or (Test-IsLoopbackHost $ep2.Host)) {
        throw 'Config C cannot use loopback addresses (localhost / 127.0.0.1 / ::1). Use actual LAN IPv4 addresses.'
    }
    $Endpoints = @($ep1.Normalized, $ep2.Normalized)
    $DefaultServerMeta = @(
        @{ Host = $ep1.Host; Port = $ep1.Port },
        @{ Host = $ep2.Host; Port = $ep2.Port }
    )
} elseif (-not [string]::IsNullOrWhiteSpace($Server1) -or -not [string]::IsNullOrWhiteSpace($Server2)) {
    # Configs A/B use the client's localhost defaults, so server addresses must NOT be passed.
    throw "Do not pass -Server1/-Server2 for Config $Config. Configs A and B use localhost defaults per README."
} elseif ($Config -eq 'A') {
    $DefaultServerMeta = @( @{ Host = 'localhost'; Port = 1099 } )
} else {
    # Config B: two server JVMs on this machine, registry ports 1099 and 1100.
    $DefaultServerMeta = @(
        @{ Host = 'localhost'; Port = 1099 },
        @{ Host = 'localhost'; Port = 1100 }
    )
}

# ---- Decide which password lengths to test ----
# Resolve password lengths: QuickTest = 2 chars; otherwise the override, or the compulsory 4 and 5.
if ($QuickTest) {
    $ActiveLengths = @(2)
} elseif ($PasswordLengths.Count -gt 0) {
    $ActiveLengths = @($PasswordLengths)
} else {
    $ActiveLengths = @(4, 5)
}
foreach ($len in $ActiveLengths) {
    if (-not $AssignedHashes.ContainsKey($len)) {
        throw "No assigned hash configured for password length $len (supported: 2..6)."
    }
}

# ---- Decide which threads-per-server values to test ----
# Resolve threads per server (exact B.6 default!)
if ($ThreadCounts.Count -gt 0) {
    # Accept both "-ThreadCounts 1,2,4" and "-ThreadCounts '1,2,4'".
    $ActiveThreads = @($ThreadCounts -join ',' -split ',' |
        Where-Object { $_.Trim() -ne '' } |
        ForEach-Object { [int]$_.Trim() })
    foreach ($t in $ActiveThreads) {
        if ($t -lt 1 -or $t -gt 10) {
            throw "Thread count '$t' is out of range (must be 1..10)."
        }
    }
} elseif ($QuickTest) {
    $ActiveThreads = @(4)
} elseif ($Config -eq 'A') {
    # B.6 Exp 1 & Exp 2 (1x2, 1x4, 1x6, 1x8, 1x10).
    $ActiveThreads = @(1, 2, 4, 6, 8, 10)
} else {
    # B.6 Exp 1 (1,2,4,6,8,10) + Exp 2 extra matched rows (2x3=6 and 2x5=10).
    $ActiveThreads = @(1, 2, 3, 4, 5, 6, 8, 10)
}

# B.7 asks for at least 3 repetitions; warn when running an official measurement with fewer.
if (-not $QuickTest -and $TimeoutMillis -eq 0 -and $Repetitions -lt 3) {
    Write-Warning "Repetitions=$Repetitions is below the B.7 requirement of at least 3 runs per compulsory configuration."
}

# ---- Check the environment: logs folder, java tools, source files ----
# Ensure logs directory exists and check Java tools
if (-not (Test-Path -LiteralPath $LogsDir)) {
    New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null
}
if (-not (Get-Command javac -ErrorAction SilentlyContinue)) {
    throw 'javac was not found. Install JDK 19+ and add its bin directory to PATH.'
}
if (-not (Get-Command java -ErrorAction SilentlyContinue)) {
    throw 'java was not found. Install JDK 19+ and add its bin directory to PATH.'
}

$RequiredSources = @('SearchEngine.java', 'DistributedMD5Search.java', 'SearchServer.java')
$RequiredClasses = @('SearchEngine.class', 'DistributedMD5Search.class', 'SearchServer.class')
foreach ($f in $RequiredSources) {
    if (-not (Test-Path -LiteralPath (Join-Path $SrcDir $f))) {
        throw "Missing required source file: src\$f"
    }
}
# Recompile only when a .class file is missing or older than its .java source.
$NeedsCompile = $false
$CompileReasons = New-Object System.Collections.Generic.List[string]
for ($ci = 0; $ci -lt $RequiredSources.Count; $ci++) {
    $srcPath = Join-Path $SrcDir $RequiredSources[$ci]
    $clsPath = Join-Path $SrcDir $RequiredClasses[$ci]
    if (-not (Test-Path -LiteralPath $clsPath)) {
        $NeedsCompile = $true
        $CompileReasons.Add("missing $($RequiredClasses[$ci])")
    } else {
        $srcTime = (Get-Item -LiteralPath $srcPath).LastWriteTimeUtc
        $clsTime = (Get-Item -LiteralPath $clsPath).LastWriteTimeUtc
        if ($srcTime -gt $clsTime) {
            $NeedsCompile = $true
            $CompileReasons.Add("$($RequiredSources[$ci]) is newer than $($RequiredClasses[$ci])")
        }
    }
}
if ($ForceCompile) {
    $NeedsCompile = $true
    $CompileReasons.Add('-ForceCompile specified')
}

# ---- Per-session output files ----
# Each script run gets a unique SessionId (timestamp), so earlier results are never overwritten.
$SessionId = (Get-Date).ToString('yyyyMMdd_HHmmss_fff')
$SessionRunsFile = Join-Path $SessionDir "performance_runs_${Config}_${SessionId}.csv"
$SessionSrvFile = Join-Path $SessionDir "performance_server_results_${Config}_${SessionId}.csv"
$SessionFailFile = Join-Path $SummaryDir "performance_failures_${Config}_${SessionId}.csv"
$SessionSumFile = Join-Path $SummaryDir "performance_summary_${Config}_${SessionId}.csv"

# In-memory lists that collect this session's rows.
$SessionRunRows = New-Object System.Collections.Generic.List[object]
$SessionSrvRows = New-Object System.Collections.Generic.List[object]

# Run from the project root so "-cp src" resolves correctly.
Push-Location $ProjectRoot
# try/finally: even if the script is stopped or fails halfway, the finally block still
# writes the CSVs for everything collected so far and restores the original folder.
try {
    # ---- Print a configuration banner ----
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host " DISTRIBUTED MD5 BENCHMARK - CONFIG $Config (Session $SessionId)" -ForegroundColor Cyan
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host "Project root      : $ProjectRoot"
    Write-Host "Servers (S)       : $ServerCount"
    if ($Config -eq 'C') {
        Write-Host "Server endpoints  : $($Endpoints -join ', ')"
    } else {
        Write-Host 'Server endpoints  : localhost default (1099 / 1100)'
    }
    Write-Host "Password lengths  : $($ActiveLengths -join ', ')"
    Write-Host "Threads/server (N): $($ActiveThreads -join ', ')"
    Write-Host "Warm-up           : $WarmupRuns run(s), mode=$WarmupMode"
    Write-Host "Measured repeats  : $Repetitions run(s) per configuration"
    Write-Host "Output directory  : $BaseOutDir"
    if ($ResolvedBaseline -ne '') {
        Write-Host "A1 baseline CSV   : $ResolvedBaseline ($($BaselineMap.Count) config mean(s) loaded)"
        if ($Config -eq 'A' -and -not $SameHardwareAsA1) {
            Write-Warning 'Config A started without -SameHardwareAsA1. Observed architecture overhead will be set to N/A until same hardware is confirmed.'
        }
    } else {
        Write-Host 'A1 baseline CSV   : Not found (speedup/efficiency/overhead will be N/A until benchmark\results\A1\a1_performance_runs.csv or -BaselineCsv is provided)' -ForegroundColor Yellow
    }
    if ($TimeoutMillis -gt 0) {
        Write-Warning "Using overridden timeout ($TimeoutMillis ms). Do NOT use for official performance measurements."
    }

    # ---- Compile the Java sources if needed ----
    if ($NeedsCompile) {
        Write-Host ''
        Write-Host "Compiling Java source files ($($CompileReasons -join '; '))..." -ForegroundColor Yellow
        & javac -d src src/SearchEngine.java src/DistributedMD5Search.java src/SearchServer.java
        if ($LASTEXITCODE -ne 0) {
            throw "javac failed with exit code $LASTEXITCODE."
        }
        Write-Host 'Compilation succeeded.' -ForegroundColor Green
        Write-Warning 'If any SearchServer JVM process is already running, stop and restart it before running measurements so client and servers match.'
    }

     # ============================================================
    # SECTION 4: EXECUTE WARM-UP AND MEASURED BENCHMARKS
    # ============================================================
    # Loop structure:
    #   for each password length
    #       (warm-up, depending on -WarmupMode)
    #       for each threads-per-server value
    #           (warm-up if PerConfig)
    #           repeat measured run -Repetitions times

    $onceWarmupDone = $false
    $missingResLatWarned = $false
    foreach ($passwordLength in $ActiveLengths) {
        $targetHash = $AssignedHashes[$passwordLength]

        Write-Host ''
        Write-Host '------------------------------------------------------------'
        Write-Host "Password length: $passwordLength | Hash: $targetHash"
        Write-Host '------------------------------------------------------------'

        # ---- Warm-up for PerLength mode (once per length) or Once mode (once overall) ----
        # The goal is to let the server JVMs JIT-compile the search code before measuring.
        if ($WarmupRuns -gt 0 -and (($WarmupMode -eq 'PerLength') -or ($WarmupMode -eq 'Once' -and -not $onceWarmupDone))) {
             # Pick the warm-up thread count: explicit value, else 8, else 4, else the first one.
            $wThreads = if ($WarmupThreads -gt 0) {
                $WarmupThreads
            } elseif ($ActiveThreads -contains 8) {
                8
            } elseif ($ActiveThreads -contains 4) {
                4
            } else {
                $ActiveThreads[0]
            }

            for ($w = 1; $w -le $WarmupRuns; $w++) {
                Write-Host "[WARMUP $w/$WarmupRuns] Config=$Config Len=$passwordLength S=$ServerCount N=$wThreads" -ForegroundColor DarkYellow
                $trial = Invoke-DistributedTrial `
                    -SessionId $SessionId -Cfg $Config -RunType 'WARMUP' -Repetition $w `
                    -TargetHash $targetHash -PasswordLength $passwordLength `
                    -ServerCount $ServerCount -ThreadsPerServer $wThreads `
                    -Endpoints $Endpoints -DefaultServerMeta $DefaultServerMeta `
                    -TimeoutOverrideMs $TimeoutMillis -SameHwConfirmed ([bool]$SameHardwareAsA1) `
                    -LogsDir $LogsDir
                # Save the warm-up row too (labelled WARMUP) and rewrite the session CSVs
                # immediately, so nothing is lost if the script is interrupted later.
                $SessionRunRows.Add($trial.RunRow)
                foreach ($sr in $trial.ServerRows) { $SessionSrvRows.Add($sr) }
                Export-CsvWithHeader -Rows ($SessionRunRows.ToArray()) -Columns $RunCsvColumns -Path $SessionRunsFile
                Export-CsvWithHeader -Rows ($SessionSrvRows.ToArray()) -Columns $ServerCsvColumns -Path $SessionSrvFile
                Write-Host "  -> $($trial.RunRow.MeasurementStatus) | Client=$($trial.RunRow.ClientStatus) | E2E=$($trial.RunRow.EndToEndTimeSeconds) s | ResLat=$($trial.RunRow.ResultLatencySeconds) s | RangeValid=$($trial.RunRow.AllRangesValid) (excluded from stats)" -ForegroundColor DarkGray
                # Warn once if the Java client is an old build without the "Result latency" line.
                if ($trial.RunRow.ClientStatus -eq 'FOUND' -and -not $trial.HasResultLatLine -and -not $missingResLatWarned) {
                    Write-Warning "Java output did not include 'Result latency:'. Update and recompile DistributedMD5Search.java (otherwise ResultLatencySeconds remains N/A)."
                    $missingResLatWarned = $true
                }
                # A failed warm-up usually means a server is down / wrong firewall: abort early
                # (except in timeout-demo mode, where failure is expected).
                if ($trial.RunRow.MeasurementStatus -ne 'SUCCESS') {
                    $wErrMsg = "Warm-up failed ($($trial.RunRow.MeasurementStatus), Client=$($trial.RunRow.ClientStatus), Detail=$($trial.RunRow.FailureDetail)). Check server terminals, firewall, and log: $($trial.RunRow.LogFile)"
                    if ($TimeoutMillis -eq 0) {
                        throw "$wErrMsg Aborting before measured runs."
                    } else {
                        Write-Warning $wErrMsg
                    }
                }
            }
            $onceWarmupDone = $true
        }

        # ---- Loop over thread counts ----
        foreach ($threads in $ActiveThreads) {
            # ---- Warm-up for PerConfig mode (before every thread count) ----
            if ($WarmupRuns -gt 0 -and $WarmupMode -eq 'PerConfig') {
                for ($w = 1; $w -le $WarmupRuns; $w++) {
                    Write-Host "[WARMUP $w/$WarmupRuns] Config=$Config Len=$passwordLength S=$ServerCount N=$threads" -ForegroundColor DarkYellow
                    $trial = Invoke-DistributedTrial `
                        -SessionId $SessionId -Cfg $Config -RunType 'WARMUP' -Repetition $w `
                        -TargetHash $targetHash -PasswordLength $passwordLength `
                        -ServerCount $ServerCount -ThreadsPerServer $threads `
                        -Endpoints $Endpoints -DefaultServerMeta $DefaultServerMeta `
                        -TimeoutOverrideMs $TimeoutMillis -SameHwConfirmed ([bool]$SameHardwareAsA1) `
                        -LogsDir $LogsDir
                    $SessionRunRows.Add($trial.RunRow)
                    foreach ($sr in $trial.ServerRows) { $SessionSrvRows.Add($sr) }
                    Export-CsvWithHeader -Rows ($SessionRunRows.ToArray()) -Columns $RunCsvColumns -Path $SessionRunsFile
                    Export-CsvWithHeader -Rows ($SessionSrvRows.ToArray()) -Columns $ServerCsvColumns -Path $SessionSrvFile
                    Write-Host "  -> $($trial.RunRow.MeasurementStatus) | E2E=$($trial.RunRow.EndToEndTimeSeconds) s | ResLat=$($trial.RunRow.ResultLatencySeconds) s | RangeValid=$($trial.RunRow.AllRangesValid) (excluded from stats)" -ForegroundColor DarkGray
                    if ($trial.RunRow.ClientStatus -eq 'FOUND' -and -not $trial.HasResultLatLine -and -not $missingResLatWarned) {
                        Write-Warning "Java output did not include 'Result latency:'. Update and recompile DistributedMD5Search.java (otherwise ResultLatencySeconds remains N/A)."
                        $missingResLatWarned = $true
                    }
                    if ($trial.RunRow.MeasurementStatus -ne 'SUCCESS') {
                        $wErrMsg = "Warm-up failed ($($trial.RunRow.MeasurementStatus), Client=$($trial.RunRow.ClientStatus), Detail=$($trial.RunRow.FailureDetail)). Check server terminals, firewall, and log: $($trial.RunRow.LogFile)"
                        if ($TimeoutMillis -eq 0) {
                            throw "$wErrMsg Aborting before measured runs."
                        } else {
                            Write-Warning $wErrMsg
                        }
                    }
                }
            }

            Write-Host ''
            Write-Host "Config=$Config | Len=$passwordLength | S=$ServerCount | N=$threads | TotalThreads=$($ServerCount * $threads)" -ForegroundColor Cyan

            # ---- Measured runs: repeat each configuration $Repetitions times ----
            # $succTimes holds the E2E times of successful runs only, for the on-screen summary.
            $succTimes = New-Object System.Collections.Generic.List[double]
            for ($rep = 1; $rep -le $Repetitions; $rep++) {
                Write-Host "  [MEASURED $rep/$Repetitions] Running..."
                $trial = Invoke-DistributedTrial `
                    -SessionId $SessionId -Cfg $Config -RunType 'MEASURED' -Repetition $rep `
                    -TargetHash $targetHash -PasswordLength $passwordLength `
                    -ServerCount $ServerCount -ThreadsPerServer $threads `
                    -Endpoints $Endpoints -DefaultServerMeta $DefaultServerMeta `
                    -TimeoutOverrideMs $TimeoutMillis -SameHwConfirmed ([bool]$SameHardwareAsA1) `
                    -LogsDir $LogsDir

                # Save immediately after every run (protects results if a later run fails).
                $r = $trial.RunRow
                $SessionRunRows.Add($r)
                foreach ($sr in $trial.ServerRows) { $SessionSrvRows.Add($sr) }
                Export-CsvWithHeader -Rows ($SessionRunRows.ToArray()) -Columns $RunCsvColumns -Path $SessionRunsFile
                Export-CsvWithHeader -Rows ($SessionSrvRows.ToArray()) -Columns $ServerCsvColumns -Path $SessionSrvFile

                if ($r.MeasurementStatus -eq 'SUCCESS') {
                    $eVal = Try-ParseDouble $r.EndToEndTimeSeconds
                    if ($null -ne $eVal) { $succTimes.Add($eVal) }
                    if (-not $trial.HasResultLatLine -and -not $missingResLatWarned) {
                        Write-Warning "Java output did not include 'Result latency:'. Update and recompile DistributedMD5Search.java (otherwise ResultLatencySeconds remains N/A)."
                        $missingResLatWarned = $true
                    }
                    Write-Host "    -> SUCCESS | Password=$($r.Password) | E2E=$($r.EndToEndTimeSeconds) s | ResLat=$($r.ResultLatencySeconds) s | CancelAck=$($r.CancellationAckSeconds) s | Cands=$($r.TotalCandidates)" -ForegroundColor Green
                } else {
                    # Failed / incomplete runs are recorded but never averaged; the script keeps going.
                    Write-Host "    -> $($r.MeasurementStatus) | Exit=$($r.ExitCode) | Client=$($r.ClientStatus) | Detail=$($r.FailureDetail)" -ForegroundColor Red
                }
            }

            # Quick on-screen summary for this configuration (the CSV summary is built later).
            $cfgMean = Get-Mean -Values ($succTimes.ToArray())
            $cfgSd = Get-SampleStdDev -Values ($succTimes.ToArray())
            Write-Host "  Summary (successful=$($succTimes.Count)/$Repetitions): Mean=$(Format-Decimal $cfgMean 'F9') s, Sample SD=$(Format-Decimal $cfgSd 'F9') s" -ForegroundColor Cyan
        }
    }
} finally {
    # ============================================================
    # FINAL STEP (always runs, even after Ctrl+C or an error):
    # write the session failures/summary CSVs, merge everything into the master CSVs,
    # print a summary table and return to the original folder.
    # ============================================================
    if ($SessionRunRows.Count -gt 0) {
        $sessArr = $SessionRunRows.ToArray()
        # This session's failed measured runs.
        $sessFail = @($sessArr | Where-Object {
            (Get-RowProp $_ 'RunType').ToUpperInvariant() -eq 'MEASURED' -and
            (Get-RowProp $_ 'MeasurementStatus') -ne 'SUCCESS'
        })
        # This session's summary statistics.
        $sessSum = @(Build-SummaryRows -RunRows $sessArr -BaselineMap $BaselineMap)
        Export-CsvWithHeader -Rows $sessFail -Columns $RunCsvColumns -Path $SessionFailFile
        Export-CsvWithHeader -Rows $sessSum -Columns $SummaryCsvColumns -Path $SessionSumFile

        # Merge this session with all earlier sessions into the master CSVs.
        $merged = Update-MasterReports -CombinedDir $CombinedDir -A2Dir $A2Dir -BaselineMap $BaselineMap
        Write-Host ''
        Write-Host '============================================================' -ForegroundColor Cyan
        Write-Host ' BENCHMARK REPORT UPDATED' -ForegroundColor Cyan
        Write-Host '============================================================' -ForegroundColor Cyan
        if (@($merged.SummaryRows).Count -gt 0) {
            $merged.SummaryRows | Format-Table `
                Config, PasswordLength, TotalThreads, SuccessfulRuns, UnsuccessfulRuns, `
                EndToEndMeanSeconds, EndToEndStdDevSeconds, OverallSpeedup, `
                ThreadEfficiencyPercent, PooledThroughputCandidatesPerSec -AutoSize
        }
        Write-Host "Session raw CSV   : $SessionRunsFile"
        Write-Host "Session server CSV: $SessionSrvFile"
        Write-Host "Session logs      : $LogsDir"
        Write-Host "Master raw CSV    : $($merged.RunsFile) ($($merged.AllCount) rows from $($merged.RunFileCount) session file(s))"
        Write-Host "Master server CSV : $($merged.ServerFile) ($($merged.ServerRowCount) rows)"
        Write-Host "Master failed CSV : $($merged.FailedFile) ($($merged.FailedCount) rows)"
        Write-Host "Master summary    : $($merged.SummaryFile)"
        if ($BaselineMap.Count -gt 0) {
            Write-Host "A1 baseline sum   : $($merged.BaselineFile)"
        }
        # Warn if any configuration ended up with fewer successful runs than requested.
        $shortGroups = @($sessSum | Where-Object { [int](Get-RowProp $_ 'SuccessfulRuns' '0') -lt $Repetitions })
        if ($shortGroups.Count -gt 0) {
            Write-Warning 'One or more configurations in this session had fewer successful runs than requested. Check performance_failures.csv and the logs folder.'
        }
    }
    Pop-Location
}
