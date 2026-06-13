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

    $sysText = Get-GenAISystemPrompt

    $flattenHistory = {
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($m in @($script:genAIChatHistory)) {
            $parts.Add(("[" + $m.role + "]`n" + $m.content))
        }
        $parts.Add("[user]`n" + $UserInput)
        ($parts -join "`n`n")
    }

    # Helper: given a base args list, conditionally prepend --system-prompt-file and return
    # @{ Args = ...; SysFile = ... } so the caller can clean up the temp file.
    $buildFreshArgs = {
        param($Base)
        $sysFile = $null
        $args2 = $Base
        if (-not [string]::IsNullOrWhiteSpace($sysText)) {
            $sysFile = [System.IO.Path]::GetTempFileName()
            [System.IO.File]::WriteAllText($sysFile, $sysText, [System.Text.UTF8Encoding]::new($false))
            $args2 = $Base + @('--system-prompt-file', $sysFile)
        }
        @{ Args = $args2; SysFile = $sysFile }
    }

    if ($script:genAIClaudeSessionId) {
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList ($baseArgs + @('--resume', [string]$script:genAIClaudeSessionId)) -StdinText $UserInput
        if ($r.ExitCode -ne 0) {
            # Stale/lost session: start fresh with the full transcript so no context is lost.
            $script:genAIClaudeSessionId = $null
            $fa = & $buildFreshArgs $baseArgs
            try {
                $r = Invoke-GenAIClaudeCliProcess -ArgumentList $fa.Args -StdinText (& $flattenHistory)
            } finally {
                if ($fa.SysFile) { Remove-Item -Path $fa.SysFile -Force -ErrorAction SilentlyContinue }
            }
        }
    } else {
        $fa = & $buildFreshArgs $baseArgs
        try {
            $r = Invoke-GenAIClaudeCliProcess -ArgumentList $fa.Args -StdinText (& $flattenHistory)
        } finally {
            if ($fa.SysFile) { Remove-Item -Path $fa.SysFile -Force -ErrorAction SilentlyContinue }
        }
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
