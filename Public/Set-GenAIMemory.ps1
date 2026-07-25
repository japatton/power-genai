function Set-GenAIMemory {
    <#
    .SYNOPSIS
        Lists and curates the markdown memory store (/memory).
    .DESCRIPTION
        Subcommands: bare or 'list' (every memory with type, scope, and SOURCE), 'show <name>'
        (full body), 'rm <name>' (typed confirm), 'search <term>' (name/description/triggers/body),
        'promote <name>' (workspace -> global) and 'demote <name>' (global -> workspace). The list
        deliberately surfaces 'source' so a model-distilled fact is visibly distinct from one you
        wrote - memories are injected into every subsequent prompt, so provenance must be legible
        at read time, not just recorded at write time. No AI call anywhere in this command.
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
    $find = {
        param($n)
        @($all | Where-Object { [string]$_.Name -eq $n }) | Select-Object -First 1
    }

    switch ($verb) {
        'list' {
            if ($all.Count -eq 0) {
                Write-Host "`n• No memories yet. Add one with /remember <fact>.`n" -ForegroundColor Yellow
                return
            }
            Write-Host "`nMemories ($($all.Count))" -ForegroundColor Cyan
            foreach ($m in $all) {
                Write-Host ("  {0,-28} {1,-10} {2,-10} {3}" -f $m.Name, $m.Type, $m.Scope, $m.Source) -ForegroundColor Gray
                if (-not [string]::IsNullOrWhiteSpace([string]$m.Description)) {
                    Write-Host ("      " + [string]$m.Description) -ForegroundColor DarkGray
                }
            }
            Write-Host ''
            return
        }
        'show' {
            $m = & $find $arg
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            Write-Host "`n$($m.Name) ($($m.Type), $($m.Scope) scope, source: $($m.Source))" -ForegroundColor Cyan
            if (@($m.Triggers).Count -gt 0) { Write-Host ("  triggers: " + (@($m.Triggers) -join ', ')) -ForegroundColor DarkGray }
            Write-Host ("  " + [string]$m.Path) -ForegroundColor DarkGray
            Write-Host ''
            Write-Host ([string]$m.Body) -ForegroundColor Gray
            Write-Host ''
            return
        }
        'rm' {
            $m = & $find $arg
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            Write-Host "`nRemove '$($m.Name)' ($($m.Scope) scope)? This deletes $($m.Path)" -ForegroundColor Yellow
            $ans = Read-GenAIPrompt -Prompt 'Delete? (y/N) '
            if ([string]$ans -notmatch '^(y|yes)$') { Write-Host "`n• Kept.`n" -ForegroundColor Cyan; return }
            if (Remove-GenAIMemory -Name $m.Name -WorkingDir $wd -Root $Root) {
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
            $m = & $find $arg
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            $target = if ($verb -eq 'promote') { 'global' } else { 'workspace' }
            if ([string]$m.Scope -eq $target) { Write-Host "`n• '$($m.Name)' is already in the $target scope.`n" -ForegroundColor Yellow; return }
            $copy = @{
                Name = $m.Name; Description = $m.Description; Type = $m.Type; Triggers = @($m.Triggers)
                Source = $m.Source; Created = $m.Created; Updated = (Get-Date).ToString('s'); Body = $m.Body
            }
            Save-GenAIMemory -Memory $copy -Scope $target -WorkingDir $wd -Root $Root | Out-Null
            Remove-Item -LiteralPath ([string]$m.Path) -Force -ErrorAction SilentlyContinue
            Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
            Write-Host "`n• Moved '$($m.Name)' to the $target scope.`n" -ForegroundColor Cyan
            return
        }
        default {
            Write-Host "`n• Usage: /memory [list|show <name>|rm <name>|search <term>|promote <name>|demote <name>]`n" -ForegroundColor Yellow
            return
        }
    }
}

Register-GenAISlashCommand -Name "memory" -Description "List/curate remembered facts (/memory [list|show|rm|search|promote])" -Type "Action" -Action {
    param($CommandInput)
    Set-GenAIMemory -CommandInput $CommandInput
}
