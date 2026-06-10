function Start-GenAIChat {
    <#
    .SYNOPSIS
        Starts the PowerGenAI interactive chat REPL.
    .DESCRIPTION
        The main entry point. Renders the banner, then loops: read a line (with Tab-completion via
        Read-GenAILine), dispatch slash commands (/help, /models, /buildfeature, …), run native
        PowerShell via the '!' prefix, or send the input to the AI as a chat turn. Conversation
        history is kept for the session and committed only on a successful gateway response.
    .PARAMETER Model
        Model id for the conversation; defaults to (Get-GenAIDefaultModel).
    .EXAMPLE
        Start-GenAIChat
    .EXAMPLE
        Start-GenAIChat -Model 'gemini-3.1-pro-preview'
    .NOTES
        Windows PowerShell 5.1. The module's exported entry point. Type /help inside the REPL.
    #>
    param (
        [string]$Model = (Get-GenAIDefaultModel),
        [int]$MaxHistoryTokens = 12000,
        [bool]$Stream = $true,
        [bool]$PersistHistory = $true
    )

    # Static, colourized startup banner (plain text on hosts without VT support or when
    # $env:POWERGENAI_NOCOLOR is set). See Private\Show-GenAIBanner.ps1.
    Show-GenAIBanner -Model $Model

    $script:genAIChatHistory = @()
    # Session input-line history for Up/Down recall; persisted across sessions when -PersistHistory.
    if ($PersistHistory) {
        $script:genAIHistoryFile = Get-GenAIHistoryPath
        $script:genAIInputHistory = @(Import-GenAIInputHistory -Path $script:genAIHistoryFile -Max 500)
        Save-GenAIInputHistory -Path $script:genAIHistoryFile -History $script:genAIInputHistory -Max 500
    } else {
        $script:genAIHistoryFile = $null
        $script:genAIInputHistory = @()
    }
    $script:genAIStreamEnabled = $Stream
    $script:genAIActiveModel = $Model   # live model; /model switches it mid-session
    $script:genAIShowTokens = $false    # /tokens toggles per-reply token usage display
    $script:genAILastUsage = $null

    while ($true) {
        $width = 80
        try { if ($Host.UI.RawUI.WindowSize.Width -gt 0) { $width = $Host.UI.RawUI.WindowSize.Width } } catch { $width = 80 }
        $sep = "-" * $width
        
        Write-Host $sep -ForegroundColor DarkGray
        Write-Host "  /help or ?    •    Tab completes /commands    •    !<cmd> runs PowerShell" -ForegroundColor DarkGray
        Write-Host $sep -ForegroundColor DarkGray
        
        $userInput = Read-GenAILine -Prompt ">" -History $script:genAIInputHistory
        if ([string]::IsNullOrWhiteSpace($userInput)) { continue }
        if ($script:genAIInputHistory.Count -eq 0 -or $script:genAIInputHistory[-1] -ne $userInput) {
            $script:genAIInputHistory += $userInput
            if ($PersistHistory -and $script:genAIHistoryFile) {
                Save-GenAIInputHistory -Path $script:genAIHistoryFile -History $script:genAIInputHistory -Max 500
            }
        }

        # --- NATIVE POWERSHELL (! prefix runs a local command, never the AI) ---
        if ($userInput.StartsWith("!")) {
            Invoke-GenAINativeCommand -CommandLine $userInput.Substring(1) | Out-Host
            continue
        }

        # --- COMMAND DISPATCHER ---
        if ($userInput.StartsWith("/") -or $userInput -eq "?") {
            $parts = $userInput -split " ", 2
            $cmdName = $parts[0].Replace("/","").Replace("?","help").ToLower()
            $cmdArgs = if ($parts.Length -gt 1) { $parts[1] } else { "" }

            if ($cmdName -match "^(exit|quit)$") {
                Write-Host "`nEnding session. Goodbye!`n" -ForegroundColor DarkGray
                break
            }

            if ($cmdName -eq "help") {
                Write-Host "`nAvailable commands  (Tab completes /commands):" -ForegroundColor Yellow
                Write-Host ("  /help, ?".PadRight(17) + ": Show this help") -ForegroundColor Gray
                Write-Host ("  /exit, /quit".PadRight(17) + ": Exit the chat session") -ForegroundColor Gray
                Write-Host ("  !<cmd>".PadRight(17) + ": Run a native PowerShell command (also /run)") -ForegroundColor Gray
                foreach ($key in $script:GenAISlashCommands.Keys | Sort-Object) {
                    $info = $script:GenAISlashCommands[$key]
                    $tag  = if ($info.Type -eq "Prompt") { "[AI]" } else { "[cmd]" }
                    Write-Host ("  /$key".PadRight(17) + ": " + $info.Description + " " + $tag) -ForegroundColor Gray
                }
                Write-Host ""
                Write-Host "  [AI] sends a generated prompt to the model;  [cmd] runs locally." -ForegroundColor DarkGray
                Write-Host ""
                continue
            }

            if ($script:GenAISlashCommands.ContainsKey($cmdName)) {
                $cmdInfo = $script:GenAISlashCommands[$cmdName]
                try {
                    if ($cmdInfo.Type -eq "Prompt") {
                        # Prompt commands return a string; feed it into the AI stream below.
                        # An empty return means the command opted out (e.g. /retry with nothing to retry).
                        $userInput = & $cmdInfo.Action $cmdArgs
                        if ([string]::IsNullOrWhiteSpace($userInput)) { continue }
                        Write-Host "`n• Processing /$cmdName and sending to AI..." -ForegroundColor Cyan
                    } else {
                        # Action commands run for display/side effects. Pipe to Out-Host so
                        # pipeline output (e.g. /models' Format-Table) reaches the screen instead
                        # of being captured and discarded by the dispatcher.
                        & $cmdInfo.Action $cmdArgs | Out-Host
                        continue
                    }
                } catch {
                    Write-Error "Command failed: $_"
                    continue
                }
            } else {
                Write-Host "`nUnknown command: /$cmdName. Type /help`n" -ForegroundColor Red
                continue
            }
        }

        # --- AI PROCESSING (For standard text OR "Prompt" type commands) ---
        # Build the outbound messages with the new user turn, but do NOT commit it to history
        # until the call succeeds. A failed call would otherwise leave a dangling user turn that
        # poisons the next request (two user turns in a row).
        $outbound = @($script:genAIChatHistory) + @{ role = "user"; content = $userInput }
        # Bound what we SEND to fit the context window; the full history stays in $script:genAIChatHistory.
        $sendMessages = @(Limit-GenAIHistory -Messages $outbound -MaxApproxTokens $MaxHistoryTokens)
        $body = @{ model = $script:genAIActiveModel; messages = $sendMessages }
        $script:genAILastUsage = $null

        # Stream the reply when enabled; on any streaming failure, fall back to a buffered request.
        $aiText   = $null
        $streamed = $false
        if ($script:genAIStreamEnabled) {
            try {
                Write-Host "• " -ForegroundColor White -NoNewline
                $script:genAIStreamBuf = ''
                $script:genAIStreamInCode = $false
                $aiText = Invoke-GenAIStreamCall -Endpoint "chat/completions" -Body $body -IncludeUsage:$script:genAIShowTokens -OnChunk {
                    param($t)
                    $script:genAIStreamBuf += $t
                    while ($script:genAIStreamBuf.Contains("`n")) {
                        $nl   = $script:genAIStreamBuf.IndexOf("`n")
                        $line = $script:genAIStreamBuf.Substring(0, $nl).TrimEnd("`r")
                        $script:genAIStreamBuf = $script:genAIStreamBuf.Substring($nl + 1)
                        $col  = Get-GenAILineColor -Line $line -InCodeBlock $script:genAIStreamInCode
                        Write-Host $line -ForegroundColor $col.Color
                        $script:genAIStreamInCode = $col.InCodeBlock
                    }
                }
                # Flush the trailing partial line (the stream's final line has no newline).
                if ($script:genAIStreamBuf.Length -gt 0) {
                    $col = Get-GenAILineColor -Line $script:genAIStreamBuf -InCodeBlock $script:genAIStreamInCode
                    Write-Host $script:genAIStreamBuf -ForegroundColor $col.Color
                } else {
                    Write-Host ""
                }
                $streamed = $true
            } catch {
                Write-Host "`n• (streaming unavailable, using a standard request)" -ForegroundColor DarkGray
                $aiText = $null
            }
        }

        if (-not $streamed) {
            Write-Host "`n• Thinking..." -ForegroundColor DarkGray -NoNewline
            try {
                $response = Invoke-GenAIRestCall -Endpoint "chat/completions" -Method "Post" -Body $body
            } catch {
                Write-Host "`r               `r" -NoNewline
                Write-Host ("• Gateway error: " + $_.Exception.Message) -ForegroundColor Red
                Write-Host ""
                continue
            }
            Write-Host "`r               `r" -NoNewline

            if ($response -and $response.choices) {
                $aiText = $response.choices[0].message.content
                if ($null -ne $response.usage) { $script:genAILastUsage = $response.usage }
                Write-Host "• " -ForegroundColor White -NoNewline
                Format-AIResponse -Text $aiText
            } else {
                Write-Host "• No usable response from the gateway.`n" -ForegroundColor Red
                continue
            }
        }

        # Commit both turns only on success (either path).
        if ($null -ne $aiText) {
            $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
            if ($script:genAIShowTokens) {
                $usageLine = Format-GenAITokenUsage -Usage $script:genAILastUsage
                if ($usageLine) { Write-Host ("  " + $usageLine) -ForegroundColor DarkGray }
            }
        }
    }
}

Register-GenAISlashCommand -Name 'stream' -Description 'Toggle streaming responses on/off' -Type 'Action' -Action {
    $script:genAIStreamEnabled = -not $script:genAIStreamEnabled
    $state = if ($script:genAIStreamEnabled) { 'ON' } else { 'OFF' }
    Write-Host ("`n• Streaming is now " + $state + ".`n") -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name 'tokens' -Description 'Toggle showing token usage after each reply' -Type 'Action' -Action {
    $script:genAIShowTokens = -not $script:genAIShowTokens
    $state = if ($script:genAIShowTokens) { 'ON' } else { 'OFF' }
    Write-Host ("`n• Token usage display is now " + $state + ".`n") -ForegroundColor Cyan
}
