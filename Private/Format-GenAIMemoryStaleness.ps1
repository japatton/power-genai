function Format-GenAIMemoryStaleness {
    <#
    .SYNOPSIS
        Age, recall count, last-recalled and a stale flag for one memory, for /memory list.
    .DESCRIPTION
        Pure helper (no IO). Stale means NEVER RECALLED **and** not updated within -StaleDays.

        Both conditions must hold on purpose: a fact that is rarely relevant but does get recalled is
        earning its place, and flagging it would train the user to ignore the marker. -Now is injected
        so the tests are not time-dependent.

        Statistics are looked up by the fact's scope-qualified key (Get-GenAIMemoryStatKey - the same
        function the recording side spells its key with), because the same name can exist in global,
        in this workspace, and in another workspace, and those are different facts.
        A sidecar written before that change is keyed on name alone, so an exact-key miss falls back
        to the bare name: during the migration window an old counter still suppresses a false 'stale'
        flag, and Update-GenAIMemoryRecallStat converts the entry the next time the fact is recalled.

        An unparseable Updated yields '?' and is never stale - a hand-edited date must not make a
        fact look prunable. An unparseable LastRecalled likewise degrades to '' rather than throwing.
    .PARAMETER Memory
        A memory record (needs Name and Updated; Scope and Path select the statistics key).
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
    $key = Get-GenAIMemoryStatKey -Memory $Memory
    $stat = if ($Stats.ContainsKey($key)) { $Stats[$key] }
            elseif ($Stats.ContainsKey($name)) { $Stats[$name] }   # pre-(scope,name) sidecar
            else { $null }
    $count = if ($stat) { [int]$stat.RecallCount } else { 0 }
    $recallText = if ($count -gt 0) { "x$count" } else { 'never' }

    # The design's Goals promise /memory list shows WHEN a fact was last recalled, not just how
    # often. Rendered as an age in days (same unit as AgeText) rather than a timestamp: it answers
    # "is this still in use?" in five characters instead of a column nobody can fit.
    $lastRecalledText = ''
    if ($count -gt 0) {
        $lastAt = [datetime]::MinValue
        if ([datetime]::TryParse([string]$stat.LastRecalled, [ref]$lastAt)) {
            $lastRecalledText = "{0}d" -f [int]($Now - $lastAt).TotalDays
        }
    }

    $isStale = $parsed -and $count -eq 0 -and ($Now - $updated).TotalDays -gt $StaleDays
    return @{ AgeText = $ageText; RecallText = $recallText; LastRecalledText = $lastRecalledText; IsStale = [bool]$isStale }
}
