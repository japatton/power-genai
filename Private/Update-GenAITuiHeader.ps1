function Update-GenAITuiHeader {
    <#
    .SYNOPSIS
        Refreshes the TUI header fields from live session state (model, stream, JSON probe, turns).
    .DESCRIPTION
        Called by the TUI loop before each render so /model and /stream changes show
        immediately. JsonMode maps the cached probe tri-state ($null -> '?', $true -> 'on',
        $false -> 'off') and NEVER triggers a probe. Tokens and LastTurnSeconds are loop-owned
        and not touched here. Also refreshes BatteryText/BatteryRole from a 30s-throttled
        Get-GenAIBatteryStatus probe (no-op-safe when no battery), and populates State.FooterData
        (session/model/provider/git/task) for the boxed input area's footer strip.

        The battery and git probes are the only slow part (git status walks the working tree). A
        frame drawn in response to a keystroke passes -Busy: a probe that has come due is then NOT
        run - the cached value is reused and $script:genAITuiProbeDeferred is set, which the loop
        reads on its next idle tick to redraw without -Busy. So the probe runs in a pause between
        keystrokes instead of in the middle of a word. A probe with no cached value at all (first
        frame, or the session's repo changed) always runs: there is nothing to reuse.
    .PARAMETER State
        The TUI state hashtable (mutates State.Header).
    .PARAMETER Busy
        The frame answers input; defer a due probe to the next idle tick (see DESCRIPTION).
    .EXAMPLE
        Update-GenAITuiHeader -State $state
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Mutates only the in-memory TUI state hashtable; no system or persistent state is changed, so ShouldProcess does not apply.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State, [switch]$Busy)

    $providerPrefix = ''
    if ($script:genAIProvider -and $script:genAIProvider.Name -ne 'stark') {
        $providerPrefix = [string]$script:genAIProvider.Name + ':'
    }
    # The EFFECTIVE model, so the header agrees with the banner, the JSON 'model' field, and what
    # the provider was actually called with. $script:genAIActiveModel alone is the unresolved
    # candidate whenever the provider rewrites it.
    $State.Header.Model = $providerPrefix + [string](Get-GenAIEffectiveModel -Model $script:genAIActiveModel)
    $State.Header.StreamOn = [bool]$script:genAIStreamEnabled
    $State.Header.JsonMode = if ($null -eq $script:genAIJsonModeSupported) { '?' }
        elseif ($script:genAIJsonModeSupported) { 'on' } else { 'off' }
    $State.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))

    # Battery: re-probe at most every 30s (the probe is comparatively slow); reuse the cache otherwise.
    $now = Get-Date
    $script:genAITuiProbeDeferred = $false
    if (-not $script:genAIBatteryProbe -or -not $script:genAIBatteryProbe.At) {
        $script:genAIBatteryProbe = @{ At = $now; Status = (Get-GenAIBatteryStatus) }
    } elseif (($now - $script:genAIBatteryProbe.At).TotalSeconds -ge 30) {
        if ($Busy) { $script:genAITuiProbeDeferred = $true }
        else { $script:genAIBatteryProbe = @{ At = $now; Status = (Get-GenAIBatteryStatus) } }
    }
    $s = $script:genAIBatteryProbe.Status
    $batt = Format-GenAIBattery -Percent ([int]$s.Percent) -Charging ([bool]$s.Charging) -Present ([bool]$s.Present)
    $State.Header.BatteryText = [string]$batt.Text
    $State.Header.BatteryRole = [string]$batt.Role

    # Git span: re-probe the active session repo at most every 30s (status hashing is comparatively slow).
    $repo = [string]$script:genAISessionWorkingDir
    $gitMissing = (-not $script:genAIGitProbe -or $script:genAIGitProbe.RepoPath -ne $repo -or -not $script:genAIGitProbe.At)
    $gitDue = (-not $gitMissing -and (($now - $script:genAIGitProbe.At).TotalSeconds -ge 30))
    if ($gitDue -and $Busy) { $script:genAITuiProbeDeferred = $true }
    if ($gitMissing -or ($gitDue -and -not $Busy)) {
        $span = @{ Text = ''; Role = 'header-meta' }
        try {
            if ($repo -and (Test-GenAIGitRepo -RepoPath $repo).IsRepo) {
                $gst = Get-GenAIGitStatus -RepoPath $repo
                $dirty = @($gst.Staged).Count + @($gst.Unstaged).Count + @($gst.Untracked).Count
                $span = Format-GenAIGitHeaderSpan -Branch ([string]$gst.Branch) -DirtyCount $dirty -IsRepo $true
            }
        } catch { $span = @{ Text = ''; Role = 'header-meta' } }
        $script:genAIGitProbe = @{ At = $now; RepoPath = $repo; Span = $span }
    }
    $State.Header.GitText = [string]$script:genAIGitProbe.Span.Text
    $State.Header.GitRole = [string]$script:genAIGitProbe.Span.Role

    # Footer strip data (rendered under the boxed input area by Get-GenAITuiFrame).
    $task = Get-GenAITuiTaskSnapshot
    $State.FooterData = @{
        Session   = $(if ($script:genAIActiveSession) { [string]$script:genAIActiveSession.Name } else { '' })
        Model     = [string](Get-GenAIEffectiveModel -Model $script:genAIActiveModel)
        Provider  = $(if ($script:genAIProvider) { [string]$script:genAIProvider.Name } else { '' })
        GitSpan   = [string]$script:genAIGitProbe.Span.Text
        TaskDone  = $(if ($task) { [int]$task.Done } else { 0 })
        TaskTotal = $(if ($task) { [int]$task.Total } else { 0 })
    }

    $State.Header.Clock = (Get-Date).ToString('HH:mm')
}
