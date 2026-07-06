function Write-GenAIHelpRows {
    <#
    .SYNOPSIS
        Renders help/welcome rows to the live surface: the TUI buffer (theme roles) or plain text.
    .DESCRIPTION
        When the TUI state exists, each row is appended via Add-GenAITuiLine with its theme-role Color;
        otherwise (no TUI - headless/tests) it prints as plain text. The thin sink for the categorized
        /help, the first-run overview, and /welcome. CI-untested render layer.
    .PARAMETER Rows
        Rows @([{ Text; Color }]) from Format-GenAIHelpText / Format-GenAIWelcomeText.
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Rows)
    foreach ($ln in @($Rows)) {
        if ($script:genAITuiState) {
            Add-GenAITuiLine -State $script:genAITuiState -Text ([string]$ln.Text) -Color ([string]$ln.Color)
        } else {
            Write-Host -Object ([string]$ln.Text)
        }
    }
}
