function Select-GenAIRecalledMemory {
    <#
    .SYNOPSIS
        Chooses which memory bodies to inject into the current turn.
    .DESCRIPTION
        Pure helper (no I/O). Scores every record with Get-GenAIMemoryScore against the turn's user
        and assistant text, keeps those scoring >= -Threshold, takes the top -K, then drops whole
        facts from the end until the total body size fits -CapChars. A body is NEVER truncated
        mid-fact: a half-quoted fact in a prompt is worse than an absent one.

        Ordering is score descending, ties by Name ascending - the injected prompt must be
        reproducible for identical inputs, or the model's behavior varies turn to turn for no reason.

        -Force names facts to include regardless of score (the /recall escape hatch). Forced facts
        are placed first and are not duplicated if they also scored.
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
        Names to include regardless of score.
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
    $forced = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Force))

    $scored = [System.Collections.Generic.List[object]]::new()
    foreach ($m in $all) {
        $s = Get-GenAIMemoryScore -Memory ([hashtable]$m) -UserTokens $userTokens -AssistantTokens $asstTokens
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
        if (($used + $len) -gt $CapChars) { continue }   # drop this whole fact, try the next
        $out.Add($row.Record)
        $used += $len
    }
    return @($out)
}
