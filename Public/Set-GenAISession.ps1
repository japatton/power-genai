function Set-GenAISession {
    <#
    .SYNOPSIS
        Lists, switches, and manages sessions/workspaces (the /session command).
    .DESCRIPTION
        Subcommands: (none)/list, show [name], new <name> [path], switch <name>, rename [old] <new>,
        rm <name>, pin <name>, unpin <name>, panel. Sessions persist under %APPDATA%\PowerGenAI\Sessions
        and bind a conversation + settings to a working directory. The active session is
        $script:genAIActiveSession.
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
            $now = Get-Date
            Write-Host "`nSessions:" -ForegroundColor Cyan
            foreach ($s in $list) {
                $mark = if ([string]$s.Name -eq $activeName) { '* ' } else { '  ' }
                $pin = if ([bool]$s.Pinned) { '[pinned] ' } else { '' }
                $model = if ([string]$s.Model) { [string]$s.Model } else { '(default)' }
                $when = Get-GenAIRelativeTime -Iso ([string]$s.LastUsed) -Now $now
                Write-Host ("  " + $mark + $pin + [string]$s.Name + "   " + [string]$s.WorkingDir + "   " + $model + "   " + $when) -ForegroundColor Gray
            }
            Write-Host "  /session list|show|new|switch|rename|rm|pin|unpin|panel`n" -ForegroundColor DarkGray
            return
        }
        'show' {
            $name = $rest.Trim('"')
            $rec = if ([string]::IsNullOrWhiteSpace($name)) { $script:genAIActiveSession } else { Import-GenAISession -Name $name }
            if (-not $rec) {
                if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• No active session.`n" -ForegroundColor Yellow }
                else { Write-Host ("`n• No session named '" + $name + "'.`n") -ForegroundColor Yellow }
                return
            }
            $dir = [string]$rec.WorkingDir
            $dirMark = if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir)) { ' [missing]' } else { '' }
            $prov = if ([string]::IsNullOrWhiteSpace([string]$rec.Provider)) { (Get-GenAIDefaultProvider).Name } else { [string]$rec.Provider }
            $model = if ([string]$rec.Model) { [string]$rec.Model } else { '(default)' }
            $count = @($rec.Messages).Count
            $createdDt = Get-GenAISessionStampDate -Value $rec.Created
            $created = if ($createdDt) { $createdDt.ToString('yyyy-MM-dd HH:mm') } else { [string]$rec.Created }
            $lastDt = Get-GenAISessionStampDate -Value $rec.LastUsed
            $lastFmt = if ($lastDt) { $lastDt.ToString('yyyy-MM-dd HH:mm') } else { [string]$rec.LastUsed }
            $rel = if ($lastDt) { Get-GenAIRelativeTime -Iso ($lastDt.ToString('o')) -Now (Get-Date) } else { '' }
            $lastUsed = if ([string]::IsNullOrWhiteSpace($rel)) { $lastFmt } else { ($lastFmt + ' (' + $rel + ')') }
            Write-Host ("`n• Session '" + [string]$rec.Name + "'") -ForegroundColor Cyan
            Write-Host ("    WorkingDir: " + $dir + $dirMark) -ForegroundColor Gray
            Write-Host ("    Model:      " + $model) -ForegroundColor Gray
            Write-Host ("    Provider:   " + $prov) -ForegroundColor Gray
            if (-not [string]::IsNullOrWhiteSpace([string]$rec.Role)) { Write-Host ("    Role:       " + [string]$rec.Role) -ForegroundColor Gray }
            Write-Host ("    Pinned:     " + $(if ([bool]$rec.Pinned) { 'yes' } else { 'no' })) -ForegroundColor Gray
            Write-Host ("    Created:    " + $created) -ForegroundColor Gray
            Write-Host ("    Last used:  " + $lastUsed) -ForegroundColor Gray
            Write-Host ("    Messages:   " + $count + "`n") -ForegroundColor Gray
            return
        }
        'pin'   { Set-GenAISessionPinFlag -Name $rest -Pinned $true;  return }
        'unpin' { Set-GenAISessionPinFlag -Name $rest -Pinned $false; return }
        'panel' {
            if ($script:genAITuiState -and $script:genAITuiState.SessionPanel) {
                $script:genAITuiState.SessionPanel.Visible = -not [bool]$script:genAITuiState.SessionPanel.Visible
                if (-not $script:genAITuiState.SessionPanel.Visible) { $script:genAITuiState.SessionPanel.Focused = $false }
                $script:genAITuiForceRepaint = $true
                $word = if ($script:genAITuiState.SessionPanel.Visible) { 'shown' } else { 'hidden' }
                Write-Host ("`n• Session panel " + $word + ".`n") -ForegroundColor Cyan
            } else {
                Write-Host "`n• The session panel is only available in the TUI.`n" -ForegroundColor Yellow
            }
            return
        }
        'new' {
            $argParts = $rest -split '\s+', 2
            $name = ($argParts[0]).Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /session new <name> [path]`n" -ForegroundColor Yellow; return }
            $path = if ($argParts.Count -gt 1) { $argParts[1].Trim().Trim('"') }
                    elseif ($script:genAISessionWorkingDir) { [string]$script:genAISessionWorkingDir }
                    else { (Get-Location).Path }
            if (-not (Test-Path -LiteralPath $path -PathType Container)) { Write-Host ("`n• Not a directory: " + $path + "`n") -ForegroundColor Yellow; return }
            if (Import-GenAISession -Name $name) { Write-Host ("`n• A session named '" + $name + "' already exists. Use /session switch " + $name + ".`n") -ForegroundColor Yellow; return }
            Save-GenAIActiveSession
            $now = (Get-Date).ToString('o')
            $rec = New-GenAISessionRecord -Name $name -WorkingDir ((Resolve-Path -LiteralPath $path).Path) -Model $(if ($script:genAIActiveModel) { $script:genAIActiveModel } else { (Get-GenAIDefaultModel) }) -Role ([string]$(if($script:genAIActiveRole){$script:genAIActiveRole.Name})) -Provider ([string]$(if($script:genAIProvider){$script:genAIProvider.Name})) -Now $now
            Switch-GenAISessionTo -Session $rec   # persists the record (with refreshed LastUsed)
            Write-Host ("`n• Created and switched to session '" + $name + "' (" + $rec.WorkingDir + ").`n") -ForegroundColor Cyan
            return
        }
        'switch' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /session switch <name>`n" -ForegroundColor Yellow; return }
            $target = Import-GenAISession -Name $name
            if (-not $target) { Write-Host ("`n• No session named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            Save-GenAIActiveSession
            Switch-GenAISessionTo -Session $target
            foreach ($n in @(Format-GenAISessionSwitchNotice -Session $target)) {
                Write-Host ("`n" + $n.Text + "`n") -ForegroundColor $n.Color
            }
            return
        }
        'rename' {
            $rp = $rest -split '\s+', 2
            if ($rp.Count -eq 1) { $old = $activeName; $new = ($rp[0]).Trim('"') } else { $old = ($rp[0]).Trim('"'); $new = ($rp[1]).Trim().Trim('"') }
            if ([string]::IsNullOrWhiteSpace($old) -or [string]::IsNullOrWhiteSpace($new)) { Write-Host "`n• Usage: /session rename [old] <new>`n" -ForegroundColor Yellow; return }
            $isActiveRename = ($script:genAIActiveSession -and [string]$script:genAIActiveSession.Name -eq $old)
            if ($isActiveRename) { Save-GenAIActiveSession }   # snapshot live -> on-disk old-name first
            $rec = if ($isActiveRename) { $script:genAIActiveSession } else { Import-GenAISession -Name $old }
            if (-not $rec) { Write-Host ("`n• No session named '" + $old + "'.`n") -ForegroundColor Yellow; return }
            if (Import-GenAISession -Name $new) { Write-Host ("`n• A session named '" + $new + "' already exists.`n") -ForegroundColor Yellow; return }
            $root = Get-GenAISessionPath
            # Both sides go through Resolve-GenAISafeNamePath so they agree with where
            # Save-GenAISession actually writes: $oldDir must name the directory the record was
            # loaded FROM (possibly a pre-Unicode ASCII spelling) or the rename would leave it
            # behind as a duplicate, and $newDir - resolved AFTER the save, so the just-written
            # directory is the one that exists - must not accidentally point at $oldDir.
            $oldDir = Resolve-GenAISafeNamePath -Root $root -Name $old
            $rec.Name = $new
            Save-GenAISession -Session $rec        # writes the new-name folder
            $newDir = Resolve-GenAISafeNamePath -Root $root -Name $new
            if ((Test-Path -LiteralPath $oldDir) -and ($oldDir -ne $newDir)) { Remove-Item -LiteralPath $oldDir -Recurse -Force }
            if ($isActiveRename) { $script:genAIActiveSession = $rec }   # live record now under the new name
            Write-Host ("`n• Renamed '" + $old + "' to '" + $new + "'.`n") -ForegroundColor Cyan
            return
        }
        'rm' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /session rm <name>`n" -ForegroundColor Yellow; return }
            $rec = Import-GenAISession -Name $name
            if (-not $rec) { Write-Host ("`n• No session named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            if (@(Get-GenAISessionList).Count -le 1) { Write-Host "`n• Cannot remove the last session.`n" -ForegroundColor Yellow; return }
            $ans = (Read-GenAIPrompt -Prompt ("Delete session '" + $name + "' and its conversation? (y/N)")).Trim()
            if ($ans -notmatch '^(y|yes)$') { Write-Host "`n• Removal cancelled.`n" -ForegroundColor Yellow; return }
            $isActive = ($activeName -eq [string]$rec.Name)
            # The directory Import-GenAISession just read the record from, legacy spelling included -
            # otherwise /session rm would report success and leave the conversation on disk.
            $dir = Resolve-GenAISafeNamePath -Root (Get-GenAISessionPath) -Name $name
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
            Write-Host ("`n• Removed session '" + $name + "'.`n") -ForegroundColor Cyan
            if ($isActive) {
                $next = @(Get-GenAISessionList)[0]
                if ($next) { Switch-GenAISessionTo -Session $next; Write-Host ("• Now on '" + $next.Name + "'.`n") -ForegroundColor Cyan }
            }
            return
        }
        default  { Write-Host ("`n• Unknown /session subcommand '" + $sub + "'. Usage: /session [list|show|new|switch|rename|rm|pin|unpin|panel]`n") -ForegroundColor Yellow; return }
    }
}

