function Set-GenAISession {
    <#
    .SYNOPSIS
        Lists, switches, and manages sessions/workspaces (the /session command).
    .DESCRIPTION
        Subcommands: (none)/list, new <name> [path], switch <name>, rename [old] <new>, rm <name>,
        pin <name>, unpin <name>. Sessions persist under %APPDATA%\PowerGenAI\Sessions and bind a
        conversation + settings to a working directory. The active session is $script:genAIActiveSession.
    .PARAMETER CommandInput
        The subcommand and its arguments.
    .EXAMPLE
        /session switch my-proj
    .NOTES
        PowerShell 7.6+. Registered as /session.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Manages per-user session records and in-memory session state.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $parts = ([string]$CommandInput).Trim() -split '\s+', 2
    $sub = ($parts[0]).ToLower()
    $rest = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }
    $activeName = if ($script:genAIActiveSession) { [string]$script:genAIActiveSession.Name } else { '' }

    switch ($sub) {
        { $_ -in @('', 'list') } {
            $list = @(Get-GenAISessionList)
            if ($list.Count -eq 0) { Write-Host "`n• No sessions yet. /session new <name> creates one.`n" -ForegroundColor Yellow; return }
            Write-Host "`nSessions:" -ForegroundColor Cyan
            foreach ($s in $list) {
                $mark = if ([string]$s.Name -eq $activeName) { '* ' } else { '  ' }
                $pin = if ([bool]$s.Pinned) { '[pinned] ' } else { '' }
                Write-Host ("  " + $mark + $pin + [string]$s.Name + "   " + [string]$s.WorkingDir) -ForegroundColor Gray
            }
            Write-Host "  /session switch <name> | new <name> [path] | pin <name> | rm <name>`n" -ForegroundColor DarkGray
            return
        }
        'pin'   { Set-GenAISessionPinFlag -Name $rest -Pinned $true;  return }
        'unpin' { Set-GenAISessionPinFlag -Name $rest -Pinned $false; return }
        'new'    { Write-Host "• (new) implemented in Task 7" -ForegroundColor DarkGray; return }
        'switch' { Write-Host "• (switch) implemented in Task 7" -ForegroundColor DarkGray; return }
        'rename' { Write-Host "• (rename) implemented in Task 8" -ForegroundColor DarkGray; return }
        'rm'     { Write-Host "• (rm) implemented in Task 8" -ForegroundColor DarkGray; return }
        default  { Write-Host ("`n• Unknown /session subcommand '" + $sub + "'. Usage: /session [list|new|switch|rename|rm|pin|unpin]`n") -ForegroundColor Yellow; return }
    }
}

function Set-GenAISessionPinFlag {
    <#
    .SYNOPSIS
        Sets or clears the Pinned flag on a session record (helper for /session pin|unpin).
    .DESCRIPTION
        Loads the named session, sets Pinned, and saves it. Warns if not found. Private helper.
    .PARAMETER Name
        Session name.
    .PARAMETER Pinned
        New pinned state.
    .EXAMPLE
        Set-GenAISessionPinFlag -Name 'demo' -Pinned $true
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Toggles a per-user record flag.')]
    [CmdletBinding()]
    param([string]$Name, [bool]$Pinned)
    if ([string]::IsNullOrWhiteSpace($Name)) { Write-Host "`n• Usage: /session pin <name>`n" -ForegroundColor Yellow; return }
    $rec = Import-GenAISession -Name $Name
    if (-not $rec) { Write-Host ("`n• No session named '" + $Name + "'.`n") -ForegroundColor Yellow; return }
    $rec.Pinned = $Pinned
    Save-GenAISession -Session $rec
    if ($script:genAIActiveSession -and [string]$script:genAIActiveSession.Name -eq [string]$rec.Name) { $script:genAIActiveSession.Pinned = $Pinned }
    Write-Host ("`n• " + $(if ($Pinned) { 'Pinned' } else { 'Unpinned' }) + " '" + $rec.Name + "'.`n") -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name 'session' -Description 'Manage sessions/workspaces (/session list|new|switch|rename|rm|pin)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAISession -CommandInput $CommandInput
}
