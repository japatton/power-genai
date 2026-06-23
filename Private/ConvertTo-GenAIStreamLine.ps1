function ConvertTo-GenAIStreamLine {
    <#
    .SYNOPSIS
        Pure reducer turning streamed text chunks into completed, colorized display lines.
    .DESCRIPTION
        Accumulates chunk text in a small state (@{ Buf; InCode }), emitting one entry per
        completed newline-terminated line as @{ Text; Color } (color via Get-GenAILineColor,
        which also advances the code-fence state). -Flush emits any trailing partial line.
        Shared by the classic Write-Host streaming path and the TUI buffer path so both render
        identically from a single source of truth.
    .PARAMETER State
        The reducer state from the previous call; $null starts fresh.
    .PARAMETER Text
        New chunk text (may contain zero or more newlines).
    .PARAMETER Flush
        Emit the buffered trailing partial line (end of stream).
    .EXAMPLE
        $r = ConvertTo-GenAIStreamLine -State $r.State -Text $chunk
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same inputs -> same outputs.
    #>
    [CmdletBinding()]
    param(
        [hashtable]$State,
        [string]$Text = '',
        [switch]$Flush
    )

    if (-not $State) { $State = @{ Buf = ''; InCode = $false; Table = $null } }
    $buf = [string]$State.Buf + $Text
    $inCode = [bool]$State.InCode
    $table = $State.Table   # $null, or a [List[string]] of buffered raw table rows
    $lines = [System.Collections.Generic.List[hashtable]]::new()
    if ($buf.Contains("`n") -or $Flush) {
    $width = if ($script:genAITuiState -and $script:genAITuiState.Width) { [Math]::Max(20, [int]$script:genAITuiState.Width) } else { 80 }
    $ascii = -not (Test-GenAIColorSupported)

    # Emit one ordinary line (paragraph/code) with inline segments; returns the new InCode.
    $emitNormal = {
        param($line, [bool]$code)
        $col = Get-GenAILineColor -Line $line -InCodeBlock $code
        $segs = @(Get-GenAIInlineSegment -Line $line -BaseRole ([string]$col.Color) -InCodeBlock:$code)
        $lines.Add(@{ Text = $line; Color = [string]$col.Color; Segments = $segs })
        [bool]$col.InCodeBlock
    }
    # Render a buffered table block to bordered segment-lines.
    $renderTable = {
        param($tbl)
        foreach ($tl in @(Format-GenAITable -Rows $tbl.ToArray() -Width $width -Ascii:$ascii -Mono:$ascii)) { $lines.Add($tl) }
    }
    # Process one completed line; returns @{ InCode; Table } (new state). Mutates $lines by reference.
    $consume = {
        param($line, [bool]$code, $tbl)
        $isFence = $line.StartsWith([string]([char]96) * 3)
        $kind = if ($code -or $isFence) { 'None' } else { Test-GenAITableRow -Line $line }

        if ($tbl) {
            if ($kind -eq 'Delimiter') {
                if ($tbl.Count -ge 2 -and (Test-GenAITableRow -Line $tbl[$tbl.Count - 1]) -eq 'Pipe') {
                    # A delimiter inside a confirmed table: the last buffered row begins a NEW table.
                    $newHeader = $tbl[$tbl.Count - 1]
                    $tbl.RemoveAt($tbl.Count - 1)
                    & $renderTable $tbl
                    $tbl = [System.Collections.Generic.List[string]]::new()
                    $tbl.Add($newHeader); $tbl.Add($line)
                    return @{ InCode = $code; Table = $tbl }
                }
                $tbl.Add($line); return @{ InCode = $code; Table = $tbl }
            }
            if ($tbl.Count -ge 2 -and $kind -eq 'Pipe') { $tbl.Add($line); return @{ InCode = $code; Table = $tbl } }
            if ($tbl.Count -eq 1) { $code = & $emitNormal $tbl[0] $code; $tbl = $null }   # lone pipe -> ordinary text
            else { & $renderTable $tbl; $tbl = $null }                                     # confirmed table closes
        }
        if (-not $tbl -and $kind -eq 'Pipe') {
            $tbl = [System.Collections.Generic.List[string]]::new(); $tbl.Add($line)
            return @{ InCode = $code; Table = $tbl }
        }
        $code = & $emitNormal $line $code   # ordinary line (incl. a delimiter with no preceding pipe)
        return @{ InCode = $code; Table = $tbl }
    }

    while ($buf.Contains("`n")) {
        $nl = $buf.IndexOf("`n"); $line = $buf.Substring(0, $nl).TrimEnd("`r"); $buf = $buf.Substring($nl + 1)
        $r = & $consume $line $inCode $table; $inCode = $r.InCode; $table = $r.Table
    }
    if ($Flush) {
        if ($buf.Length -gt 0) { $r = & $consume $buf $inCode $table; $inCode = $r.InCode; $table = $r.Table; $buf = '' }
        if ($table) {
            if ($table.Count -ge 2) { & $renderTable $table } else { $inCode = & $emitNormal $table[0] $inCode }
            $table = $null
        }
    }
    }

    return @{ State = @{ Buf = $buf; InCode = $inCode; Table = $table }; Lines = $lines.ToArray() }
}
