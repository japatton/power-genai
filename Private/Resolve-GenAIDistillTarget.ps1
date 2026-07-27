function Resolve-GenAIDistillTarget {
    <#
    .SYNOPSIS
        Decides whether a distillation candidate is new, an update, or a duplicate to discard.
    .DESCRIPTION
        Pure helper (no I/O). Scores every existing memory against the candidate's own text using
        Sub-project B's Get-GenAIMemoryScore, and takes the highest scorer above -Threshold as the
        match. Then:

          match is source 'human'     -> 'discard'  (a model may never alter a human-authored fact)
          match is source 'distilled' -> 'update'
          nothing above the threshold -> 'new'

        A record with NO Source is treated as 'human' - the safer default, since mislabelling a human
        fact as distilled would let a model overwrite it.

        The threshold defaults to 12, deliberately stricter than recall's 6: recall's false positive
        costs some prompt tokens, but a false dedupe match either silently discards a real candidate
        or overwrites the wrong memory.

        Name matching was rejected as the mechanism: a duplicate the model phrases differently derives
        a different name and would slip through as new - exactly the case dedupe exists to catch.
    .PARAMETER Candidate
        A candidate from ConvertFrom-GenAIDistillResponse.
    .PARAMETER Memories
        Existing records (typically $script:GenAIMemory).
    .PARAMETER Threshold
        Minimum score to count as the same fact (default 12).
    .EXAMPLE
        Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Candidate,
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [int]$Threshold = 12
    )

    $text = (@(
        [string]$Candidate.Name
        [string]$Candidate.Description
        [string]$Candidate.Body
        (@($Candidate.Triggers) -join ' ')
    ) -join ' ')
    $tokens = @(Get-GenAIMemoryTokenSet -Text $text)

    $toHashtable = {
        param($r)
        if ($r -is [hashtable]) { return $r }
        $h = @{}
        foreach ($p in @($r.PSObject.Properties)) { $h[$p.Name] = $p.Value }
        return $h
    }

    $bestScore = -1
    $best = $null
    foreach ($m in @($Memories)) {
        if (-not $m) { continue }
        $h = & $toHashtable $m
        $s = Get-GenAIMemoryScore -Memory $h -UserTokens $tokens -AssistantTokens @()
        if ($s -gt $bestScore) { $bestScore = [int]$s; $best = $m }
    }

    if ($null -eq $best -or $bestScore -lt $Threshold) {
        return @{ Disposition = 'new'; Target = $null; Score = [int][Math]::Max(0, $bestScore) }
    }

    $src = ([string](& $toHashtable $best).Source).Trim()
    if ($src -ieq 'distilled') {
        return @{ Disposition = 'update'; Target = $best; Score = $bestScore }
    }
    # 'human', or absent/unknown - treat as human and refuse to touch it.
    return @{ Disposition = 'discard'; Target = $best; Score = $bestScore }
}
