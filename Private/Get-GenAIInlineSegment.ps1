# Alternation groups (precedence = left-to-right): 1=code, 2=bold (must win over italics),
# 3=status glyphs, 4=*italic*, 5=_italic_, 6=markdown link (7=text, 8=url nested inside 6),
# 9=bare URL. Italics require a non-space, non-marker first char so multiplication/identifiers
# and empty markers do not match. Underscore italics additionally never fire intra-word
# ((?<!\w)..(?!\w), the CommonMark rule), so env vars / snake_case names
# (POWERGENAI_NO_WELCOME, task_state_helper.ps1) stay literal.
$script:genAIInlineSegmentRx = [regex]::new('(`[^`]+`)|(\*\*[^*]+\*\*)|([✅✔✖❌⚠]️?)|(\*[^*\s][^*]*\*)|((?<!\w)_[^_\s][^_]*_(?!\w))|(\[([^\]]+)\]\((\S+?)\))|(https?://[^\s)]+)', [System.Text.RegularExpressions.RegexOptions]::Compiled)

function Get-GenAIInlineSegment {
    <#
    .SYNOPSIS
        Parses one line into colored display segments (inline code, bold, italics, links, glyphs).
    .DESCRIPTION
        Pure. Returns an ordered array of @{ Text; Color } whose texts concatenate to the
        marker-stripped display text. Color is a semantic ROLE token (not a literal ConsoleColor):
        inline code (`...`) -> 'code', bold (**...**) -> 'bold', italics (*...* / _..._) ->
        'emphasis', and the status glyphs check/cross/warn -> 'glyph-ok'/'glyph-err'/'glyph-warn';
        those markers are stripped. A markdown link [text](url) emits TWO segments -- the label in
        'link' then a visible ' (url)' in 'notice-dim' (no hidden href, so width/selection math is
        exact); a bare http(s) URL is one 'link' segment with its text unchanged. Precedence is
        code -> bold -> glyph -> italics -> link -> bare URL, so bold and code are never eaten by
        italics. Text outside any span uses BaseRole. Inside a fenced code block (-InCodeBlock) the
        whole line is one segment in BaseRole (no parsing). Unmatched markers are literal base text.
        Roles are resolved to colors downstream (Get-GenAIThemeConsoleColor / the TUI frame
        colorMap), so spans are theme-aware.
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
        } elseif ($m.Groups[3].Success) {
            $cp = [int][char]$m.Value[0]
            $color = if ($cp -eq 0x26A0) { 'glyph-warn' } elseif ($cp -eq 0x274C -or $cp -eq 0x2716) { 'glyph-err' } else { 'glyph-ok' }
            $segments.Add(@{ Text = $m.Value; Color = $color })
        } elseif ($m.Groups[4].Success -or $m.Groups[5].Success) {
            $segments.Add(@{ Text = $m.Value.Substring(1, $m.Value.Length - 2); Color = 'emphasis' })
        } elseif ($m.Groups[6].Success) {
            $segments.Add(@{ Text = [string]$m.Groups[7].Value; Color = 'link' })
            $segments.Add(@{ Text = ' (' + [string]$m.Groups[8].Value + ')'; Color = 'notice-dim' })
        } else {
            $segments.Add(@{ Text = $m.Value; Color = 'link' })
        }
        $pos = $m.Index + $m.Length
    }
    if ($pos -lt $Line.Length) { $segments.Add(@{ Text = $Line.Substring($pos); Color = $BaseRole }) }
    if ($segments.Count -eq 0) { $segments.Add(@{ Text = [string]$Line; Color = $BaseRole }) }
    return $segments.ToArray()
}
