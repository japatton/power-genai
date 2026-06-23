function Get-GenAIGradientText {
    <#
    .SYNOPSIS
        Wraps text in per-character 24-bit ANSI color codes: a static -From/-To gradient with an optional moving highlight (via -Phase).
    .DESCRIPTION
        Pure. Each character gets ESC[38;2;r;g;bm: base color interpolates -From to -To
        across the string (defaulting to a cyan (59,194,212) -> magenta (212,59,180) ramp).
        Static by default; pass -Phase >= 0 to opt into a white highlight window (width
        ~quarter of the string) centered on -Phase (0..1), enabling the one-pass shimmer
        animation. Ends with ESC[0m.
    .PARAMETER Text
        The text to colorize.
    .PARAMETER From
        RGB start color as an [int[]] of @(r,g,b). Defaults to cyan @(59,194,212).
    .PARAMETER To
        RGB end color as an [int[]] of @(r,g,b). Defaults to magenta @(212,59,180).
    .PARAMETER Phase
        Highlight position 0..1 (opt-in). The white highlight only applies when -Phase >= 0;
        the default (-1) yields a pure static -From -> -To ramp.
    .EXAMPLE
        [Console]::Write((Get-GenAIGradientText -Text 'PowerGenAI' -Phase 0.4))
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [int[]]$From = @(59, 194, 212),
        [int[]]$To = @(212, 59, 180),
        [double]$Phase = -1
    )

    if ($Phase -lt 0) {
        if ($null -eq $script:genAIGradientCache) { $script:genAIGradientCache = @{} }
        $cacheKey = $Text + '|' + ($From -join ',') + '|' + ($To -join ',')
        if ($script:genAIGradientCache.ContainsKey($cacheKey)) { return $script:genAIGradientCache[$cacheKey] }
    }

    $e = [char]27
    $sb = [System.Text.StringBuilder]::new()
    $n = [Math]::Max(1, $Text.Length - 1)
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $pos = $i / [double]$n
        $r = $From[0] + ($To[0] - $From[0]) * $pos
        $g = $From[1] + ($To[1] - $From[1]) * $pos
        $b = $From[2] + ($To[2] - $From[2]) * $pos
        $w = [Math]::Max(0.0, 1.0 - ([Math]::Abs($pos - $Phase) * 4.0))
        $ri = [int][Math]::Round($r + (255 - $r) * $w)
        $gi = [int][Math]::Round($g + (255 - $g) * $w)
        $bi = [int][Math]::Round($b + (255 - $b) * $w)
        [void]$sb.Append("$e[38;2;" + $ri + ';' + $gi + ';' + $bi + 'm' + $Text[$i])
    }
    [void]$sb.Append("$e[0m")
    $result = $sb.ToString()
    if ($Phase -lt 0) { $script:genAIGradientCache[$cacheKey] = $result }
    return $result
}
