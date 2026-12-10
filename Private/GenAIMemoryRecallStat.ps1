function Get-GenAIMemoryStatKey {
    <#
    .SYNOPSIS
        The recall-statistics key for one fact: its scope AND name, never the name alone.
    .DESCRIPTION
        The design keys the sidecar on a fact's (scope, name) pair, and it has to: the SAME name can
        exist in the global scope and in a workspace, AND in two different workspaces, and every one
        of those is a different fact. Keying on name alone made them share one counter, so recalling
        one copy silently vouched for the others - suppressing a legitimate 'stale' flag, the marker
        whose entire purpose is to point the user at /memory rm.

        Format is "<scope>:<bucket>:<name>", where bucket is the workspace's own store directory
        (empty for global). Two workspaces are therefore distinct: a literal 'workspace:<name>' key
        would still have merged them, since Scope is only ever the two-value enum and says nothing
        about WHICH workspace. The bucket is read off the fact's store path rather than re-derived
        from a working directory, so it automatically matches whatever spelling is actually on disk -
        including the pre-Unicode ASCII directory name Resolve-GenAISafeNamePath falls back to.

        Takes the whole memory record, not loose fields, on purpose: the producer
        (Update-GenAIRecallBlock, recording a recall) and the consumer
        (Format-GenAIMemoryStaleness, rendering /memory list) must spell a key IDENTICALLY or the
        statistics silently never match the facts. One function over one input is what guarantees it.

        A record with no scope yields the bare name - exactly the pre-(scope,name) key spelling - so
        this doubles as the legacy form Format-GenAIMemoryStaleness falls back to and
        Update-GenAIMemoryRecallStat migrates from.
    .PARAMETER Memory
        A memory record (Name, Scope, and - for workspace scope - Path).
    .EXAMPLE
        Get-GenAIMemoryStatKey -Memory $m        # workspace:C--dev-power-genai:pester-pin
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result. Path handling is
        string work only (Split-Path); nothing is read from disk.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]$Memory
    )

    $name = [string]$Memory.Name
    $scope = ([string]$Memory.Scope).ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($scope)) { return $name }

    # A record with no Path (a hand-built one, or a future record shape) degrades to a bucket-less
    # key rather than throwing: this runs on the per-turn recall path, where an advisory statistic
    # must never be able to break the turn. Split-Path REJECTS an empty string outright, so the
    # emptiness checks are load-bearing, not defensive noise.
    $bucket = ''
    if ($scope -eq 'workspace') {
        $path = [string]$Memory.Path
        if (-not [string]::IsNullOrWhiteSpace($path)) {
            $dir = Split-Path -Path $path -Parent
            if (-not [string]::IsNullOrWhiteSpace($dir)) { $bucket = Split-Path -Path $dir -Leaf }
        }
    }
    return ('{0}:{1}:{2}' -f $scope, $bucket, $name)
}

