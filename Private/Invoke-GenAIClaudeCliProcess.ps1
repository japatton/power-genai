function Invoke-GenAIClaudeCliProcess {
    <#
    .SYNOPSIS
        Runs the claude CLI with arguments and stdin text; returns @{ ExitCode; StdOut }.
    .DESCRIPTION
        The thin, mockable process boundary for the claude provider. Prompts travel via STDIN
        (quoting-safe; no Windows argument-length limits). Stderr is discarded into the exit
        code signal - callers branch on ExitCode and the JSON is_error field.
    .PARAMETER ArgumentList
        claude arguments (e.g. -p --output-format json ...).
    .PARAMETER StdinText
        The prompt text piped to stdin.
    .EXAMPLE
        Invoke-GenAIClaudeCliProcess -ArgumentList @('-p','--output-format','json') -StdinText 'hi'
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested boundary (mocked in tests).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string[]]$ArgumentList,
        [string]$StdinText = ''
    )
    $out = $StdinText | & claude @ArgumentList 2>$null
    return @{ ExitCode = $LASTEXITCODE; StdOut = ($out -join "`n") }
}
