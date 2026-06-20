# Private/Format-GenAITuiHeaderPanel.ps1
function Format-GenAITuiHeaderPanel {
    <#
    .SYNOPSIS
        Renders the 6-row framed TUI header panel (bordered logo + titlebar clock + info).
    .DESCRIPTION
        Pure. Returns exactly 6 ANSI rows, each exactly -Width visible chars. Row 0 is the titlebar
        (outer top border with the wordmark left and Header.Clock right); rows 1-4 are the outer sides
        enclosing an inner box (LogoCols wide) that frames the Sixel logo, with the model/stream/JSON/
        turns/tokens/battery info reflowed onto the two middle rows beside it; row 5 is the bottom
        border. Borders use the 'separator' role, the wordmark/mascot 'header-title', info/clock
        'header-meta', and the battery span its own level role. When LogoCols is 0 (no Sixel) the inner
        box holds the [~_~] ASCII mascot. When the width is too small for the panel, all 6 rows degrade
        to a single-line title (padded) so the geometry stays fixed.
    .PARAMETER Header
        The TUI header state (Version, Model, StreamOn, JsonMode, Turns, Tokens, LastTurnSeconds,
        BatteryText, BatteryRole, Clock).
    .PARAMETER Width
        Total header width in visible columns.
    .PARAMETER ColorMap
        Role -> SGR code map.
    .PARAMETER LogoCols
        Inner-box width (columns reserved for the Sixel). 0 => ASCII mascot fallback.
    .EXAMPLE
        Format-GenAITuiHeaderPanel -Header $state.Header -Width 80 -ColorMap $map -LogoCols 10
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Header,
        [Parameter(Mandatory = $true)][int]$Width,
        [hashtable]$ColorMap = @{},
        [int]$LogoCols = 0
    )

    $e = [char]27
    $W = [Math]::Max(8, $Width)
    $wrap = { param([string]$role, [string]$t)
        $c = $ColorMap[$role]; if (-not $c) { $c = 37 }
        "$e[" + $c + 'm' + $t + "$e[0m"
    }
    $render = { param($segs) ($segs | ForEach-Object { & $wrap $_.R $_.T }) -join '' }
    $padPlain = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }

    $ver = [string]$Header.Version
    $wordmark = 'PowerGenAI v' + $ver
    $clock = [string]$Header.Clock
    $innerW = if ($LogoCols -gt 0) { $LogoCols } else { 9 }
    $infoW = $W - $innerW - 4

    $rows = [System.Collections.Generic.List[string]]::new()

    # Narrow fallback: keep the fixed 6-row geometry but render a single-line title + blank rows.
    if ($W -lt 50 -or $infoW -lt 1 -or $innerW -lt 4) {
        $title = if ($clock) { $wordmark + '   ' + $clock } else { $wordmark }
        $rows.Add((& $wrap 'header-title' (& $padPlain ('  ' + $title))))
        while ($rows.Count -lt 6) { $rows.Add((& $wrap 'header-meta' (& $padPlain ''))) }
        return $rows.ToArray()
    }

    # Row 0: titlebar
    if ($clock) {
        $mid = [Math]::Max(0, $W - $wordmark.Length - $clock.Length - 8)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' },
            @{ R = 'header-title'; T = $wordmark },
            @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ') },
            @{ R = 'header-meta'; T = $clock },
            @{ R = 'separator'; T = ' ─┐' }
        )))
    } else {
        $mid = [Math]::Max(0, $W - $wordmark.Length - 7)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' },
            @{ R = 'header-title'; T = $wordmark },
            @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ─┐') }
        )))
    }

    # Inner-box content
    $cells = $innerW - 2
    $center = { param([string]$s)
        if ($s.Length -ge $cells) { return $s.Substring(0, $cells) }
        $pad = $cells - $s.Length
        (' ' * [Math]::Floor($pad / 2)) + $s + (' ' * [Math]::Ceiling($pad / 2))
    }
    if ($LogoCols -gt 0) {
        $content3 = ' ' * $cells; $content4 = ' ' * $cells; $mascotRole = 'separator'
    } else {
        $content3 = & $center '[~_~]'; $content4 = & $center '/|_|\'; $mascotRole = 'header-title'
    }
    $boxTop = '┌' + ('─' * $cells) + '┐'
    $boxBot = '└' + ('─' * $cells) + '┘'

    # Info lines
    $streamTxt = if ($Header.StreamOn) { 'on' } else { 'off' }
    $jsonTxt = [string]$Header.JsonMode; if ([string]::IsNullOrEmpty($jsonTxt)) { $jsonTxt = '?' }
    $lineA = 'Model: ' + [string]$Header.Model + '   STREAM ' + $streamTxt + '   JSON ' + $jsonTxt + '   turns ' + [string]$Header.Turns
    $tok = ''; if ([int]$Header.Tokens -gt 0) { $tok = 'tokens ' + $Header.Tokens }
    $lastS = ''
    if ($null -ne $Header.LastTurnSeconds) { $lastS = 'last ' + ([Math]::Floor([double]$Header.LastTurnSeconds * 10 + 0.5) / 10) + 's' }
    $lineB = (@($tok, $lastS) | Where-Object { $_ }) -join '   '
    $battText = [string]$Header.BatteryText
    $fit = { param([string]$t) if ($t.Length -gt $infoW) { $t.Substring(0, $infoW) } else { $t.PadRight($infoW) } }

    # Row 1: inner-box top + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $boxTop }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 2: logo row 1 + info line A
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = '│' }, @{ R = $mascotRole; T = $content3 }, @{ R = 'separator'; T = '│' }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit $lineA) }, @{ R = 'separator'; T = '│' }
    )))
    # Row 3: logo row 2 + info line B (+ battery span)
    if ($battText -and (($lineB.Length + 3 + $battText.Length) -le $infoW)) {
        $sep = if ($lineB) { '   ' } else { '' }
        $used = ($lineB + $sep + $battText)
        $tail = ' ' * ($infoW - $used.Length)
        $battRole = [string]$Header.BatteryRole; if (-not $battRole) { $battRole = 'header-meta' }
        $infoSegs = @(
            @{ R = 'header-meta'; T = ($lineB + $sep) },
            @{ R = $battRole; T = $battText },
            @{ R = 'header-meta'; T = $tail }
        )
    } else {
        $infoSegs = @(@{ R = 'header-meta'; T = (& $fit $lineB) })
    }
    $rows.Add((& $render (@(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = '│' }, @{ R = $mascotRole; T = $content4 }, @{ R = 'separator'; T = '│' }, @{ R = 'separator'; T = ' ' }
    ) + $infoSegs + @(@{ R = 'separator'; T = '│' }))))
    # Row 4: inner-box bottom + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $boxBot }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 5: outer bottom border
    $rows.Add((& $render @(@{ R = 'separator'; T = ('└' + ('─' * ($W - 2)) + '┘') })))

    return $rows.ToArray()
}
