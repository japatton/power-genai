function Select-GenAIRecalledMemory {
    <#
    .SYNOPSIS
        Chooses which memory bodies to inject into the current turn.
    .DESCRIPTION
        Pure helper (no I/O). Scores every record with Get-GenAIMemoryScore against the turn's user
        and assistant text, keeps those scoring >= -Threshold, then fills the result (up to -K
        records) in priority order while tracking the running total of body characters. When adding
        the next candidate would push that total over -CapChars, that ONE candidate is skipped -
        not truncated - and the next, smaller/lower-priority candidate is tried; a fact can therefore
        be skipped in favor of a smaller one that scored lower. This function never truncates a body:
        a half-quoted fact in a prompt is worse than an absent one.

        -CapChars counts BODY characters only. Format-GenAIRecalledMemory's cap covers the whole
        rendered block (header + a heading per fact + bodies), so a caller that renders the result
        under a fixed cap must reserve that structure out of the budget it passes here, or the
        whole-fact-dropping promise stops holding end to end: the last fact this function admitted is
        then truncated mid-fact downstream. Update-GenAIRecallBlock is that caller and does the
        reserving (see Get-GenAIRecalledMemoryOverhead); a scored fact therefore reaches the prompt
        whole or not at all. Truncate-with-marker downstream is reserved for a FORCED fact that cannot
        fit at all, which the -Force rule below deliberately allows through.

        Ordering is score descending, ties by Name ascending - the injected prompt must be
        reproducible for identical inputs, or the model's behavior varies turn to turn for no reason.

        -Force names facts to include regardless of score (the /recall escape hatch). Forced facts
        are placed first, are not duplicated if they also scored, and are added UNCONDITIONALLY -
        the -CapChars skip-if-it-doesn't-fit check never applies to them (though they still count
        against -K and their size still consumes the budget remaining -CapChars for scored facts).
        An explicit /recall of a fact must never silently return nothing just because that one fact's
        body is large.

        Records may be hashtables or PSCustomObjects (e.g. from a pipeline); either shape is accepted
        without mutating the caller's records.
    .PARAMETER Memories
        All candidate records (typically $script:GenAIMemory).
    .PARAMETER UserText
        The last user message.
    .PARAMETER AssistantText
        The last assistant reply.
    .PARAMETER K
        Maximum facts to inject (default 3).
    .PARAMETER Threshold
        Minimum score to qualify (default 6 - one trigger word in the user's own message).
    .PARAMETER CapChars
        Maximum total body characters (default 6000).
    .PARAMETER Force
        Names to include regardless of score. Matched against each record's Name case-insensitively
        (OrdinalIgnoreCase) - mirroring Format-GenAIRecalledMemory's own HashSets in this same
        subsystem - so a caller is never required to pre-normalize casing to get a reliable match.
    .EXAMPLE
        Select-GenAIRecalledMemory -Memories $script:GenAIMemory -UserText $u -AssistantText $a
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [AllowEmptyString()][string]$UserText = '',
        [AllowEmptyString()][string]$AssistantText = '',
        [int]$K = 3,
        [int]$Threshold = 6,
        [int]$CapChars = 6000,
        [AllowEmptyCollection()][string[]]$Force = @()
    )

    $all = @($Memories | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    if ($all.Count -eq 0 -or $K -le 0 -or $CapChars -le 0) { return @() }

    $userTokens = @(Get-GenAIMemoryTokenSet -Text $UserText)
    $asstTokens = @(Get-GenAIMemoryTokenSet -Text $AssistantText)
    $forced = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Force), [System.StringComparer]::OrdinalIgnoreCase)

    # Get-GenAIMemoryScore requires a [hashtable]; a caller-supplied PSCustomObject cannot be cast
    # to one (it throws), so copy its properties into a fresh hashtable instead. The caller's record
    # object itself is never touched - only this local copy is used for scoring.
    $toHashtable = {
        param($Record)
        if ($Record -is [hashtable]) { return $Record }
        $h = @{}
        foreach ($prop in $Record.PSObject.Properties) { $h[$prop.Name] = $prop.Value }
        return $h
    }

    $scored = [System.Collections.Generic.List[object]]::new()
    foreach ($m in $all) {
        $mh = & $toHashtable $m
        $s = Get-GenAIMemoryScore -Memory $mh -UserTokens $userTokens -AssistantTokens $asstTokens
        $scored.Add([pscustomobject]@{ Record = $m; Score = [int]$s; Forced = $forced.Contains([string]$m.Name) })
    }

    # Forced first, then score desc, then name asc for a reproducible order.
    $ordered = @($scored |
        Where-Object { $_.Forced -or $_.Score -ge $Threshold } |
        Sort-Object -Property @{ Expression = 'Forced'; Descending = $true },
                              @{ Expression = 'Score'; Descending = $true },
                              @{ Expression = { [string]$_.Record.Name }; Descending = $false })

    $out = [System.Collections.Generic.List[object]]::new()
    $used = 0
    foreach ($row in $ordered) {
        if ($out.Count -ge $K) { break }
        $len = ([string]$row.Record.Body).Length
        # Forced facts are never skipped for size - an explicit /recall must never come back empty.
        # Only non-forced (scored) facts are skipped-and-continued when they would blow the cap.
        if (-not $row.Forced -and ($used + $len) -gt $CapChars) { continue }
        $out.Add($row.Record)
        $used += $len
    }
    return @($out)
}
