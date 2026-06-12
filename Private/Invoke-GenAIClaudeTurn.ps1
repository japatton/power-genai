function Invoke-GenAIClaudeTurn {
    <#
    .SYNOPSIS
        Runs one chat turn against the Claude Code CLI (the 'claude' provider).
    .DESCRIPTION
        Session-threaded: the first turn sends the flattened prior history plus the new input
        and stores the returned session_id; later turns send only the new input with
        --resume <id> (cache-cheap). A failed resume (exit code != 0) resets the session and
        retries ONCE with full history. Safety flags ALWAYS present: --tools "" (no built-in
        tools), --disallowedTools mcp__* (no MCP), --safe-mode (no CLAUDE.md/hooks/skills
        leakage from the host machine). Pure text chat - the CLI cannot touch files or run
        commands. Usage maps into the OpenAI shape in $script:genAILastUsage.
    .PARAMETER UserInput
        The new user message.
    .EXAMPLE
        $reply = Invoke-GenAIClaudeTurn -UserInput 'hello'
    .NOTES
        PowerShell 7.6+. Private (not exported). Buffered (no token streaming in v1).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$UserInput)

    $baseArgs = @('-p', '--output-format', 'json', '--tools', '', '--disallowedTools', 'mcp__*', '--safe-mode')
    if ($script:genAIActiveModel -match '^(sonnet|opus|haiku|fable|claude-)') {
        $baseArgs += @('--model', [string]$script:genAIActiveModel)
    }

    $flattenHistory = {
        $parts = [System.Collections.Generic.List[string]]::new()
        $sys = Get-GenAISystemPrompt
        if (-not [string]::IsNullOrWhiteSpace($sys)) { $parts.Add("[system]`n" + $sys) }
        foreach ($m in @($script:genAIChatHistory)) {
            $parts.Add(("[" + $m.role + "]`n" + $m.content))
        }
        $parts.Add("[user]`n" + $UserInput)
        ($parts -join "`n`n")
    }

    if ($script:genAIClaudeSessionId) {
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList ($baseArgs + @('--resume', [string]$script:genAIClaudeSessionId)) -StdinText $UserInput
        if ($r.ExitCode -ne 0) {
            # Stale/lost session: start fresh with the full transcript so no context is lost.
            $script:genAIClaudeSessionId = $null
            $r = Invoke-GenAIClaudeCliProcess -ArgumentList $baseArgs -StdinText (& $flattenHistory)
        }
    } else {
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList $baseArgs -StdinText (& $flattenHistory)
    }

    if ($r.ExitCode -ne 0) { throw "claude CLI failed (exit $($r.ExitCode))." }
    $parsed = $r.StdOut | ConvertFrom-Json
    if ($parsed.is_error) { throw "claude CLI error: $($parsed.result)" }

    if ($parsed.session_id) { $script:genAIClaudeSessionId = [string]$parsed.session_id }
    if ($parsed.usage) {
        $pt = [int]$parsed.usage.input_tokens
        $ct = [int]$parsed.usage.output_tokens
        $script:genAILastUsage = @{ prompt_tokens = $pt; completion_tokens = $ct; total_tokens = ($pt + $ct) }
    }
    return [string]$parsed.result
}
