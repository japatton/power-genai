# Private/Format-GenAITaskSidebar.ps1
function Format-GenAITaskSidebar {
    <#
    .SYNOPSIS
        Renders the active task into padded role-tagged sidebar rows (pure).
    .DESCRIPTION
        Returns exactly -Height rows, each @{ Text; Color; Inverse=$false } padded/truncated to -Width.
        Row 0 is the ' TASK' title. With a task: a name row, a 'status . done/total done' row, a
        separator, then one row per step ('<glyph> <num> <desc>'); when steps exceed the room the window
        centers on the active step (or the SELECTED step when focused) and a ' +N more' row reports the
        remainder. A $null -Task renders a ' (no active task)' hint. Step glyph/color by status:
        done U+2713/glyph-ok, active U+25B8/heading, pending U+2022/text, failed U+2717/notice-warn,
        skipped U+2013/notice-dim. When -Focused, the step row whose index equals -Selected is marked
        Inverse=$true (the session-sidebar selection mechanism); otherwise every row is Inverse=$false.
    .PARAMETER Task
        The snapshot object @{ Name; Status; Done; Total; Steps=@(@{Num;Desc;Status}) } or $null.
    .PARAMETER Selected
        The 0-based index (into the snapshot Steps array) of the highlighted step, or -1 for none.
    .PARAMETER Focused
        When $true, the -Selected step row renders Inverse and the overflow window biases to keep it visible.
    .PARAMETER Width
        Panel width in visible columns.
    .PARAMETER Height
        Number of rows to emit (the viewport band height).
    .EXAMPLE
        $rows = Format-GenAITaskSidebar -Task $snap -Selected 1 -Focused $true -Width 28 -Height 20
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param($Task, [int]$Selected = -1, [bool]$Focused = $false, [int]$Width = 28, [int]$Height = 10)

    $W = [Math]::Max(6, [int]$Width)
    $H = [Math]::Max(1, [int]$Height)
    $pad = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }
    $fit = { param([string]$s, [int]$n)
        if ($n -le 0) { return '' }
        if ($s.Length -gt $n) { return $s.Substring(0, [Math]::Max(0, $n - 1)) + [char]0x2026 }
        return $s
    }
    $glyph = { param([string]$st)
        switch ($st) {
            'done'    { @{ G = [char]0x2713; C = 'glyph-ok' } }
            'active'  { @{ G = [char]0x25B8; C = 'heading' } }
            'failed'  { @{ G = [char]0x2717; C = 'notice-warn' } }
            'skipped' { @{ G = [char]0x2013; C = 'notice-dim' } }
            default   { @{ G = [char]0x2022; C = 'text' } }
        }
    }
    $finish = {
        param($list)
        while ($list.Count -lt $H) { $list.Add([pscustomobject]@{ Text = (& $pad ''); Color = 'text'; Inverse = $false }) }
        if ($list.Count -gt $H) { $list = [System.Collections.Generic.List[psobject]]@($list[0..($H - 1)]) }
        return $list.ToArray()
    }

    $rows = [System.Collections.Generic.List[psobject]]::new()
    $rows.Add([pscustomobject]@{ Text = (& $pad ' TASK'); Color = 'header-title'; Inverse = $false })

    if (-not $Task) {
        $rows.Add([pscustomobject]@{ Text = (& $pad ' (no active task)'); Color = 'notice-dim'; Inverse = $false })
        return (& $finish $rows)
    }

    $rows.Add([pscustomobject]@{ Text = (& $pad (' ' + (& $fit ([string]$Task.Name) ($W - 1)))); Color = 'text'; Inverse = $false })
    $prog = ' ' + [string]$Task.Status + ' ' + [char]0x00B7 + ' ' + [string]$Task.Done + '/' + [string]$Task.Total + ' done'
    $rows.Add([pscustomobject]@{ Text = (& $pad (& $fit $prog $W)); Color = 'notice-dim'; Inverse = $false })
    $rows.Add([pscustomobject]@{ Text = (& $pad ''); Color = 'separator'; Inverse = $false })

    $steps = @($Task.Steps)
    $avail = [Math]::Max(0, $H - 4)   # step rows after title + name + progress + separator
    $activeIdx = 0
    for ($i = 0; $i -lt $steps.Count; $i++) { if ([string]$steps[$i].Status -eq 'active') { $activeIdx = $i; break } }

    # The overflow window centers on the active step; when focused, bias it to the SELECTED step instead.
    $centerIdx = if ($Focused -and $Selected -ge 0 -and $Selected -lt $steps.Count) { $Selected } else { $activeIdx }

    if ($steps.Count -le $avail) {
        $window = @($steps); $moreCount = 0; $winStart = 0
    } else {
        $win = [Math]::Max(1, $avail - 1)   # reserve one row for '+N more'
        $winStart = [Math]::Max(0, [Math]::Min($centerIdx - [int][Math]::Floor($win / 2), $steps.Count - $win))
        $window = @($steps[$winStart..($winStart + $win - 1)])
        $moreCount = $steps.Count - $win
    }

    for ($j = 0; $j -lt $window.Count; $j++) {
        $s = $window[$j]
        $g = & $glyph ([string]$s.Status)
        $line = ' ' + [string]$g.G + ' ' + [string]$s.Num + ' ' + [string]$s.Desc
        $inv = ($Focused -and ($winStart + $j) -eq $Selected)
        $rows.Add([pscustomobject]@{ Text = (& $pad (& $fit $line $W)); Color = [string]$g.C; Inverse = $inv })
    }
    if ($moreCount -gt 0) {
        $rows.Add([pscustomobject]@{ Text = (& $pad (' +' + $moreCount + ' more')); Color = 'notice-dim'; Inverse = $false })
    }
    return (& $finish $rows)
}
