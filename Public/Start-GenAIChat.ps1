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
    .EXAMPLE
        Start-GenAIChat -Prompt 'Summarize TLS 1.3 in two sentences.' -OutputFormat json
        Headless: runs one turn and writes the result (no banner/TUI/REPL) for scripting.
    .NOTES
        PowerShell 7.6+. The module's exported entry point. Type /help inside the REPL.
    #>
    param (
        [string]$Model = (Get-GenAIDefaultModel),
        [int]$MaxHistoryTokens = 12000,
        [bool]$Stream = $true,
        [bool]$PersistHistory = $true,
        [switch]$Classic,
        [string]$Prompt = '',
        [ValidateSet('text', 'markdown', 'json')][string]$OutputFormat = 'text'
    )

    # Headless mode: a non-empty -Prompt runs a single turn and writes the result to the pipeline,
    # skipping the banner, TUI, and REPL entirely (for scripting / -OutputFormat json|markdown).
    if (-not [string]::IsNullOrWhiteSpace($Prompt)) {
        return (Invoke-GenAIHeadlessChat -Prompt $Prompt -Model $Model -MaxHistoryTokens $MaxHistoryTokens -OutputFormat $OutputFormat)
    }

    # Active color theme: $POWERGENAI_THEME selects at startup (default 'default'). Resolved BEFORE
    # the banner so its primary accent (header-title role) follows the active theme.
    $themeName = if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_THEME)) { $env:POWERGENAI_THEME } else { 'default' }
    $script:genAIActiveTheme = Resolve-GenAITheme -Name $themeName

    # Static, colourized startup banner (plain text on hosts without VT support or when
    # $env:POWERGENAI_NOCOLOR is set). See Private\Show-GenAIBanner.ps1.
    Show-GenAIBanner -Model $Model

    # Active backend: POWERGENAI_PROVIDER selects at startup (default stark); bad config
    # falls back to stark with a notice rather than blocking the session.
    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_PROVIDER)) {
        try { $script:genAIProvider = Resolve-GenAIProvider -Name $env:POWERGENAI_PROVIDER }
        catch {
            Write-Host "`n• Provider '$($env:POWERGENAI_PROVIDER)' unavailable ($($_.Exception.Message)) - using stark." -ForegroundColor Yellow
            $script:genAIProvider = $null
        }
    }

    # Standing project instructions (POWERGENAI.md): global %APPDATA% file + the cwd file.
    $projCtx = Import-GenAIProjectContext
    $script:genAIProjectContext = $projCtx.Context
    if (@($projCtx.Loaded).Count -gt 0) {
        $names = (@($projCtx.Loaded) -join ', ')
        $suffix = if ($projCtx.Truncated) { ' (truncated at 16k chars)' } else { '' }
        Write-Host ("* Project context: " + $names + $suffix) -ForegroundColor DarkGray
    }

    $tuiMode = if ($Classic) { 'Classic' } else { Get-GenAITuiMode }
    if (-not $Classic -and $tuiMode -eq 'Classic') {
        Write-Host "• TUI unavailable on this host - using classic mode." -ForegroundColor DarkGray
    }
    $script:GenAITuiModalCommands = @()   # modal machinery retained (dormant) for future shell-out-only commands
    # Commands that run UNCAPTURED in the TUI so their progressive output streams live via
    # Write-GenAIOutput and their inline Read-GenAIPrompt prompts render in place.
    $script:genAIInteractiveCommands = @('buildfeature')
    $script:genAIVimEnabled = (Test-GenAITruthy -Value $env:POWERGENAI_VIMODE)   # /vimode toggles it

    # Session state - initialized BEFORE the TUI loop so the TUI (which reads genAIInputHistory /
    # genAIHistoryFile and runs turns against genAIActiveModel / genAIStreamEnabled) and the classic
    # REPL share ONE initialization. Falling through TUI -> /classic then keeps the same live state
    # (conversation, model, stream toggle, input history) instead of resetting it.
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
    $script:genAISessionUsage = @{ Turns = 0; prompt_tokens = 0; completion_tokens = 0; total_tokens = 0 }  # /usage, /cost ledger

    # One-time: migrate any legacy saved conversations into the session registry (idempotent;
    # renames conversations\ -> conversations.migrated\). Runs before session activation so migrated
    # sessions appear in the picker / most-recent resume.
    $migratedCount = Invoke-GenAIConversationMigration -WorkingDir (Get-Location).Path
    if ($migratedCount -gt 0) {
        Write-Host ("* Migrated " + $migratedCount + " saved conversation(s) into sessions.") -ForegroundColor DarkGray
    }

    # Activate a session. With a real TUI console and >=1 session, show the launch picker
    # (resume / new / quit), most-recent preselected; otherwise resume the most-recent or create a
    # 'default'. POWERGENAI_NO_PICKER forces silent auto-resume. Headless already returned above.
    $script:genAIActiveSession = $null
    $sessList = @(Get-GenAISessionList)
    $showPicker = ($tuiMode -ne 'Classic' -and [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
    if ($showPicker) {
        $choice = Show-GenAISessionPicker
        switch ([string]$choice.Action) {
            'resume' {
                $target = Import-GenAISession -Name ([string]$choice.Name)
                if ($target) { Switch-GenAISessionTo -Session $target } else { Switch-GenAISessionTo -Session $sessList[0] }
            }
            'new' {
                $now = (Get-Date).ToString('o')
                $rec = New-GenAISessionRecord -Name ([string]$choice.Name) -WorkingDir (Get-Location).Path -Model $Model -Now $now
                Switch-GenAISessionTo -Session $rec
            }
            default { Write-Host "`nGoodbye!`n" -ForegroundColor DarkGray; return }
        }
    } elseif ($sessList.Count -gt 0) {
        Switch-GenAISessionTo -Session $sessList[0]
    } else {
        $now = (Get-Date).ToString('o')
        $def = New-GenAISessionRecord -Name 'default' -WorkingDir (Get-Location).Path -Model $Model -Now $now
        Switch-GenAISessionTo -Session $def
    }

    if ($tuiMode -ne 'Classic') {
        $script:genAITuiMode = $tuiMode
        $finished = Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens $MaxHistoryTokens
        if ($finished) { Save-GenAIActiveSession; Write-Host "`nEnding session. Goodbye!`n" -ForegroundColor DarkGray; return }
        # $false = user chose /classic (or TUI failed late): fall through to the classic loop with the
        # same live session state already initialized above.
        Write-Host "• Switching to classic line mode." -ForegroundColor DarkGray
    }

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

        # --- MEMORY SHORTCUT (# prefix remembers the rest of the line as standing context) ---
        if ($userInput.StartsWith("#")) {
            $note = $userInput.Substring(1).Trim()
            if ($note) { Set-GenAIContext -ContextDescription $note }
            else { Write-Host "`n• Nothing after #; usage: # <note to remember>`n" -ForegroundColor Yellow }
            continue
        }

        # --- NATIVE POWERSHELL (! prefix runs a local command, never the AI) ---
        if ($userInput.StartsWith("!")) {
            Invoke-GenAINativeCommand -CommandLine $userInput.Substring(1) -WorkingDirectory $script:genAISessionWorkingDir | Out-Host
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
                    if ($info.Deprecated) { continue }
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
        Write-Host "• " -ForegroundColor White -NoNewline
        $aiTheme = if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }
        $aiText = Invoke-GenAIChatTurn -UserInput $userInput -MaxHistoryTokens $MaxHistoryTokens -OnLine {
            param($Text, $Color, $Segments)
            if ($Segments) {
                foreach ($seg in @($Segments)) { Write-Host -NoNewline ([string]$seg.Text) -ForegroundColor (Get-GenAIThemeConsoleColor -Theme $aiTheme -Role ([string]$seg.Color)) }
                Write-Host ''
            } else {
                Write-Host $Text -ForegroundColor (Get-GenAIThemeConsoleColor -Theme $aiTheme -Role ([string]$Color))
            }
        }
        if ($null -ne $aiText -and $script:genAIShowTokens) {
            $usageLine = Format-GenAITokenUsage -Usage $script:genAILastUsage
            if ($usageLine) { Write-Host ("  " + $usageLine) -ForegroundColor DarkGray }
        }
        Save-GenAIActiveSession   # crash-safety: persist after each turn
    }

    # Persist the active session on a normal classic exit (/exit, /quit). No-op when no session.
    Save-GenAIActiveSession
}

