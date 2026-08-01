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
          json     - an object { model, reply, usage, ok } as JSON
        No banner, no TUI, no REPL. On a failed turn the reply is $null; json reports ok=false and the
        text/markdown forms emit nothing to stdout (the gateway error went to the discarded -OnLine).
    .PARAMETER Prompt
        The user message to send.
    .PARAMETER Model
        Model id for the turn.
    .PARAMETER MaxHistoryTokens
        Outbound trim budget (irrelevant for a single turn, kept for parity).
    .PARAMETER OutputFormat
        'text' (default), 'markdown', or 'json'.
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
        [ValidateSet('text', 'markdown', 'json')][string]$OutputFormat = 'text'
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

    $reply = Invoke-GenAIChatTurn -UserInput $Prompt -MaxHistoryTokens $MaxHistoryTokens -OnLine { param($Text, $Color) }

    # A FAILED turn must not look like an empty answer. Previously 'text' and 'markdown' returned
    # nothing at all on failure, so a script checking stdout could not tell "the gateway refused"
    # from "the model had nothing to say", and a human saw the same nothing either way. That is the
    # failure mode most likely to be found in production rather than testing, because the happy path
    # looks identical.
    #
    # So a failure now reports on the ERROR stream (stdout stays clean for the formats whose whole
    # purpose is machine consumption) and sets $LASTEXITCODE, giving callers two independent ways to
    # branch - `$?` and the exit code - without changing -OutputFormat to find out.
    $failed = ($null -eq $reply)
    if ($failed) {
        $global:LASTEXITCODE = 1
        if ($OutputFormat -ne 'json') {
            # No explicit -ErrorAction: the caller's preference governs. One that asks for silence
            # means it, and still learns of the failure from $LASTEXITCODE.
            Write-Error "PowerGenAI: the turn failed and produced no reply. Re-run with -OutputFormat json for the machine-readable result, or check the provider and model."
        }
    } else {
        $global:LASTEXITCODE = 0
    }

    switch ($OutputFormat) {
        'json' {
            # json already carried ok=false and stays the authoritative machine format; it just gains
            # the same exit code so a caller need not parse to learn success.
            return ([pscustomobject]@{
                model = (Get-GenAIEffectiveModel -Model $Model)
                reply = $reply
                usage = $script:genAILastUsage
                ok    = (-not $failed)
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
