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
        Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens 0
    .NOTES
        PowerShell 7.6+. Private (not exported). The loop body is thin glue over tested parts.
    #>
    [CmdletBinding()]
    param(
        [string]$Model = (Get-GenAIDefaultModel),
        [int]$MaxHistoryTokens = 0
    )
    $state = @{
        Lines = [System.Collections.Generic.List[hashtable]]::new()
        LinesVersion = 0
        VisCache = $null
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
        PendingEvents = [System.Collections.Generic.Queue[object]]::new()
        SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28; Items = @(Get-GenAITuiSessionItems) }
        SidebarMode = 'sessions'
        TaskPanel = @{ Task = (Get-GenAITuiTaskSnapshot); Selected = 0; Focused = $false }
        Header = @{ Version = '2.0.0'; Model = $Model; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null; BatteryText = ''; BatteryRole = ''; Clock = '' }
        ColorMap = (Get-GenAIThemeColorMap -Theme $(if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }) -TrueColor:$([bool](Get-GenAITerminalCapability).TrueColor))
    }
    $m = Get-Module PowerGenAI
    if ($m -and $m.Version) { $state.Header.Version = $m.Version.ToString() }
    $script:genAITuiState = $state
    $script:genAITuiForceRepaint = $false
    $script:genAITuiSpinnerJob = $null
    $script:genAITuiReplyBullet = $false
    $caps = Get-GenAITerminalCapability
    if ($caps.Sixel) { $state.Header.LogoCols = (Get-GenAITuiLogo).Cols } else { $state.Header.LogoCols = 0 }
    if ($caps.TrueColor) {
        $gradTheme = if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }
        $state.GradientFrom = $gradTheme.Roles['gradient-from']
        $state.GradientTo = $gradTheme.Roles['gradient-to']
    }

    Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, /help for commands.' -Color 'notice-dim'

    if (-not (Enter-GenAITui)) {
        $script:genAITuiState = $null
        return $false
    }

    # First-run overview: only after the TUI is confirmed up, so a failed Enter-GenAITui (headless
    # fallback) neither shows a partial intro nor permanently suppresses it via the marker.
    if (Test-GenAIFirstRun) {
        Write-GenAIHelpRows -Rows (Format-GenAIWelcomeText -Categories (Get-GenAIHelpCategories))
        Set-GenAIWelcomeMarker
    }

    # Startup task-resume nudge: point the user at the most-recently-used in-progress (non-terminal)
    # task, if any. Purely informational - NO activation; they still /task resume (or /task switch).
    $resumeTask = Get-GenAIResumeCandidateTask
    if ($resumeTask) {
        $rDone = @($resumeTask.Steps | Where-Object { [string]$_.Status -in @('done', 'skipped') }).Count
        $rTotal = @($resumeTask.Steps).Count
        Add-GenAITuiLine -State $state -Text (Format-GenAITaskResumeNudge -Name ([string]$resumeTask.Name) -Done $rDone -Total $rTotal -Status ([string]$resumeTask.Status)) -Color 'notice-dim'
    }

    $script:genAITuiPrevRows = @()
    $dirty = $true
    $emitLogo = { Show-GenAITuiLogo }

    $appendLine = {
        param($Text, $Color, $Segments)
        if ($script:genAITuiSpinnerJob) {
            Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4)))
            $script:genAITuiSpinnerJob = $null
        }
        # A finished line. It replaces the provisional one $partialLine may have put up for it
        # (Update-GenAITuiStreamTail), and carries the reply bullet if this is the first line.
        $script:genAITuiReplyBullet = Update-GenAITuiStreamTail -State $script:genAITuiState -Final -BulletArmed ([bool]$script:genAITuiReplyBullet) `
            -Line @{ Text = [string]$Text; Color = [string]$Color; Segments = $Segments }
        $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State $script:genAITuiState)
    }

    # The line a streamed reply is still writing ($Line is $null when nothing provisional should
    # show). Drawn at most ~30 times a second: chunks can arrive faster than that, each draw is a
    # full frame, and the state is current either way - the next draw shows all of it.
    $script:genAITuiPartialClock = [System.Diagnostics.Stopwatch]::StartNew()
    $partialLine = {
        param($Line)
        $showing = [bool]$script:genAITuiState.StreamTail
        if ($null -eq $Line -and -not $showing) { return }
        if ($null -ne $Line -and $script:genAITuiSpinnerJob) {
            Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4)))
            $script:genAITuiSpinnerJob = $null
        }
        $script:genAITuiReplyBullet = Update-GenAITuiStreamTail -State $script:genAITuiState -Line $Line -BulletArmed ([bool]$script:genAITuiReplyBullet)
        if ($null -eq $Line -or -not $showing -or $script:genAITuiPartialClock.ElapsedMilliseconds -ge 33) {
            $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State $script:genAITuiState)
            $script:genAITuiPartialClock.Restart()
        }
    }

    try {
        Update-GenAITuiHeader -State $state
        $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows @() -Frame (Get-GenAITuiFrame -State $state)
        & $emitLogo
        $dirty = $false
        # Paste handling (Private/GenAITuiPaste.ps1). $pasteHold suppresses it for the read that
        # follows a slow iteration: after a turn or a command, keys the human typed AHEAD are also
        # "already waiting", and those must stay ordinary typing whose Enter submits.
        $pasteEnabled = [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PASTE)
        $pasteHold = $false
        $pasteClock = [System.Diagnostics.Stopwatch]::new()
        $pasteReader = { param($ms) Read-GenAITuiEvent -TimeoutMs $ms }
        # $idleFrame: the frame about to be drawn was asked for by an idle tick, not by input. Only
        # those run a due header probe (Update-GenAITuiHeader -Busy defers it otherwise).
        $idleFrame = $false
        $frameClock = [System.Diagnostics.Stopwatch]::new()
        while ($true) {
            if ($script:genAITuiForceRepaint) {
                $script:genAITuiPrevRows = @()
                $script:genAITuiForceRepaint = $false
                $dirty = $true
            }
            if ($dirty) {
                $frameClock.Restart()
                Update-GenAITuiHeader -State $state -Busy:(-not $idleFrame)
                $idleFrame = $false
                $hh = Get-GenAITuiHeaderHeight
                $headerBefore = if ($script:genAITuiPrevRows.Count -ge $hh) { $script:genAITuiPrevRows[0..($hh-1)] -join [char]1 } else { '' }
                if ([string]$state.SidebarMode -eq 'task') { $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
                $frame = Get-GenAITuiFrame -State $state
                $script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows $script:genAITuiPrevRows -Frame $frame
                if (($frame.Rows[0..($hh-1)] -join [char]1) -ne $headerBefore) { & $emitLogo }
                $dirty = $false
                # A frame that ran a probe is a slow iteration like any other: keys typed while it
                # ran are typing, not a paste, even though they are all "already waiting".
                if ($frameClock.ElapsedMilliseconds -gt 150) { $pasteHold = $true }
            }

            if ($pasteClock.IsRunning -and $pasteClock.ElapsedMilliseconds -gt 150) { $pasteHold = $true }
            $evFromQueue = ($state.PendingEvents -and $state.PendingEvents.Count -gt 0)
            $ev = if ($evFromQueue) { $state.PendingEvents.Dequeue() } else { Read-GenAITuiEvent -TimeoutMs 100 }
            if ($null -eq $ev) { $pasteHold = $false; $pasteClock.Reset() } else { $pasteClock.Restart() }
            if ($null -ne $ev -and $pasteEnabled -and -not $evFromQueue -and -not $pasteHold) {
                $ev = Expand-GenAITuiPasteBurst -First $ev -Queue $state.PendingEvents -ReadEvent $pasteReader
            }
            if ($null -eq $ev) {
                $nowMin = (Get-Date).ToString('HH:mm')
                if ($nowMin -ne $script:genAITuiClockMinute) {
                    $script:genAITuiClockMinute = $nowMin
                    $dirty = $true
                    $idleFrame = $true
                }
                if ($script:genAITuiProbeDeferred) { $dirty = $true; $idleFrame = $true }
                if ($state.Selection.Dragging -and [int]$state.Selection.EdgeDir -ne 0) {
                    $edgeRow = if ([int]$state.Selection.EdgeDir -lt 0) { -1 } else { [int](Get-GenAITuiBottomLayout -State $state).ViewH - 1 }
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
                            foreach ($n in @(Format-GenAISessionSwitchNotice -Session $target)) {
                                Add-GenAITuiLine -State $state -Text $n.Text -Color $n.Color
                            }
                        }
                        $script:genAITuiForceRepaint = $true
                    }
                    'TaskRun' {
                        # Cockpit Enter -> the SAME gated '/task run' a user types (all prompts/guards/audits
                        # intact); dispatched UNCAPTURED (the task command streams itself + manages its own
                        # spinner). The reducer already blurred; nothing here re-focuses.
                        try { & $script:GenAISlashCommands['task'].Action 'run' }
                        catch { Write-GenAIOutput -Text ("Command failed: " + $_) -Color 'Red' }
                        if ([string]$state.SidebarMode -eq 'task') { $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
                        $script:genAITuiForceRepaint = $true
                    }
                    'TaskStep' {
                        # Cockpit s/r -> the gated '/task step skip|reset <n>'. Terminal-task / no-task
                        # refusals come from the command layer; no cockpit-side duplication.
                        try { & $script:GenAISlashCommands['task'].Action ('step ' + $fx.Verb + ' ' + $fx.Num) }
                        catch { Write-GenAIOutput -Text ("Command failed: " + $_) -Color 'Red' }
                        if ([string]$state.SidebarMode -eq 'task') { $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
                        $script:genAITuiForceRepaint = $true
                    }
                    'SubmitLine' {
                        $userInput = [string]$fx.Text
                        if ([string]::IsNullOrWhiteSpace($userInput)) { continue }

                        if ($script:genAIInputHistory.Count -eq 0 -or $script:genAIInputHistory[-1] -ne $userInput) {
                            $script:genAIInputHistory += $userInput
                            if ($script:genAIHistoryFile) { Save-GenAIInputHistory -Path $script:genAIHistoryFile -History $script:genAIInputHistory -Max 500 }
                        }
                        if ($state.Lines.Count -gt 0 -and -not [string]::IsNullOrEmpty([string]$state.Lines[$state.Lines.Count - 1].Text)) {
                            Add-GenAITuiLine -State $state -Text '' -Color 'text'
                        }
                        foreach ($echoLine in @(Get-GenAITuiEchoLine -Text $userInput)) { Add-GenAITuiLine -State $state -Text $echoLine -Color 'user-echo' }

                        # --- Dispatch ---
                        # Get-GenAIDispatchRoute is the ONE place a line is classified (pure, unit-tested,
                        # shared with the headless path). This loop only acts on the verdict.
                        $route = Get-GenAIDispatchRoute -UserInput $userInput -Registry $script:GenAISlashCommands -InteractiveCommands @($script:genAIInteractiveCommands) -ModalCommands @($script:GenAITuiModalCommands)
                        if ($route.Kind -eq 'Note') {
                            # '#' shortcut: remember the rest of the line as standing context (a system turn).
                            $note = [string]$route.Args
                            if ($note) {
                                $script:genAIChatHistory = @($script:genAIChatHistory) + @{ role = 'system'; content = "SYSTEM CONTEXT / MEMORY UPDATE: $note" }
                                Add-GenAITuiLine -State $state -Text '• Noted to memory for this session.' -Color 'notice-info'
                            } else {
                                Add-GenAITuiLine -State $state -Text '• Nothing after #; usage: # <note to remember>' -Color 'notice-warn'
                            }
                        }
                        elseif ($route.Kind -eq 'Native') {
                            $captured = @(Invoke-GenAINativeCommand -CommandLine ([string]$route.Args) -WorkingDirectory $script:genAISessionWorkingDir *>&1)
                            foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $captured)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                        }
                        elseif ($route.Kind -ne 'Chat') {
                            $cmdName = [string]$route.Name
                            $cmdArgs = [string]$route.Args

                            if ($route.Kind -eq 'Exit') {
                                Invoke-GenAIDistillOffer -Trigger 'close' | Out-Null
                                return $true
                            }

                            if ($route.Kind -eq 'Help') {
                                Add-GenAITuiLine -State $state -Text 'Commands (Tab completes):' -Color 'notice-warn'
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native' -Color 'text'
                                Add-GenAITuiLine -State $state -Text '  Ctrl+S session sidebar   Ctrl+T task panel' -Color 'notice-dim'
                                Write-GenAIHelpRows -Rows (Format-GenAIHelpText -Categories (Get-GenAIHelpCategories) -Registry $script:GenAISlashCommands)
                            }
                            elseif ($route.Kind -ne 'Unknown') {
                                $cmdInfo = $script:GenAISlashCommands[$cmdName]
                                if ($route.Kind -eq 'Interactive') {
                                    # Uncaptured: the command renders itself live via Write-GenAIOutput
                                    # and prompts inline via Read-GenAIPrompt. No *>&1 buffering.
                                    if ($cmdName -eq 'task' -and (Test-GenAITaskRunArg -Arg $cmdArgs)) {
                                        $state.SidebarMode = 'task'; $state.SessionPanel.Visible = $true
                                    }
                                    try { & $cmdInfo.Action $cmdArgs }
                                    catch { Write-GenAIOutput -Text ("Command failed: " + $_) -Color 'Red' }
                                    $script:genAITuiForceRepaint = $true
                                }
                                elseif ($route.Kind -eq 'Modal') {
                                    Invoke-GenAITuiModal -Script { & $cmdInfo.Action $cmdArgs | Out-Host }.GetNewClosure()
                                    $script:genAITuiPrevRows = @()
                                }
                                elseif ($route.Kind -eq 'Prompt') {
                                    # Invoke-GenAIPromptCommand never returns silence: a Prompt command
                                    # that throws, or that emits nothing at all, comes back with a Message.
                                    # (The old inline capture caught the throw into an EMPTY list, turning both into a no-op.)
                                    $built = Invoke-GenAIPromptCommand -Name $cmdName -Action $cmdInfo.Action -CommandArgs $cmdArgs
                                    foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $built.Notices)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                                    if ($built.Message) {
                                        Add-GenAITuiLine -State $state -Text ([string]$built.Message) -Color $(if ($built.Failed) { 'notice-error' } else { 'notice-warn' })
                                    }
                                    $prompt = [string]$built.Prompt
                                    if (-not [string]::IsNullOrWhiteSpace([string]$prompt)) {
                                        Add-GenAITuiLine -State $state -Text ('Processing /' + $cmdName + '...') -Color 'notice-info'
                                        $turnStart = Get-Date
                                        $script:genAITuiReplyBullet = $true
                                        # Honest esc hint: only when the turn will actually stream (see plain-chat branch).
                                        $hint = if ($script:genAIStreamEnabled) { 'esc stops' } else { '' }
                                        $script:genAITuiSpinnerJob = Start-GenAISpinner -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -MaxLen ([Math]::Max(11, [Math]::Min(44, [int]$state.Width - 4))) -Hint $hint
                                        $reply = $null
                                        try {
                                            $reply = Invoke-GenAIChatTurn -UserInput ([string]$prompt) -MaxHistoryTokens $MaxHistoryTokens -OnLine $appendLine -OnPartial $partialLine
                                        } finally {
                                            if ($script:genAITuiSpinnerJob) {
                                                Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$state.Width - 4)))
                                                $script:genAITuiSpinnerJob = $null
                                            }
                                        }
                                        $script:genAITuiReplyBullet = $false
                                        $state.StreamTail = $null      # whatever the turn left up is an ordinary line now
                                        if ($script:genAILastTurnInterrupted) {
                                            $suffix = if ([string]::IsNullOrEmpty([string]$reply)) { ' Interrupted' } else { ' Interrupted - partial reply kept' }
                                            Add-GenAITuiLine -State $state -Text ([string][char]0x273B + $suffix) -Color 'notice-dim'
                                        }
                                        Add-GenAITuiLine -State $state -Text '' -Color 'text'
                                        $state.Header.LastTurnSeconds = ((Get-Date) - $turnStart).TotalSeconds
                                        $state.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
                                        if ($script:genAILastUsage -and $script:genAILastUsage.total_tokens) {
                                            $state.Header.Tokens = [int]$state.Header.Tokens + [int]$script:genAILastUsage.total_tokens
                                        }
                                        Save-GenAIActiveSession   # crash-safety: persist after each turn
                                    }
                                }
                                else {
                                    $script:genAITuiSpinnerJob = Start-GenAISpinner -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -MaxLen ([Math]::Max(11, [Math]::Min(44, [int]$state.Width - 4)))
                                    try {
                                        try { $captured = @(& $cmdInfo.Action $cmdArgs *>&1) } catch { $captured = @("Command failed: $_") }
                                    } finally {
                                        if ($script:genAITuiSpinnerJob) {
                                            Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$state.Width - 4)))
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
                                if ($cmdName -eq 'task') {
                                    if ([string]$state.SidebarMode -eq 'task') { $state.TaskPanel.Task = Get-GenAITuiTaskSnapshot }
                                    $script:genAITuiForceRepaint = $true
                                }
                            }
                            else {
                                Add-GenAITuiLine -State $state -Text ('Unknown command: /' + $cmdName + '. Type /help') -Color 'notice-error'
                            }
                        }
                        else {
                            $turnStart = Get-Date
                            $script:genAITuiReplyBullet = $true
                            # Honest esc hint: only when the turn will actually stream (both http and cli
                            # stream when /stream is on) - buffered turns are not interruptible, so no lie.
                            $hint = if ($script:genAIStreamEnabled) { 'esc stops' } else { '' }
                            $script:genAITuiSpinnerJob = Start-GenAISpinner -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -MaxLen ([Math]::Max(11, [Math]::Min(44, [int]$state.Width - 4))) -Hint $hint
                            $reply = $null
                            try {
                                $reply = Invoke-GenAIChatTurn -UserInput $userInput -MaxHistoryTokens $MaxHistoryTokens -OnLine $appendLine -OnPartial $partialLine
                            } finally {
                                if ($script:genAITuiSpinnerJob) {
                                    Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$state.Width - 4)))
                                    $script:genAITuiSpinnerJob = $null
                                }
                            }
                            $script:genAITuiReplyBullet = $false
                            $state.StreamTail = $null      # whatever the turn left up is an ordinary line now
                            if ($script:genAILastTurnInterrupted) {
                                $suffix = if ([string]::IsNullOrEmpty([string]$reply)) { ' Interrupted' } else { ' Interrupted - partial reply kept' }
                                Add-GenAITuiLine -State $state -Text ([string][char]0x273B + $suffix) -Color 'notice-dim'
                            }
                            Add-GenAITuiLine -State $state -Text '' -Color 'text'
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
        Save-GenAIMemoryRecallStat
        Exit-GenAITui
    }
}
