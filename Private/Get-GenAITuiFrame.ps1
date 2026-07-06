function Get-GenAITuiFrame {
    <#
    .SYNOPSIS
        Composes the full TUI frame (header, viewport, status, input) as padded ANSI rows.
    .DESCRIPTION
        Pure. Returns @{ Rows = [string[]]; CursorCol = [int] } with EXACTLY State.Height rows,
        each padded to State.Width visible characters (padding instead of erase keeps the row
        diff pure). Layout: rows 1-3 header, 4..H-2 viewport (windowed by ScrollOffset over the
        wrap map, selection spans in inverse video), H-1 status (LIVE/TOP/percent + [N new] +
        transient status), H input ('> ' + h-scrolled editor buffer; CursorCol is the 1-based
        column where the writer parks the cursor).
    .PARAMETER State
        The TUI state hashtable.
    .EXAMPLE
        $frame = Get-GenAITuiFrame -State $state
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)

    $e = [char]27
    $W = [Math]::Max(20, [int]$State.Width)
    $H = [Math]::Max(8, [int]$State.Height)
    $viewH = $H - (Get-GenAITuiHeaderHeight) - 2

    $colorMap = if ($State.ColorMap) { $State.ColorMap } else { Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'default') -TrueColor:$false }
    $panelBg = [string]$colorMap['panel-bg']
    $padRow = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }
    $colorRow = { param([string]$plain, [string]$color)
        $code = $colorMap[$color]; if (-not $code) { $code = 37 }
        "$e[" + $code + 'm' + $plain + "$e[0m"
    }

    # Session sidebar column-split: when visible and wide enough, the viewport band is
    # content(contentW) + separator + sidebar(panelW). Otherwise contentW == W (no split, today's output).
    $contentW = Get-GenAITuiContentWidth -State $State
    $split = ($contentW -lt $W)
    $panelW = if ($split) { $W - $contentW - 1 } else { 0 }
    $padContent = { param([string]$t) if ($t.Length -gt $contentW) { $t.Substring(0, $contentW) } else { $t.PadRight($contentW) } }
    $sideRows = @()
    if ($split) {
        if ([string]$State.SidebarMode -eq 'task') {
            $task = if ($State.TaskPanel) { $State.TaskPanel.Task } else { $null }
            $sideRows = @(Format-GenAITaskSidebar -Task $task -Width $panelW -Height $viewH)
        } else {
            $sp = $State.SessionPanel
            $sideRows = @(Format-GenAISessionSidebar -Items $sp.Items -Selected ([int]$sp.Selected) -Focused ([bool]$sp.Focused) -Width $panelW -Height $viewH)
        }
    }
    $sepColored = & $colorRow ([string][char]0x2502) 'separator'
    $composeRow = { param([int]$v, [string]$contentColored)
        if (-not $split) { return $contentColored }
        $side = $sideRows[$v]
        $sideColored = if ([bool]$side.Inverse) { "$e[7m" + [string]$side.Text + "$e[0m" } else { & $colorRow ([string]$side.Text) ([string]$side.Color) }
        # Tint the sidebar panel (not the chat content, the separator, or focused inverse rows).
        if (-not [string]::IsNullOrEmpty($panelBg) -and -not [bool]$side.Inverse) {
            $sideColored = Add-GenAITuiPanelBackground -Row $sideColored -BgCode $panelBg
        }
        return $contentColored + $sepColored + $sideColored
    }

    $rows = [System.Collections.Generic.List[string]]::new()

    # --- Header (rows 1..6): framed panel (floating logo + titlebar clock + info) ---
    $hdr = $State.Header
    $logoCols = 0
    if ($hdr.LogoCols) { $logoCols = [Math]::Max(0, [Math]::Min([int]$hdr.LogoCols, $W - 20)) }
    foreach ($r in (Format-GenAITuiHeaderPanel -Header $hdr -Width $W -ColorMap $colorMap -LogoCols $logoCols -GradientFrom $State.GradientFrom -GradientTo $State.GradientTo)) {
        $rows.Add($r)
    }

    # --- Viewport (rows 4..H-2) ---
    $vis = @((Get-GenAITuiVisualLines -State $State -Width $contentW).ToArray())
    $maxOffset = [Math]::Max(0, $vis.Count - $viewH)
    $offset = [Math]::Max(0, [Math]::Min([int]$State.ScrollOffset, $maxOffset))
    $endIdx = $vis.Count - $offset
    $startIdx = [Math]::Max(0, $endIdx - $viewH)

    # Normalized selection bounds (only when active).
    $selA = $null; $selB = $null
    if ($State.Selection.Active) {
        $selA = $State.Selection.Anchor; $selB = $State.Selection.Focus
        if (($selB.Line -lt $selA.Line) -or ($selB.Line -eq $selA.Line -and $selB.Char -lt $selA.Char)) {
            $t = $selA; $selA = $selB; $selB = $t
        }
    }

    for ($v = 0; $v -lt $viewH; $v++) {
        $idx = $startIdx + $v
        if ($idx -ge $endIdx -or $idx -ge $vis.Count) {
            $rows.Add((& $composeRow $v (& $colorRow (& $padContent '') 'Gray')))
            continue
        }
        $row = $vis[$idx]
        $plain = & $padContent ([string]$row.Text)
        if ($row.Segments) {
            $selS = -1; $selE = -1
            if ($selA) {
                $rowStart = [int]$row.CharStart; $rowEnd = $rowStart + [int]$row.Length
                $li = [int]$row.LineIndex
                $sStart = if ($li -gt $selA.Line) { $rowStart } elseif ($li -eq $selA.Line) { [Math]::Max($rowStart, [int]$selA.Char) } else { $rowEnd + 1 }
                $sEnd = if ($li -lt $selB.Line) { $rowEnd } elseif ($li -eq $selB.Line) { [Math]::Min($rowEnd, [int]$selB.Char) } else { $rowStart - 1 }
                if ($li -ge $selA.Line -and $li -le $selB.Line -and $sEnd -gt $sStart) { $selS = $sStart - $rowStart; $selE = $sEnd - $rowStart }
            }
            $contentColored = Format-GenAISegmentRow -Segments $row.Segments -Width $contentW -ColorMap $colorMap -SelStart $selS -SelEnd $selE
            $rows.Add((& $composeRow $v $contentColored))
            continue
        }
        if ($selA) {
            # Overlap of [selA..selB] with this visual row's char range on its logical line.
            $rowStart = [int]$row.CharStart; $rowEnd = $rowStart + [int]$row.Length
            $li = [int]$row.LineIndex
            $sStart = if ($li -gt $selA.Line) { $rowStart } elseif ($li -eq $selA.Line) { [Math]::Max($rowStart, [int]$selA.Char) } else { $rowEnd + 1 }
            $sEnd = if ($li -lt $selB.Line) { $rowEnd } elseif ($li -eq $selB.Line) { [Math]::Min($rowEnd, [int]$selB.Char) } else { $rowStart - 1 }
            if ($li -ge $selA.Line -and $li -le $selB.Line -and $sEnd -gt $sStart) {
                $ls = $sStart - $rowStart; $le = $sEnd - $rowStart
                $pre = $plain.Substring(0, $ls)
                $mid = $plain.Substring($ls, $le - $ls)
                $post = $plain.Substring($le)
                $code = $colorMap[[string]$row.Color]; if (-not $code) { $code = 37 }
                $rows.Add((& $composeRow $v ("$e[" + $code + 'm' + $pre + "$e[7m" + $mid + "$e[27m" + $post + "$e[0m")))
                continue
            }
        }
        $rows.Add((& $composeRow $v (& $colorRow $plain ([string]$row.Color))))
    }

    # --- Status row (H-1) ---
    $scrollTxt = 'LIVE'
    if ($offset -gt 0) {
        $scrollTxt = if ($startIdx -eq 0) { 'TOP' } else { [string][int](100 * $startIdx / [Math]::Max(1, $vis.Count - $viewH)) + '%' }
    }
    $newTxt = ''; if ([int]$State.NewWhileScrolled -gt 0) { $newTxt = '  [' + $State.NewWhileScrolled + ' new]' }
    $extra = ''; if (-not [string]::IsNullOrWhiteSpace([string]$State.Status)) { $extra = '  ' + $State.Status }
    $rows.Add((& $colorRow (& $padRow ('  ' + $scrollTxt + $newTxt + $extra)) 'status'))

    # --- Input row (H) ---
    # Reverse-incremental-search mode repurposes the input row: (reverse-i-search)`query`: match
    if ($State.ReverseSearch -and $State.ReverseSearch.Active) {
        $q = [string]$State.ReverseSearch.Query
        $match = [string]$State.ReverseSearch.Match
        $rsLabel = "(reverse-i-search)``" + $q + "``: "
        $rsText = $rsLabel + $match
        $rows.Add((& $colorRow (& $padRow $rsText) 'Yellow'))
        $rsCursor = [Math]::Min($W, $rsLabel.Length + 1)
        return @{ Rows = $rows.ToArray(); CursorCol = $rsCursor }
    }
    $promptLabel = [string]$State.InputPrompt
    if ([string]::IsNullOrEmpty($promptLabel)) { $promptLabel = '> ' }
    $maxLabel = $W - 10
    if ($promptLabel.Length -gt $maxLabel) { $promptLabel = $promptLabel.Substring(0, $maxLabel - 3) + '...' }
    $vimMode = [string]$State.Input.VimMode
    if ($vimMode -eq 'Normal') { $promptLabel = '[N] ' + $promptLabel }
    elseif ($vimMode -eq 'Visual') { $promptLabel = '[V] ' + $promptLabel }
    $buf = [string]$State.Input.Buffer
    $cur = [int]$State.Input.Cursor
    $avail = $W - $promptLabel.Length
    $viewStart = [Math]::Max(0, $cur - $avail + 1)
    $viewLen = [Math]::Min($buf.Length - $viewStart, $avail)
    $view = if ($viewLen -gt 0) { $buf.Substring($viewStart, $viewLen) } else { '' }
    $rows.Add((& $colorRow (& $padRow ($promptLabel + $view)) 'input'))
    $cursorCol = $promptLabel.Length + ($cur - $viewStart) + 1   # 1-based screen column

    # --- Autocomplete dropdown (overlaid directly above the input row) ---
    # Overwrites the bottom viewport/status rows in place so the frame stays exactly H rows and
    # the input row + CursorCol are untouched. Candidate rows are windowed to keep Selected visible.
    if ($State.Autocomplete -and $State.Autocomplete.Visible -and @($State.Autocomplete.Candidates).Count -gt 0) {
        $cands = @($State.Autocomplete.Candidates)
        $sel = [int]$State.Autocomplete.Selected
        if ($sel -lt 0) { $sel = 0 }
        if ($sel -ge $cands.Count) { $sel = $cands.Count - 1 }

        $maxPopup = [Math]::Min(8, [Math]::Max(1, $viewH))
        $k = [Math]::Min($cands.Count, $maxPopup)
        $winStart = 0
        if ($sel -ge $k) { $winStart = $sel - $k + 1 }
        $shown = @($cands[$winStart..($winStart + $k - 1)])

        $nameW = 0
        foreach ($c in $shown) { $nameW = [Math]::Max($nameW, ('/' + [string]$c.Name).Length) }
        $nameW = [Math]::Min($nameW, [Math]::Max(4, $W - 12))

        for ($j = 0; $j -lt $k; $j++) {
            $c = $shown[$j]
            $absIdx = $winStart + $j
            $label = '/' + [string]$c.Name
            if ($label.Length -gt $nameW) { $label = $label.Substring(0, $nameW) }
            $more = ''
            if ($j -eq ($k - 1) -and $cands.Count -gt $k) { $more = '  (+' + ($cands.Count - $k) + ' more)' }
            $text = '  ' + $label.PadRight($nameW) + '  ' + [string]$c.Description + $more
            $plain = & $padRow $text
            $rowIdx = ($H - 1 - $k) + $j   # 0-based; input row is H-1, so popup ends at H-2
            if ($absIdx -eq $sel) {
                $rows[$rowIdx] = "$e[7m" + $plain + "$e[0m"      # selected: inverse video
            } else {
                $rows[$rowIdx] = & $colorRow $plain 'Cyan'
            }
        }
    }

    return @{ Rows = $rows.ToArray(); CursorCol = $cursorCol }
}
