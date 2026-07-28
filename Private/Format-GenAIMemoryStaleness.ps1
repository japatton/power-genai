function Format-GenAIMemoryStaleness {
    <#
    .SYNOPSIS
        Age, last-recalled and a stale flag for one memory, for /memory list.
    .DESCRIPTION
        Pure helper (no IO). Stale means NEVER RECALLED **and** not updated within -StaleDays.

        Both conditions must hold on purpose: a fact that is rarely relevant but does get recalled is
        earning its place, and flagging it would train the user to ignore the marker. -Now is injected
        so the tests are not time-dependent.

        An unparseable Updated yields '?' and is never stale - a hand-edited date must not make a
        fact look prunable.
    .PARAMETER Memory
        A memory record (needs Name and Updated).
    .PARAMETER Stats
        The recall-statistics table from Get-GenAIMemoryRecallStat.
    .PARAMETER Now
        Reference time (defaults to now).
    .PARAMETER StaleDays
        Age threshold in days (default 90). Expected to be tuned after real use.
    .EXAMPLE
        Format-GenAIMemoryStaleness -Memory $m -Stats (Get-GenAIMemoryRecallStat)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Memory,
        [Parameter(Mandatory = $true)][hashtable]$Stats,
        [datetime]$Now = (Get-Date),
        [int]$StaleDays = 90
    )

    $updated = [datetime]::MinValue
    $parsed = [datetime]::TryParse([string]$Memory.Updated, [ref]$updated)
    $ageText = if ($parsed) { "{0}d" -f [int]($Now - $updated).TotalDays } else { '?' }

    $name = [string]$Memory.Name
    $stat = if ($Stats.ContainsKey($name)) { $Stats[$name] } else { $null }
    $count = if ($stat) { [int]$stat.RecallCount } else { 0 }
    $recallText = if ($count -gt 0) { "x$count" } else { 'never' }

    $isStale = $parsed -and $count -eq 0 -and ($Now - $updated).TotalDays -gt $StaleDays
    return @{ AgeText = $ageText; RecallText = $recallText; IsStale = [bool]$isStale }
}
