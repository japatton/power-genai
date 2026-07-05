function Invoke-GenAIClaudeTurn {
    <#
    .SYNOPSIS
        Runs one chat turn against the Claude Code CLI (the 'claude' provider).
    .DESCRIPTION
        Session-threaded: the first turn sends the flattened prior history plus the new input
        and stores the returned session_id; later turns send only the new input with
        --resume <id> (cache-cheap). A failed resume (exit code != 0) resets the session and
        retries ONCE with full history; a remaining non-zero exit throws with the CLI's own error
        detail parsed from stdout (e.g. a 429 usage-limit message), not a bare exit code. Safety flags ALWAYS present: --tools "" (no built-in
        tools), --disallowedTools mcp__* (no MCP), --safe-mode (no CLAUDE.md/hooks/skills
        leakage from the host machine). Pure text chat - the CLI cannot touch files or run
        commands. Usage maps into the OpenAI shape in $script:genAILastUsage.
    .PARAMETER UserInput
        The new user message.
    .EXAMPLE
        $reply = Invoke-GenAIClaudeTurn -UserInput 'hello'
    .NOTES
        PowerShell 7.6+. Private (not exported). Buffered by default; pass -OnChunk to stream via claude -p --output-format stream-json.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$UserInput,
        [scriptblock]$OnChunk
    )

    $outputArgs = if ($OnChunk) { @('--output-format', 'stream-json', '--verbose', '--include-partial-messages') } else { @('--output-format', 'json') }
    $baseArgs = @('-p') + $outputArgs + @('--tools', '', '--disallowedTools', 'mcp__*', '--safe-mode')
    # Always pass an explicit --model so chat never rides the CLI's own (possibly rate-limited) default;
    # the active /model selection wins, else the env/sonnet default (Resolve-GenAIClaudeModel).
    $baseArgs += @('--model', (Resolve-GenAIClaudeModel -Candidate @($script:genAIActiveModel)))

    $sysText = Get-GenAISystemPrompt

    $flattenHistory = {
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($m in @($script:genAIChatHistory)) {
            $parts.Add(("[" + $m.role + "]`n" + $m.content))
        }
        $parts.Add("[user]`n" + $UserInput)
        ($parts -join "`n`n")
    }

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

    # One claude invocation - buffered (json) or streaming (stream-json) - normalized to a
    # uniform @{ ExitCode; Result; SessionId; Usage; IsError }. The safety flags, session
    # threading and recovery are identical for both; only the process + parse differ.
    $runProc = {
        param($ArgList, $Stdin)
        if ($OnChunk) {
            $sr = Invoke-GenAIClaudeStreamProcess -ArgumentList $ArgList -StdinText $Stdin -OnChunk $OnChunk
            return @{ ExitCode = $sr.ExitCode; Result = [string]$sr.FullText; SessionId = $sr.SessionId; Usage = $sr.Usage; IsError = [bool]$sr.IsError }
        }
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList $ArgList -StdinText $Stdin
        $sid = $null; $resultText = ''; $usage = $null; $isErr = $false
        # Parse stdout even on a non-zero exit: the CLI prints its result JSON (carrying the human
        # error message) there on failure too - e.g. a 429 usage limit - so the caller can surface it.
        $parsed = $null
        try { $parsed = $r.StdOut | ConvertFrom-Json -ErrorAction Stop } catch { $parsed = $null }
        if ($parsed) {
            $isErr = [bool]$parsed.is_error
            if ($parsed.session_id) { $sid = [string]$parsed.session_id }
            $resultText = [string]$parsed.result
            if ($parsed.usage) {
                $pt = [int]$parsed.usage.input_tokens
                $ct = [int]$parsed.usage.output_tokens
                $usage = @{ prompt_tokens = $pt; completion_tokens = $ct; total_tokens = ($pt + $ct) }
            }
        }
        return @{ ExitCode = $r.ExitCode; Result = $resultText; SessionId = $sid; Usage = $usage; IsError = $isErr }
    }

    if ($script:genAIClaudeSessionId) {
        $res = & $runProc ($baseArgs + @('--resume', [string]$script:genAIClaudeSessionId)) $UserInput
        if ($res.ExitCode -ne 0) {
            # Stale/lost session: start fresh with the full transcript so no context is lost.
            $script:genAIClaudeSessionId = $null
            $fa = & $buildFreshArgs $baseArgs
            try { $res = & $runProc $fa.Args (& $flattenHistory) }
            finally { if ($fa.SysFile) { Remove-Item -Path $fa.SysFile -Force -ErrorAction SilentlyContinue } }
        }
    } else {
        $fa = & $buildFreshArgs $baseArgs
        try { $res = & $runProc $fa.Args (& $flattenHistory) }
        finally { if ($fa.SysFile) { Remove-Item -Path $fa.SysFile -Force -ErrorAction SilentlyContinue } }
    }

    if ($res.ExitCode -ne 0) {
        $detail = if (-not [string]::IsNullOrWhiteSpace([string]$res.Result)) { [string]$res.Result } else { "exit $($res.ExitCode)" }
        throw "claude CLI failed: $detail"
    }
    if ($res.IsError) { throw "claude CLI error: $($res.Result)" }
    if ($res.SessionId) { $script:genAIClaudeSessionId = [string]$res.SessionId }
    if ($res.Usage) { $script:genAILastUsage = $res.Usage }
    return [string]$res.Result
}
