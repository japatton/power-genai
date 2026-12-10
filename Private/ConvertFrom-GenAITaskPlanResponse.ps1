function ConvertFrom-GenAITaskPlanResponse {
    <#
    .SYNOPSIS
        Parse a model plan response into an ordered array of step-description strings (pure).
    .DESCRIPTION
        Pure and forgiving. Strips a single surrounding fenced block, then tries JSON
        {"steps":[{"description":...}]} (or a bare string array under "steps"); on failure falls back to
        numbered/bulleted lines (1. / 1) / - / *). Trims each, drops blanks. Returns @() when nothing parses.
    .PARAMETER Text
        The raw model output.
    .EXAMPLE
        ConvertFrom-GenAITaskPlanResponse -Text $modelText
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Text)
    $t = ([string]$Text).Trim()
    if ($t -match '(?s)^```[a-zA-Z]*\s*(.*?)\s*```\s*$') { $t = $Matches[1].Trim() }

    # 1) JSON { steps: [ {description} | "..." ] }
    try {
        $obj = $t | ConvertFrom-Json -ErrorAction Stop
        if ($obj -and $obj.steps) {
            $out = @(foreach ($s in @($obj.steps)) {
                    $d = if ($null -ne $s.description) { [string]$s.description } else { [string]$s }
                    $d = $d.Trim()
                    if ($d) { $d }
                })
            if ($out.Count -gt 0) { return $out }
        }
    } catch { Write-Verbose ('plan response is not JSON; falling back to the line parser: ' + $_.Exception.Message) }

    # 2) fallback: numbered / bulleted lines
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($line in ($t -split "`r?`n")) {
        $l = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($l)) { continue }
        $m = [regex]::Match($l, '^(?:\d+[\.\)]|[-*])\s+(.*)$')
        if ($m.Success) {
            $d = $m.Groups[1].Value.Trim()
            if ($d) { [void]$out.Add($d) }
        }
    }
    return $out.ToArray()
}
