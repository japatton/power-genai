$script:genAIInlineSegmentRx = [regex]::new('(`[^`]+`)|(\*\*[^*]+\*\*)|([✅✔✖❌⚠]️?)', [System.Text.RegularExpressions.RegexOptions]::Compiled)

function Get-GenAIInlineSegment {
    <#
    .SYNOPSIS
        Parses one line into colored display segments (inline code, bold, status glyphs).
    .DESCRIPTION
        Pure. Returns an ordered array of @{ Text; Color } whose texts concatenate to the
        marker-stripped display text. Color is a semantic ROLE token (not a literal ConsoleColor):
        inline code (`...`) -> 'code', bold (**...**) -> 'bold', and the status glyphs
        check/cross/warn -> 'glyph-ok'/'glyph-err'/'glyph-warn'; markers are stripped. Text outside
        any span uses BaseRole. Inside a fenced code block (-InCodeBlock) the whole line is one
        segment in BaseRole (no parsing). Unmatched markers are literal base text. Roles are resolved
        to colors downstream (Get-GenAIThemeConsoleColor / the TUI frame colorMap), so spans are
        theme-aware.
    .PARAMETER Line
        The line to parse.
    .PARAMETER BaseRole
        Role token for non-span text.
    .PARAMETER InCodeBlock
        When set, returns the line unparsed as a single BaseRole segment.
    .EXAMPLE
        Get-GenAIInlineSegment -Line 'run `x` now' -BaseRole 'text'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Line = '', [string]$BaseRole = 'text', [switch]$InCodeBlock)

    if ($InCodeBlock) { return @(@{ Text = [string]$Line; Color = $BaseRole }) }

    $segments = [System.Collections.Generic.List[hashtable]]::new()
    $pos = 0
    foreach ($m in $script:genAIInlineSegmentRx.Matches($Line)) {
        if ($m.Index -gt $pos) { $segments.Add(@{ Text = $Line.Substring($pos, $m.Index - $pos); Color = $BaseRole }) }
        if ($m.Groups[1].Success) {
            $segments.Add(@{ Text = $m.Value.Substring(1, $m.Value.Length - 2); Color = 'code' })
        } elseif ($m.Groups[2].Success) {
            $segments.Add(@{ Text = $m.Value.Substring(2, $m.Value.Length - 4); Color = 'bold' })
        } else {
            $cp = [int][char]$m.Value[0]
            $color = if ($cp -eq 0x26A0) { 'glyph-warn' } elseif ($cp -eq 0x274C -or $cp -eq 0x2716) { 'glyph-err' } else { 'glyph-ok' }
            $segments.Add(@{ Text = $m.Value; Color = $color })
        }
        $pos = $m.Index + $m.Length
    }
    if ($pos -lt $Line.Length) { $segments.Add(@{ Text = $Line.Substring($pos); Color = $BaseRole }) }
    if ($segments.Count -eq 0) { $segments.Add(@{ Text = [string]$Line; Color = $BaseRole }) }
    return $segments.ToArray()
}
