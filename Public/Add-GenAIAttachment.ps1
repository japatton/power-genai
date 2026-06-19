function Add-GenAIAttachment {
    <#
    .SYNOPSIS
        Stages a local file to ride along with your NEXT message (the /attach command).
    .DESCRIPTION
        One-shot: the next successful chat turn sends the file content (fenced, with its
        path) ahead of your typed message, then the staging clears. A failed turn keeps the
        attachment so a retry still carries it. Bare /attach shows what is staged;
        /attach clear drops it. Files over 200KB are refused (trim or split them first).
    .PARAMETER CommandInput
        A file path to stage, 'clear', or empty to show the pending attachment.
    .EXAMPLE
        /attach C:\logs\app.log
    .NOTES
        PowerShell 7.6+. Registered as /attach. Local read only - nothing is sent until your
        next message.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($arg)) {
        if ($script:genAIPendingAttachment) {
            $a = $script:genAIPendingAttachment
            Write-Host "`n* Pending attachment: $($a.Path) ($($a.Content.Length) chars). Sent with your next message; /attach clear to drop.`n" -ForegroundColor Yellow
        } else {
            Write-Host "`n* No pending attachment. /attach <path> stages one.`n" -ForegroundColor Gray
        }
        return
    }
    if ($arg -eq 'clear') {
        $script:genAIPendingAttachment = $null
        Write-Host "`n* Attachment cleared.`n" -ForegroundColor Green
        return
    }
    if (-not [System.IO.Path]::IsPathRooted($arg) -and $script:genAISessionWorkingDir) {
        $arg = Join-Path $script:genAISessionWorkingDir $arg
    }
    if (-not (Test-Path $arg -PathType Leaf)) {
        Write-Host "`n* File not found: $arg`n" -ForegroundColor Red
        return
    }
    $size = (Get-Item $arg).Length
    if ($size -gt 200KB) {
        Write-Host "`n* $arg is $([Math]::Round($size/1KB))KB - the /attach cap is 200KB. Trim or /summarize-log it instead.`n" -ForegroundColor Red
        return
    }
    $content = Get-Content -Path $arg -Raw
    $script:genAIPendingAttachment = @{ Path = (Resolve-Path $arg).Path; Content = $content }
    $lines = ($content -split "`n").Count
    Write-Host "`n* Staged $arg ($lines lines, $($content.Length) chars). It rides with your next message.`n" -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'attach' -Description 'Stage a file to send with your next message (/attach <path>)' -Type 'Action' -Action {
    param($CommandInput)
    Add-GenAIAttachment -CommandInput $CommandInput
}
