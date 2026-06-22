function Get-GenAIGitDiffLine {
    <# .SYNOPSIS Unified line diff (LCS shortest edit script) -> hunk lines; @() if identical. #>
    [CmdletBinding()]
    param([string[]]$OldLines = @(), [string[]]$NewLines = @(), [int]$Context = 3)
    $m = $OldLines.Count; $n = $NewLines.Count
    # LCS length table
    $lcs = New-Object 'int[,]' ($m + 1), ($n + 1)
    for ($i = $m - 1; $i -ge 0; $i--) {
        for ($j = $n - 1; $j -ge 0; $j--) {
            if ($OldLines[$i] -ceq $NewLines[$j]) { $lcs[$i, $j] = $lcs[($i + 1), ($j + 1)] + 1 }
            else { $lcs[$i, $j] = [Math]::Max($lcs[($i + 1), $j], $lcs[$i, ($j + 1)]) }
        }
    }
    # backtrack into an op list: @{ Op='=','-','+'; Text }
    $ops = [System.Collections.Generic.List[object]]::new()
    $i = 0; $j = 0
    while ($i -lt $m -and $j -lt $n) {
        if ($OldLines[$i] -ceq $NewLines[$j]) { $ops.Add(@{ Op = '='; Text = $OldLines[$i] }); $i++; $j++ }
        elseif ($lcs[($i + 1), $j] -ge $lcs[$i, ($j + 1)]) { $ops.Add(@{ Op = '-'; Text = $OldLines[$i] }); $i++ }
        else { $ops.Add(@{ Op = '+'; Text = $NewLines[$j] }); $j++ }
    }
    while ($i -lt $m) { $ops.Add(@{ Op = '-'; Text = $OldLines[$i] }); $i++ }
    while ($j -lt $n) { $ops.Add(@{ Op = '+'; Text = $NewLines[$j] }); $j++ }
    if (-not ($ops | Where-Object { $_.Op -ne '=' })) { return @() }

    # group into hunks with up to $Context equal lines around changes
    $out = [System.Collections.Generic.List[string]]::new()
    $k = 0; $count = $ops.Count
    while ($k -lt $count) {
        if ($ops[$k].Op -eq '=') { $k++; continue }
        # start of a change run: include leading context already emitted? Simpler: find run bounds
        $start = $k
        $lead = [Math]::Min($Context, $start - 0)
        # collect change region extended by trailing context
        $end = $k
        while ($end -lt $count) {
            if ($ops[$end].Op -ne '=') { $end++; continue }
            # allow up to 2*Context consecutive '=' to bridge; else stop
            $run = 0; $t = $end
            while ($t -lt $count -and $ops[$t].Op -eq '=') { $run++; $t++ }
            if ($run -le ($Context * 2) -and $t -lt $count) { $end = $t } else { break }
        }
        $hunkStart = [Math]::Max(0, $start - $Context)
        $hunkEnd = [Math]::Min($count, $end + $Context)
        $oStart = 1; $nStart = 1; $oCount = 0; $nCount = 0
        for ($z = 0; $z -lt $hunkStart; $z++) { if ($ops[$z].Op -ne '+') { $oStart++ }; if ($ops[$z].Op -ne '-') { $nStart++ } }
        $body = [System.Collections.Generic.List[string]]::new()
        for ($z = $hunkStart; $z -lt $hunkEnd; $z++) {
            switch ($ops[$z].Op) {
                '=' { $body.Add(' ' + $ops[$z].Text); $oCount++; $nCount++ }
                '-' { $body.Add('-' + $ops[$z].Text); $oCount++ }
                '+' { $body.Add('+' + $ops[$z].Text); $nCount++ }
            }
        }
        $out.Add("@@ -$oStart,$oCount +$nStart,$nCount @@")
        foreach ($b in $body) { $out.Add($b) }
        $k = $hunkEnd
    }
    return $out.ToArray()
}

function Get-GenAIGitDiff {
    <# .SYNOPSIS Unified diff of the staged/HEAD blob vs the working file for a path. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Path)
    $rel = $Path -replace '\\', '/'
    $oldBytes = $null
    foreach ($e in (Read-GenAIGitIndex -RepoPath $RepoPath)) {
        if ($e.Path -eq $rel) { $oldBytes = (Get-GenAIGitObject -RepoPath $RepoPath -Id $e.Id).Content; break }
    }
    $abs = Join-Path $RepoPath ($rel -replace '/', '\')
    $newBytes = if (Test-Path -LiteralPath $abs) { [System.IO.File]::ReadAllBytes($abs) } else { [byte[]]@() }
    if (($oldBytes -and ([Array]::IndexOf($oldBytes, [byte]0) -ge 0)) -or `
        ($newBytes -and ([Array]::IndexOf($newBytes, [byte]0) -ge 0))) {
        return 'Binary files differ'
    }
    $oldText = if ($oldBytes) { [System.Text.Encoding]::UTF8.GetString($oldBytes) } else { '' }
    $newText = if ($newBytes) { [System.Text.Encoding]::UTF8.GetString($newBytes) } else { '' }
    $oldLines = if ($oldText -eq '') { @() } else { $oldText -split "`n" }
    $newLines = if ($newText -eq '') { @() } else { $newText -split "`n" }
    return (Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"
}
