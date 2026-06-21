function Format-GenAITuiHeaderPanel {
    <#
    .SYNOPSIS
        Renders the 6-row framed TUI header panel (floating logo + titlebar clock + info).
    .DESCRIPTION
        Pure. Returns exactly 6 ANSI rows, each exactly -Width visible chars. Row 0 is the titlebar
        (outer top border, wordmark left, Header.Clock right); rows 1-4 are the outer sides with the
        logo floating in the left LogoCols columns (the Sixel overlays them; no inner box) and the
        model/stream/JSON/turns/tokens/battery info reflowed onto the two middle rows beside it; row 5
        is the bottom border. Borders use 'separator', the wordmark/mascot 'header-title', info/clock
        'header-meta', the battery span its own level role. When LogoCols is 0 (no Sixel) the logo
        columns hold the centered [~_~]/'/|_|\' ASCII mascot. When -GradientFrom and -GradientTo are
        both supplied, the wordmark is rendered per-char via Get-GenAIGradientText (static); otherwise
        it is solid 'header-title'. Width too small -> single-line title padded to 6 rows.
    .PARAMETER Header
        TUI header state (Version, Model, StreamOn, JsonMode, Turns, Tokens, LastTurnSeconds,
        BatteryText, BatteryRole, Clock).
    .PARAMETER Width
        Total header width in visible columns.
    .PARAMETER ColorMap
        Role -> SGR code map.
    .PARAMETER LogoCols
        Columns reserved for the logo (Sixel overlay). 0 => ASCII mascot fallback.
    .PARAMETER GradientFrom
        Optional RGB start for the wordmark gradient (TrueColor only). Omit for a solid wordmark.
    .PARAMETER GradientTo
        Optional RGB end for the wordmark gradient.
    .EXAMPLE
        Format-GenAITuiHeaderPanel -Header $h -Width 80 -ColorMap $m -LogoCols 13 -GradientFrom @(59,194,212) -GradientTo @(212,59,180)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Header,
        [Parameter(Mandatory = $true)][int]$Width,
        [hashtable]$ColorMap = @{},
        [int]$LogoCols = 0,
        [int[]]$GradientFrom = $null,
        [int[]]$GradientTo = $null
    )

    $e = [char]27
    $W = [Math]::Max(8, $Width)
    $wrap = { param([string]$role, [string]$t)
        $c = $ColorMap[$role]; if (-not $c) { $c = 37 }
        "$e[" + $c + 'm' + $t + "$e[0m"
    }
    $render = { param($segs) ($segs | ForEach-Object { if ($null -ne $_.Raw) { [string]$_.Raw } else { & $wrap $_.R $_.T } }) -join '' }
    $padPlain = { param([string]$t) if ($t.Length -gt $W) { $t.Substring(0, $W) } else { $t.PadRight($W) } }

    $ver = [string]$Header.Version
    $wordmark = 'PowerGenAI v' + $ver
    $clock = [string]$Header.Clock
    $innerW = if ($LogoCols -gt 0) { $LogoCols } else { 9 }
    $infoW = $W - $innerW - 4

    $rows = [System.Collections.Generic.List[string]]::new()

    if ($W -lt 50 -or $infoW -lt 1 -or $innerW -lt 4) {
        $title = if ($clock) { $wordmark + '   ' + $clock } else { $wordmark }
        $rows.Add((& $wrap 'header-title' (& $padPlain ('  ' + $title))))
        while ($rows.Count -lt 6) { $rows.Add((& $wrap 'header-meta' (& $padPlain ''))) }
        return $rows.ToArray()
    }

    # Wordmark: gradient when both endpoints supplied, else solid header-title.
    $wordmarkSeg = if ($GradientFrom -and $GradientTo) {
        @{ Raw = (Get-GenAIGradientText -Text $wordmark -From $GradientFrom -To $GradientTo) }
    } else {
        @{ R = 'header-title'; T = $wordmark }
    }

    # Row 0: titlebar
    if ($clock) {
        $mid = [Math]::Max(0, $W - $wordmark.Length - $clock.Length - 8)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' }, $wordmarkSeg,
            @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ') }, @{ R = 'header-meta'; T = $clock }, @{ R = 'separator'; T = ' ─┐' }
        )))
    } else {
        $mid = [Math]::Max(0, $W - $wordmark.Length - 7)
        $rows.Add((& $render @(
            @{ R = 'separator'; T = '┌─ ' }, $wordmarkSeg, @{ R = 'separator'; T = (' ' + ('─' * $mid) + ' ─┐') }
        )))
    }

    # Logo region (no inner box): innerW blank cells the Sixel overlays, or the centered ASCII mascot.
    $center = { param([string]$s)
        if ($s.Length -ge $innerW) { return $s.Substring(0, $innerW) }
        $pad = $innerW - $s.Length
        (' ' * [Math]::Floor($pad / 2)) + $s + (' ' * [Math]::Ceiling($pad / 2))
    }
    $logoBlank = ' ' * $innerW
    if ($LogoCols -gt 0) {
        $logo1 = $logoBlank; $logo2 = $logoBlank; $mascotRole = 'separator'
    } else {
        $logo1 = & $center '[~_~]'; $logo2 = & $center '/|_|\'; $mascotRole = 'header-title'
    }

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

    # Row 1: blank logo + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $logoBlank }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 2: logo line 1 + info line A
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = $mascotRole; T = $logo1 }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit $lineA) }, @{ R = 'separator'; T = '│' }
    )))
    # Row 3: logo line 2 + info line B (+ battery span)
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
        @{ R = 'separator'; T = '│ ' }, @{ R = $mascotRole; T = $logo2 }, @{ R = 'separator'; T = ' ' }
    ) + $infoSegs + @(@{ R = 'separator'; T = '│' }))))
    # Row 4: blank logo + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $logoBlank }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
    # Row 5: outer bottom border
    $rows.Add((& $render @(@{ R = 'separator'; T = ('└' + ('─' * ($W - 2)) + '┘') })))

    return $rows.ToArray()
}
