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

    switch ($OutputFormat) {
        'json' {
            return ([pscustomobject]@{
                model = $script:genAIActiveModel
                reply = $reply
                usage = $script:genAILastUsage
                ok    = ($null -ne $reply)
            } | ConvertTo-Json -Depth 6)
        }
        'markdown' {
            if ($null -ne $reply) { return ("# PowerGenAI reply`n`n" + $reply) }
            return
        }
        default {
            if ($null -ne $reply) { return $reply }
            return
        }
    }
}
