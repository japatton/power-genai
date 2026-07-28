function New-GenAIMemory {
    <#
    .SYNOPSIS
        Records a durable fact in the markdown memory store (/remember).
    .DESCRIPTION
        Writes one memory file from human-typed text. Grammar:
        /remember [--global|--workspace] [--type user|project|feedback|reference] <fact>
        The name is derived from the fact's opening words, the description from its first sentence,
        and the body is the whole fact. Scope follows Resolve-GenAIMemoryScope (user/feedback ->
        global, otherwise workspace) unless overridden. Triggers are derived deterministically from
        the fact text via Get-GenAIMemoryTriggerWord (the same shared tokenizer the recall scorer
        runs on turn text) - no AI call - and can always be hand-edited afterward by editing that
        file's triggers: line. Source is ALWAYS 'human' here - only the Sub-project C distillation
        path may write 'distilled', which is what keeps provenance meaningful. Ungated by design:
        this is human-authored input, the same trust basis as /run and ! executing only what you
        typed.

        Guard 1 (undecidable name): if the fact's opening words (the ones used to derive the name)
        carry no letter or digit at all - '!!!' - ConvertTo-GenAISessionSafeName would sanitize them
        to an empty string and silently fall back to the generic name 'session', so a second such
        fact would overwrite the first under that same meaningless name. Rejected up front, before
        any write. A fact that genuinely starts with the word "session" is unaffected, because its
        opening words DO contain alphanumerics. "Letter or digit" is UNICODE-aware, matching the
        sanitizer: a fact written entirely in Cyrillic, CJK, or accented Latin names itself in its
        own script and is ACCEPTED.

        Guard 2 (prefix collision): the name is only the first ~6 words, and Save-GenAIMemory
        overwrites by name, so two facts sharing a six-word opening ("the build must always pass
        before merging" / "... before deploying to IL5") would silently destroy the first. If the
        derived name already exists IN THE TARGET SCOPE with a DIFFERENT body, the write is refused
        with the existing memory's path and concrete next steps. Re-saving the same text under the
        same name still updates in place - that is an intentional refresh, not a collision.

        Guard 2 asks TWO questions, and refuses if either says "occupied". The file this write lands
        on is resolved through Get-GenAIMemoryOccupant - the same Resolve-GenAIMemoryFilePath call
        Save-GenAIMemory makes - because the write path is NOT a pure function of the name:
        Resolve-GenAISafeNamePath falls back to the pre-Unicode ASCII spelling when only that file
        exists, so a fact named with an accent can resolve onto 'caf-notes.md'. Comparing the derived
        name against each record's STORED name (the original guard) could not see that fallback, and
        silently replaced a hand-written fact with no refusal and no recovery - the memory dir has no
        git yet. The stored-name comparison is KEPT alongside it, because it also catches a
        hand-edited file whose frontmatter 'name:' matches this one while its slug does not - two
        facts would then list under one name. A refusal costs one retry, so the union of two
        conservative checks is the right trade here.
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
        if ($text -match '^\s*--type\b\s*(.*)$') {
            # Take the next whitespace-delimited token as the value WHATEVER it looks like, so a
            # bad value lands in the "unknown type" error below instead of being swallowed as fact
            # text. A bare '--type' with nothing after it is a usage error, not a fact named 'type'.
            $rest = $Matches[1]
            if ($rest -match '^(\S+)\s*(.*)$') {
                $type = $Matches[1].ToLower(); $text = $Matches[2]; continue
            }
            Write-Host "`n• /remember --type needs a value (user|project|feedback|reference).`n" -ForegroundColor Yellow
            return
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

    # Guard 1: opening words with no alphanumeric content at all ('!!!') would sanitize to empty and
    # silently fall back to the generic name 'session', letting unrelated facts collide/overwrite.
    # Reject instead of writing a meaninglessly-named file. A fact that legitimately starts with the
    # word "session" always has alphanumeric content here, so it is never caught by this check.
    # The class is \p{L}\p{N}, deliberately the SAME alphabet ConvertTo-GenAISessionSafeName keeps,
    # so this guard rejects exactly the input that has no derivable name - a perfectly good CJK or
    # Cyrillic sentence names itself in its own script and sails through.
    if ($nameSource -notmatch '[\p{L}\p{N}]') {
        Write-Host "`n• Can't name that memory - the fact's opening words contain no letters or digits at all, so no file name could be derived. Start it with a word (in any script) and try again.`n" -ForegroundColor Yellow
        return
    }

    # Invariant-culture lowercasing: culture-sensitive .ToLower() would turn 'I' into dotless 'ı'
    # under a Turkish-locale host, so the identical fact would derive a different file name on a
    # differently-configured machine (this tool runs on both Windows and macOS boxes). The memory
    # name is a filesystem identity, not user-facing prose, so it must be locale-independent.
    $name = (ConvertTo-GenAISessionSafeName -Name $nameSource).ToLowerInvariant()
    $desc = if ($text -match '^(.*?[.!?])(\s|$)') { $Matches[1].Trim() } else { $text }
    if ($desc.Length -gt 100) { $desc = $desc.Substring(0, 100).Trim() }

    $now = (Get-Date).ToString('s')
    $scope = Resolve-GenAIMemoryScope -Type $type -Override $override
    $wd = [string]$script:genAISessionWorkingDir

    # Guard 2: Save-GenAIMemory overwrites by name, and the name is only the first ~6 words - so a
    # different fact with the same opening would silently destroy this one (there is no git in the
    # memory dir to recover from). Refuse rather than disambiguate: an auto-suffixed
    # '<name>-2' would quietly grow a set of near-identical index entries the user never chose,
    # each one riding into every prompt. A refusal costs one retry and loses nothing.
    #
    # The FILE this write opens, read through the same resolution Save-GenAIMemory uses. This is the
    # authoritative answer to "is something already there?"; the stored-name scan below cannot see the
    # legacy-name fallback (see Guard 2 in .DESCRIPTION).
    $occupant = Get-GenAIMemoryOccupant -Name $name -Scope $scope -WorkingDir $wd -Root $Root
    $stored = @(Get-GenAIMemoryList -WorkingDir $wd -Root $Root |
        Where-Object { [string]$_.Name -eq $name -and [string]$_.Scope -eq $scope })

    # Refuse if EITHER check finds a different fact. The occupant is reported in preference to the
    # stored-name match, since it is the file that would actually have been destroyed.
    $conflict =
        if ($null -ne $occupant -and ([string]$occupant.Body).Trim() -ne $text) { $occupant }
        elseif ($stored.Count -gt 0 -and ([string]$stored[0].Body).Trim() -ne $text) { $stored[0] }
        else { $null }
    if ($null -ne $conflict) {
        Write-Host "`n• Refusing to overwrite '$name' ($scope scope) - a different fact already has that name." -ForegroundColor Yellow
        Write-Host ("  existing: " + [string]$conflict.Body) -ForegroundColor DarkGray
        Write-Host ("  file:     " + [string]$conflict.Path) -ForegroundColor DarkGray
        Write-Host "  The name comes from the first 6 words, so reword the opening to differ, edit that file directly, or /memory rm $name first.`n" -ForegroundColor DarkGray
        return
    }
    # The fact being refreshed in place, if any - again the occupant first, since that is the record
    # whose Created stamp this write inherits.
    $existing = if ($null -ne $occupant) { $occupant } elseif ($stored.Count -gt 0) { $stored[0] } else { $null }

    $memory = @{
        Name = $name; Description = $desc; Type = $type
        Triggers = @(Get-GenAIMemoryTriggerWord -Text $text)
        Source = 'human'; Created = $now; Updated = $now; Body = $text
    }
    # Re-saving the SAME text under the same name is an intentional refresh: keep the original
    # Created stamp so an update does not masquerade as a brand-new memory.
    if ($null -ne $existing -and -not [string]::IsNullOrWhiteSpace([string]$existing.Created)) {
        $memory.Created = [string]$existing.Created
    }
    $path = Save-GenAIMemory -Memory $memory -Scope $scope -WorkingDir $wd -Root $Root `
        -HistoryNote "remember: $($memory.Name) ($scope, human)"
    Import-GenAIMemoryStore -WorkingDir $wd -Root $Root   # invalidate the per-turn cache

    Write-Host "`n• Remembered '$name' ($type, $scope scope)." -ForegroundColor Cyan
    Write-Host ("  " + $path) -ForegroundColor DarkGray
    Write-Host ("  Add trigger keywords by editing that file's 'triggers:' line.`n") -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name "remember" -Description "Remember a fact durably (/remember [--global] [--type user] <fact>)" -Type "Action" -Action {
    param($CommandInput)
    New-GenAIMemory -CommandInput $CommandInput
}