function Get-GenAIMemoryRecallStat {
    <#
    .SYNOPSIS
        Loads (once per root) the un-versioned recall statistics for the memory store.
    .DESCRIPTION
        Maps a fact's scope-qualified key - see Get-GenAIMemoryStatKey - to
        @{ LastRecalled; RecallCount }, cached in $script:GenAIRecallStats and keyed by the -Root it
        was loaded from ($script:GenAIRecallStatsRoot): a call with a different root re-reads that
        root's own file rather than silently returning a stale root's cache. Harmless in production
        (one real root per process) but closes a cross-test contamination hazard: a test that
        populates the cache from root A and forgets to reset it would otherwise silently poison an
        assertion made against root B.

        This is also THE loader for the whole subsystem, and Update-GenAIMemoryRecallStat calls it
        before accumulating for that reason. When it did not, the in-memory table started empty in
        any session that never happened to run /memory list, and the session-close flush overwrote
        the sidecar with only that session's facts - destroying every other fact's history and
        regressing counts. That made the "never recalled" half of the staleness rule effectively
        always true for anything not used today, inverting Decision 7 (a rarely-needed but
        occasionally-used fact is never flagged) into "flag it anyway".

        These live OUTSIDE git, in .recall-stats.json, and that is the decision the whole sub-project
        turns on: recall runs on every turn, so recording it inside the memory files would mean a
        commit per turn - thousands of meaningless commits burying the real ones, plus writes on a
        warm path Sub-project B deliberately kept cheap. Loading is a READ, so calling this on the
        recall path preserves that invariant exactly.

        LastRecalled is normalized back to the round-trippable sortable form ('s', e.g.
        2026-07-28T04:02:27) on the way in. ConvertFrom-Json deserializes an ISO-8601 string into a
        real [datetime], and stringifying THAT re-emits it in the current culture's short format
        ("07/28/2026 04:02:27") - which the next writer would persist, so the field would drift into
        a locale-dependent spelling nothing can reliably parse. Formatting explicitly here keeps
        what goes back to disk identical in shape to what Update-GenAIMemoryRecallStat writes.

        A corrupt OR wrong-shaped sidecar yields an empty table rather than an error: the stats are
        advisory, and a bad hand-edit must not break recall or /memory list. "Corrupt" covers both
        unparsable JSON and VALID JSON of the wrong shape - a bare array or a quoted string parses
        successfully but is not a stat map, and blindly walking its .PSObject.Properties would harvest
        the parsed value's own CLR reflection properties (Length, Count, Rank, SyncRoot, ...) as if
        they were fact names. Only a genuine JSON object is accepted at the top level, and each of its
        properties must itself look like a stat record (an object carrying both RecallCount and
        LastRecalled, with RecallCount parseable as an int) or that one entry is skipped - so one
        malformed entry cannot poison its well-formed siblings, and this function never re-emits
        garbage for Save-GenAIMemoryRecallStat to compound back to disk.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        $stats = Get-GenAIMemoryRecallStat
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws. Reads only - never creates or writes
        the sidecar.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([string]$Root)

    $rootKey = [string]$Root
    if ($null -ne $script:GenAIRecallStats -and $script:GenAIRecallStatsRoot -eq $rootKey) {
        return $script:GenAIRecallStats
    }
    $script:GenAIRecallStatsRoot = $rootKey
    $script:GenAIRecallStats = @{}
    try {
        $p = Join-Path (Get-GenAIMemoryPath -Scope root -Root $Root) '.recall-stats.json'
        if (Test-Path -LiteralPath $p) {
            $raw = Get-Content -LiteralPath $p -Raw -ErrorAction Stop
            $obj = $raw | ConvertFrom-Json -ErrorAction Stop
            # Reject anything that isn't a genuine JSON object at the top level (an array or a
            # scalar parses fine but is the wrong shape) - leaves the empty table already set above.
            if ($obj -is [System.Management.Automation.PSCustomObject]) {
                foreach ($prop in @($obj.PSObject.Properties)) {
                    $v = $prop.Value
                    if ($v -isnot [System.Management.Automation.PSCustomObject]) { continue }
                    $vProps = @($v.PSObject.Properties.Name)
                    if ($vProps -notcontains 'RecallCount' -or $vProps -notcontains 'LastRecalled') { continue }
                    try {
                        $count = [int]$v.RecallCount
                    } catch {
                        continue
                    }
                    # ConvertFrom-Json already turned an ISO string into [datetime]; re-emit the
                    # sortable spelling rather than the current culture's, so the field round-trips.
                    $last = if ($v.LastRecalled -is [datetime]) {
                        ([datetime]$v.LastRecalled).ToString('s')
                    } else {
                        [string]$v.LastRecalled
                    }
                    $script:GenAIRecallStats[$prop.Name] = @{
                        LastRecalled = $last
                        RecallCount  = $count
                    }
                }
            }
        }
    } catch {
        $script:GenAIRecallStats = @{}
    }
    return $script:GenAIRecallStats
}

