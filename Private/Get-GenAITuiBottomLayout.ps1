# Private/Get-GenAITuiBottomLayout.ps1
function Get-GenAITuiPromptLabel {
    <# .SYNOPSIS Compose the input prompt label (default '> ', Width-10 ellipsis truncation, vim badge).
       .DESCRIPTION Pure. The ONE shared composer used by both Get-GenAITuiFrame and
       Get-GenAITuiBottomLayout so the label they wrap is byte-identical and the interior-row counts
       can never disagree. Order matches the frame's historical code exactly: read State.InputPrompt
       (default '> '), truncate to Width-10 with a '...' suffix, THEN prepend the '[N] '/'[V] ' vim
       prefix from State.Input.VimMode. .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State, [Parameter(Mandatory = $true)][int]$Width)
    $promptLabel = [string]$State.InputPrompt
    if ([string]::IsNullOrEmpty($promptLabel)) { $promptLabel = '> ' }
    $maxLabel = $Width - 10
    if ($promptLabel.Length -gt $maxLabel) { $promptLabel = $promptLabel.Substring(0, $maxLabel - 3) + '...' }
    $vimMode = [string]$State.Input.VimMode
    if ($vimMode -eq 'Normal') { $promptLabel = '[N] ' + $promptLabel }
    elseif ($vimMode -eq 'Visual') { $promptLabel = '[V] ' + $promptLabel }
    return $promptLabel
}

function Get-GenAITuiInputLayout {
    <# .SYNOPSIS Character-wrap the input (prompt + buffer) into 1..5 shown rows with cursor mapping.
       .DESCRIPTION Pure. innerW = Width - 4 (the box interior). A line break in the buffer starts a
       new row; each logical line is then character-wrapped on its own. The cursor may sit one past
       the end of ANY logical line (an end-of-line cell), so each line counts len+1 cells - for a
       buffer with no line break that is exactly the old single-line arithmetic. When TotalRows > 5,
       a 5-row window is shown keeping the cursor row visible (tail-preferred). Rows/CursorRow/
       CursorCol describe the SHOWN window. .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([string]$Prompt = '', [string]$Buffer = '', [int]$Cursor = 0, [Parameter(Mandatory = $true)][int]$Width)
    $innerW = [Math]::Max(1, $Width - 4)
    $text = $Prompt + $Buffer
    $curIdx = $Prompt.Length + [Math]::Max(0, [Math]::Min($Cursor, $Buffer.Length))
    # Lay out every logical line. $lineStart is the index in $text of the current line's first
    # character; a line of length L owns indices lineStart..lineStart+L, the last being its
    # end-of-line cell (which is also where the line-break character sits in $text).
    $allRows = [System.Collections.Generic.List[string]]::new()
    $curRowAbs = 0
    $curCol = 0
    $lineStart = 0
    foreach ($seg in $text.Split([char]10)) {
        $segRows = [Math]::Max(1, [int][Math]::Ceiling(($seg.Length + 1) / [double]$innerW))
        if ($curIdx -ge $lineStart -and $curIdx -le ($lineStart + $seg.Length)) {
            $off = $curIdx - $lineStart
            $curRowAbs = $allRows.Count + [int][Math]::Floor($off / $innerW)
            $curCol = $off % $innerW
        }
        for ($sr = 0; $sr -lt $segRows; $sr++) {
            $start = $sr * $innerW
            $len = [Math]::Max(0, [Math]::Min($innerW, $seg.Length - $start))
            $allRows.Add($(if ($len -gt 0) { $seg.Substring($start, $len) } else { '' }))
        }
        $lineStart += $seg.Length + 1
    }
    $total = $allRows.Count
    $shownCount = [Math]::Min(5, $total)
    $winStart = 0
    if ($total -gt 5) {
        $winStart = [Math]::Max(0, [Math]::Min($curRowAbs - 4, $total - 5))
        if ($curRowAbs -ge ($winStart + 5)) { $winStart = $curRowAbs - 4 }
        if ($curRowAbs -lt $winStart) { $winStart = $curRowAbs }
    }
    $rows = [System.Collections.Generic.List[string]]::new()
    for ($r = $winStart; $r -lt ($winStart + $shownCount); $r++) { $rows.Add($allRows[$r]) }
    return @{ Rows = $rows.ToArray(); CursorRow = ($curRowAbs - $winStart); CursorCol = $curCol; TotalRows = $total }
}

function Get-GenAITuiBottomLayout {
    <# .SYNOPSIS The single geometry source for the TUI's bottom region (status/input/footer).
       .DESCRIPTION Pure. Boxed (Height>=15 and Width>=40): status row, a rounded input box growing
       1..5 interior rows with the wrapped input (1 during reverse-search), and a footer on the last
       row; ViewH shrinks to fit. Unboxed: EXACTLY the classic layout (status H-1, input H). Used by
       the frame, the mouse mapping, the scroll geometry, and every spinner row - so the bottom
       region can never disagree with itself. .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)
    $H = [int]$State.Height
    $W = [int]$State.Width
    $hh = Get-GenAITuiHeaderHeight
    $boxed = ($H -ge 15 -and $W -ge 40)
    if (-not $boxed) {
        return @{ Boxed = $false; InteriorRows = 1; ViewH = [Math]::Max(1, $H - $hh - 2); StatusRowIdx = $H - 1; BoxTopIdx = 0; FooterRowIdx = 0 }
    }
    $interior = 1
    if (-not ($State.ReverseSearch -and $State.ReverseSearch.Active)) {
        $promptLabel = Get-GenAITuiPromptLabel -State $State -Width $W
        $il = Get-GenAITuiInputLayout -Prompt $promptLabel -Buffer ([string]$State.Input.Buffer) -Cursor ([int]$State.Input.Cursor) -Width $W
        $interior = @($il.Rows).Count
    }
    $viewH = [Math]::Max(1, $H - $hh - $interior - 4)
    $statusRow = $hh + $viewH + 1
    return @{ Boxed = $true; InteriorRows = $interior; ViewH = $viewH; StatusRowIdx = $statusRow; BoxTopIdx = $statusRow + 1; FooterRowIdx = $H }
}

function Get-GenAITuiStatusRow {
    <# .SYNOPSIS The 1-based screen row of the status line (where the thinking spinner writes). #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)
    return [int](Get-GenAITuiBottomLayout -State $State).StatusRowIdx
}
