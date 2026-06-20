function Rename-GenAIConversation {
    <#
    .SYNOPSIS
        Renames the current saved conversation file (the /rename command).
    .DESCRIPTION
        Renames the conversation most recently saved or loaded this session (tracked in
        $script:genAICurrentConversation) to a new name. Refuses to overwrite an existing file and
        reports a clear notice when there is nothing to rename. Local only - no gateway call.
    .PARAMETER CommandInput
        The new name for the current conversation.
    .EXAMPLE
        /rename incident-triage
    .NOTES
        PowerShell 7.6+. Registered as /rename (Type 'Action').
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    if ([string]::IsNullOrWhiteSpace($script:genAICurrentConversation)) {
        Write-Host "`n• Nothing to rename yet - /save or /load a conversation first.`n" -ForegroundColor Yellow
        return
    }
    $new = ([string]$CommandInput).Trim()
    if ([string]::IsNullOrWhiteSpace($new)) {
        Write-Host "`n• Usage: /rename <newname>`n" -ForegroundColor Yellow
        return
    }
    $newToken = ($new -replace '[^\w\.-]', '_')

    $dir = Get-GenAIConversationPath
    $current = [string]$script:genAICurrentConversation
    $old = Join-Path $dir ($current + '.json')
    $dest = Join-Path $dir ($newToken + '.json')

    if (-not (Test-Path -LiteralPath $old)) {
        Write-Host "`n• The current conversation file is gone; nothing to rename.`n" -ForegroundColor Red
        return
    }
    if ($newToken -eq $current) {
        Write-Host ("`n• Already named '" + $current + "'.`n") -ForegroundColor Yellow
        return
    }
    if (Test-Path -LiteralPath $dest) {
        Write-Host ("`n• A conversation named '" + $newToken + "' already exists; pick another name.`n") -ForegroundColor Red
        return
    }
    try {
        Move-Item -LiteralPath $old -Destination $dest -ErrorAction Stop
    } catch {
        Write-Host ("`n• Could not rename: " + $_.Exception.Message + "`n") -ForegroundColor Red
        return
    }
    $script:genAICurrentConversation = $newToken
    Write-Host ("`n• Renamed to '" + $newToken + "'.`n") -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'rename' -Description 'Rename the current saved conversation (/rename <newname>)' -Type 'Action' -Deprecated -Action {
    param($CommandInput)
    Write-Host "`n• /rename is deprecated - use /session rename [old] <new>.`n" -ForegroundColor Yellow
    Rename-GenAIConversation -CommandInput $CommandInput
}
