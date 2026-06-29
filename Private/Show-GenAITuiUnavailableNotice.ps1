function Show-GenAITuiUnavailableNotice {
    <#
    .SYNOPSIS
        Prints the guidance shown when the interactive TUI cannot run on this host.
    .DESCRIPTION
        Shown when Get-GenAITuiMode resolves to 'Unsupported' (no RawUI, redirected I/O, native-compile
        failure, or POWERGENAI_NOCOLOR set) or the TUI fails to start. Points at a VT-capable host and the
        headless -Prompt escape hatch. Writes to the host; returns nothing.
    .EXAMPLE
        Show-GenAITuiUnavailableNotice
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    Write-Host ""
    Write-Host "PowerGenAI's interactive UI needs a real console with VT support." -ForegroundColor Yellow
    Write-Host "  - Run it in Windows Terminal or conhost (not a redirected/piped host, ISE, or a CI runner)." -ForegroundColor Gray
    Write-Host "  - POWERGENAI_NOCOLOR disables the interactive UI - unset it to run interactively." -ForegroundColor Gray
    Write-Host '  - For scripted or one-shot use:  Start-GenAIChat -Prompt "<text>" [-OutputFormat text|markdown|json]' -ForegroundColor Gray
    Write-Host ""
}
