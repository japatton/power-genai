function Get-GenAITuiFrame {
    <#
    .SYNOPSIS
        Composes the full TUI frame (header, viewport, status, input) as padded ANSI rows.
    .DESCRIPTION
        Pure. Returns @{ Rows = [string[]]; CursorCol = [int]; CursorRow = [int] } with EXACTLY
        State.Height rows, each padded to State.Width visible characters (padding instead of erase
        keeps the row diff pure). Layout: header rows, viewport (windowed by ScrollOffset over the
        wrap map, selection spans in inverse video), then the bottom region positioned by
        Get-GenAITuiBottomLayout: a status row, then either the classic single-row input (unboxed,
        byte-for-byte today's shape) or a rounded input box (grows 1..5 interior rows with the
        wrapped input) plus a footer strip (boxed, on wide/tall terminals). CursorCol/CursorRow are
        the 1-based column/row where the writer parks the cursor.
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
    $bottom = Get-GenAITuiBottomLayout -State $State
    $viewH = [int]$bottom.ViewH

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
            $tSel = if ($State.TaskPanel) { [int]$State.TaskPanel.Selected } else { -1 }
            $tFoc = if ($State.TaskPanel) { [bool]$State.TaskPanel.Focused } else { $false }
            $sideRows = @(Format-GenAITaskSidebar -Task $task -Selected $tSel -Focused $tFoc -Width $panelW -Height $viewH)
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

    # --- Status row (position from the bottom layout) ---
    $scrollTxt = 'LIVE'
    if ($offset -gt 0) {
        $scrollTxt = if ($startIdx -eq 0) { 'TOP' } else { [string][int](100 * $startIdx / [Math]::Max(1, $vis.Count - $viewH)) + '%' }
    }
    $newTxt = ''; if ([int]$State.NewWhileScrolled -gt 0) { $newTxt = '  [' + $State.NewWhileScrolled + ' new]' }
    $extra = ''; if (-not [string]::IsNullOrWhiteSpace([string]$State.Status)) { $extra = '  ' + $State.Status }
    $rows.Add((& $colorRow (& $padRow ('  ' + $scrollTxt + $newTxt + $extra)) 'status'))

    # --- Input area ---
    # The prompt label comes from the ONE shared composer (Get-GenAITuiPromptLabel) - the same call
    # Get-GenAITuiBottomLayout makes - so the wrapped-row geometry here can never disagree with the
    # layout's InteriorRows. Composed lazily: reverse-search paths never use it.

    $cursorRow = $H          # default: classic input row at the bottom
    $cursorCol = 1

    if (-not $bottom.Boxed) {
        # Classic single-row input (byte-for-byte today's behavior).
        if ($State.ReverseSearch -and $State.ReverseSearch.Active) {
            $q = [string]$State.ReverseSearch.Query
            $match = [string]$State.ReverseSearch.Match
            $rsLabel = "(reverse-i-search)``" + $q + "``: "
            $rsText = ($rsLabel + $match).Replace("`n", [string][char]0x21B5)   # one row: show a line break as a glyph
            $rows.Add((& $colorRow (& $padRow $rsText) 'Yellow'))
            return @{ Rows = $rows.ToArray(); CursorCol = [Math]::Min($W, $rsLabel.Length + 1); CursorRow = $H }
        }
        $promptLabel = Get-GenAITuiPromptLabel -State $State -Width $W
        $buf = [string]$State.Input.Buffer
        $cur = [int]$State.Input.Cursor
        $avail = $W - $promptLabel.Length
        $viewStart = [Math]::Max(0, $cur - $avail + 1)
        $viewLen = [Math]::Min($buf.Length - $viewStart, $avail)
        $view = if ($viewLen -gt 0) { $buf.Substring($viewStart, $viewLen) } else { '' }
        $view = $view.Replace("`n", [string][char]0x21B5)   # classic single-row input: same length, so the cursor math holds
        $rows.Add((& $colorRow (& $padRow ($promptLabel + $view)) 'input'))
        $cursorCol = $promptLabel.Length + ($cur - $viewStart) + 1
        $cursorRow = $H
    } else {
        # Rounded input box (grows with wrapped input) + footer.
        $innerW = [Math]::Max(1, $W - 4)
        $bh = [char]0x2500
        $topLine = [string][char]0x256D + ([string]$bh * ($W - 2)) + [string][char]0x256E
        $botLine = [string][char]0x2570 + ([string]$bh * ($W - 2)) + [string][char]0x256F
        $rows.Add((& $colorRow $topLine 'separator'))
        if ($State.ReverseSearch -and $State.ReverseSearch.Active) {
            $q = [string]$State.ReverseSearch.Query
            $match = [string]$State.ReverseSearch.Match
            $rsLabel = "(reverse-i-search)``" + $q + "``: "
            $inner = ($rsLabel + $match).Replace("`n", [string][char]0x21B5)
            if ($inner.Length -gt $innerW) { $inner = $inner.Substring(0, $innerW) }
            $rows.Add((& $colorRow ([string][char]0x2502 + ' ' + $inner.PadRight($innerW) + ' ' + [string][char]0x2502) 'input'))
            $cursorRow = [int]$bottom.BoxTopIdx + 1
            $cursorCol = [Math]::Min($W - 2, $rsLabel.Length + 3)
        } else {
            $promptLabel = Get-GenAITuiPromptLabel -State $State -Width $W
            $il = Get-GenAITuiInputLayout -Prompt $promptLabel -Buffer ([string]$State.Input.Buffer) -Cursor ([int]$State.Input.Cursor) -Width $W
            foreach ($ir in @($il.Rows)) {
                $rows.Add((& $colorRow ([string][char]0x2502 + ' ' + ([string]$ir).PadRight($innerW) + ' ' + [string][char]0x2502) 'input'))
            }
            $cursorRow = [int]$bottom.BoxTopIdx + 1 + [int]$il.CursorRow
            $cursorCol = 3 + [int]$il.CursorCol
        }
        $rows.Add((& $colorRow $botLine 'separator'))
        $fd = $State.FooterData
        if (-not $fd) { $fd = @{} }
        $footer = Format-GenAIFooter -Session ([string]$fd.Session) -Model ([string]$fd.Model) -Provider ([string]$fd.Provider) -GitSpan ([string]$fd.GitSpan) -TaskDone ([int]$fd.TaskDone) -TaskTotal ([int]$fd.TaskTotal) -Width $W
        $rows.Add((& $colorRow (& $padRow $footer) 'notice-dim'))
    }

    # --- Autocomplete dropdown (overlaid directly above the input area) ---
    # Overwrites the bottom viewport/status rows in place so the frame stays exactly H rows and
    # the input area + cursor are untouched. Candidate rows are windowed to keep Selected visible.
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

        # 0-based index of the row just above the input area: classic = H-2 (above the input row);
        # boxed = BoxTopIdx-2 (above the box top).
        $anchorEnd = if ($bottom.Boxed) { [int]$bottom.BoxTopIdx - 2 } else { $H - 2 }
        for ($j = 0; $j -lt $k; $j++) {
            $c = $shown[$j]
            $absIdx = $winStart + $j
            $label = '/' + [string]$c.Name
            if ($label.Length -gt $nameW) { $label = $label.Substring(0, $nameW) }
            $more = ''
            if ($j -eq ($k - 1) -and $cands.Count -gt $k) { $more = '  (+' + ($cands.Count - $k) + ' more)' }
            $text = '  ' + $label.PadRight($nameW) + '  ' + [string]$c.Description + $more
            $plain = & $padRow $text
            $rowIdx = ($anchorEnd - $k) + $j + 1
            if ($rowIdx -ge 0 -and $rowIdx -lt $rows.Count) {
                if ($absIdx -eq $sel) {
                    $rows[$rowIdx] = "$e[7m" + $plain + "$e[0m"
                } else {
                    $rows[$rowIdx] = & $colorRow $plain 'Cyan'
                }
            }
        }
    }

    return @{ Rows = $rows.ToArray(); CursorCol = $cursorCol; CursorRow = $cursorRow }
}
