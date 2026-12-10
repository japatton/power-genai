function Test-GenAIGauntletAssertion {
    <#
    .SYNOPSIS
        Evaluates one declarative gauntlet assertion against a sandbox result. Returns a finding
        string when the assertion fails, or $null when it holds.
    .DESCRIPTION
        Pure (the only I/O is reading files the sandboxed run produced, under -WorkDir). This is the
        whole reason gauntlet packs can be DATA rather than code: a pack expresses its checks with
        these types and nothing else, so a user-supplied pack can never carry executable content.

        Supported assertion types, each a hashtable with a 'type' key:

          exitCode        value                       process exit code equals value
          stdoutMatch     pattern                     regex matches stdout        (multiline)
          stdoutNotMatch  pattern                     regex does NOT match stdout
          stderrMatch     pattern                     regex matches the error stream
          infoMatch       pattern                     regex matches the information stream
          orderBefore     first, second[, stream]     'first' matches at a lower index than 'second'
          fileExists      path                        path (relative to WorkDir) exists
          fileAbsent      path                        path does not exist
          fileMatch       path, pattern               regex matches the file's content
          csvColumns      path, columns               exact ordered header list of a CSV
          csvCell         path, row, column, value    one cell of a CSV equals value (row is 1-based)

        Every type takes an optional 'because' string, appended to the finding so a pack author can
        explain WHY the requirement exists. Findings quote what was actually seen, because a bare
        "assertion failed" is useless when triaging a hundred-line generated script.

        Assertions target PowerShell streams. Note that a generated script writing with
        [Console]::Error bypasses the error stream entirely and is not captured by the sandbox - see
        docs/superpowers/spikes/2026-07-29-gauntlet-account-backend-findings.md. The static
        pre-flight warns on that construct for exactly this reason.
    .PARAMETER Assertion
        One assertion hashtable, as loaded from a pack's cases file.
    .PARAMETER Result
        The sandbox result: an object with ExitCode, Stdout, Stderr, Info, TimedOut.
    .PARAMETER WorkDir
        The fixture directory the run executed in; file assertions resolve relative to it.
    .EXAMPLE
        Test-GenAIGauntletAssertion -Assertion @{ type='exitCode'; value=0 } -Result $r -WorkDir $d
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'WorkDir', Justification = 'Used by the nested Resolve-CasePath function, which the rule cannot see into.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Assertion,
        [Parameter(Mandatory = $true)][object]$Result,
        [Parameter(Mandatory = $false)][string]$WorkDir = ''
    )

    # Get-Content -Raw on an EMPTY file returns AutomationNull: '$null -eq $x' is true for it, yet
    # '[string]$x' yields null and any method call on it throws. Normalise every stream read through
    # here. This exact trap cost two debugging rounds in the dev harness and one in the spike.
    function ConvertTo-SafeText { param($Value) if ($null -eq $Value) { '' } else { [string]$Value } }

    $type = ''
    if ($Assertion.ContainsKey('type')) { $type = [string]$Assertion['type'] }
    if ([string]::IsNullOrWhiteSpace($type)) { return "malformed assertion: no 'type'" }

    $because = ''
    if ($Assertion.ContainsKey('because') -and $Assertion['because']) { $because = " - $($Assertion['because'])" }

    $stdout = ConvertTo-SafeText $Result.Stdout
    $stderr = ConvertTo-SafeText $Result.Stderr
    $info   = ConvertTo-SafeText $Result.Info

    # A run that never finished cannot satisfy anything; say so once rather than emitting a finding
    # per assertion that then reads like a dozen independent defects.
    if ($Result.PSObject.Properties.Name -contains 'TimedOut' -and $Result.TimedOut) {
        return "the run timed out before producing output, so '$type' could not be evaluated$because"
    }

    function Resolve-CasePath {
        param([string]$Relative)
        if ([string]::IsNullOrWhiteSpace($Relative)) { return $null }
        if ([IO.Path]::IsPathRooted($Relative)) { return $null }   # packs are relative-only, by design
        # Packs use '\' separators for the Windows target; normalise so the same pack also resolves
        # on the macOS/Linux dev backend.
        $s = [string][IO.Path]::DirectorySeparatorChar
        $norm = $Relative.Replace('\', $s).Replace('/', $s)
        Join-Path $WorkDir $norm
    }

    function Get-Excerpt {
        param([string]$Text, [int]$Max = 160)
        $t = ($Text -replace "`r?`n", ' | ').Trim()
        if ($t.Length -le $Max) { return $t }
        $t.Substring(0, $Max) + '...'
    }

    switch ($type) {

        'exitCode' {
            $want = $Assertion['value']
            if ($Result.ExitCode -ne $want) {
                return "exit code $($Result.ExitCode), expected $want$because"
            }
            return $null
        }

        { $_ -in 'stdoutMatch', 'stderrMatch', 'infoMatch' } {
            $pattern = [string]$Assertion['pattern']
            $stream, $label = switch ($type) {
                'stdoutMatch' { $stdout, 'stdout' }
                'stderrMatch' { $stderr, 'the error stream' }
                'infoMatch'   { $info,   'the information stream' }
            }
            if ($stream -notmatch $pattern) {
                if ([string]::IsNullOrWhiteSpace($stream)) { return "$label was empty; expected it to match /$pattern/$because" }
                return "$label did not match /$pattern/$because (saw: $(Get-Excerpt $stream))"
            }
            return $null
        }

        { $_ -in 'sourceMatch', 'sourceNotMatch' } {
            # Assertions about the GENERATED SOURCE, not its output. Some requirements are only
            # observable this way: "process the file as a stream" and "use real parallelism" both
            # produce correct-looking numbers when implemented wrongly on a small fixture, so only
            # the source shows whether the requirement was actually met.
            $src = ConvertTo-SafeText $Result.Source
            if (-not $src) { return "no generated source was captured, so '$type' could not be evaluated$because" }
            $pattern = [string]$Assertion['pattern']
            $hit = $src -match $pattern
            if ($type -eq 'sourceMatch' -and -not $hit) { return "the generated script does not match /$pattern/$because" }
            if ($type -eq 'sourceNotMatch' -and $hit)   { return "the generated script matches /$pattern/ but must not$because" }
            return $null
        }

        'stdoutNotMatch' {
            $pattern = [string]$Assertion['pattern']
            if ($stdout -match $pattern) {
                return "stdout matched /$pattern/ but must not$because (saw: $(Get-Excerpt $stdout))"
            }
            return $null
        }

        'orderBefore' {
            $first  = [string]$Assertion['first']
            $second = [string]$Assertion['second']
            $streamName = 'stdout'
            if ($Assertion.ContainsKey('stream') -and $Assertion['stream']) { $streamName = [string]$Assertion['stream'] }
            $text = switch ($streamName) {
                'stderr' { $stderr }
                'info'   { $info }
                'file'   {
                    $p = Resolve-CasePath ([string]$Assertion['path'])
                    if (-not $p -or -not (Test-Path -LiteralPath $p)) { return "orderBefore: file '$($Assertion['path'])' not found$because" }
                    ConvertTo-SafeText (Get-Content -LiteralPath $p -Raw)
                }
                default  { $stdout }
            }
            $mf = [regex]::Match($text, $first)
            $ms = [regex]::Match($text, $second)
            if (-not $mf.Success) { return "orderBefore: /$first/ never matched in $streamName$because" }
            if (-not $ms.Success) { return "orderBefore: /$second/ never matched in $streamName$because" }
            if ($mf.Index -ge $ms.Index) {
                return "orderBefore: /$first/ appeared after /$second/ in $streamName$because"
            }
            return $null
        }

        'fileExists' {
            $p = Resolve-CasePath ([string]$Assertion['path'])
            if (-not $p) { return "fileExists: '$($Assertion['path'])' is not a valid relative path$because" }
            if (-not (Test-Path -LiteralPath $p)) { return "expected file '$($Assertion['path'])' was not written$because" }
            return $null
        }

        'fileAbsent' {
            $p = Resolve-CasePath ([string]$Assertion['path'])
            if (-not $p) { return "fileAbsent: '$($Assertion['path'])' is not a valid relative path$because" }
            if (Test-Path -LiteralPath $p) { return "file '$($Assertion['path'])' exists but must not$because" }
            return $null
        }

        'fileMatch' {
            $p = Resolve-CasePath ([string]$Assertion['path'])
            if (-not $p) { return "fileMatch: '$($Assertion['path'])' is not a valid relative path$because" }
            if (-not (Test-Path -LiteralPath $p)) { return "fileMatch: '$($Assertion['path'])' was not written$because" }
            $content = ConvertTo-SafeText (Get-Content -LiteralPath $p -Raw)
            $pattern = [string]$Assertion['pattern']
            if ($content -notmatch $pattern) {
                return "'$($Assertion['path'])' did not match /$pattern/$because (saw: $(Get-Excerpt $content))"
            }
            return $null
        }

        'csvColumns' {
            $p = Resolve-CasePath ([string]$Assertion['path'])
            if (-not $p) { return "csvColumns: '$($Assertion['path'])' is not a valid relative path$because" }
            if (-not (Test-Path -LiteralPath $p)) { return "csvColumns: '$($Assertion['path'])' was not written$because" }
            $rows = @(Import-Csv -LiteralPath $p)
            if ($rows.Count -eq 0) { return "csvColumns: '$($Assertion['path'])' has no data rows to read a header from$because" }
            $got  = @($rows[0].PSObject.Properties.Name)
            $want = @($Assertion['columns'])
            if (($got -join ',') -ne ($want -join ',')) {
                return "'$($Assertion['path'])' columns are '$($got -join ',')', expected '$($want -join ',')'$because"
            }
            return $null
        }

        'csvCell' {
            $p = Resolve-CasePath ([string]$Assertion['path'])
            if (-not $p) { return "csvCell: '$($Assertion['path'])' is not a valid relative path$because" }
            if (-not (Test-Path -LiteralPath $p)) { return "csvCell: '$($Assertion['path'])' was not written$because" }
            $rows = @(Import-Csv -LiteralPath $p)
            $rowNo = [int]$Assertion['row']          # 1-based, matching how a person reads a CSV
            if ($rowNo -lt 1 -or $rowNo -gt $rows.Count) {
                return "csvCell: '$($Assertion['path'])' has $($rows.Count) data row(s); row $rowNo was asked for$because"
            }
            $col = [string]$Assertion['column']
            $row = $rows[$rowNo - 1]
            if ($row.PSObject.Properties.Name -notcontains $col) {
                return "csvCell: '$($Assertion['path'])' has no column '$col'$because"
            }
            $got  = ConvertTo-SafeText $row.$col
            $want = ConvertTo-SafeText $Assertion['value']
            if ($got -cne $want) {
                # Case-sensitive on purpose: several specs turn on case (distinct dimension values,
                # ordinal ordering), and a case-insensitive compare here would score them as passing.
                return "'$($Assertion['path'])' row $rowNo column '$col' is '$got', expected '$want'$because"
            }
            return $null
        }

        default {
            return "unknown assertion type '$type'"
        }
    }
}
