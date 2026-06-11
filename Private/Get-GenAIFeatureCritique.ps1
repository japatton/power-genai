function Get-GenAIFeatureCritique {
    <#
    .SYNOPSIS
        Asks the fast model to review generated feature code for runtime-breaking problems.
    .DESCRIPTION
        Advisory layer for /buildfeature: one buffered call on (Get-GenAIFastModel) with a
        reviewer prompt that returns {"verdict":"ok"|"revise","issues":[...]}. Parses the reply
        leniently (first '{' to last '}'); ANY failure - transport, parse, odd shape - returns an
        empty array so the critique can never block or fail a build. Static-only: it reads code,
        it never runs it.
    .PARAMETER Code
        The assembled feature file content to review.
    .PARAMETER Model
        Reviewer model; defaults to (Get-GenAIFastModel).
    .EXAMPLE
        $issues = @(Get-GenAIFeatureCritique -Code $fullCode)
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
        Caller must pass non-empty -Code; an empty string throws at parameter binding, before
        the function's try/catch applies.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Code,
        [string]$Model = (Get-GenAIFastModel)
    )

    $system = @'
You are a strict Windows PowerShell 5.1 code reviewer. Review ONE generated feature file.
Report ONLY runtime-breaking problems: commands that do not exist in Windows PowerShell 5.1,
parameters that do not exist on the command, PowerShell 7-only syntax (??, ?., ternary),
unhandled empty input, misuse of Invoke-GenAIRestCall (its only parameters are -Endpoint,
-Method, -Body; -Body takes a raw hashtable, never JSON text). Do NOT report style issues.
Reply with EXACTLY one JSON object, no other text:
{"verdict":"ok","issues":[]} or {"verdict":"revise","issues":["<problem 1>","<problem 2>"]}
'@

    try {
        $body = @{
            model       = $Model
            messages    = @(
                @{ role = 'system'; content = $system },
                @{ role = 'user'; content = $Code }
            )
            temperature = 0.2
            max_tokens  = 1000
        }
        if (Test-GenAIJsonModeSupport) { $body.response_format = @{ type = 'json_object' } }

        $resp = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
        $content = $null
        if ($resp -and $resp.choices) { $content = [string]$resp.choices[0].message.content }
        if ([string]::IsNullOrWhiteSpace($content)) { return @() }

        $first = $content.IndexOf('{')
        $last  = $content.LastIndexOf('}')
        if ($first -lt 0 -or $last -le $first) { return @() }
        $obj = $content.Substring($first, $last - $first + 1) | ConvertFrom-Json

        if ($obj.verdict -and ([string]$obj.verdict) -ieq 'revise' -and $obj.issues) {
            return @($obj.issues | ForEach-Object { [string]$_ })
        }
        return @()
    } catch {
        Write-Verbose ("Critique skipped: " + $_.Exception.Message)
        return @()
    }
}
