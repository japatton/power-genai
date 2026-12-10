function Show-GenAIWelcome {
    <#
    .SYNOPSIS
        Prints the capability overview (the /welcome command; also shown once on first run).
    .DESCRIPTION
        Renders Format-GenAIWelcomeText via Write-GenAIHelpRows. Read-only; no execution.
    .PARAMETER CommandInput
        Ignored (present for the slash-command signature).
    .EXAMPLE
        /welcome
    .NOTES
        PowerShell 7.6+. Registered as /welcome.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'CommandInput', Justification = 'Slash-command contract: the dispatcher always passes the argument text, even to a command that takes none.')]
    [CmdletBinding()]
    param([string]$CommandInput)
    Write-GenAIHelpRows -Rows (Format-GenAIWelcomeText -Categories (Get-GenAIHelpCategories))
}

Register-GenAISlashCommand -Name 'welcome' -Description 'Show the capability overview (first-run intro)' -Type 'Action' -Action {
    param($CommandInput)
    Show-GenAIWelcome -CommandInput $CommandInput
}