function Get-GenAISessionStampDate {
    <#
    .SYNOPSIS
        Normalizes a stored session timestamp (ISO string OR [datetime]) to a [datetime], or $null.
    .DESCRIPTION
        Pure. Sessions on disk hold Created/LastUsed as ISO-8601 strings, but an in-memory active record
        can carry a [datetime]. This collapses both shapes so /session show renders ONE fixed format:
        a real [datetime] passes through; a string is parsed InvariantCulture/RoundtripKind; anything
        blank or unparseable returns $null so the caller can fall back to the raw stored text.
    .PARAMETER Value
        The stored Created/LastUsed value (string or [datetime]).
    .EXAMPLE
        (Get-GenAISessionStampDate -Value $rec.Created).ToString('yyyy-MM-dd HH:mm')
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param($Value)
    if ($Value -is [datetime]) { return [datetime]$Value }
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return $null }
    try { return [datetime]::Parse([string]$Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) }
    catch { return $null }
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

function Save-GenAIActiveSession {
    <#
    .SYNOPSIS
        Snapshots the live conversation + settings into the active session record and persists it.
    .DESCRIPTION
        No-op when no session is active. Uses Set-GenAISessionState to update Messages/Model/Role/
        Provider/LastUsed without mutating other fields, then Save-GenAISession.
    .EXAMPLE
        Save-GenAIActiveSession
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Persists the in-memory session.')]
    [CmdletBinding()]
    param()
    if (-not $script:genAIActiveSession) { return }
    $now = (Get-Date).ToString('o')
    $role = [string]$(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name })
    $prov = [string]$(if ($script:genAIProvider) { $script:genAIProvider.Name })
    $snap = Set-GenAISessionState -Session $script:genAIActiveSession -Messages @($script:genAIChatHistory) -Model ([string]$script:genAIActiveModel) -Role $role -Provider $prov -Now $now
    $script:genAIActiveSession = $snap
    Save-GenAISession -Session $snap
}

