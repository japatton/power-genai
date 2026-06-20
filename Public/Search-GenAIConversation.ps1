function Search-GenAIConversation {
    <#
    .SYNOPSIS
        Lists and searches saved conversations (the /history command).
    .DESCRIPTION
        Bare: the newest saves with date, turn count, and a first-message snippet. With a
        query: case-insensitive substring search across ALL message content, showing matching
        saves with match counts and the first matching line. Scans at most the 100 newest
        files. Load one with /load <name>.
    .PARAMETER CommandInput
        Search text; empty lists.
    .EXAMPLE
        /history firewall
    .NOTES
        PowerShell 7.6+. Registered as /history. Local only - no gateway call.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $dir = Get-GenAIConversationPath
    if (-not (Test-Path $dir)) {
        Write-Host "`n* No saved conversations yet. /save <name> creates one.`n" -ForegroundColor Gray
        return
    }
    $files = @(Get-ChildItem -Path $dir -Filter '*.json' -File | Sort-Object LastWriteTime -Descending)
    if ($files.Count -eq 0) {
        Write-Host "`n* No saved conversations yet. /save <name> creates one.`n" -ForegroundColor Gray
        return
    }
    $overflow = $files.Count -gt 100
    $files = @($files | Select-Object -First 100)
    $query = ([string]$CommandInput).Trim()

    Write-Host "`nSaved conversations$(if ($query) { " matching '$query'" }):" -ForegroundColor Yellow
    $shown = 0
    foreach ($f in $files) {
        try { $payload = Get-Content -Path $f.FullName -Raw | ConvertFrom-Json } catch { continue }
        $msgs = if ($payload.PSObject.Properties['messages']) { @($payload.messages) } else { @($payload) }
        $firstUser = ($msgs | Where-Object { $_.role -eq 'user' } | Select-Object -First 1).content
        $snippet = if ($firstUser) { ($firstUser -replace '\s+', ' ').Substring(0, [Math]::Min(60, $firstUser.Length)) } else { '' }

        if ($query) {
            $hits = @($msgs | Where-Object { $_.content -and ($_.content -match [regex]::Escape($query)) })
            if ($hits.Count -eq 0) { continue }
            $firstHitLine = (($hits[0].content -split "`n") | Where-Object { $_ -match [regex]::Escape($query) } | Select-Object -First 1)
            if ($firstHitLine.Length -gt 70) { $firstHitLine = $firstHitLine.Substring(0, 70) }
            Write-Host ("  " + $f.BaseName.PadRight(24) + $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') + "  $($hits.Count) match(es)") -ForegroundColor Gray
            Write-Host ("      ...$($firstHitLine.Trim())") -ForegroundColor DarkGray
        } else {
            Write-Host ("  " + $f.BaseName.PadRight(24) + $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') + "  $(@($msgs).Count) turns  $snippet") -ForegroundColor Gray
        }
        $shown++
    }
    if ($shown -eq 0) { Write-Host '  (no matches)' -ForegroundColor Gray }
    if ($overflow) { Write-Host '  (only the 100 newest saves were scanned)' -ForegroundColor DarkGray }
    Write-Host "`n  Load one with /load <name>`n" -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name 'history' -Description 'List or search saved conversations (/history [text])' -Type 'Action' -Deprecated -Action {
    param($CommandInput)
    Write-Host "`n• /history is deprecated - sessions are the primary store; see /session list.`n" -ForegroundColor Yellow
    Search-GenAIConversation -CommandInput $CommandInput
}
