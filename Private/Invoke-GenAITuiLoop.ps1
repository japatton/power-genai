function Invoke-GenAITuiLoop {
    <#
    .SYNOPSIS
        The TUI main loop (event -> action -> state -> effects -> render).
    .DESCRIPTION
        Owns the full-screen session: enters the TUI, pumps native events through the pure
        pipeline, dispatches submitted lines (native '!', slash commands with captured output,
        interactive commands via the shell-out modal, AI turns via Invoke-GenAIChatTurn), and
        guarantees terminal restoration via try/finally.
    .PARAMETER Model
        Active model id (header display).
    .PARAMETER MaxHistoryTokens
        Outbound trim budget for AI turns.
    .EXAMPLE
        Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens 12000
    .NOTES
        PowerShell 7.6+. Private (not exported). The loop body is thin glue over tested parts.
    #>
    [CmdletBinding()]
    param(
        [string]$Model = (Get-GenAIDefaultModel),
        [int]$MaxHistoryTokens = 12000
    )
    $state = @{
        Lines = [System.Collections.Generic.List[hashtable]]::new()
        ScrollOffset = 0
        Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
        Input = (Get-GenAIEditorState -HistoryIndex (@($script:genAIInputHistory).Count))
        Width = [Math]::Max(20, [Console]::WindowWidth)
        Height = [Math]::Max(8, [Console]::WindowHeight)
        NewWhileScrolled = 0
        Status = ''
        InputPrompt = '> '
        Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
        ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
        SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28; Items = @(Get-GenAITuiSessionItems) }
        Header = @{ Version = '2.0.0'; Model = $Model; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = ''; Clock = '' }
        ColorMap = (Get-GenAIThemeColorMap -Theme $(if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }) -TrueColor:$([bool](Get-GenAITerminalCapability).TrueColor))
    }
    $m = Get-Module PowerGenAI
    if ($m -and $m.Version) { $state.Header.Version = $m.Version.ToString() }
    $script:genAITuiState = $state
    $script:genAITuiForceRepaint = $false
    $script:genAITuiSpinnerJob = $null
    $caps = Get-GenAITerminalCapability
    if ($caps.Sixel) { $state.Header.LogoCols = (Get-GenAITuiLogo).Cols } else { $state.Header.LogoCols = 0 }

    Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, /help for commands, /classic for line mode.' -Color 'notice-dim'

    if (-not (Enter-GenAITui)) {
        $script:genAITuiState = $null
        Write-Host "• TUI could not start - using classic mode." -ForegroundColor DarkGray
        return $false
    }

    $script:genAITuiPrevRows = @()
    $dirty = $true
    $emitLogo = { Show-GenAITuiLogo }

    $appendLine = {
        param($Text, $Color, $Segments)
        if ($script:genAITuiSpinnerJob) {
            Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row ([int]$script:genAITuiState.Height - 1) -Col 3
            $script:genAITuiSpinnerJob = $null
        }
        Add-GenAITuiLine -State $script:genAITuiState -Text $Text -Color $Color -Segments $Segments
        $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State $script:genAITuiState)
    }

    try {
        Update-GenAITuiHeader -State $state
        $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows @() -Frame (Get-GenAITuiFrame -State $state)
        & $emitLogo
        if ($caps.TrueColor -and $caps.Anim) {
            # Full-frame entry shimmer: a diagonal highlight sweeps every visible row.
            # Header rows stop short of the sixel logo region; blank rows cost nothing.
            $e27 = [char]27
            $plainRows = [System.Collections.Generic.List[string]]::new()
            foreach ($row in $script:genAITuiPrevRows) { $plainRows.Add(($row -replace "$e27\[[0-9;]*m", '')) }
            $logoCols = [int]$state.Header.LogoCols
            for ($p = 0; $p -le 14; $p++) {
                $sb = [System.Text.StringBuilder]::new()
                [void]$sb.Append("$e27[?2026h")
                for ($i = 0; $i -lt $plainRows.Count; $i++) {
                    $text = $plainRows[$i]
                    $col = 1
                    if ($logoCols -gt 0 -and $i -ge 2 -and $i -le 3) {
                        $text = if ($text.Length -gt $logoCols) { $text.Substring($logoCols) } else { '' }
                        $col = $logoCols + 1
                    }
                    if ($text.Trim().Length -eq 0) { continue }
                    $rowPhase = ($p / 7.0) - ($i * 0.03)
                    [void]$sb.Append("$e27[" + ($i + 1) + ';' + $col + 'H' + (Get-GenAIGradientText -Text $text -Phase $rowPhase))
                }
                [void]$sb.Append("$e27[?2026l")
                [Console]::Write($sb.ToString())
                Start-Sleep -Milliseconds 45
            }
            $script:genAITuiPrevRows = @()
        } else {
            $dirty = $false
        }
        while ($true) {
            if ($script:genAITuiForceRepaint) {
                $script:genAITuiPrevRows = @()
                $script:genAITuiForceRepaint = $false
                $dirty = $true
            }
            if ($dirty) {
                Update-GenAITuiHeader -State $state
                $hh = Get-GenAITuiHeaderHeight
                $headerBefore = if ($script:genAITuiPrevRows.Count -ge $hh) { $script:genAITuiPrevRows[0..($hh-1)] -join [char]1 } else { '' }
                $frame = Get-GenAITuiFrame -State $state
                $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame $frame
                if (($frame.Rows[0..($hh-1)] -join [char]1) -ne $headerBefore) { & $emitLogo }
                $dirty = $false
            }

            $ev = Read-GenAITuiEvent -TimeoutMs 100
            if ($null -eq $ev) {
                $nowMin = (Get-Date).ToString('HH:mm')
                if ($nowMin -ne $script:genAITuiClockMinute) {
                    $script:genAITuiClockMinute = $nowMin
                    $dirty = $true
                }
                if ($state.Selection.Dragging -and [int]$state.Selection.EdgeDir -ne 0) {
                    $edgeRow = if ([int]$state.Selection.EdgeDir -lt 0) { -1 } else { [Math]::Max(8, [int]$state.Height) - (Get-GenAITuiHeaderHeight) - 2 }
                    $auto = @{ Type = 'SelectExtend'; Row = $edgeRow; Col = [int]$state.Selection.LastCol; EdgeUp = ([int]$state.Selection.EdgeDir -lt 0); EdgeDown = ([int]$state.Selection.EdgeDir -gt 0) }
                    $r = Update-GenAITuiState -State $state -Action $auto -Context @{ History = @(); CommandNames = @() }
                    $state = $r.State
                    $dirty = $true
                }
                continue
            }

            $cmdMeta = @{}
            foreach ($k in $script:GenAISlashCommands.Keys) {
                $info = $script:GenAISlashCommands[$k]
                $cmdMeta[[string]$k] = @{ Description = [string]$info.Description; Type = [string]$info.Type; Deprecated = [bool]$info.Deprecated }
            }
            $ctx = @{ History = @($script:genAIInputHistory); CommandNames = @($script:GenAISlashCommands.Keys); CommandMeta = $cmdMeta; Cwd = (Get-Location).Path }
            $action = Convert-GenAITuiEvent -RawEvent $ev -State $state
            if ($action.Type -eq 'None') { continue }
            $r = Update-GenAITuiState -State $state -Action $action -Context $ctx
            $state = $r.State
            $dirty = $true

            foreach ($fx in @($r.Effects)) {
                switch ($fx.Type) {
                    'Copy' { try { Set-Clipboard -Value $fx.Text } catch { $state.Status = 'clipboard unavailable' } }
                    'SwitchSession' {
                        $target = Import-GenAISession -Name ([string]$fx.Name)
                        if ($target) {
                            Save-GenAIActiveSession
                            Switch-GenAISessionTo -Session $target
                            $state.SessionPanel.Items = @(Get-GenAITuiSessionItems)
                            Add-GenAITuiLine -State $state -Text ("• Switched to session '" + $target.Name + "'.") -Color 'notice-info'
                        }
                        $script:genAITuiForceRepaint = $true
                    }
                    'SubmitLine' {
                        $userInput = [string]$fx.Text
                        if ([string]::IsNullOrWhiteSpace($userInput)) { continue }

                        if ($script:genAIInputHistory.Count -eq 0 -or $script:genAIInputHistory[-1] -ne $userInput) {
                            $script:genAIInputHistory += $userInput
                            if ($script:genAIHistoryFile) { Save-GenAIInputHistory -Path $script:genAIHistoryFile -History $script:genAIInputHistory -Max 500 }
                        }
                        Add-GenAITuiLine -State $state -Text ('> ' + $userInput) -Color 'user-echo'

                        # --- Dispatch (mirrors the classic dispatcher) ---
                        if ($userInput.StartsWith('#')) {
                            # '#' shortcut: remember the rest of the line as standing context (a system turn).
                            $note = $userInput.Substring(1).Trim()
                            if ($note) {
                                $script:genAIChatHistory = @($script:genAIChatHistory) + @{ role = 'system'; content = "SYSTEM CONTEXT / MEMORY UPDATE: $note" }
                                Add-GenAITuiLine -State $state -Text '• Noted to memory for this session.' -Color 'notice-info'
                            } else {
                                Add-GenAITuiLine -State $state -Text '• Nothing after #; usage: # <note to remember>' -Color 'notice-warn'
                            }
                        }
                        elseif ($userInput.StartsWith('!')) {
                            $captured = @(Invoke-GenAINativeCommand -CommandLine $userInput.Substring(1) -WorkingDirectory $script:genAISessionWorkingDir *>&1)
                            foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $captured)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                        }
                        elseif ($userInput.StartsWith('/') -or $userInput -eq '?') {
                            $parts = $userInput -split ' ', 2
                            $cmdName = $parts[0].Replace('/', '').Replace('?', 'help').ToLower()
                            $cmdArgs = if ($parts.Length -gt 1) { $parts[1] } else { '' }

                            if ($cmdName -match '^(exit|quit)$') { return $true }
                            if ($cmdName -eq 'classic') { return $false }

                            if ($cmdName -eq 'help') {
                                Add-GenAITuiLine -State $state -Text 'Commands (Tab completes):' -Color 'notice-warn'
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native   /classic line mode' -Color 'text'
                                foreach ($key in ($script:GenAISlashCommands.Keys | Sort-Object)) {
                                    $info = $script:GenAISlashCommands[$key]
                                    if ($info.Deprecated) { continue }
                                    $tag = if ($info.Type -eq 'Prompt') { '[AI]' } else { '[cmd]' }
                                    Add-GenAITuiLine -State $state -Text ('  /' + $key.PadRight(16) + ' ' + $info.Description + ' ' + $tag) -Color 'text'
                                }
                            }
                            elseif ($script:GenAISlashCommands.ContainsKey($cmdName)) {
                                $cmdInfo = $script:GenAISlashCommands[$cmdName]
                                if (@($script:genAIInteractiveCommands) -contains $cmdName) {
                                    # Uncaptured: the command renders itself live via Write-GenAIOutput
                                    # and prompts inline via Read-GenAIPrompt. No *>&1 buffering.
                                    try { & $cmdInfo.Action $cmdArgs }
                                    catch { Write-GenAIOutput -Text ("Command failed: " + $_) -Color 'Red' }
                                    $script:genAITuiForceRepaint = $true
                                }
                                elseif (@($script:GenAITuiModalCommands) -contains $cmdName) {
                                    Invoke-GenAITuiModal -Script { & $cmdInfo.Action $cmdArgs | Out-Host }.GetNewClosure()
                                    $script:genAITuiPrevRows = @()
                                }
                                elseif ($cmdInfo.Type -eq 'Prompt') {
                                    try { $captured = @(& $cmdInfo.Action $cmdArgs *>&1) } catch { $captured = @() }
                                    $notices = @($captured | Where-Object { $_ -isnot [string] })
                                    foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $notices)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                                    $prompt = @($captured | Where-Object { $_ -is [string] }) | Select-Object -Last 1
                                    if (-not [string]::IsNullOrWhiteSpace([string]$prompt)) {
                                        Add-GenAITuiLine -State $state -Text ('Processing /' + $cmdName + '...') -Color 'notice-info'
                                        $turnStart = Get-Date
                                        $script:genAITuiSpinnerJob = Start-GenAISpinner -Row ([int]$state.Height - 1) -Col 3
                                        try {
                                            [void](Invoke-GenAIChatTurn -UserInput ([string]$prompt) -MaxHistoryTokens $MaxHistoryTokens -OnLine $appendLine)
                                        } finally {
                                            if ($script:genAITuiSpinnerJob) {
                                                Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row ([int]$state.Height - 1) -Col 3
                                                $script:genAITuiSpinnerJob = $null
                                            }
                                        }
                                        $state.Header.LastTurnSeconds = ((Get-Date) - $turnStart).TotalSeconds
                                        $state.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
                                        if ($script:genAILastUsage -and $script:genAILastUsage.total_tokens) {
                                            $state.Header.Tokens = [int]$state.Header.Tokens + [int]$script:genAILastUsage.total_tokens
                                        }
                                        Save-GenAIActiveSession   # crash-safety: persist after each turn
                                    }
                                }
                                else {
                                    $script:genAITuiSpinnerJob = Start-GenAISpinner -Row ([int]$state.Height - 1) -Col 3
                                    try {
                                        try { $captured = @(& $cmdInfo.Action $cmdArgs *>&1) } catch { $captured = @("Command failed: $_") }
                                    } finally {
                                        if ($script:genAITuiSpinnerJob) {
                                            Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row ([int]$state.Height - 1) -Col 3
                                            $script:genAITuiSpinnerJob = $null
                                        }
                                    }
                                    foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $captured)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                                }
                                # A /session mutation can change the registry; refresh the sidebar snapshot.
                                if ($cmdName -eq 'session') {
                                    $state.SessionPanel.Items = @(Get-GenAITuiSessionItems)
                                    $script:genAITuiForceRepaint = $true
                                }
                            }
                            else {
                                Add-GenAITuiLine -State $state -Text ('Unknown command: /' + $cmdName + '. Type /help') -Color 'notice-error'
                            }
                        }
                        else {
                            $turnStart = Get-Date
                            $script:genAITuiSpinnerJob = Start-GenAISpinner -Row ([int]$state.Height - 1) -Col 3
                            try {
                                [void](Invoke-GenAIChatTurn -UserInput $userInput -MaxHistoryTokens $MaxHistoryTokens -OnLine $appendLine)
                            } finally {
                                if ($script:genAITuiSpinnerJob) {
                                    Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row ([int]$state.Height - 1) -Col 3
                                    $script:genAITuiSpinnerJob = $null
                                }
                            }
                            $state.Header.LastTurnSeconds = ((Get-Date) - $turnStart).TotalSeconds
                            $state.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
                            if ($script:genAILastUsage -and $script:genAILastUsage.total_tokens) {
                                $state.Header.Tokens = [int]$state.Header.Tokens + [int]$script:genAILastUsage.total_tokens
                            }
                            Save-GenAIActiveSession   # crash-safety: persist after each turn
                        }
                    }
                }
            }
        }
    } finally {
        $script:genAITuiState = $null
        Exit-GenAITui
    }
}