function Switch-GenAISessionTo {
    <#
    .SYNOPSIS
        Makes the given session record the active one: applies its state and working dir.
    .DESCRIPTION
        Replaces $script:genAIChatHistory and settings from the record, sets the active session +
        working dir, reloads the working dir's POWERGENAI.md into $script:genAIProjectContext, updates
        LastUsed, and requests a TUI repaint. Does NOT change the host shell cwd.
    .PARAMETER Session
        The target session record.
    .EXAMPLE
        Switch-GenAISessionTo -Session $rec
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets in-memory session state.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Session)
    $script:genAIChatHistory = @($Session.Messages)
    if ([string]$Session.Model) { $script:genAIActiveModel = [string]$Session.Model }
    if ([string]$Session.Role) {
        try {
            $role = Get-GenAIRole -Name ([string]$Session.Role)
            $script:genAIActiveRole = @{ Name = $role.Name; System = $role.System }
        } catch { $script:genAIActiveRole = $null }
    } else {
        $script:genAIActiveRole = $null
    }
    if ([string]$Session.Provider) {
        try { $script:genAIProvider = Resolve-GenAIProvider -Name ([string]$Session.Provider) } catch {
            # The session names a provider that will not resolve (unknown name, or its URL/key env var
            # is unset on this box). The provider from BEFORE the switch stays active, so say which
            # one - otherwise this session's turns go somewhere its record does not say.
            $stillOn = if ($script:genAIProvider) { [string]$script:genAIProvider.Name } else { 'the default' }
            Write-GenAIOutput -Text ("* Session '" + [string]$Session.Name + "' is set to provider '" + [string]$Session.Provider + "', which could not be loaded (" + $_.Exception.Message + "). Still using " + $stillOn + " - check with /provider.") -Color 'Yellow'
        }
    } else {
        # No provider of its own: the start-up default (POWERGENAI_PROVIDER, else the gateway), never
        # whatever the PREVIOUS session was on. Setting $null here sent every new session to the
        # gateway and made the variable a no-op in the interactive client.
        $script:genAIProvider = (Get-GenAIDefaultProvider).Provider
    }
    $script:genAISessionWorkingDir = [string]$Session.WorkingDir
    $Session.LastUsed = (Get-Date).ToString('o')
    $script:genAIActiveSession = $Session
    Save-GenAISession -Session $Session
    # Clear FIRST: if the load below fails, an empty context is wrong by omission, but the previous
    # session's POWERGENAI.md left in the standing prompt would be wrong by substitution.
    $script:genAIProjectContext = $null
    try {
        # Path.Combine, not Join-Path: Join-Path asks the provider to resolve the drive and errors
        # when it is gone (a session bound to an unplugged or unmapped drive). That is not a failure
        # to load context - there is simply no per-directory file - and the GLOBAL POWERGENAI.md must
        # still load. Whether that error even surfaced used to depend on $ErrorActionPreference.
        $wd = [string]$Session.WorkingDir
        $local = if ($wd) { [System.IO.Path]::Combine($wd, 'POWERGENAI.md') } else { '' }
        $script:genAIProjectContext = (Import-GenAIProjectContext -LocalPath $local).Context
    } catch {
        Write-GenAIOutput -Text ("* Could not load POWERGENAI.md for this session (" + $_.Exception.Message + "). No project context is being sent.") -Color 'Yellow'
    }
    # Re-key the memory store to THIS session's working dir. The cached index
    # ($script:GenAIMemoryIndex) is injected into the standing prompt on every turn, so a switch that
    # only moved POWERGENAI.md would keep feeding the model the PREVIOUS workspace's facts while
    # /memory list (which re-reads by working dir) showed the new ones - a silent, invisible mismatch.
    # Every startup activation path also funnels through here, so the launch case is covered too.
    # If the re-key fails, EMPTY the cache rather than keep it: the stale index is exactly the
    # previous-workspace leak described above, and it would be invisible.
    try { Import-GenAIMemoryStore -WorkingDir ([string]$Session.WorkingDir) } catch {
        $script:GenAIMemory = @()
        $script:GenAIMemoryIndex = ''
        Write-GenAIOutput -Text ("* Could not load this session's memory (" + $_.Exception.Message + "). No remembered facts are being sent until /reload succeeds.") -Color 'Yellow'
    }
    # The recall state is workspace-scoped for the same reason. It is recomputed every turn, so this is
    # not a prompt leak - but the LAST turn's block is what /context reports as the standing cost, so a
    # stale one attributes workspace A's fact body to workspace B; and a queued but unconsumed /recall
    # would survive the switch, force-injecting B's same-named fact when the user asked for A's (memory
    # names derive from a fact's opening words, so collisions across workspaces are entirely plausible).
    $script:GenAIRecalledBlock = ''
    $script:GenAIRecalledNames = @()
    $script:genAIRecallForced = @()
    $script:genAITuiForceRepaint = $true
}

