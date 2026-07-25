function Format-GenAIMemoryIndex {
    <#
    .SYNOPSIS
        Renders the memory index block that rides into the standing system prompt.
    .DESCRIPTION
        Pure helper (no I/O). One line per memory - "- <name> (<type>): <description>" - under a
        short header that tells the model this is an INDEX (bodies are not included), so it asks
        rather than inventing detail. The result NEVER exceeds -MaxChars (default 8000, mirroring
        the 16000-char POWERGENAI.md cap in Import-GenAIProjectContext) because this text is paid
        for on EVERY turn: the "... N more not shown" notice is all-or-nothing - it is appended
        only when it fits in FULL, dropping already-rendered item lines (which grows N, and so the
        notice's own text) to make room for it rather than ever emitting a partial phrase. If even
        the header plus a complete notice cannot fit MaxChars, the notice is omitted entirely (an
        acceptable degradation for a pathologically small cap) rather than truncated. A defensive
        final Substring still enforces the limit structurally even if the header alone would
        overflow it. MaxChars <= 0 returns ''.
    .PARAMETER Memories
        Memory records (Name, Description, Type, Scope) - typically Get-GenAIMemoryList output.
    .PARAMETER MaxChars
        Hard cap for the rendered block (default 8000); output length is guaranteed <= MaxChars.
    .EXAMPLE
        Format-GenAIMemoryIndex -Memories (Get-GenAIMemoryList)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [int]$MaxChars = 8000
    )

    if ($MaxChars -le 0) { return '' }

    $items = @($Memories | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    if ($items.Count -eq 0) { return '' }

    $header = @(
        'KNOWN FACTS (memory index - names and summaries only, not full bodies).'
        'Use these when relevant; if you need a fact''s detail, say which one you need.'
    ) -join "`n"

    $lines = @(foreach ($m in $items) {
        $desc = [string]$m.Description
        if ([string]::IsNullOrWhiteSpace($desc)) {
            "`n- $([string]$m.Name) ($([string]$m.Type))"
        } else {
            "`n- $([string]$m.Name) ($([string]$m.Type)): $desc"
        }
    })

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append($header)
    $shown = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        # Reserve room for the omitted-count notice (as it would read after this line) so adding
        # it later can never push the total over MaxChars.
        $remaining = $items.Count - ($i + 1)
        $notice = if ($remaining -gt 0) { "`n- ... $remaining more not shown (index cap reached; prune with /memory rm)" } else { '' }
        if (($sb.Length + $lines[$i].Length + $notice.Length) -gt $MaxChars) { break }
        [void]$sb.Append($lines[$i])
        $shown++
    }
    if ($shown -lt $items.Count) {
        # The notice must be all-or-nothing: never let the trailing clamp cut it mid-phrase.
        # Drop already-appended lines (each drop grows the omitted count, and so the notice text
        # itself) until the complete notice fits, or until there is nothing left to drop.
        while ($true) {
            $omitted = $items.Count - $shown
            $notice = "`n- ... $omitted more not shown (index cap reached; prune with /memory rm)"
            if (($sb.Length + $notice.Length) -le $MaxChars) {
                [void]$sb.Append($notice)
                break
            }
            if ($shown -eq 0) { break }
            $lastLine = $lines[$shown - 1]
            [void]$sb.Remove($sb.Length - $lastLine.Length, $lastLine.Length)
            $shown--
        }
    }

    $result = $sb.ToString()
    if ($result.Length -gt $MaxChars) {
        # Belt-and-braces, mirroring Import-GenAIProjectContext's Substring cap: guarantee the
        # limit holds structurally even if the arithmetic above ever drifts (e.g. header > MaxChars).
        $result = $result.Substring(0, $MaxChars)
    }
    return $result
}
