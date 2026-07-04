function Invoke-GenAIBuildCall {
    <#
    .SYNOPSIS
        One-shot, provider-agnostic completion for the /buildfeature pipeline.
    .DESCRIPTION
        http providers: an Invoke-GenAIRestCall chat/completions body (temperature/max_tokens
        honored). cli provider (claude): a STATELESS claude -p one-shot - system-role messages
        are written to a temp file and passed via --system-prompt-file (replacing the CLI's
        default agentic system prompt); non-system messages are flattened with [role] tags via
        stdin; --max-turns 1 enforces a single response; pure-chat safety flags plus
        --no-session-persistence always present. The claude --model is the active /model selection
        ($script:genAIActiveModel) when it is a claude-family id, else the passed -Model when
        claude-family, else omitted (the CLI's own default) - so the non-claude gateway constant never
        silently pins the call to the CLI's default model. temperature/max_tokens are not CLI-settable
        and are ignored on the cli path. Returns the assistant text; a non-zero exit throws with the
        CLI-reported detail parsed from stdout. Never touches the chat session.
    .PARAMETER Messages
        OpenAI-style messages array.
    .PARAMETER Model
        Model id for this call.
    .PARAMETER Temperature
        http only.
    .PARAMETER MaxTokens
        http only.
    .EXAMPLE
        $text = Invoke-GenAIBuildCall -Messages $msgs -Model (Get-GenAIDefaultModel) -Temperature 0.2 -MaxTokens 4000
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Messages,
        [string]$Model,
        [double]$Temperature = 0.2,
        [int]$MaxTokens = 4000
    )

    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        $cliArgs = @('-p', '--output-format', 'json', '--tools', '', '--disallowedTools', 'mcp__*', '--safe-mode', '--no-session-persistence', '--max-turns', '1')
        # Prefer the session's active /model selection when it is a claude-family id: callers pass the
        # gateway constant (e.g. gemini-3.1-pro-preview), which the claude CLI can't use, so without this
        # the CLI would silently fall back to its own configured default model. If neither is claude-family,
        # omit --model and let the CLI pick (unchanged fallback).
        $claudeModelPattern = '^(sonnet|opus|haiku|fable|claude-)'
        $cliModel = if ([string]$script:genAIActiveModel -match $claudeModelPattern) { [string]$script:genAIActiveModel }
                    elseif ([string]$Model -match $claudeModelPattern) { [string]$Model }
                    else { $null }
        if ($cliModel) { $cliArgs += @('--model', $cliModel) }

        $systemParts = [System.Collections.Generic.List[string]]::new()
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($m in @($Messages)) {
            if ([string]$m.role -eq 'system') { $systemParts.Add([string]$m.content) }
            else { $parts.Add(("[" + $m.role + "]`n" + $m.content)) }
        }
        $sysFile = $null
        try {
            if ($systemParts.Count -gt 0) {
                $sysFile = [System.IO.Path]::GetTempFileName()
                [System.IO.File]::WriteAllText($sysFile, ($systemParts -join "`n`n"), [System.Text.UTF8Encoding]::new($false))
                $cliArgs += @('--system-prompt-file', $sysFile)
            }
            $r = Invoke-GenAIClaudeCliProcess -ArgumentList $cliArgs -StdinText ($parts -join "`n`n")
        } finally {
            if ($sysFile) { Remove-Item -Path $sysFile -Force -ErrorAction SilentlyContinue }
        }
        if ($r.ExitCode -ne 0) {
            # The CLI prints its result JSON (with the human error message) to stdout even on a non-zero
            # exit - e.g. a 429 usage limit. Surface that detail instead of a bare exit code.
            $detail = $null
            try { $detail = [string](([string]$r.StdOut | ConvertFrom-Json -ErrorAction Stop).result) } catch { $detail = $null }
            if ([string]::IsNullOrWhiteSpace($detail)) { $detail = "exit $($r.ExitCode)" }
            throw "claude CLI failed: $detail"
        }
        $parsed = $r.StdOut | ConvertFrom-Json
        if ($parsed.is_error) { throw "claude CLI error: $($parsed.result)" }
        return [string]$parsed.result
    }

    $body = @{ model = $Model; messages = $Messages; temperature = $Temperature; max_tokens = $MaxTokens }
    $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
    return [string]$response.choices[0].message.content
}