function Update-GenAIMemoryRecallStat {
    <#
    .SYNOPSIS
        Records that facts were recalled - accumulating onto what is already on disk, in memory only.
    .DESCRIPTION
        Writes NOTHING. This runs on the per-turn recall path, and the sub-project's invariant is that
        recall never writes to a memory file and never commits. The flush happens at session close and
        before /memory list (Save-GenAIMemoryRecallStat).

        It does, however, LOAD first (Get-GenAIMemoryRecallStat, a pure read), and that is not
        optional. Seeding an empty table instead meant an ordinary session - recall on every turn,
        /memory list never run - accumulated only its own facts and then had the session-close flush
        overwrite the entire sidecar with them, destroying every other fact's counters and regressing
        the ones it did record. Running /memory list mid-session happened to load the file and made
        the same code path behave correctly, which is exactly why the defect survived: both branches
        existed, and only the rarer one was ever exercised. The load is cached per root, so this costs
        one file read per session, not one per turn.

        Keys are scope-qualified - see Get-GenAIMemoryStatKey. A sidecar written before that change
        is keyed on name alone; rather than discard those counters (the user's real usage history) or
        double-count them, the first scoped update for a given name ADOPTS the legacy entry's count
        and last-recalled time and removes the legacy key. The sidecar therefore migrates itself,
        one fact at a time, as facts are used - and Format-GenAIMemoryStaleness reads through to the
        legacy key meanwhile, so nothing looks stale during the transition. If the same name exists
        in two scopes, whichever is recalled first inherits the shared history; that is the best any
        migration can do with a key that never recorded which scope it meant.
    .PARAMETER Key
        Scope-qualified keys of the facts recalled this turn - always built by
        Get-GenAIMemoryStatKey, never hand-spelled.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path). Production passes
        nothing and gets the one real root.
    .EXAMPLE
        Update-GenAIMemoryRecallStat -Key @(Get-GenAIMemoryStatKey -Memory $m)
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the sidecar once per root; never writes it.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates in-memory module state only.')]
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][string[]]$Key = @(),
        [string]$Root
    )

    if (@($Key).Count -eq 0) { return }
    # Load-before-accumulate. Returns $script:GenAIRecallStats itself (by reference), so mutating
    # $stats below IS mutating the module's table - no write-back step to forget.
    $stats = Get-GenAIMemoryRecallStat -Root $Root
    $now = (Get-Date).ToString('s')
    foreach ($k in $Key) {
        if ([string]::IsNullOrWhiteSpace($k)) { continue }
        if (-not $stats.ContainsKey($k)) {
            $seed = @{ LastRecalled = $now; RecallCount = 0 }
            # One-time migration from a pre-(scope,name) sidecar: adopt the name-only entry rather
            # than starting this fact's history over at zero, and drop the legacy key so the count
            # is never counted twice.
            # LAST separator: the key is "<scope>:<bucket>:<name>", and only the trailing segment is
            # the bare name a legacy entry would have been filed under.
            $sep = $k.LastIndexOf(':')
            if ($sep -ge 0) {
                $legacy = $k.Substring($sep + 1)
                if (-not [string]::IsNullOrEmpty($legacy) -and $stats.ContainsKey($legacy)) {
                    $seed = @{
                        LastRecalled = [string]$stats[$legacy].LastRecalled
                        RecallCount  = [int]$stats[$legacy].RecallCount
                    }
                    $stats.Remove($legacy)
                }
            }
            $stats[$k] = $seed
        }
        $stats[$k].LastRecalled = $now
        $stats[$k].RecallCount = [int]$stats[$k].RecallCount + 1
    }
}

function Save-GenAIMemoryRecallStat {
    <#
    .SYNOPSIS
        Flushes recall statistics to the un-versioned sidecar.
    .DESCRIPTION
        Called at session close and before /memory list renders - never on the per-turn path. The
        stats are advisory, so losing the last few on a crash is acceptable and preferable to a write
        on every turn.

        This is a whole-file overwrite, which is safe ONLY because Update-GenAIMemoryRecallStat loads
        the existing file before accumulating onto it. If that load is ever removed, this line
        becomes a data-destroying one.

        NEVER throws: failing to record a nudge statistic must not disturb an exit.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        Save-GenAIMemoryRecallStat
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes an advisory sidecar; failures are swallowed by design.')]
    [CmdletBinding()]
    param([string]$Root)

    try {
        if ($null -eq $script:GenAIRecallStats -or $script:GenAIRecallStats.Keys.Count -eq 0) { return }
        $dir = Get-GenAIMemoryPath -Scope root -Root $Root
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        ($script:GenAIRecallStats | ConvertTo-Json -Depth 4) |
            Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
    } catch {
        # An advisory statistic must never disturb an exit.
        Write-Verbose ('recall-stats write failed: ' + $_.Exception.Message)
    }
}
