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

        An empty array is ALSO what a genuinely clean review returns, so the return value alone
        cannot tell a caller "reviewed, no concerns" apart from "did not review at all" (e.g. the
        fast model resolves to an id the active provider does not serve - observed for real:
        GENAI_FAST_MODEL unset under the ollama provider resolved to a STARK-only model id, the
        call threw, and /buildfeature silently reported 0 concerns). To make that distinction
        available WITHOUT changing the array-of-strings return contract every caller already
        depends on, this function sets the side-channel $script:genAICritiqueFailed (mirroring
        $script:genAIStreamInterrupted / $script:genAILastUsage elsewhere in this module): reset
        to $true FIRST on every call, flipped to $false only once a verdict object was actually
        parsed. The caller (New-GenAIFeature) reads it right after calling this function to decide
        whether to show a one-line "review did not run" notice - never as an exception, so this
        function still never throws.
    .PARAMETER Code
        The assembled feature file content to review.
    .PARAMETER Model
        Reviewer model; defaults to (Get-GenAIFastModel).
    .EXAMPLE
        $issues = @(Get-GenAIFeatureCritique -Code $fullCode)
        if ($script:genAICritiqueFailed) { Write-Host 'review did not run' }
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

    # Pessimistic default, reset on every call (mirrors the $script:genAIStreamInterrupted /
    # $script:genAILastUsage side-channel idiom): assume the review did not run until a verdict
    # object is actually parsed below. This must be set BEFORE the try so no early return path
    # (including ones added later) can accidentally leave a stale $false from a previous call.
    $script:genAICritiqueFailed = $true

    try {
        $critiqueModel = $Model
        if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
            $critiqueModel = if (Test-GenAIClaudeModel -Id $env:GENAI_FAST_MODEL) { $env:GENAI_FAST_MODEL } else { 'haiku' }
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

        # A verdict object was successfully parsed - this IS a completed review, whether it found
        # concerns or not. Everything above (empty content, no braces, and any exception below) is
        # left $true: the review did not produce a trustworthy verdict.
        $script:genAICritiqueFailed = $false

        if ($obj.verdict -and ([string]$obj.verdict) -ieq 'revise' -and $obj.issues) {
            return @($obj.issues | ForEach-Object { [string]$_ })
        }
        return @()
    } catch {
        Write-Verbose ("Critique skipped: " + $_.Exception.Message)
        return @()
    }
}
