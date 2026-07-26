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
        recalled in full is skipped (case-insensitively, since link names are free-typed prose); a
        link naming a fact absent from -AllMemories (a dangling link) is silently ignored, because
        dangling links are expected in a hand-editable wiki and must not surface as noise in the
        prompt; duplicate links to the same fact (any casing) collapse to one hop line.

        Every unit (the header, each fact section, each hop line) is appended only if it fits the
        remaining -CapChars budget, mirroring Format-GenAIMemoryIndex.ps1's pattern - so the cap is
        enforced BEFORE appending, not by slicing the finished string. A recalled fact's body is
        never silently dropped for being oversized (forced recall via /recall bypasses
        Select-GenAIRecalledMemory's own size check, so an oversized body is expected input, not a
        bug): when a fact's full section does not fit, its body is truncated at the last whitespace
        boundary that keeps it in budget and an explicit "[... truncated for length]" marker is
        appended, so the model sees the fact is incomplete rather than reading a half-sentence as
        whole. Hop lines, being supplementary index-only summaries rather than recalled facts in
        their own right, are simply omitted (never truncated) when they don't fit.

        A trailing Substring remains as a structural backstop that should not fire for any
        realistic -CapChars (i.e. one at least as large as the ~70-char header) - every append
        above is already individually budget-checked - but guarantees the hard cap even in a
        pathological configuration such as -CapChars smaller than the fixed header text.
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

    $marker = '[... truncated for length]'
    $whitespaceChars = [char[]](" `t`n`r")

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append('RECALLED MEMORY (full text of the facts relevant to this message).')

    foreach ($m in $items) {
        $name = [string]$m.Name
        $prefix = "`n`n## $name`n"
        $body = ([string]$m.Body).Trim()

        $remaining = $CapChars - $sb.Length
        if ($remaining -le 0) { continue }   # cap is hard (rule 6): no budget left for another fact

        $whole = $prefix + $body
        if ($whole.Length -le $remaining) {
            [void]$sb.Append($whole)
            continue
        }

        # Doesn't fit whole. Never silently drop it (forced /recall facts can legitimately arrive
        # oversized): truncate the BODY at a word boundary and mark it instead.
        $bodyBudget = $remaining - $prefix.Length - 1 - $marker.Length   # -1: separating space before the marker
        if ($bodyBudget -lt 0) { $bodyBudget = 0 }

        $truncatedBody = $body
        if ($body.Length -gt $bodyBudget) {
            if ($bodyBudget -le 0) {
                $truncatedBody = ''
            } else {
                $slice = $body.Substring(0, $bodyBudget)
                $lastWs = $slice.LastIndexOfAny($whitespaceChars)
                $truncatedBody = if ($lastWs -gt 0) { $slice.Substring(0, $lastWs).TrimEnd() } else { $slice.TrimEnd() }
            }
        }

        $section = if ($truncatedBody.Length -gt 0) { "$prefix$truncatedBody $marker" } else { "$prefix$marker" }
        if ($section.Length -gt $remaining) {
            # Pathological: even prefix + marker alone exceeds what's left. The cap still holds.
            $section = $section.Substring(0, $remaining)
        }
        [void]$sb.Append($section)
    }

    # One hop of [[wikilinks]] from the recalled bodies -> index lines only. Link names are
    # free-typed prose, so all three lookups below compare case-insensitively.
    $recalledNames = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@($items | ForEach-Object { [string]$_.Name }),
        [System.StringComparer]::OrdinalIgnoreCase)
    $byName = @{}   # PowerShell's default @{} key comparer is already case-insensitive.
    foreach ($a in @($AllMemories)) {
        if ($a -and -not [string]::IsNullOrWhiteSpace([string]$a.Name)) { $byName[[string]$a.Name] = $a }
    }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $hops = [System.Collections.Generic.List[string]]::new()
    foreach ($m in $items) {
        foreach ($mt in [regex]::Matches([string]$m.Body, '\[\[([^\[\]\r\n]+)\]\]')) {
            $link = $mt.Groups[1].Value.Trim()
            if ($recalledNames.Contains($link)) { continue }   # already present in full
            if (-not $byName.ContainsKey($link)) { continue }  # dangling: ignore silently
            if (-not $seen.Add($link)) { continue }            # duplicate link (any casing): collapse
            $l = $byName[$link]
            $hops.Add("- $link ($([string]$l.Type)): $([string]$l.Description)")
        }
    }

    if ($hops.Count -gt 0) {
        $seeAlsoHeader = "`n`nSee also (names and summaries only - ask if you need one in full):"
        if (($sb.Length + $seeAlsoHeader.Length) -le $CapChars) {
            [void]$sb.Append($seeAlsoHeader)
            foreach ($h in $hops) {
                $line = "`n$h"
                if (($sb.Length + $line.Length) -gt $CapChars) { break }   # supplementary only: drop, don't truncate
                [void]$sb.Append($line)
            }
        }
    }

    $text = $sb.ToString()
    if ($text.Length -gt $CapChars) {
        # Structural backstop only - see .DESCRIPTION. Should not fire for any realistic cap.
        $text = $text.Substring(0, $CapChars)
    }
    return $text
}
