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
    [CmdletBinding()]
    param([string]$CommandInput)
    Write-GenAIHelpRows -Rows (Format-GenAIWelcomeText -Categories (Get-GenAIHelpCategories))
}

Register-GenAISlashCommand -Name 'welcome' -Description 'Show the capability overview (first-run intro)' -Type 'Action' -Action {
    param($CommandInput)
    Show-GenAIWelcome -CommandInput $CommandInput
}