function New-GenAISessionOrResume {
    <#
    .SYNOPSIS
        Create-or-resume a session by name: resumes an existing same-named session instead of overwriting it.
    .DESCRIPTION
        Guards the launch picker's "new" path against clobbering an existing session (the A1 data-loss
        fix). Mirrors the /session new duplicate guard so the picker and the command agree: if a session
        already exists for -Name (matched by safe name via Import-GenAISession) its record is loaded and
        made active (Switch-GenAISessionTo) and a "resuming it" notice is printed; only a genuinely new
        name creates a fresh record (New-GenAISessionRecord) before activating it. Executes no code.
    .PARAMETER Name
        Requested session name.
    .PARAMETER Path
        Working directory to bind when creating a new session.
    .PARAMETER Model
        Active model id to stamp on a newly created session.
    .EXAMPLE
        New-GenAISessionOrResume -Name 'proj' -Path (Get-Location).Path -Model (Get-GenAIDefaultModel)
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAISession; not exported. Called by the Start-GenAIChat picker.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates or activates a per-user session record.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$Model = ''
    )
    $existing = Import-GenAISession -Name $Name
    if ($existing) {
        Switch-GenAISessionTo -Session $existing
        Write-Host ("`nSession '" + $Name + "' already exists - resuming it.`n") -ForegroundColor Cyan
        return
    }
    $now = (Get-Date).ToString('o')
    $rec = New-GenAISessionRecord -Name $Name -WorkingDir $Path -Model $Model -Now $now
    Switch-GenAISessionTo -Session $rec
}

Register-GenAISlashCommand -Name 'session' -Description 'Manage sessions/workspaces (/session list|show|new|switch|rename|rm|pin|unpin|panel)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAISession -CommandInput $CommandInput
}
