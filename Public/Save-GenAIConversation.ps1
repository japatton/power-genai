function Save-GenAIConversation {
    <#
    .SYNOPSIS
        Saves the current conversation to a JSON file (the /save command).
    .DESCRIPTION
        Serializes $script:genAIChatHistory (the role/content turns) to
        %APPDATA%\PowerGenAI\conversations\<name>.json. With no name, uses a timestamped default.
        The name is sanitized to a safe file token. Local only - no gateway call.
    .PARAMETER CommandInput
        Optional name for the saved conversation.
    .EXAMPLE
        /save
    .EXAMPLE
        /save incident-triage
    .NOTES
        PowerShell 7.6+. Registered as /save (Type 'Action'). Load with /load.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $hist = @($script:genAIChatHistory)
    if ($hist.Count -eq 0) {
        Write-Host "`n• Nothing to save - the conversation is empty.`n" -ForegroundColor Yellow
        return
    }

    $name = ([string]$CommandInput).Trim()
    if ([string]::IsNullOrWhiteSpace($name)) { $name = 'session-' + (Get-Date -Format 'yyyyMMdd-HHmmss') }
    $name = ($name -replace '[^\w\.-]', '_')

    $dir = Get-GenAIConversationPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $path = Join-Path $dir ($name + '.json')

    try {
        $payload = @{
            messages = $hist
            role     = $(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name } else { $null })
        }
        ($payload | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $path -Encoding UTF8
    } catch {
        Write-Host ("`n• Could not save: " + $_.Exception.Message + "`n") -ForegroundColor Red
        return
    }
    Write-Host ("`n• Saved " + $hist.Count + " turns to " + $path + "`n") -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'save' -Description 'Save the current conversation (e.g. /save mychat)' -Type 'Action' -Action {
    param($CommandInput)
    Save-GenAIConversation -CommandInput $CommandInput
}
