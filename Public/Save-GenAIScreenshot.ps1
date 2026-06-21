function Save-GenAIScreenshot {
    <#
    .SYNOPSIS
        Captures the primary monitor to a PNG, or to the clipboard (the /screenshot command).
    .DESCRIPTION
        Bare: writes shot-<timestamp>.png into the active session's working dir (or
        %APPDATA%\PowerGenAI\screenshots when no session) and prints the path. With a path:
        writes there (relative paths resolve under the session dir). 'clip': copies the image to
        the clipboard. Windows-only; failures report a single red line and never throw.
    .PARAMETER CommandInput
        Output path, 'clip', or empty for the default screenshots folder.
    .EXAMPLE
        /screenshot
    .EXAMPLE
        /screenshot C:\reports\evidence.png
    .EXAMPLE
        /screenshot clip
    .NOTES
        PowerShell 7.6+ on Windows. Registered as /screenshot.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim().Trim('"')
    $sessionDir = [string]$script:genAISessionWorkingDir
    $ts = Get-Date -Format 'yyyyMMdd-HHmmss'
    $target = Get-GenAIScreenshotTarget -Arg $arg -SessionDir $sessionDir -Timestamp $ts

    if ($target.Mode -eq 'Clip') {
        try {
            Copy-GenAIScreenToClipboard
            Write-Host "`n* Screenshot copied to the clipboard.`n" -ForegroundColor Green
        } catch {
            Write-Host "`n* Screenshot failed: $_`n" -ForegroundColor Red
        }
        return
    }

    try {
        $dir = Split-Path -Path $target.Path -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Save-GenAIScreenBitmap -Path $target.Path
        Write-Host "`n* Screenshot saved to $($target.Path)`n" -ForegroundColor Green
    } catch {
        Write-Host "`n* Screenshot failed: $_`n" -ForegroundColor Red
    }
}

Register-GenAISlashCommand -Name 'screenshot' -Description 'Capture the primary screen to PNG (/screenshot [path|clip])' -Type 'Action' -Action {
    param($CommandInput)
    Save-GenAIScreenshot -CommandInput $CommandInput
}
