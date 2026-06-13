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
        PowerShell 7.6+. Private (not exported).
        Caller must pass non-empty -Code; an empty string throws at parameter binding, before
        the function's try/catch applies.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Code,
        [string]$Model = (Get-GenAIFastModel)
    )

    $system = @'
You are a strict PowerShell 7 code reviewer. Review ONE generated feature file.
Report ONLY runtime-breaking problems: commands that do not exist in PowerShell 7 on Windows,
parameters that do not exist on the command,
unhandled empty input, misuse of Invoke-GenAIRestCall (its only parameters are -Endpoint,
-Method, -Body; -Body takes a raw hashtable, never JSON text). Do NOT report style issues.
Reply with EXACTLY one JSON object, no other text:
{"verdict":"ok","issues":[]} or {"verdict":"revise","issues":["<problem 1>","<problem 2>"]}
'@

    try {
        $critiqueModel = $Model
        if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
            $critiqueModel = if ($env:GENAI_FAST_MODEL -match '^(sonnet|opus|haiku|fable|claude-)') { $env:GENAI_FAST_MODEL } else { 'haiku' }
        }
        $msgs = @(
            @{ role = 'system'; content = $system },
            @{ role = 'user'; content = $Code }
        )
        $content = Invoke-GenAIBuildCall -Messages $msgs -Model $critiqueModel -Temperature 0.2 -MaxTokens 1000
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
