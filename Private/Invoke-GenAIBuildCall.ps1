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
        --no-session-persistence always present. temperature/max_tokens are not CLI-settable
        and are ignored on the cli path. Returns the assistant text; throws on failure. Never
        touches the chat session.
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
        if ($Model -match '^(sonnet|opus|haiku|fable|claude-)') { $cliArgs += @('--model', $Model) }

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
        if ($r.ExitCode -ne 0) { throw "claude CLI failed (exit $($r.ExitCode))." }
        $parsed = $r.StdOut | ConvertFrom-Json
        if ($parsed.is_error) { throw "claude CLI error: $($parsed.result)" }
        return [string]$parsed.result
    }

    $body = @{ model = $Model; messages = $Messages; temperature = $Temperature; max_tokens = $MaxTokens }
    $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
    return [string]$response.choices[0].message.content
}
