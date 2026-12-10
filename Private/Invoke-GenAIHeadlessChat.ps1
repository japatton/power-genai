function Invoke-GenAIHeadlessChat {
    <#
    .SYNOPSIS
        Runs a single non-interactive AI turn and emits the result for scripting (headless mode).
    .DESCRIPTION
        The engine behind Start-GenAIChat -Prompt. Initializes a minimal session (provider from
        POWERGENAI_PROVIDER, standing project context, a fresh empty history), runs ONE turn through
        the shared Invoke-GenAIChatTurn choke point with streaming off, and writes the result to the
        pipeline in the requested format:
          text     - the reply text only (default)
          markdown - the reply under a small heading
          json     - an object { model, reply, usage, ok, error } as JSON
        No banner, no TUI, no REPL.

        A prompt that starts with a slash command is routed through the same classifier the TUI
        uses (Get-GenAIDispatchRoute). ONLY prompt-building commands run headless - skills, the
        /triage-* bundle, /summarize-log, /explain-error, /vet-command: their action collects
        read-only context and composes the text sent to the model. Everything else is refused with
        a reason, on purpose:
          - Action commands can write (/remember, /session, /memory ...), and headless input may be
            produced by a script - possibly from model output - so running them here would be a
            route around "a human typed this".
          - Interactive commands (/buildfeature, /task) stop to ask questions and would hang.
          - '!' and '#' are NOT special headless: a prompt that happens to start with one (a C
            '#include', a shell '!') is sent to the model as text, exactly as before.
        A '/word' that is not a registered command is an error (a typo must not be silently sent to
        the model); a prompt that merely starts with a path ('/var/log/x says ...') is still chat.

        Piped input rides in as a one-shot attachment (the /attach plumbing, same 200KB cap), so it
        reaches the model but is ignored by the memory-recall scorer, which reads only the prompt.

        On failure the reply is $null and the REASON is reported - the gateway's own error line, or
        why a command was refused - on the error stream for text/markdown and in json's `error`.
    .PARAMETER Prompt
        The user message to send.
    .PARAMETER Model
        Model id for the turn.
    .PARAMETER MaxHistoryTokens
        Outbound trim budget (irrelevant for a single turn, kept for parity).
    .PARAMETER OutputFormat
        'text' (default), 'markdown', or 'json'.
    .PARAMETER PipedInput
        Text piped into Start-GenAIChat; attached to the turn. Empty for none.
    .EXAMPLE
        Invoke-GenAIHeadlessChat -Prompt 'Summarize TLS 1.3' -Model (Get-GenAIDefaultModel) -OutputFormat json
    .NOTES
        PowerShell 7.6+. Private (not exported). Writes the result to the pipeline (not Write-Host) so
        it can be captured/redirected.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets in-memory session state for one turn; no system state changes.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [string]$Model = (Get-GenAIDefaultModel),
        [int]$MaxHistoryTokens = 12000,
        [ValidateSet('text', 'markdown', 'json')][string]$OutputFormat = 'text',
        [AllowEmptyString()][AllowNull()][string]$PipedInput = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_PROVIDER)) {
        try { $script:genAIProvider = Resolve-GenAIProvider -Name $env:POWERGENAI_PROVIDER } catch { $script:genAIProvider = $null }
    }

    try { $script:genAIProjectContext = (Import-GenAIProjectContext).Context } catch { $script:genAIProjectContext = $null }

    $script:genAIChatHistory = @()
    $script:genAIActiveModel = $Model
    $script:genAIStreamEnabled = $false
    $script:genAIShowTokens = $true        # ask the buffered path to capture usage for the json form
    $script:genAILastUsage = $null
    $script:genAIPendingAttachment = $null

    # --- Decide what to send (or why not) --------------------------------------------------------
    $turnInput = $Prompt
    $reason = ''
    if ($Prompt.StartsWith('/')) {
        $route = Get-GenAIDispatchRoute -UserInput $Prompt -Registry $script:GenAISlashCommands -InteractiveCommands @(Get-GenAIInteractiveCommandName)
        switch ([string]$route.Kind) {
            'Prompt' {
                $built = Invoke-GenAIPromptCommand -Name ([string]$route.Name) -Action $script:GenAISlashCommands[[string]$route.Name].Action -CommandArgs ([string]$route.Args)
                if ($built.Prompt) { $turnInput = [string]$built.Prompt }
                else {
                    # The command's own explanation, in its own words, when it gave one.
                    $said = @(ConvertTo-GenAITuiCapturedLine -Captured $built.Notices | ForEach-Object { ([string]$_.Text).Trim() } | Where-Object { $_ })
                    $reason = if ($built.Message) { [string]$built.Message }
                              elseif ($said.Count -gt 0) { "/$($route.Name): " + ($said -join ' ') }
                              else { "/$($route.Name) produced no prompt." }
                }
            }
            'Unknown' {
                # '/word' that is not a command is a typo; '/var/log/x ...' is a prompt about a path.
                if ($Prompt -match '^/[A-Za-z0-9-]+(\s|$)') { $reason = "Unknown command: /$($route.Name)." }
            }
            'Interactive' { $reason = "/$($route.Name) asks questions as it runs and needs the interactive UI; it cannot run headless." }
            default {
                $reason = "/$($route.Name) is not a prompt-building command, so it does not run headless. Only commands that compose a prompt for the model (skills, /triage-*, /summarize-log, /explain-error, /vet-command) do."
            }
        }
    }

    if (-not $reason -and -not [string]::IsNullOrEmpty($PipedInput)) {
        if ([System.Text.Encoding]::UTF8.GetByteCount($PipedInput) -gt 200KB) {
            $reason = 'Piped input is over the 200KB attachment cap. Trim or split it first.'
        } else {
            $script:genAIPendingAttachment = @{ Path = '(piped input)'; Content = $PipedInput }
        }
    }

    # --- Run the turn, keeping the error lines the old no-op callback threw away ------------------
    $reply = $null
    if (-not $reason) {
        $errorLines = [System.Collections.Generic.List[string]]::new()
        # GetNewClosure so the list is captured by reference wherever the callback ends up being
        # invoked from. Safe here: the block calls no module-private function (the trap that made
        # every skill inert), only a method on the captured list.
        $onLine = { param($Text, $Color) if ([string]$Color -eq 'Red' -and -not [string]::IsNullOrWhiteSpace([string]$Text)) { $errorLines.Add(([string]$Text).Trim()) } }.GetNewClosure()
        $reply = Invoke-GenAIChatTurn -UserInput $turnInput -MaxHistoryTokens $MaxHistoryTokens -OnLine $onLine
        if ($null -eq $reply) {
            $reason = if ($errorLines.Count -gt 0) { $errorLines -join ' ' } else { 'The turn failed and produced no reply. Check the provider and model.' }
        }
    }
    # A piped attachment must never outlive this call: the turn clears it only on success, and a
    # later interactive session in the same process would otherwise send it with its first message.
    $script:genAIPendingAttachment = $null

    # A FAILED turn must not look like an empty answer. 'text' and 'markdown' once returned nothing
    # at all on failure, so a script checking stdout could not tell "the gateway refused" from "the
    # model had nothing to say". A failure reports on the ERROR stream (stdout stays clean for the
    # formats whose whole purpose is machine consumption) and sets $LASTEXITCODE, giving callers two
    # independent ways to branch - `$?` and the exit code - and the message carries the reason.
    $failed = ($null -eq $reply)
    if ($failed) {
        $global:LASTEXITCODE = 1
        if ($OutputFormat -ne 'json') {
            # No explicit -ErrorAction: the caller's preference governs. One that asks for silence
            # means it, and still learns of the failure from $LASTEXITCODE.
            Write-Error "PowerGenAI: $reason"
        }
    } else {
        $global:LASTEXITCODE = 0
    }

    switch ($OutputFormat) {
        'json' {
            # json stays the authoritative machine format: ok plus the reason, and the same exit code
            # so a caller need not parse to learn success.
            return ([pscustomobject]@{
                model = (Get-GenAIEffectiveModel -Model $Model)
                reply = $reply
                usage = $script:genAILastUsage
                ok    = (-not $failed)
                error = $(if ($failed) { $reason } else { $null })
            } | ConvertTo-Json -Depth 6)
        }
        'markdown' {
            if (-not $failed) { return ("# PowerGenAI reply`n`n" + $reply) }
            return
        }
        default {
            if (-not $failed) { return $reply }
            return
        }
    }
}