function Resolve-GenAITuiMode {
    <#
    .SYNOPSIS
        Pure decision: the interactive UI mode ('Full' | 'Safe' | 'Unsupported') from explicit inputs.
    .DESCRIPTION
        Hard Unsupported conditions (no color / redirected / no RawUI / native type unavailable) win first;
        then POWERGENAI_FORCE_TUI -> Full; then pwsh 7.6.x -> Safe (no alt-screen, to dodge the known
        ConPTY-skew TUI crash); else Full. Pure: same inputs -> same output.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [bool]$NoColor, [bool]$Redirected, [bool]$HasRawUI, [bool]$NativeOk, [bool]$ForceTui,
        [version]$PSVersion
    )
    if ($NoColor -or $Redirected -or -not $HasRawUI -or -not $NativeOk) { return 'Unsupported' }
    if ($ForceTui) { return 'Full' }
    if ($PSVersion.Major -eq 7 -and $PSVersion.Minor -eq 6) { return 'Safe' }
    return 'Full'
}

function Get-GenAITuiMode {
    <#
    .SYNOPSIS
        Resolves the interactive UI mode ('Full' | 'Safe' | 'Unsupported') for this host.
    .DESCRIPTION
        Gathers the real host inputs (redirection, RawUI, native compile, env, pwsh version) and defers
        to Resolve-GenAITuiMode. Order matters: redirected/non-interactive hosts short-circuit BEFORE the
        native layer is touched. On 7.6.x defaults to Safe (no alt-screen); POWERGENAI_FORCE_TUI forces
        Full; POWERGENAI_NOCOLOR forces Unsupported.
    .NOTES
        PowerShell 7.6+. Lives in Start-GenAIChat.ps1 (REPL-owned policy helper). The gather is
        CI-untested (real console); the decision (Resolve-GenAITuiMode) is pure and unit-tested.
    #>
    [CmdletBinding()]
    param()
    try {
        $redirected = ([Console]::IsOutputRedirected -or [Console]::IsInputRedirected)
        $hasRawUI = [bool]($Host -and $Host.UI -and $Host.UI.RawUI)
        $nativeOk = if ($redirected -or -not $hasRawUI) { $false } else { [bool](Initialize-GenAITuiType) }
        return (Resolve-GenAITuiMode `
            -NoColor ([bool]$env:POWERGENAI_NOCOLOR) `
            -Redirected $redirected `
            -HasRawUI $hasRawUI `
            -NativeOk $nativeOk `
            -ForceTui (Test-GenAITruthy -Value $env:POWERGENAI_FORCE_TUI) `
            -PSVersion $PSVersionTable.PSVersion)
    } catch {
        Write-Verbose "TUI mode probe failed: $_"
        return 'Unsupported'
    }
}

