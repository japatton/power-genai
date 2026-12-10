@{
    # Report errors and warnings; build.ps1 fails the build only on Error severity.
    Severity = @('Error', 'Warning')

    # Rules excluded because the project DECIDED against them, each for a stated reason. Everything
    # else should stay at zero findings: a lint report that always prints sixty lines is one nobody
    # reads, and it hid two real bugs (a swallowed session-switch failure and a sandbox check that
    # passed whenever it could not run). Suppress a genuine one-off at its site with
    # SuppressMessageAttribute and a Justification instead of adding to this list.
    ExcludeRules = @(
        # An interactive console REPL: Write-Host is the correct, pervasive output mechanism.
        'PSAvoidUsingWriteHost'

        # CLAUDE.md golden rule 6: UTF-8, BOM optional, do not churn existing files either way.
        'PSUseBOMForUnicodeEncodedFile'

        # Slash-command backing functions are invoked by the REPL dispatcher, never with
        # -WhatIf/-Confirm. Anything that writes is gated by an explicit typed confirm instead
        # (Read-GenAIPrompt), which is the control the IL5 governance rules actually require.
        'PSUseShouldProcessForStateChangingFunctions'

        # Names like Get-GenAIScriptAnalyzerIssues / Get-GenAIHelpCategories return collections
        # and read correctly as plurals; renaming exported commands would break callers.
        'PSUseSingularNouns'
    )
}
