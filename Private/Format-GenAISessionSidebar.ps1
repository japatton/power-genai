# Private/Format-GenAISessionSidebar.ps1
function Format-GenAISessionSidebar {
    <#
    .SYNOPSIS
        Renders the session switcher sidebar to padded role-tagged rows.
    .DESCRIPTION
        Pure. Returns exactly -Height rows, each @{ Text; Color; Inverse } with Text padded/truncated
        to -Width visible characters. Row 0 is the ' SESSIONS' title. Items render in the given order
        (registry sorts pinned-first); a single blank separator row marks the pinned->recent boundary.
        The active item is marked '* '; names truncate with an ellipsis. When -Focused, the row whose
        original Items index equals -Selected is flagged Inverse. Overflow yields a '+N more' row; an
        empty list yields a ' (no sessions)' hint. The frame applies real colors via the color map.
    .PARAMETER Items
        Array of @{ Name; Pinned; Active; Dirty } (WorkingDir is ignored here). Dirty renders a
        trailing dot in the 2-char mark when the session's working dir has uncommitted changes.
    .PARAMETER Selected
        Index into Items of the highlighted row (used only when Focused).
    .PARAMETER Focused
        Whether the panel currently has keyboard focus (drives the inverse-video highlight).
    .PARAMETER Width
        Sidebar width in visible columns.
    .PARAMETER Height
        Number of rows to emit (the viewport band height).
    .EXAMPLE
        $rows = Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $true -Width 28 -Height 20
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $Items,
        [int]$Selected = 0,
        [bool]$Focused = $false,
        [int]$Width = 28,
        [int]$Height = 10
    )

    $W = [Math]::Max(6, [int]$Width)
    $H = [Math]::Max(1, [int]$Height)
    $pad = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }
    $fit = { param([string]$s, [int]$n)
        if ($n -le 0) { return '' }
        if ($s.Length -gt $n) { return $s.Substring(0, [Math]::Max(0, $n - 1)) + [char]0x2026 }
        return $s
    }

    $rows = [System.Collections.Generic.List[psobject]]::new()
    $rows.Add([pscustomobject]@{ Text = (& $pad ' SESSIONS'); Color = 'header-title'; Inverse = $false })

    $items = @($Items)

    # Build display entries in registry order; one blank separator at the pinned->recent boundary.
    $entries = [System.Collections.Generic.List[hashtable]]::new()
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($i -gt 0 -and [bool]$items[$i - 1].Pinned -and -not [bool]$items[$i].Pinned) {
            $entries.Add(@{ Sep = $true })
        }
        $entries.Add(@{ Sep = $false; Item = $items[$i]; Index = $i })
    }

    $avail = [Math]::Max(1, $H - 1)   # rows after the title
    $shown = @($entries)
    $moreCount = 0
    if ($entries.Count -gt $avail) {
        $keep = $avail - 1            # leave one row for the '+N more' line
        if ($keep -lt 0) { $keep = 0 }
        $shown = if ($keep -gt 0) { @($entries[0..($keep - 1)]) } else { @() }
        $shownItems = @($shown | Where-Object { -not $_.Sep }).Count
        $moreCount = $items.Count - $shownItems
    }

    if ($items.Count -eq 0) {
        $rows.Add([pscustomobject]@{ Text = (& $pad ' (no sessions)'); Color = 'notice-dim'; Inverse = $false })
    }

    foreach ($entry in $shown) {
        if ($entry.Sep) {
            $rows.Add([pscustomobject]@{ Text = (& $pad ''); Color = 'separator'; Inverse = $false })
            continue
        }
        $it = $entry.Item
        $a = if ([bool]$it.Active) { '*' } else { ' ' }
        $d = if ([bool]$it.Dirty) { [char]0x25CF } else { ' ' }
        $mark = [string]$a + [string]$d
        $name = & $fit ([string]$it.Name) ($W - 2)
        $inv = ($Focused -and [int]$entry.Index -eq [int]$Selected)
        $rows.Add([pscustomobject]@{ Text = (& $pad ($mark + $name)); Color = 'text'; Inverse = $inv })
    }

    if ($moreCount -gt 0) {
        $rows.Add([pscustomobject]@{ Text = (& $pad ('  +' + $moreCount + ' more')); Color = 'notice-dim'; Inverse = $false })
    }

    while ($rows.Count -lt $H) { $rows.Add([pscustomobject]@{ Text = (& $pad ''); Color = 'text'; Inverse = $false }) }
    if ($rows.Count -gt $H) { $rows = [System.Collections.Generic.List[psobject]]@($rows[0..($H - 1)]) }
    return $rows.ToArray()
}
