function Format-GenAIRecalledMemory {
    <#
    .SYNOPSIS
        Renders the recalled-fact block injected into the standing prompt for one turn.
    .DESCRIPTION
        Pure helper (no I/O). Emits a header, then each recalled fact's full body under its name,
        then an optional "See also" section of index lines for one hop of [[wikilinks]] found in
        those bodies.

        Hop rules: one hop only, never recursed; a linked fact contributes its index line (name,
        type, description) and NEVER its body, so "see also" stays cheap; a link to a fact already
        recalled in full is skipped; a dangling link is silently ignored, because dangling links are
        expected in a hand-editable wiki and must not surface as noise in the prompt.

        Hop lines are appended AFTER all bodies and count against -CapChars, so a see-also line can
        never displace an actual recalled body. A final clamp guarantees the cap.
    .PARAMETER Recalled
        The chosen records (Select-GenAIRecalledMemory output).
    .PARAMETER AllMemories
        All known records, used only to resolve [[wikilinks]].
    .PARAMETER CapChars
        Hard cap for the rendered block (default 6000).
    .EXAMPLE
        Format-GenAIRecalledMemory -Recalled $sel -AllMemories $script:GenAIMemory
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyCollection()][object[]]$Recalled = @(),
        [AllowEmptyCollection()][object[]]$AllMemories = @(),
        [int]$CapChars = 6000
    )

    $items = @($Recalled | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    if ($items.Count -eq 0 -or $CapChars -le 0) { return '' }

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append('RECALLED MEMORY (full text of the facts relevant to this message).')
    foreach ($m in $items) {
        [void]$sb.Append("`n`n## $([string]$m.Name)`n")
        [void]$sb.Append(([string]$m.Body).Trim())
    }

    # One hop of [[wikilinks]] from the recalled bodies -> index lines only.
    $recalledNames = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@($items | ForEach-Object { [string]$_.Name }))
    $byName = @{}
    foreach ($a in @($AllMemories)) {
        if ($a -and -not [string]::IsNullOrWhiteSpace([string]$a.Name)) { $byName[[string]$a.Name] = $a }
    }
    $hops = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($m in $items) {
        foreach ($mt in [regex]::Matches([string]$m.Body, '\[\[([^\]\r\n]+)\]\]')) {
            $link = $mt.Groups[1].Value.Trim()
            if ($recalledNames.Contains($link)) { continue }   # already present in full
            if (-not $byName.ContainsKey($link)) { continue }  # dangling: ignore silently
            if (-not $seen.Add($link)) { continue }
            $l = $byName[$link]
            $hops.Add("- $link ($([string]$l.Type)): $([string]$l.Description)")
        }
    }
    if ($hops.Count -gt 0) {
        [void]$sb.Append("`n`nSee also (names and summaries only - ask if you need one in full):`n")
        [void]$sb.Append(($hops -join "`n"))
    }

    $text = $sb.ToString()
    if ($text.Length -gt $CapChars) { $text = $text.Substring(0, $CapChars) }
    return $text
}
