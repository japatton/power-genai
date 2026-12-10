function Get-GenAIStreamPartialLine {
    <#
    .SYNOPSIS
        The line a reply is in the middle of writing, as a display line - or $null when it should
        not be shown yet.
    .DESCRIPTION
        Pure. ConvertTo-GenAIStreamLine emits a line only once its newline arrives, so a paragraph
        the model writes as one long line used to appear all at once, seconds after its first word
        had been received. This reads the reducer's state (the unfinished text is State.Buf) and
        returns what can be shown NOW, coloured the same way the finished line will be.

        Returns $null - show nothing, and take down anything provisional already shown - when:
          - there is no unfinished text, or it is only whitespace;
          - a table is being buffered (State.Table), or the unfinished text could itself be a
            table row or delimiter. Tables are laid out whole, from their widest cell; a half-row
            drawn early would have to be un-drawn;
          - the unfinished text starts a code fence. Whether it opens or closes a block is not
            known until the line ends, and drawing it would mean guessing.

        The reducer's state is NOT advanced: the finished line is still emitted by
        ConvertTo-GenAIStreamLine, exactly as before, and replaces whatever this returned.
    .PARAMETER State
        The reducer state returned by ConvertTo-GenAIStreamLine.
    .EXAMPLE
        $partial = Get-GenAIStreamPartialLine -State $r.State
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([hashtable]$State)

    if (-not $State) { return $null }
    $buf = ([string]$State.Buf).TrimEnd("`r")
    if ([string]::IsNullOrWhiteSpace($buf)) { return $null }
    if ($State.Table) { return $null }
    $inCode = [bool]$State.InCode
    if ($buf.TrimStart().StartsWith([string]([char]96))) { return $null }        # a fence, or the start of one
    if (-not $inCode -and (Test-GenAITableRow -Line $buf) -ne 'None') { return $null }

    $col = Get-GenAILineColor -Line $buf -InCodeBlock $inCode
    $segs = @(Get-GenAIInlineSegment -Line $buf -BaseRole ([string]$col.Color) -InCodeBlock:$inCode)
    return @{ Text = $buf; Color = [string]$col.Color; Segments = $segs }
}
