function Start-GenAIChat {
    <#
    .SYNOPSIS
        Starts the PowerGenAI interactive chat REPL.
    .DESCRIPTION
        The main entry point. Renders the banner, then runs the full-screen TUI (Full or Safe mode):
        an event-driven loop that dispatches slash commands (/help, /models, /buildfeature, …), runs
        native PowerShell via the '!' prefix, or sends input to the AI. Hosts that can't run a TUI get
        a guidance notice and exit; use headless (-Prompt) for scripted/one-shot runs.
    .PARAMETER Model
        Model id for the conversation; defaults to (Get-GenAIDefaultModel).
    .PARAMETER MaxHistoryTokens
        Approximate-token budget the conversation is trimmed to before each send. Leave it unset
        to use the provider's default (64000 on the gateway, 12000 on local providers) or
        POWERGENAI_HISTORY_TOKENS; /context shows the budget in force.
    .PARAMETER Prompt
        Headless: run this one turn and write the result. May be a prompt-building slash command
        ('/summarize-log app.log', a skill, a /triage-* command).
    .PARAMETER InputObject
        Headless: text piped in. Attached to -Prompt's turn (200KB cap); with no -Prompt, it is the prompt.
    .EXAMPLE
        Start-GenAIChat
    .EXAMPLE
        Start-GenAIChat -Model 'gemini-3.1-pro-preview'
    .EXAMPLE
        Start-GenAIChat -Prompt 'Summarize TLS 1.3 in two sentences.' -OutputFormat json
        Headless: runs one turn and writes the result (no banner/TUI/REPL) for scripting.
    .EXAMPLE
        Get-Content .\app.log -Tail 200 | Start-GenAIChat -Prompt 'What went wrong here?'
        Headless with piped input attached to the turn.
    .NOTES
        PowerShell 7.6+. The module's exported entry point. Type /help inside the REPL.
    #>
    param (
        [string]$Model = (Get-GenAIDefaultModel),
        [int]$MaxHistoryTokens = 0,
        [bool]$Stream = $true,
        [bool]$PersistHistory = $true,
        [string]$Prompt = '',
        [ValidateSet('text', 'markdown', 'json')][string]$OutputFormat = 'text',
        [Parameter(ValueFromPipeline = $true)][AllowEmptyString()][AllowNull()][string[]]$InputObject
    )

    begin { $pipedLines = [System.Collections.Generic.List[string]]::new() }
    process {
        if ($PSBoundParameters.ContainsKey('InputObject') -and $null -ne $InputObject) {
            foreach ($item in $InputObject) { $pipedLines.Add([string]$item) }
        }
    }
    end {
    # (Body deliberately not re-indented under `end`: wrapping it was the whole change, and
    # re-indenting ~120 lines would bury that in the diff.)

    # Headless mode: a non-empty -Prompt runs a single turn and writes the result to the pipeline,
    # skipping the banner, TUI, and REPL entirely (for scripting / -OutputFormat json|markdown).
    # Piped text rides along as an attachment; with no -Prompt, the piped text IS the prompt.
    # An explicit -MaxHistoryTokens is remembered so /context reports against the budget this
    # session actually trims to (Get-GenAIHistoryBudget is the one reader). 0 = not specified.
    $script:genAIHistoryBudgetOverride = [Math]::Max(0, $MaxHistoryTokens)
    $piped = ($pipedLines -join "`n")
    if ([string]::IsNullOrWhiteSpace($Prompt) -and -not [string]::IsNullOrWhiteSpace($piped)) {
        $Prompt = $piped
        $piped = ''
    }
    if (-not [string]::IsNullOrWhiteSpace($Prompt)) {
        return (Invoke-GenAIHeadlessChat -Prompt $Prompt -Model $Model -MaxHistoryTokens $MaxHistoryTokens -OutputFormat $OutputFormat -PipedInput $piped)
    }

    # Active color theme: $POWERGENAI_THEME selects at startup (default 'default'). Resolved BEFORE
    # the banner so its primary accent (header-title role) follows the active theme.
    $themeName = if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_THEME)) { $env:POWERGENAI_THEME } else { 'default' }
    $script:genAIActiveTheme = Resolve-GenAITheme -Name $themeName

    # Resolved BEFORE the banner: the banner REPORTS the active provider's effective model, and
    # a reporting step that runs before the state it reports on can only be wrong.
    # Active backend: POWERGENAI_PROVIDER selects at startup (default stark); bad config
    # falls back to stark with a notice rather than blocking the session.
    # Get-GenAIDefaultProvider is the one reader of the variable; session activation below asks it
    # again for a session with no provider of its own, so the two cannot disagree.
    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_PROVIDER)) {
        $defaultProvider = Get-GenAIDefaultProvider
        $script:genAIProvider = $defaultProvider.Provider
        if ($defaultProvider.Error) {
            Write-Host "`n• Provider '$($env:POWERGENAI_PROVIDER)' unavailable ($($defaultProvider.Error)) - using stark." -ForegroundColor Yellow
        }
    }

    # Static, colourized startup banner (plain text on hosts without VT support or when
    # $env:POWERGENAI_NOCOLOR is set). See Private\Show-GenAIBanner.ps1.
    # Show what will ACTUALLY be called, not the gateway default. Under a provider that resolves
    # models differently (the claude CLI rewrites to a claude-family id), these disagree by
    # construction, and the banner was reporting a model that was never invoked.
    Show-GenAIBanner -Model (Get-GenAIEffectiveModel -Model $Model)

    # Approved-execution visibility: when the box-level verify flag is on, say so at startup
    # (the per-task /task verify enable opt-in + a per-session typed confirm are still required).
    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_ENABLE_VERIFY) -and $env:POWERGENAI_ENABLE_VERIFY -notin @('0','false','no','off')) {
        Write-Host "`n[!] verify execution ENABLED (POWERGENAI_ENABLE_VERIFY) - per-task opt-in + a per-session confirm are still required." -ForegroundColor Yellow
    }

    # Standing project instructions (POWERGENAI.md): global %APPDATA% file + the cwd file.
    $projCtx = Import-GenAIProjectContext
    $script:genAIProjectContext = $projCtx.Context
    if (@($projCtx.Loaded).Count -gt 0) {
        $names = (@($projCtx.Loaded) -join ', ')
        $suffix = if ($projCtx.Truncated) { ' (truncated at 16k chars)' } else { '' }
        Write-Host ("* Project context: " + $names + $suffix) -ForegroundColor DarkGray
    }

    $tuiMode = Get-GenAITuiMode
    if ($tuiMode -eq 'Unsupported') { Show-GenAITuiUnavailableNotice; return }
    $script:GenAITuiModalCommands = @()   # modal machinery retained (dormant) for future shell-out-only commands
    # Commands that run UNCAPTURED in the TUI so their progressive output streams live via
    # Write-GenAIOutput and their inline Read-GenAIPrompt prompts render in place.
    $script:genAIInteractiveCommands = @(Get-GenAIInteractiveCommandName)
    $script:genAIVimEnabled = (Test-GenAITruthy -Value $env:POWERGENAI_VIMODE)   # /vimode toggles it

    # Session state - initialized BEFORE the TUI loop so the TUI (which reads genAIInputHistory /
    # genAIHistoryFile and runs turns against genAIActiveModel / genAIStreamEnabled) starts from one
    # consistent initialization.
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
    $showPicker = ([string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_PICKER) -and $sessList.Count -gt 0)
    if ($showPicker) {
        $choice = Show-GenAISessionPicker
        switch ([string]$choice.Action) {
            'resume' {
                $target = Import-GenAISession -Name ([string]$choice.Name)
                if ($target) { Switch-GenAISessionTo -Session $target } else { Switch-GenAISessionTo -Session $sessList[0] }
            }
            'new' {
                # Resume instead of overwriting when the typed name collides by safe-name with an
                # existing session (A1 data-loss guard; mirrors the /session new duplicate check).
                New-GenAISessionOrResume -Name ([string]$choice.Name) -Path (Get-Location).Path -Model $Model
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

    $script:genAITuiMode = $tuiMode
    $finished = Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens $MaxHistoryTokens
    if ($finished) {
        Save-GenAIActiveSession
        Write-Host "`nEnding session. Goodbye!`n" -ForegroundColor DarkGray
        return
    }
    # $false = the TUI failed to start/run; persist what we have and show the headless guidance.
    Save-GenAIActiveSession
    Show-GenAITuiUnavailableNotice
    }   # end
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
        if (Test-GenAITuiSupported) { '<tui>' } else { '<unsupported>' }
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
