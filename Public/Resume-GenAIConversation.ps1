function Resume-GenAIConversation {
    <#
    .SYNOPSIS
        Lists the most recent saved conversations, or resumes one by number (the /resume command).
    .DESCRIPTION
        With no argument, prints a numbered list of the most recent saved conversations (newest first,
        up to 10), showing each index, name, and last-modified time. With a numeric argument N, resumes
        (loads) the Nth conversation from that same most-recent list by delegating to the registered
        /load command's action - which replaces $script:genAIChatHistory with that conversation's turns.

        Saved conversations are the <name>.json files in the directory derived from
        Get-GenAIConversationPath. This command never reaches the gateway; it is purely local listing
        and a hand-off to /load.
    .PARAMETER CommandInput
        Empty to list the recent conversations, or a 1-based number selecting one of them to resume.
    .EXAMPLE
        /resume
        Lists the most recent saved conversations as a numbered menu.
    .EXAMPLE
        /resume 2
        Resumes the 2nd conversation from the most-recent list.
    .NOTES
        PowerShell 7.6+. Registered as the /resume slash command. Resuming delegates to the /load
        command provided by Import-GenAIConversation.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Loads a saved conversation into the in-memory session; no system state changes.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    # Get-GenAIConversationPath -Name '_x' yields a path inside the saved-conversations folder; the
    # parent of that is the folder we scan. (If a build of the helper returns the folder directly
    # rather than a file path, fall back to using it as-is.)
    $probe = Get-GenAIConversationPath -Name '_x'
    $dir = if ([IO.Path]::GetExtension([string]$probe)) { Split-Path -Parent $probe } else { $probe }

    $files = @()
    if (Test-Path -LiteralPath $dir) {
        $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 10)
    }

    if ($files.Count -eq 0) {
        Write-Host '• No saved conversations.' -ForegroundColor Yellow
        return
    }

    $arg = ([string]$CommandInput).Trim()

    if ([string]::IsNullOrWhiteSpace($arg)) {
        Write-Host 'Recent conversations:' -ForegroundColor Cyan
        for ($i = 0; $i -lt $files.Count; $i++) {
            $f = $files[$i]
            Write-Host ("  [" + ($i + 1) + "] " + $f.BaseName + "   " + $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm')) -ForegroundColor Gray
        }
        Write-Host '  Resume with /resume <number>.' -ForegroundColor DarkGray
        return
    }

    $n = 0
    if (-not [int]::TryParse($arg, [ref]$n) -or $n -lt 1 -or $n -gt $files.Count) {
        Write-Host ("• Pick a number between 1 and " + $files.Count + ". Type /resume to list them.") -ForegroundColor Yellow
        return
    }

    $name = $files[$n - 1].BaseName

    if (-not ($script:GenAISlashCommands -and $script:GenAISlashCommands.ContainsKey('load'))) {
        Write-Host '• The /load command is not available, so this conversation cannot be resumed.' -ForegroundColor Yellow
        return
    }

    & $script:GenAISlashCommands['load'].Action $name
}

Register-GenAISlashCommand -Name 'resume' -Description 'List recent conversations, or resume one by number (/resume 2)' -Type 'Action' -Deprecated -Action {
    param($CommandInput)
    Write-Host "`n• /resume is deprecated - use /session list (then /session switch <name>).`n" -ForegroundColor Yellow
    Resume-GenAIConversation -CommandInput $CommandInput
}
