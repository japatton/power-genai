function Get-GenAIMemoryRecallStat {
    <#
    .SYNOPSIS
        Loads (once) the un-versioned recall statistics for the memory store.
    .DESCRIPTION
        Maps a fact name to @{ LastRecalled; RecallCount }, cached in $script:GenAIRecallStats.

        These live OUTSIDE git, in .recall-stats.json, and that is the decision the whole sub-project
        turns on: recall runs on every turn, so recording it inside the memory files would mean a
        commit per turn - thousands of meaningless commits burying the real ones, plus writes on a
        warm path Sub-project B deliberately kept cheap.

        A corrupt sidecar yields an empty table rather than an error: the stats are advisory, and a
        bad hand-edit must not break recall or /memory list.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        $stats = Get-GenAIMemoryRecallStat
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([string]$Root)

    if ($null -ne $script:GenAIRecallStats) { return $script:GenAIRecallStats }
    $script:GenAIRecallStats = @{}
    try {
        $p = Join-Path (Get-GenAIMemoryPath -Scope root -Root $Root) '.recall-stats.json'
        if (Test-Path -LiteralPath $p) {
            $raw = Get-Content -LiteralPath $p -Raw
            $obj = $raw | ConvertFrom-Json
            foreach ($prop in @($obj.PSObject.Properties)) {
                $script:GenAIRecallStats[$prop.Name] = @{
                    LastRecalled = [string]$prop.Value.LastRecalled
                    RecallCount  = [int]$prop.Value.RecallCount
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
        Records that facts were recalled - IN MEMORY ONLY, no file IO.
    .DESCRIPTION
        Deliberately does no IO. This runs on the per-turn recall path, and the sub-project's
        invariant is that recall never writes to a memory file and never commits. The flush happens
        at session close and before /memory list (Save-GenAIMemoryRecallStat).
    .PARAMETER Name
        Names of the facts recalled this turn.
    .EXAMPLE
        Update-GenAIMemoryRecallStat -Name @('pester-pin')
    .NOTES
        PowerShell 7.6+. Private (not exported). No IO.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates in-memory module state only.')]
    [CmdletBinding()]
    param([AllowEmptyCollection()][string[]]$Name = @())

    if (@($Name).Count -eq 0) { return }
    if ($null -eq $script:GenAIRecallStats) { $script:GenAIRecallStats = @{} }
    $now = (Get-Date).ToString('s')
    foreach ($n in $Name) {
        if ([string]::IsNullOrWhiteSpace($n)) { continue }
        if (-not $script:GenAIRecallStats.ContainsKey($n)) {
            $script:GenAIRecallStats[$n] = @{ LastRecalled = $now; RecallCount = 0 }
        }
        $script:GenAIRecallStats[$n].LastRecalled = $now
        $script:GenAIRecallStats[$n].RecallCount = [int]$script:GenAIRecallStats[$n].RecallCount + 1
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
    }
}
