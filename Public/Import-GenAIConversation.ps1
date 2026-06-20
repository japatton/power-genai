function Import-GenAIConversation {
    <#
    .SYNOPSIS
        Loads a saved conversation, or lists the saved ones (the /load and /conversations commands).
    .DESCRIPTION
        With a name, reads %APPDATA%\PowerGenAI\conversations\<name>.json and replaces
        $script:genAIChatHistory with its turns (so the session continues from there). With no name,
        lists the saved conversations newest-first. Local only - no gateway call.
    .PARAMETER CommandInput
        The conversation name to load; empty lists what is available.
    .EXAMPLE
        /load incident-triage
    .EXAMPLE
        /conversations
    .NOTES
        PowerShell 7.6+. Registered as /load and /conversations.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $dir = Get-GenAIConversationPath
    $name = ([string]$CommandInput).Trim()

    if ([string]::IsNullOrWhiteSpace($name)) {
        $files = @()
        if (Test-Path -LiteralPath $dir) {
            $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        }
        if ($files.Count -eq 0) {
            Write-Host "`n• No saved conversations yet. Use /save to create one.`n" -ForegroundColor Yellow
            return
        }
        Write-Host "`nSaved conversations (load with /load <name>):" -ForegroundColor Yellow
        foreach ($f in $files) {
            Write-Host ("  " + $f.BaseName.PadRight(28) + " " + $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm')) -ForegroundColor Gray
        }
        Write-Host ''
        return
    }

    $safe = ($name -replace '[^\w\.-]', '_')
    $path = Join-Path $dir ($safe + '.json')
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Host ("`n• No saved conversation named '" + $name + "'. Type /conversations to list.`n") -ForegroundColor Red
        return
    }

    try {
        # Assign first, THEN @() - piping ConvertFrom-Json straight into @() wraps the whole array
        # as a single element in PS 5.1 (it emits the array un-enumerated).
        $parsed = (Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json
        $loaded = @($parsed)
    } catch {
        Write-Host ("`n• Could not read '" + $name + "': " + $_.Exception.Message + "`n") -ForegroundColor Red
        return
    }

    # Support both the new wrapper shape { messages: [...]; role: '...' } and legacy bare arrays.
    $rawRole = $null
    if ($loaded.Count -eq 1 -and $null -ne $loaded[0].PSObject.Properties['messages']) {
        $rawRole = $loaded[0].role
        $loaded = @($loaded[0].messages)
    }

    $msgs = @()
    foreach ($m in $loaded) {
        if ($m -and $m.role -and $null -ne $m.content) { $msgs += @{ role = [string]$m.role; content = [string]$m.content } }
    }
    $script:genAIChatHistory = $msgs

    # Restore the active role if one was saved, with a graceful notice if it is no longer available.
    if (-not [string]::IsNullOrWhiteSpace([string]$rawRole)) {
        try {
            $restoredRole = Get-GenAIRole -Name ([string]$rawRole)
            $script:genAIActiveRole = @{ Name = $restoredRole.Name; System = $restoredRole.System }
        } catch {
            Write-Host ("`n• Role '" + $rawRole + "' from this save is not available.`n") -ForegroundColor Yellow
        }
    }

    $script:genAICurrentConversation = $safe
    Write-Host ("`n• Loaded " + $msgs.Count + " turns from '" + $name + "'. Keep chatting, or /clear to reset.`n") -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'load' -Description 'Load a saved conversation (e.g. /load mychat)' -Type 'Action' -Deprecated -Action {
    param($CommandInput)
    Write-Host "`n• /load is deprecated - use /session switch <name>.`n" -ForegroundColor Yellow
    Import-GenAIConversation -CommandInput $CommandInput
}

Register-GenAISlashCommand -Name 'conversations' -Description 'List saved conversations' -Type 'Action' -Deprecated -Action {
    Write-Host "`n• /conversations is deprecated - use /session list.`n" -ForegroundColor Yellow
    Import-GenAIConversation -CommandInput ''
}
