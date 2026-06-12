function ConvertTo-GenAITuiCapturedLine {
    <#
    .SYNOPSIS
        Converts a captured (*>&1) output stream into colorized TUI display lines.
    .DESCRIPTION
        Pure. Recovers Write-Host colors without changing any command: under PowerShell 7,
        Write-Host emits InformationRecords whose HostInformationMessage carries the message,
        ForegroundColor and NoNewline. NoNewline fragments merge into one line (first
        fragment's color wins); embedded newlines split; errors render Red, warnings Yellow,
        verbose/debug are skipped, and any other pipeline object renders via Out-String in
        Gray (trailing blank lines dropped). Returns an ordered array of @{ Text; Color }.
    .PARAMETER Captured
        The captured object stream (e.g. @(& $action $args *>&1)).
    .EXAMPLE
        foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $captured)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param($Captured)

    $lines = [System.Collections.Generic.List[hashtable]]::new()
    $pending = ''
    $pendingColor = $null
    $pendingActive = $false

    foreach ($item in @($Captured)) {
        if ($item -is [System.Management.Automation.InformationRecord]) {
            $md = $item.MessageData
            $text = ''
            $color = 'Gray'
            $noNewline = $false
            if ($md -is [System.Management.Automation.HostInformationMessage]) {
                $text = [string]$md.Message
                if ($null -ne $md.ForegroundColor) { $color = [string]$md.ForegroundColor }
                $noNewline = [bool]$md.NoNewline
            } else {
                $text = [string]$md
            }

            $parts = ($text -replace "`r`n", "`n") -split "`n"
            for ($i = 0; $i -lt $parts.Count; $i++) {
                if (-not $pendingActive) { $pendingColor = $color; $pendingActive = $true }
                $pending += $parts[$i]
                if ($i -lt ($parts.Count - 1)) {
                    $lines.Add(@{ Text = $pending; Color = $pendingColor })
                    $pending = ''; $pendingColor = $null; $pendingActive = $false
                }
            }
            if (-not $noNewline) {
                if (-not $pendingActive) { $pendingColor = $color; $pendingActive = $true }
                $lines.Add(@{ Text = $pending; Color = $pendingColor })
                $pending = ''; $pendingColor = $null; $pendingActive = $false
            }
            continue
        }

        # Any non-info record flushes a pending fragment first.
        if ($pendingActive) {
            $lines.Add(@{ Text = $pending; Color = $pendingColor })
            $pending = ''; $pendingColor = $null; $pendingActive = $false
        }

        if ($item -is [System.Management.Automation.ErrorRecord]) {
            foreach ($ln in (($item | Out-String) -replace "`r`n", "`n") -split "`n") {
                if ($ln.Trim().Length -gt 0) { $lines.Add(@{ Text = $ln; Color = 'Red' }) }
            }
        }
        elseif ($item -is [System.Management.Automation.WarningRecord]) {
            $lines.Add(@{ Text = [string]$item.Message; Color = 'Yellow' })
        }
        elseif ($item -is [System.Management.Automation.VerboseRecord] -or $item -is [System.Management.Automation.DebugRecord]) {
            continue
        }
        else {
            $rendered = (($item | Out-String) -replace "`r`n", "`n") -split "`n"
            $end = $rendered.Count - 1
            while ($end -ge 0 -and $rendered[$end].Trim().Length -eq 0) { $end-- }
            for ($i = 0; $i -le $end; $i++) { $lines.Add(@{ Text = $rendered[$i]; Color = 'Gray' }) }
        }
    }

    if ($pendingActive) {
        $lines.Add(@{ Text = $pending; Color = $pendingColor })
    }
    return $lines.ToArray()
}
