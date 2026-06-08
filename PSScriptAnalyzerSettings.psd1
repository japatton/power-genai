@{
    # Report errors and warnings; build.ps1 fails the build only on Error severity.
    Severity = @('Error', 'Warning')

    # PowerGenAI is an interactive console REPL -- Write-Host is the correct, pervasive
    # output mechanism here, not a smell. Exclude it globally to keep the report signal-rich.
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'
    )
}
