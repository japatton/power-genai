function Get-GenAIGradientText {
    <#
    .SYNOPSIS
        Wraps text in per-character 24-bit ANSI color codes: a cyan-to-magenta gradient with a moving highlight.
    .DESCRIPTION
        Pure. Each character gets ESC[38;2;r;g;bm: base color interpolates cyan (59,194,212)
        to magenta (212,59,180) across the string; a white highlight window (width ~quarter of
        the string) centers on -Phase (0..1), enabling the one-pass shimmer animation. Ends
        with ESC[0m.
    .PARAMETER Text
        The text to colorize.
    .PARAMETER Phase
        Highlight position 0..1 (values outside the range simply move the highlight off-text).
    .EXAMPLE
        [Console]::Write((Get-GenAIGradientText -Text 'PowerGenAI' -Phase 0.4))
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [double]$Phase = 0
    )

    $e = [char]27
    $from = @(59, 194, 212)
    $to = @(212, 59, 180)
    $sb = [System.Text.StringBuilder]::new()
    $n = [Math]::Max(1, $Text.Length - 1)
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $pos = $i / [double]$n
        $r = $from[0] + ($to[0] - $from[0]) * $pos
        $g = $from[1] + ($to[1] - $from[1]) * $pos
        $b = $from[2] + ($to[2] - $from[2]) * $pos
        $w = [Math]::Max(0.0, 1.0 - ([Math]::Abs($pos - $Phase) * 4.0))
        $ri = [int][Math]::Round($r + (255 - $r) * $w)
        $gi = [int][Math]::Round($g + (255 - $g) * $w)
        $bi = [int][Math]::Round($b + (255 - $b) * $w)
        [void]$sb.Append("$e[38;2;" + $ri + ';' + $gi + ';' + $bi + 'm' + $Text[$i])
    }
    [void]$sb.Append("$e[0m")
    return $sb.ToString()
}
