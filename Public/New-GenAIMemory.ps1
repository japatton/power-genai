function New-GenAIMemory {
    <#
    .SYNOPSIS
        Records a durable fact in the markdown memory store (/remember).
    .DESCRIPTION
        Writes one memory file from human-typed text. Grammar:
        /remember [--global|--workspace] [--type user|project|feedback|reference] <fact>
        The name is derived from the fact's opening words, the description from its first sentence,
        and the body is the whole fact. Scope follows Resolve-GenAIMemoryScope (user/feedback ->
        global, otherwise workspace) unless overridden. Source is ALWAYS 'human' here - only the
        Sub-project C distillation path may write 'distilled', which is what keeps provenance
        meaningful. Ungated by design: this is human-authored input, the same trust basis as /run
        and ! executing only what you typed.

        Guard: if the fact's opening words (the ones used to derive the name) carry no alphanumeric
        content at all (e.g. '!!!' or '...'), ConvertTo-GenAISessionSafeName would sanitize them to
        an empty string and silently fall back to the generic name 'session' - and a second such fact
        would then overwrite the first under that same meaningless name. So that case is rejected
        up front, before any write, with a message telling the user to rephrase. A fact that
        genuinely starts with the word "session" is unaffected, because its opening words DO contain
        alphanumeric characters and never hit this path.
    .PARAMETER CommandInput
        The raw text after /remember, including any --flags.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        New-GenAIMemory -CommandInput '--type user I prefer pros/cons lists on decisions'
    .NOTES
        PowerShell 7.6+. Registered as the /remember slash command. No AI call.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user memory record at explicit user request.')]
    [CmdletBinding()]
    param(
        [string]$CommandInput = '',
        [string]$Root
    )

    $text = [string]$CommandInput
    $override = ''
    $type = 'project'

    # Pull leading flags off the front, in any order.
    while ($true) {
        if ($text -match '^\s*--(global|workspace)\b\s*(.*)$') {
            $override = $Matches[1]; $text = $Matches[2]; continue
        }
        if ($text -match '^\s*--type\s+([A-Za-z]+)\s*(.*)$') {
            $type = $Matches[1].ToLower(); $text = $Matches[2]; continue
        }
        break
    }
    $text = $text.Trim()

    if ([string]::IsNullOrWhiteSpace($text)) {
        Write-Host "`n• Usage: /remember [--global|--workspace] [--type user|project|feedback|reference] <fact>`n" -ForegroundColor Yellow
        return
    }
    if ($type -notin @('user', 'project', 'feedback', 'reference')) {
        Write-Host "`n• Unknown type '$type' (expected user|project|feedback|reference).`n" -ForegroundColor Yellow
        return
    }

    # Name: first ~6 words, safe-named and lowercased. Description: first sentence, capped.
    $words = @($text -split '\s+' | Where-Object { $_ } | Select-Object -First 6)
    $nameSource = $words -join '-'

    # Guard: opening words with no alphanumeric content would sanitize to empty and silently
    # fall back to the generic name 'session', letting unrelated facts collide/overwrite. Reject
    # instead of writing a meaninglessly-named file. A fact that legitimately starts with the word
    # "session" always has alphanumeric content here, so it is never caught by this check.
    if ($nameSource -notmatch '[A-Za-z0-9]') {
        Write-Host "`n• Can't derive a name from that fact - its opening words have no letters or digits. Rephrase it to start with a real word and try again.`n" -ForegroundColor Yellow
        return
    }

    $name = (ConvertTo-GenAISessionSafeName -Name $nameSource).ToLower()
    $desc = if ($text -match '^(.*?[.!?])(\s|$)') { $Matches[1].Trim() } else { $text }
    if ($desc.Length -gt 100) { $desc = $desc.Substring(0, 100).Trim() }

    $now = (Get-Date).ToString('s')
    $scope = Resolve-GenAIMemoryScope -Type $type -Override $override
    $wd = [string]$script:genAISessionWorkingDir

    $memory = @{
        Name = $name; Description = $desc; Type = $type; Triggers = @()
        Source = 'human'; Created = $now; Updated = $now; Body = $text
    }
    $path = Save-GenAIMemory -Memory $memory -Scope $scope -WorkingDir $wd -Root $Root
    Import-GenAIMemoryStore -WorkingDir $wd -Root $Root   # invalidate the per-turn cache

    Write-Host "`n• Remembered '$name' ($type, $scope scope)." -ForegroundColor Cyan
    Write-Host ("  " + $path) -ForegroundColor DarkGray
    Write-Host ("  Add trigger keywords by editing that file's 'triggers:' line.`n") -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name "remember" -Description "Remember a fact durably (/remember [--global] [--type user] <fact>)" -Type "Action" -Action {
    param($CommandInput)
    New-GenAIMemory -CommandInput $CommandInput
}
