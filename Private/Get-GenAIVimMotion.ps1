function Get-GenAIVimMotion {
    <#
    .SYNOPSIS
        Computes a vim motion target on a single-line buffer (pure).
    .DESCRIPTION
        Returns @{ Move; OpStart; OpEnd } where Move is where the cursor lands for a plain motion and
        [OpStart, OpEnd) is the half-open range an operator (d/c/y) would affect. Words are maximal
        runs of \w; punctuation runs are maximal runs of non-\w non-space; BIGWORDS are whitespace-
        delimited. Supports h l 0 ^ $ w W b B e E and f/t/F/T (with -Target and -Count). Never throws;
        all indices are clamped to [0, len].
    .PARAMETER Buffer
        The line text.
    .PARAMETER Cursor
        Current cursor index (0..len).
    .PARAMETER Motion
        One of: h l 0 ^ $ w W b B e E f t F T.
    .PARAMETER Count
        Repeat count (>=1).
    .PARAMETER Target
        Target character for f/t/F/T.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [string]$Buffer = '',
        [int]$Cursor = 0,
        [string]$Motion = '',
        [int]$Count = 1,
        $Target = $null
    )

    $len  = $Buffer.Length
    $maxN = [Math]::Max(0, $len - 1)
    $n    = [Math]::Max(1, $Count)
    $c    = [Math]::Min([Math]::Max(0, $Cursor), $len)
    $tgt  = if ($null -ne $Target) { [string]$Target } else { '' }

    # class: 0 = whitespace, 1 = word (\w) or any non-space when $big, 2 = punctuation
    $cls = {
        param($i, $big)
        if ($i -lt 0 -or $i -ge $len) { return -1 }
        $chr = [string]$Buffer[$i]
        if ($chr -match '\s') { 0 }
        elseif ($big) { 1 }
        elseif ($chr -match '\w') { 1 }
        else { 2 }
    }
    $nextStart = {
        param($pos, $big)
        $i = $pos
        if ($i -ge $len) { return $len }
        $sc = & $cls $i $big
        if ($sc -ne 0) { while ($i -lt $len -and (& $cls $i $big) -eq $sc) { $i++ } }
        while ($i -lt $len -and (& $cls $i $big) -eq 0) { $i++ }
        return [Math]::Min($i, $len)
    }
    $prevStart = {
        param($pos, $big)
        $i = $pos - 1
        while ($i -ge 0 -and (& $cls $i $big) -eq 0) { $i-- }
        if ($i -lt 0) { return 0 }
        $pc = & $cls $i $big
        while ($i -ge 0 -and (& $cls $i $big) -eq $pc) { $i-- }
        return [Math]::Max(0, $i + 1)
    }
    $wordEnd = {
        param($pos, $big)
        $i = $pos + 1
        while ($i -lt $len -and (& $cls $i $big) -eq 0) { $i++ }
        if ($i -ge $len) { return $maxN }
        $ec = & $cls $i $big
        while ($i + 1 -lt $len -and (& $cls ($i + 1) $big) -eq $ec) { $i++ }
        return [Math]::Min($i, $maxN)
    }
    $findFwd = {
        param($target, $cnt)
        $hit = -1; $seen = 0
        for ($i = $c + 1; $i -lt $len; $i++) {
            if (([string]$Buffer[$i]) -eq $target) { $seen++; if ($seen -ge $cnt) { $hit = $i; break } }
        }
        return $hit
    }
    $findBack = {
        param($target, $cnt)
        $hit = -1; $seen = 0
        for ($i = $c - 1; $i -ge 0; $i--) {
            if (([string]$Buffer[$i]) -eq $target) { $seen++; if ($seen -ge $cnt) { $hit = $i; break } }
        }
        return $hit
    }

    $move = $c; $opStart = $c; $opEnd = $c

    switch -CaseSensitive ($Motion) {
        'h' { $move = [Math]::Max(0, $c - $n);            $opStart = $move; $opEnd = $c }
        'l' { $move = [Math]::Min($maxN, $c + $n);        $opStart = $c;    $opEnd = [Math]::Min($len, $c + $n) }
        '0' { $move = 0;                                  $opStart = 0;     $opEnd = $c }
        '^' {
            $i = 0; while ($i -lt $len -and ([string]$Buffer[$i]) -match '\s') { $i++ }
            if ($i -ge $len) { $i = $maxN }
            $move = $i; $opStart = [Math]::Min($i, $c); $opEnd = [Math]::Max($i, $c)
        }
        '$' { $move = $maxN;                              $opStart = $c;    $opEnd = $len }
        'w' { $p = $c; for ($k=0; $k -lt $n; $k++) { $p = & $nextStart $p $false }; $move = [Math]::Min($maxN, $p); $opStart = $c; $opEnd = $p }
        'W' { $p = $c; for ($k=0; $k -lt $n; $k++) { $p = & $nextStart $p $true  }; $move = [Math]::Min($maxN, $p); $opStart = $c; $opEnd = $p }
        'b' { $p = $c; for ($k=0; $k -lt $n; $k++) { $p = & $prevStart $p $false }; $move = $p; $opStart = $p; $opEnd = $c }
        'B' { $p = $c; for ($k=0; $k -lt $n; $k++) { $p = & $prevStart $p $true  }; $move = $p; $opStart = $p; $opEnd = $c }
        'e' { $p = $c; for ($k=0; $k -lt $n; $k++) { $p = & $wordEnd $p $false }; $move = $p; $opStart = $c; $opEnd = [Math]::Min($len, $p + 1) }
        'E' { $p = $c; for ($k=0; $k -lt $n; $k++) { $p = & $wordEnd $p $true  }; $move = $p; $opStart = $c; $opEnd = [Math]::Min($len, $p + 1) }
        'f' { $h = & $findFwd  $tgt $n; if ($h -ge 0) { $move = $h;          $opStart = $c; $opEnd = $h + 1 } }
        't' { $h = & $findFwd  $tgt $n; if ($h -ge 0) { $move = [Math]::Max($c, $h - 1); $opStart = $c; $opEnd = $h } }
        'F' { $h = & $findBack $tgt $n; if ($h -ge 0) { $move = $h;          $opStart = $h; $opEnd = $c } }
        'T' { $h = & $findBack $tgt $n; if ($h -ge 0) { $move = [Math]::Min($maxN, $h + 1); $opStart = $h + 1; $opEnd = $c } }
    }

    return @{
        Move    = [Math]::Max(0, [Math]::Min([int]$move, $maxN))
        OpStart = [Math]::Max(0, [Math]::Min([int]$opStart, $len))
        OpEnd   = [Math]::Max(0, [Math]::Min([int]$opEnd, $len))
    }
}
