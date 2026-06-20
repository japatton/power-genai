function Export-GenAIConversation {
    <#
    .SYNOPSIS
        Exports the current conversation as readable Markdown (the /export command).
    .DESCRIPTION
        Bare: writes %APPDATA%\PowerGenAI\exports\chat-<timestamp>.md and prints the path.
        When a session is active, the bare default (and any relative path) resolves under the
        active session's working directory instead. With a path: writes there. 'clip': copies
        the Markdown to the clipboard. Sessions are the resumable store; /export writes a
        human-readable Markdown transcript for documentation and evidence.
    .PARAMETER CommandInput
        Output path, 'clip', or empty for the default exports folder.
    .EXAMPLE
        /export C:\reports\triage-session.md
    .NOTES
        PowerShell 7.6+. Registered as /export.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    if (@($script:genAIChatHistory).Count -eq 0) {
        Write-Host "`n* Nothing to export yet.`n" -ForegroundColor Yellow
        return
    }
    $provider = if ($script:genAIProvider) { $script:genAIProvider.Name } else { 'stark' }
    $md = ConvertTo-GenAIMarkdownTranscript -Messages $script:genAIChatHistory -Model ([string]$script:genAIActiveModel) -Provider $provider

    $arg = ([string]$CommandInput).Trim().Trim('"')
    if ($arg -eq 'clip') {
        try {
            Set-Clipboard -Value $md
            Write-Host "`n* Transcript copied to the clipboard.`n" -ForegroundColor Green
        } catch {
            Write-Host "`n* Clipboard unavailable: $_`n" -ForegroundColor Red
        }
        return
    }
    $path = $arg
    if ([string]::IsNullOrWhiteSpace($path)) {
        if ($script:genAISessionWorkingDir) {
            $dir = $script:genAISessionWorkingDir
        } else {
            $dir = Join-Path $env:APPDATA 'PowerGenAI\exports'
        }
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $path = Join-Path $dir ("chat-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.md')
    } elseif (-not [System.IO.Path]::IsPathRooted($path) -and $script:genAISessionWorkingDir) {
        $path = Join-Path $script:genAISessionWorkingDir $path
    }
    try {
        Set-Content -Path $path -Value $md -Encoding utf8 -ErrorAction Stop
        Write-Host "`n* Exported $(@($script:genAIChatHistory).Count) turns to $path`n" -ForegroundColor Green
    } catch {
        Write-Host "`n* Export failed: $_`n" -ForegroundColor Red
    }
}

Register-GenAISlashCommand -Name 'export' -Description 'Export the conversation as Markdown (/export [path|clip])' -Type 'Action' -Action {
    param($CommandInput)
    Export-GenAIConversation -CommandInput $CommandInput
}
