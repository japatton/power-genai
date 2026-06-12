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
        Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = @($script:genAIInputHistory).Count; Tabbed = $false }
        Width = [Math]::Max(20, [Console]::WindowWidth)
        Height = [Math]::Max(8, [Console]::WindowHeight)
        NewWhileScrolled = 0
        Status = ''
        InputPrompt = '> '
        Header = @{ Version = '2.0.0'; Model = $Model; Turns = 0; Tokens = 0; StreamOn = $true; JsonMode = '?'; LastTurnSeconds = $null }
    }
    $m = Get-Module PowerGenAI
    if ($m -and $m.Version) { $state.Header.Version = $m.Version.ToString() }
    $script:genAITuiState = $state
    $script:genAITuiForceRepaint = $false

    Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, /help for commands, /classic for line mode.' -Color 'DarkGray'

    if (-not (Enter-GenAITui)) {
        $script:genAITuiState = $null
        Write-Host "• TUI could not start - using classic mode." -ForegroundColor DarkGray
        return $false
    }

    $prevRows = @()
    $dirty = $true

    $appendLine = {
        param($Text, $Color)
        Add-GenAITuiLine -State $state -Text $Text -Color $Color
    }

    try {
        while ($true) {
            if ($script:genAITuiForceRepaint) {
                $prevRows = @()
                $script:genAITuiForceRepaint = $false
                $dirty = $true
            }
            if ($dirty) {
                Update-GenAITuiHeader -State $state
                $prevRows = Invoke-GenAITuiRender -PreviousRows $prevRows -Frame (Get-GenAITuiFrame -State $state)
                $dirty = $false
            }

            $ev = Read-GenAITuiEvent -TimeoutMs 100
            if ($null -eq $ev) { continue }

            $ctx = @{ History = @($script:genAIInputHistory); CommandNames = @($script:GenAISlashCommands.Keys) }
            $action = Convert-GenAITuiEvent -RawEvent $ev -State $state
            if ($action.Type -eq 'None') { continue }
            $r = Update-GenAITuiState -State $state -Action $action -Context $ctx
            $state = $r.State
            $dirty = $true

            foreach ($fx in @($r.Effects)) {
                switch ($fx.Type) {
                    'Copy' { try { Set-Clipboard -Value $fx.Text } catch { $state.Status = 'clipboard unavailable' } }
                    'SubmitLine' {
                        $userInput = [string]$fx.Text
                        if ([string]::IsNullOrWhiteSpace($userInput)) { continue }

                        if ($script:genAIInputHistory.Count -eq 0 -or $script:genAIInputHistory[-1] -ne $userInput) {
                            $script:genAIInputHistory += $userInput
                            if ($script:genAIHistoryFile) { Save-GenAIInputHistory -Path $script:genAIHistoryFile -History $script:genAIInputHistory -Max 500 }
                        }
                        Add-GenAITuiLine -State $state -Text ('> ' + $userInput) -Color 'DarkGray'

                        # --- Dispatch (mirrors the classic dispatcher) ---
                        if ($userInput.StartsWith('!')) {
                            $captured = @(Invoke-GenAINativeCommand -CommandLine $userInput.Substring(1) *>&1)
                            foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $captured)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                        }
                        elseif ($userInput.StartsWith('/') -or $userInput -eq '?') {
                            $parts = $userInput -split ' ', 2
                            $cmdName = $parts[0].Replace('/', '').Replace('?', 'help').ToLower()
                            $cmdArgs = if ($parts.Length -gt 1) { $parts[1] } else { '' }

                            if ($cmdName -match '^(exit|quit)$') { return $true }
                            if ($cmdName -eq 'classic') { return $false }

                            if ($cmdName -eq 'help') {
                                Add-GenAITuiLine -State $state -Text 'Commands (Tab completes):' -Color 'Yellow'
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native   /classic line mode' -Color 'Gray'
                                foreach ($key in ($script:GenAISlashCommands.Keys | Sort-Object)) {
                                    $info = $script:GenAISlashCommands[$key]
                                    $tag = if ($info.Type -eq 'Prompt') { '[AI]' } else { '[cmd]' }
                                    Add-GenAITuiLine -State $state -Text ('  /' + $key.PadRight(16) + ' ' + $info.Description + ' ' + $tag) -Color 'Gray'
                                }
                            }
                            elseif ($script:GenAISlashCommands.ContainsKey($cmdName)) {
                                $cmdInfo = $script:GenAISlashCommands[$cmdName]
                                if (@($script:GenAITuiModalCommands) -contains $cmdName) {
                                    Invoke-GenAITuiModal -Script { & $cmdInfo.Action $cmdArgs | Out-Host }.GetNewClosure()
                                    $prevRows = @()
                                }
                                elseif ($cmdInfo.Type -eq 'Prompt') {
                                    try { $captured = @(& $cmdInfo.Action $cmdArgs *>&1) } catch { $captured = @() }
                                    $notices = @($captured | Where-Object { $_ -isnot [string] })
                                    foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $notices)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                                    $prompt = @($captured | Where-Object { $_ -is [string] }) | Select-Object -Last 1
                                    if (-not [string]::IsNullOrWhiteSpace([string]$prompt)) {
                                        Add-GenAITuiLine -State $state -Text ('Processing /' + $cmdName + '...') -Color 'Cyan'
                                        $turnStart = Get-Date
                                        [void](Invoke-GenAIChatTurn -UserInput ([string]$prompt) -MaxHistoryTokens $MaxHistoryTokens -OnLine $appendLine)
                                        $state.Header.LastTurnSeconds = ((Get-Date) - $turnStart).TotalSeconds
                                        $state.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
                                        if ($script:genAILastUsage -and $script:genAILastUsage.total_tokens) {
                                            $state.Header.Tokens = [int]$state.Header.Tokens + [int]$script:genAILastUsage.total_tokens
                                        }
                                    }
                                }
                                else {
                                    try { $captured = @(& $cmdInfo.Action $cmdArgs *>&1) } catch { $captured = @("Command failed: $_") }
                                    foreach ($l in @(ConvertTo-GenAITuiCapturedLine -Captured $captured)) { Add-GenAITuiLine -State $state -Text $l.Text -Color $l.Color }
                                }
                            }
                            else {
                                Add-GenAITuiLine -State $state -Text ('Unknown command: /' + $cmdName + '. Type /help') -Color 'Red'
                            }
                        }
                        else {
                            $turnStart = Get-Date
                            [void](Invoke-GenAIChatTurn -UserInput $userInput -MaxHistoryTokens $MaxHistoryTokens -OnLine $appendLine)
                            $state.Header.LastTurnSeconds = ((Get-Date) - $turnStart).TotalSeconds
                            $state.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
                            if ($script:genAILastUsage -and $script:genAILastUsage.total_tokens) {
                                $state.Header.Tokens = [int]$state.Header.Tokens + [int]$script:genAILastUsage.total_tokens
                            }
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