function Test-GenAITuiSupported {
    <#
    .SYNOPSIS
        Reports whether ANY full-screen TUI mode can run on this host (i.e. the mode is not Unsupported).
    .EXAMPLE
        if (Test-GenAITuiSupported) { '<tui>' } else { '<classic>' }
    .NOTES
        PowerShell 7.6+. Thin shim over Get-GenAITuiMode (kept for callers that want the yes/no answer).
    #>
    [CmdletBinding()]
    param()
    return ((Get-GenAITuiMode) -ne 'Unsupported')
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

Register-GenAISlashCommand -Name 'classic' -Description 'Drop to the classic line-mode REPL (deprecated; TUI sessions only)' -Type 'Action' -Action {
    Write-Host "`n• Classic mode is deprecated and will be removed in a future version.`n" -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name 'copy' -Description 'Copy the last AI reply to the clipboard' -Type 'Action' -Action {
    $last = $null
    foreach ($m in @($script:genAIChatHistory)) { if ($m.role -eq 'assistant') { $last = $m.content } }
    if ([string]::IsNullOrEmpty([string]$last)) {
        Write-Host "`n• Nothing to copy yet.`n" -ForegroundColor Yellow
    } else {
        try { Set-Clipboard -Value ([string]$last); Write-Host "`n• Copied last reply to the clipboard.`n" -ForegroundColor Green }
        catch { Write-Host "`n• Clipboard unavailable: $_`n" -ForegroundColor Red }
    }
}
