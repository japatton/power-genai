function Invoke-GenAIBuildCall {
    <#
    .SYNOPSIS
        One-shot, provider-agnostic completion for the /buildfeature pipeline.
    .DESCRIPTION
        http providers: an Invoke-GenAIRestCall chat/completions body (temperature/max_tokens
        honored). cli provider (claude): a STATELESS claude -p one-shot - messages flattened
        with [role] tags via stdin, pure-chat safety flags plus --no-session-persistence, the
        requested model passed through when claude-compatible (temperature/max_tokens are not
        CLI-settable and are ignored). Returns the assistant text; throws on failure. Never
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
        $cliArgs = @('-p', '--output-format', 'json', '--tools', '', '--disallowedTools', 'mcp__*', '--safe-mode', '--no-session-persistence')
        if ($Model -match '^(sonnet|opus|haiku|fable|claude-)') { $cliArgs += @('--model', $Model) }
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($m in @($Messages)) { $parts.Add(("[" + $m.role + "]`n" + $m.content)) }
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList $cliArgs -StdinText ($parts -join "`n`n")
        if ($r.ExitCode -ne 0) { throw "claude CLI failed (exit $($r.ExitCode))." }
        $parsed = $r.StdOut | ConvertFrom-Json
        if ($parsed.is_error) { throw "claude CLI error: $($parsed.result)" }
        return [string]$parsed.result
    }

    $body = @{ model = $Model; messages = $Messages; temperature = $Temperature; max_tokens = $MaxTokens }
    $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
    return [string]$response.choices[0].message.content
}
