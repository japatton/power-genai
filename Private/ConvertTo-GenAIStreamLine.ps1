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

    if (-not $State) { $State = @{ Buf = ''; InCode = $false } }
    $buf = [string]$State.Buf + $Text
    $inCode = [bool]$State.InCode
    $lines = [System.Collections.Generic.List[hashtable]]::new()

    while ($buf.Contains("`n")) {
        $nl = $buf.IndexOf("`n")
        $line = $buf.Substring(0, $nl).TrimEnd("`r")
        $buf = $buf.Substring($nl + 1)
        $col = Get-GenAILineColor -Line $line -InCodeBlock $inCode
        $lines.Add(@{ Text = $line; Color = [string]$col.Color })
        $inCode = [bool]$col.InCodeBlock
    }
    if ($Flush -and $buf.Length -gt 0) {
        $col = Get-GenAILineColor -Line $buf -InCodeBlock $inCode
        $lines.Add(@{ Text = $buf; Color = [string]$col.Color })
        $inCode = [bool]$col.InCodeBlock
        $buf = ''
    }

    return @{ State = @{ Buf = $buf; InCode = $inCode }; Lines = $lines.ToArray() }
}
