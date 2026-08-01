function Set-GenAIMemory {
    <#
    .SYNOPSIS
        Lists and curates the markdown memory store (/memory).
    .DESCRIPTION
        Subcommands: bare or 'list' (every memory with type, scope, and SOURCE), 'show <name>'
        (full body), 'rm <name>' (typed confirm), 'search <term>' (name/description/triggers/body),
        'promote <name>' (workspace -> global), 'demote <name>' (global -> workspace), 'history
        [n]' (recent memory-store commits, newest first), 'undo' (revert the most recent memory-store
        change, with a y/N confirm), and 'distill' (propose and accept memory candidates from the
        conversation). The list deliberately surfaces
        'source' so a model-distilled fact is visibly distinct from one you wrote - memories are
        injected into every subsequent prompt, so provenance must be legible at read time, not just
        recorded at write time. No AI call anywhere in this command except 'distill'.
    .PARAMETER CommandInput
        The raw text after /memory.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Set-GenAIMemory -CommandInput 'list'
    .NOTES
        PowerShell 7.6+. Registered as the /memory slash command.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Curates per-user memory records at explicit user request; rm confirms.')]
    [CmdletBinding()]
    param(
        [string]$CommandInput = '',
        [string]$Root
    )

    $wd = [string]$script:genAISessionWorkingDir
    $raw = ([string]$CommandInput).Trim()
    $verb = 'list'; $arg = ''
    if ($raw -match '^(\S+)\s*(.*)$') { $verb = $Matches[1].ToLower(); $arg = $Matches[2].Trim() }

    $all = @(Get-GenAIMemoryList -WorkingDir $wd -Root $Root)
    $resolve = {
        param($n)
        $hits = @($all | Where-Object { [string]$_.Name -eq $n })
        [pscustomobject]@{ Record = ($hits | Select-Object -First 1); Count = $hits.Count }
    }
    $noteDup = {
        param($m, $count, $verbing)
        if ($count -gt 1) {
            Write-Host "`n• Note: '$($m.Name)' also exists in the other scope; $verbing the $($m.Scope) copy.`n" -ForegroundColor DarkGray
        }
    }

    switch ($verb) {
        'list' {
            if ($all.Count -eq 0) {
                Write-Host "`n• No memories yet. Add one with /remember <fact>." -ForegroundColor Yellow
                # /remember defaults to WORKSPACE scope, keyed to the session's working directory,
                # so starting from a different directory than the one you seeded from shows an empty
                # list with nothing on screen explaining why. The scope is invisible at exactly the
                # moment it matters, so say where the other memories are rather than leaving the
                # user to conclude they were lost.
                $elsewhere = 0
                try {
                    $wsRoot = Split-Path -Parent (Get-GenAIMemoryPath -Scope workspace -Root $Root)
                    foreach ($d in @(Get-ChildItem -LiteralPath $wsRoot -Directory -ErrorAction SilentlyContinue)) {
                        $elsewhere += @(Get-ChildItem -LiteralPath $d.FullName -Filter '*.md' -File -ErrorAction SilentlyContinue).Count
                    }
                } catch { $elsewhere = 0 }
                if ($elsewhere -gt 0) {
                    Write-Host ("  {0} memor{1} exist in OTHER workspaces - memories are per-working-directory." -f $elsewhere, $(if ($elsewhere -eq 1) { 'y' } else { 'ies' })) -ForegroundColor DarkGray
                    Write-Host "  This session's working directory is $((Get-Location).Path)." -ForegroundColor DarkGray
                    Write-Host "  Use /remember --global <fact> for a fact that should follow you between projects." -ForegroundColor DarkGray
                }
                Write-Host ''
                return
            }
            Save-GenAIMemoryRecallStat -Root $Root
            $stats = Get-GenAIMemoryRecallStat -Root $Root
            $staleCount = 0
            Write-Host "`nMemories ($($all.Count))" -ForegroundColor Cyan
            foreach ($m in $all) {
                # Get-GenAIMemoryList's records are already [hashtable] (Import-GenAIMemory /
                # ConvertFrom-GenAIMemoryFile build them that way) - passed straight through.
                # A raw Hashtable's .PSObject.Properties enumerates the CLR Hashtable class's OWN
                # members (Keys/Values/Count/IsReadOnly/...), not the dictionary's key-value pairs,
                # so copying via that enumeration silently drops every real field (Updated included)
                # and Format-GenAIMemoryStaleness would see an empty record. Only a non-hashtable
                # record (a future PSCustomObject shape) needs the property-walk conversion.
                $h = if ($m -is [hashtable]) { $m } else {
                    $t = @{}
                    foreach ($p in @($m.PSObject.Properties)) { $t[$p.Name] = $p.Value }
                    $t
                }
                $s = Format-GenAIMemoryStaleness -Memory $h -Stats $stats
                if ($s.IsStale) { $staleCount++ }
                $mark = if ($s.IsStale) { ' stale' } else { '' }
                # Count AND how long ago in one column ("x3 12d" / "never"): the design promises
                # /memory list says when a fact was last recalled, and a separate timestamp column
                # would not fit beside name/type/scope/source/age on an 80-column console.
                $recall = if ([string]::IsNullOrEmpty([string]$s.LastRecalledText)) { [string]$s.RecallText }
                          else { "$($s.RecallText) $($s.LastRecalledText)" }
                Write-Host ("  {0,-28} {1,-10} {2,-10} {3,-10} {4,5} {5,-10}{6}" -f `
                    $m.Name, $m.Type, $m.Scope, $m.Source, $s.AgeText, $recall, $mark) -ForegroundColor Gray
                if (-not [string]::IsNullOrWhiteSpace([string]$m.Description)) {
                    Write-Host ("      " + [string]$m.Description) -ForegroundColor DarkGray
                }
            }
            if ($staleCount -gt 0) {
                Write-Host "`n  $staleCount never recalled and over 90 days old - review with /memory show <name>, remove with /memory rm <name>." -ForegroundColor DarkGray
            }
            Write-Host ''
            return
        }
        'show' {
            $r = & $resolve $arg
            $m = $r.Record
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            & $noteDup $m $r.Count 'showing'
            Write-Host "`n$($m.Name) ($($m.Type), $($m.Scope) scope, source: $($m.Source))" -ForegroundColor Cyan
            if (@($m.Triggers).Count -gt 0) { Write-Host ("  triggers: " + (@($m.Triggers) -join ', ')) -ForegroundColor DarkGray }
            Write-Host ("  " + [string]$m.Path) -ForegroundColor DarkGray
            Write-Host ''
            Write-Host ([string]$m.Body) -ForegroundColor Gray
            Write-Host ''
            return
        }
        'rm' {
            $r = & $resolve $arg
            $m = $r.Record
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            & $noteDup $m $r.Count 'targeting'
            # The whole decision lives IN the prompt string (the /checkpoint rm and /git checkout
            # convention). /memory is not in $script:genAIInteractiveCommands, so the TUI runs it
            # captured: a Write-Host context line would be buffered and printed only AFTER the
            # command returns, leaving the user staring at a bare "Delete? (y/N)" with no idea which
            # memory or which file they were agreeing to destroy.
            $ans = Read-GenAIPrompt -Prompt "Delete memory '$($m.Name)' ($($m.Scope) scope) at $($m.Path)? (y/N)"
            if ([string]$ans -notmatch '^(y|yes)$') { Write-Host "`n• Kept.`n" -ForegroundColor Cyan; return }
            # Delete the exact file the confirm prompt named ($m.Path), never a re-search by name:
            # when the same name exists in BOTH scopes, any by-name re-resolution could pick the
            # other scope's copy and delete something the user was not shown.
            if (Test-Path -LiteralPath ([string]$m.Path) -PathType Leaf) {
                Remove-Item -LiteralPath ([string]$m.Path) -Force
                Save-GenAIMemoryHistoryPoint -Message "rm: $($m.Name) ($($m.Scope), $($m.Source))" -Root $Root | Out-Null
                Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
                Write-Host "`n• Removed '$($m.Name)'.`n" -ForegroundColor Cyan
            } else {
                Write-Host "`n• Nothing removed.`n" -ForegroundColor Yellow
            }
            return
        }
        'search' {
            if ([string]::IsNullOrWhiteSpace($arg)) { Write-Host "`n• Usage: /memory search <term>`n" -ForegroundColor Yellow; return }
            $needle = $arg.ToLower()
            $hits = @($all | Where-Object {
                ([string]$_.Name).ToLower().Contains($needle) -or
                ([string]$_.Description).ToLower().Contains($needle) -or
                ([string]$_.Body).ToLower().Contains($needle) -or
                (@($_.Triggers) -join ' ').ToLower().Contains($needle)
            })
            if ($hits.Count -eq 0) { Write-Host "`n• No memory matches '$arg'.`n" -ForegroundColor Yellow; return }
            Write-Host "`nMatches for '$arg' ($($hits.Count))" -ForegroundColor Cyan
            foreach ($m in $hits) {
                Write-Host ("  {0,-28} {1,-10} {2,-10} {3}" -f $m.Name, $m.Type, $m.Scope, $m.Source) -ForegroundColor Gray
            }
            Write-Host ''
            return
        }
        { $_ -in @('promote', 'demote') } {
            $r = & $resolve $arg
            $m = $r.Record
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            & $noteDup $m $r.Count 'moving'
            $target = if ($verb -eq 'promote') { 'global' } else { 'workspace' }
            if ([string]$m.Scope -eq $target) { Write-Host "`n• '$($m.Name)' is already in the $target scope.`n" -ForegroundColor Yellow; return }
            $origPath = [string]$m.Path
            # Source is carried through UNCHANGED - promote/demote is a location move only, never a
            # provenance rewrite. A human-authored fact stays 'human'; a distilled one stays 'distilled'.
            $copy = @{
                Name = $m.Name; Description = $m.Description; Type = $m.Type; Triggers = @($m.Triggers)
                Source = $m.Source; Created = $m.Created; Updated = (Get-Date).ToString('s'); Body = $m.Body
            }
            $newPath = Save-GenAIMemory -Memory $copy -Scope $target -WorkingDir $wd -Root $Root -NoHistory
            Remove-Item -LiteralPath $origPath -Force -ErrorAction SilentlyContinue
            Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
            if (Test-Path -LiteralPath $origPath -PathType Leaf) {
                # The write succeeded but the delete didn't - do NOT claim success, and do NOT try to
                # undo the copy we just wrote (a clever rollback could itself fail and lose data).
                # Leave both copies in place with an explicit warning naming both paths so the user
                # can resolve it by hand. No history point here either: the move did not actually
                # happen, so committing it would record something false.
                Write-Host "`n• Warning: '$($m.Name)' was copied to the $target scope, but the original could not be removed - a copy now exists in BOTH scopes. Resolve manually.`n  new ($target): $newPath`n  original ($($m.Scope), still present): $origPath`n" -ForegroundColor Red
                return
            }
            # ONE history point covering both the copy and the delete, so a scope move is a single
            # revertable commit rather than two. The subject is built from $verb rather than a
            # hardcoded 'promote:', so a demote logs as 'demote:'; the message format is greppable
            # and it is what the /memory undo confirm gate reads back to the user, so a demote
            # labelled 'promote:' would misdescribe the change in both places.
            Save-GenAIMemoryHistoryPoint -Message "$($verb): $($m.Name) ($($m.Scope) -> $target)" -Root $Root | Out-Null
            Write-Host "`n• Moved '$($m.Name)' to the $target scope.`n" -ForegroundColor Cyan
            return
        }
        'history' {
            $n = 0
            if (-not [string]::IsNullOrWhiteSpace($arg)) { [void][int]::TryParse($arg, [ref]$n) }
            if ($n -le 0) { $n = 15 }
            $entries = @(Get-GenAIMemoryHistory -Max $n -Root $Root)
            if ($entries.Count -eq 0) {
                Write-Host "`n• No memory history yet.`n" -ForegroundColor Yellow
                return
            }
            Write-Host "`nMemory history ($($entries.Count))" -ForegroundColor Cyan
            foreach ($e in $entries) {
                if ($e.IsCheckpoint) {
                    Write-Host ("  {0}  {1:yyyy-MM-dd HH:mm}  {2}  [checkpoint]" -f $e.Short, $e.Date, $e.Subject) -ForegroundColor DarkGray
                } else {
                    Write-Host ("  {0}  {1:yyyy-MM-dd HH:mm}  {2}" -f $e.Short, $e.Date, $e.Subject) -ForegroundColor Gray
                }
            }
            if (@($entries | Where-Object IsCheckpoint).Count -gt 0) {
                Write-Host "`n  [checkpoint] entries are undo's own safety commits of uncommitted edits." -ForegroundColor DarkGray
                Write-Host "  /memory undo skips them and reverts the most recent real change." -ForegroundColor DarkGray
            }
            Write-Host "`n  Undo the most recent change with /memory undo.`n" -ForegroundColor DarkGray
            return
        }
        'undo' {
            # The SAME resolver Restore-GenAIMemoryPrevious itself uses to pick what to revert - so
            # the commit named here is provably the commit that gets reverted below. A raw peek at
            # HEAD (e.g. via Get-GenAIMemoryHistory) would name a stale checkpoint commit whenever one
            # sits at HEAD, since only the resolver knows to skip past it.
            $peek = Resolve-GenAIMemoryUndoTarget -Root $Root
            if (-not $peek.Ok) { Write-Host "`n• Nothing to undo: $($peek.Reason)`n" -ForegroundColor Yellow; return }
            if ($peek.SkippedCheckpoints -gt 0) {
                # Without this the prompt names a commit that is NOT the top line of /memory
                # history, and the user has no way to know why.
                $plural = if ($peek.SkippedCheckpoints -eq 1) { 'commit' } else { 'commits' }
                Write-Host ("`nSkipping {0} checkpoint {1} (undo's own safety commits of uncommitted edits)." -f $peek.SkippedCheckpoints, $plural) -ForegroundColor DarkGray
            }
            Write-Host "`nAbout to revert: $($peek.Subject)" -ForegroundColor Cyan
            # The subject names ONE fact; the commit can legitimately carry more. Every mutation syncs
            # the whole store (so a hand edit is never left uncommitted and reverted later by
            # surprise), which means an edit made since the last commit rides along in the next
            # 'remember:' commit - and undoing that commit reverts it too. Nothing is lost, but a
            # destructive gate has to state its real scope, so list the files.
            $files = @($peek.Files)
            if ($files.Count -gt 0) {
                $shown = @($files | Select-Object -First 4)
                $more = if ($files.Count -gt $shown.Count) { ", +$($files.Count - $shown.Count) more" } else { '' }
                Write-Host ("  Reverts $($files.Count) file(s): " + ($shown -join ', ') + $more) -ForegroundColor Yellow
            } else {
                # Empty means the comparison failed, never "changed nothing" - the no-op guard makes
                # empty commits impossible. Say so rather than imply a zero-file revert.
                Write-Host '  (could not determine which files this affects)' -ForegroundColor Yellow
            }
            $ans = Read-GenAIPrompt -Prompt 'Undo this memory change? (y/N)'
            if ([string]$ans -notmatch '^(y|yes)$') { Write-Host "`n• Kept.`n" -ForegroundColor Cyan; return }
            $r = Restore-GenAIMemoryPrevious -Root $Root
            # Surfaced BEFORE the Undone branch, and unconditionally: a checkpoint that was actually
            # taken must never go unreported just because what happened next failed - otherwise a
            # failed attempt takes a checkpoint commit silently.
            if (-not [string]::IsNullOrWhiteSpace([string]$r.Checkpoint)) {
                Write-Host "`n• Checkpointed your uncommitted changes as $($r.Checkpoint) before reverting.`n" -ForegroundColor DarkGray
            }
            if ($r.Undone) {
                Write-Host "`n• Reverted '$($r.Subject)'.`n" -ForegroundColor Green
                # Undone can still be $true with a Reason: the disk change already succeeded (e.g.
                # the revert committed) but something downstream (the prune, the commit, or the cache
                # refresh) needs attention.
                if (-not [string]::IsNullOrWhiteSpace([string]$r.Reason)) {
                    Write-Host "  Note: $($r.Reason)`n" -ForegroundColor Yellow
                }
            } else {
                Write-Host "`n• Nothing undone: $($r.Reason)`n" -ForegroundColor Yellow
            }
            return
        }
        'distill' {
            # The model proposes; each candidate needs its own y. See Invoke-GenAIMemoryDistill.
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $Root | Out-Null
            return
        }
        default {
            Write-Host "`n• Usage: /memory [list|show <name>|rm <name>|search <term>|promote <name>|demote <name>|history [n]|undo|distill]`n" -ForegroundColor Yellow
            return
        }
    }
}

Register-GenAISlashCommand -Name "memory" -Description "List/curate remembered facts (/memory [list|show|rm|search|promote|demote|history|undo|distill])" -Type "Action" -Action {
    param($CommandInput)
    Set-GenAIMemory -CommandInput $CommandInput
}
