function Get-GenAIInlineSegment {
    <#
    .SYNOPSIS
        Parses one line into colored display segments (inline code, bold, status glyphs).
    .DESCRIPTION
        Pure. Returns an ordered array of @{ Text; Color } whose texts concatenate to the
        marker-stripped display text. Inline code (`...`) -> Cyan, bold (**...**) -> White, and the
        status glyphs check/cross/warn -> Green/Red/Yellow; markers are stripped. Text outside any
        span uses BaseColor. Inside a fenced code block (-InCodeBlock) the whole line is one segment
        in BaseColor (no parsing). Unmatched markers are literal base text.
    .PARAMETER Line
        The line to parse.
    .PARAMETER BaseColor
        Color for non-span text.
    .PARAMETER InCodeBlock
        When set, returns the line unparsed as a single BaseColor segment.
    .EXAMPLE
        Get-GenAIInlineSegment -Line 'run `x` now' -BaseColor 'Gray'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Line = '', [string]$BaseColor = 'Gray', [switch]$InCodeBlock)

    if ($InCodeBlock) { return @(@{ Text = [string]$Line; Color = $BaseColor }) }

    $pattern = '(`[^`]+`)|(\*\*[^*]+\*\*)|([✅✔✖❌⚠]️?)'
    $segments = [System.Collections.Generic.List[hashtable]]::new()
    $pos = 0
    foreach ($m in [regex]::Matches($Line, $pattern)) {
        if ($m.Index -gt $pos) { $segments.Add(@{ Text = $Line.Substring($pos, $m.Index - $pos); Color = $BaseColor }) }
        if ($m.Groups[1].Success) {
            $segments.Add(@{ Text = $m.Value.Substring(1, $m.Value.Length - 2); Color = 'Cyan' })
        } elseif ($m.Groups[2].Success) {
            $segments.Add(@{ Text = $m.Value.Substring(2, $m.Value.Length - 4); Color = 'White' })
        } else {
            $cp = [int][char]$m.Value[0]
            $color = if ($cp -eq 0x26A0) { 'Yellow' } elseif ($cp -eq 0x274C -or $cp -eq 0x2716) { 'Red' } else { 'Green' }
            $segments.Add(@{ Text = $m.Value; Color = $color })
        }
        $pos = $m.Index + $m.Length
    }
    if ($pos -lt $Line.Length) { $segments.Add(@{ Text = $Line.Substring($pos); Color = $BaseColor }) }
    if ($segments.Count -eq 0) { $segments.Add(@{ Text = [string]$Line; Color = $BaseColor }) }
    return $segments.ToArray()
}
