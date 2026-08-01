function Set-GenAITask {
    <#
    .SYNOPSIS
        Creates and manages orchestrator tasks (the /task command).
    .DESCRIPTION
        Subcommands: (none)/list, new <name>, plan, run [all|<n> steps], verify [enable|disable], show [name], switch <name>,
        edit [goal <text>|verify <command>], step [add <desc>|rm <n>|skip <n>|done <n>|reset <n>],
        pause, resume, done, abandon, rm <name>, panel. Tasks persist under %APPDATA%\PowerGenAI\Tasks and bind a
        goal + working dir + verify command. The active task is $script:genAITaskActive. resume reactivates the
        active (or, when none is active - e.g. a cold start - the most-recently-used non-terminal) task. /task plan and
        /task run call the model (to propose steps, and to draft each step's changes); generated changes are
        written only on your confirm and are never executed. The ONLY execution is /task verify (also run
        automatically after a step apply when enabled): it runs the human-fixed VerifyCommand, behind
        $env:POWERGENAI_ENABLE_VERIFY + per-task /task verify enable + a per-task typed confirm.
    .PARAMETER CommandInput
        The subcommand and its arguments.
    .EXAMPLE
        /task new add-foo
    .NOTES
        PowerShell 7.6+. Registered as /task.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Manages per-user task records and in-memory active-task state.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $parts = ([string]$CommandInput).Trim() -split '\s+', 2
    $sub = ($parts[0]).ToLower()
    $rest = if ($parts.Count -gt 1) { $parts[1].Trim() } else { '' }
    $activeName = if ($script:genAITaskActive) { [string]$script:genAITaskActive.Name } else { '' }

    switch ($sub) {
        { $_ -in @('', 'list') } {
            $list = @(Get-GenAITaskList)
            if ($list.Count -eq 0) { Write-GenAIOutput -Text "`n• No tasks yet. /task new <name> creates one.`n" -Color 'Yellow'; return }
            Write-GenAIOutput -Text "`nTasks:" -Color 'Cyan'
            foreach ($t in $list) {
                $mark = if ([string]$t.Name -eq $activeName) { '* ' } else { '  ' }
                $goal = [string]$t.Goal; if ($goal.Length -gt 50) { $goal = $goal.Substring(0, 47) + '...' }
                Write-GenAIOutput -Text ("  " + $mark + ('[' + [string]$t.Status + '] ').PadRight(12) + [string]$t.Name + "   " + $goal) -Color 'Gray'
            }
            Write-GenAIOutput -Text "  /task new <name> | plan | run | verify | switch <name> | show [name] | edit | step | pause | resume | done | abandon | rm <name> | panel`n" -Color 'DarkGray'
            return
        }
        'panel' {
            if ($script:genAITuiState -and $script:genAITuiState.SessionPanel) {
                $vis = [bool]$script:genAITuiState.SessionPanel.Visible
                $inTask = ([string]$script:genAITuiState.SidebarMode -eq 'task')
                if ($vis -and $inTask) {
                    $script:genAITuiState.SessionPanel.Visible = $false
                    $word = 'hidden'
                } else {
                    $script:genAITuiState.SessionPanel.Visible = $true
                    $script:genAITuiState.SidebarMode = 'task'
                    $script:genAITuiState.SessionPanel.Focused = $false
                    $word = 'shown (task mode)'
                }
                $script:genAITuiForceRepaint = $true
                Write-GenAIOutput -Text ("`n• Task panel " + $word + ".`n") -Color 'Cyan'
            } else {
                Write-GenAIOutput -Text "`n• The task panel is only available in the TUI.`n" -Color 'Yellow'
            }
            return
        }
        'new' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-GenAIOutput -Text "`n• Usage: /task new <name>`n" -Color 'Yellow'; return }
            if (Import-GenAITask -Name $name) { Write-GenAIOutput -Text ("`n• A task named '" + $name + "' already exists. Use /task switch " + $name + ".`n") -Color 'Yellow'; return }
            $goal = (Read-GenAIPrompt -Prompt 'Goal for this task').Trim()
            if ([string]::IsNullOrWhiteSpace($goal)) { Write-GenAIOutput -Text "`n• Cancelled: a goal is required.`n" -Color 'Yellow'; return }
            $dirDefault = if ($script:genAISessionWorkingDir) { [string]$script:genAISessionWorkingDir } else { (Get-Location).Path }
            $dirIn = (Read-GenAIPrompt -Prompt ('Working dir [' + $dirDefault + ']')).Trim().Trim('"')
            $dir = if ([string]::IsNullOrWhiteSpace($dirIn)) { $dirDefault } else { $dirIn }
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Write-GenAIOutput -Text ("`n• Not a directory: " + $dir + "`n") -Color 'Yellow'; return }
            $verify = (Read-GenAIPrompt -Prompt 'Verify command (optional, blank to skip)').Trim()
            $verifyEnabled = $false
            if (-not [string]::IsNullOrWhiteSpace($verify)) {
                $ve = (Read-GenAIPrompt -Prompt 'Allow running this verify command later (approved-execution, still gated)? (y/N)').Trim()
                $verifyEnabled = ($ve -match '^(y|yes)$')
            }
            $now = (Get-Date).ToString('o')
            $model = if ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
            $role = [string]$(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name })
            $prov = [string]$(if ($script:genAIProvider) { $script:genAIProvider.Name })
            $rec = New-GenAITaskRecord -Name $name -Goal $goal -WorkingDir ((Resolve-Path -LiteralPath $dir).Path) -VerifyCommand $verify -VerifyEnabled $verifyEnabled -Model $model -Provider $prov -Role $role -Now $now
            $autoPaused = @(Switch-GenAITaskTo -Task $rec)
            Add-GenAITaskAuditRecord -Name $name -Record @{ time = $now; event = 'created'; user = $env:USERNAME; goal = $goal; workingDir = $rec.WorkingDir; verify = $verify; verifyEnabled = $verifyEnabled }
            Write-GenAIOutput -Text ("`n• Created and selected task '" + $name + "' (" + $rec.WorkingDir + ")." + (Format-GenAITaskAutoPauseNote -Names $autoPaused) + "`n") -Color 'Cyan'
            return
        }
        'switch' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-GenAIOutput -Text "`n• Usage: /task switch <name>`n" -Color 'Yellow'; return }
            $target = Import-GenAITask -Name $name
            if (-not $target) { Write-GenAIOutput -Text ("`n• No task named '" + $name + "'.`n") -Color 'Yellow'; return }
            $wasTerminal = Test-GenAITaskTerminal -Task $target
            $autoPaused = @(Switch-GenAITaskTo -Task $target)
            $note = if ($wasTerminal) { ' (view-only - /task resume to reopen)' } else { Format-GenAITaskAutoPauseNote -Names $autoPaused }
            Write-GenAIOutput -Text ("`n• Selected task '" + $target.Name + "'." + $note + "`n") -Color 'Cyan'
            return
        }
        'show' {
            $name = if ([string]::IsNullOrWhiteSpace($rest)) { $activeName } else { $rest.Trim('"') }
            if ([string]::IsNullOrWhiteSpace($name)) { Write-GenAIOutput -Text "`n• No active task. /task show <name> or /task new <name>.`n" -Color 'Yellow'; return }
            $t = Import-GenAITask -Name $name
            if (-not $t) { Write-GenAIOutput -Text ("`n• No task named '" + $name + "'.`n") -Color 'Yellow'; return }
            Write-GenAIOutput -Text ("`nTask: " + [string]$t.Name + "   [" + [string]$t.Status + "]") -Color 'Cyan'
            Write-GenAIOutput -Text ("  Goal:    " + [string]$t.Goal) -Color 'Gray'
            Write-GenAIOutput -Text ("  Dir:     " + [string]$t.WorkingDir) -Color 'Gray'
            Write-GenAIOutput -Text ("  Verify:  " + $(if ([string]$t.VerifyCommand) { [string]$t.VerifyCommand } else { '(none)' })) -Color 'Gray'
            if (@($t.Steps).Count -eq 0) { Write-GenAIOutput -Text "  Steps:   (none yet)" -Color 'DarkGray' }
            else {
                Write-GenAIOutput -Text "  Steps:" -Color 'Gray'
                foreach ($s in @($t.Steps)) { Write-GenAIOutput -Text ("    " + ([string]([int]$s.Index + 1)).PadRight(3) + "[" + [string]$s.Status + "] " + [string]$s.Description) -Color 'Gray' }
            }
            Write-GenAIOutput -Text ''
            return
        }
        'edit' {
            if (Test-GenAITaskTerminal -Task $script:genAITaskActive) {
                Write-GenAIOutput -Text (Format-GenAITaskTerminalRefusal -Task $script:genAITaskActive) -Color 'Yellow'
                return
            }
            if (-not $script:genAITaskActive) { Write-GenAIOutput -Text "`n• No active task. /task new <name> or /task switch <name> first.`n" -Color 'Yellow'; return }
            $eparts = $rest -split '\s+', 2
            $field = ($eparts[0]).ToLower()
            $value = if ($eparts.Count -gt 1) { [string]$eparts[1].Trim() } else { '' }
            $now = (Get-Date).ToString('o')
            switch ($field) {
                'goal' {
                    if ([string]::IsNullOrWhiteSpace($value)) { Write-GenAIOutput -Text "`n• Usage: /task edit goal <text>`n" -Color 'Yellow'; return }
                    $snap = Set-GenAITaskState -Task $script:genAITaskActive -Now $now
                    $snap.Goal = $value
                    $script:genAITaskActive = $snap
                    Save-GenAITask -Task $snap
                    Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'edit-goal'; user = $env:USERNAME; goal = $value }
                    Write-GenAIOutput -Text ("`n• Updated goal for task '" + [string]$snap.Name + "': " + $value + "`n") -Color 'Cyan'
                    return
                }
                'verify' {
                    if ([string]::IsNullOrWhiteSpace($value)) { Write-GenAIOutput -Text "`n• Usage: /task edit verify <command>`n" -Color 'Yellow'; return }
                    $snap = Set-GenAITaskState -Task $script:genAITaskActive -Now $now
                    $snap.VerifyCommand = $value
                    $script:genAITaskActive = $snap
                    Save-GenAITask -Task $snap
                    Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'edit-verify'; user = $env:USERNAME; verify = $value }
                    if ($script:genAIVerifyConfirmedTasks) { $script:genAIVerifyConfirmedTasks.Remove([string]$snap.Name) }
                    Write-GenAIOutput -Text ("`n• Updated verify command for task '" + [string]$snap.Name + "': " + $value + "  (verify confirm reset - /task verify will re-confirm)`n") -Color 'Cyan'
                    return
                }
                default { Write-GenAIOutput -Text "`n• Usage: /task edit goal <text> | /task edit verify <command>`n" -Color 'Yellow'; return }
            }
        }
        'step' {
            if (Test-GenAITaskTerminal -Task $script:genAITaskActive) {
                Write-GenAIOutput -Text (Format-GenAITaskTerminalRefusal -Task $script:genAITaskActive) -Color 'Yellow'
                return
            }
            if (-not $script:genAITaskActive) { Write-GenAIOutput -Text "`n• No active task. /task new <name> or /task switch <name> first.`n" -Color 'Yellow'; return }
            $sparts = $rest -split '\s+', 2
            $op = ($sparts[0]).ToLower()
            $arg = if ($sparts.Count -gt 1) { [string]$sparts[1].Trim() } else { '' }
            $now = (Get-Date).ToString('o')
            if ($op -eq 'add') {
                if ([string]::IsNullOrWhiteSpace($arg)) { Write-GenAIOutput -Text "`n• Usage: /task step add <description>`n" -Color 'Yellow'; return }
                $steps = @($script:genAITaskActive.Steps)
                $nextIdx = $steps.Count
                $newStep = @{ Index = $nextIdx; Description = $arg; Status = 'pending'; Result = '' }
                $snap = Set-GenAITaskState -Task $script:genAITaskActive -Now $now
                # Assign Steps on the snapshot directly (like the verify-enable case): Set-GenAITaskState's
                # -Steps path unrolls a single-element array to a scalar, so a 1-step task would lose its array.
                $snap.Steps = @(@($steps) + $newStep)
                $script:genAITaskActive = $snap
                Save-GenAITask -Task $snap
                Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'step-added'; user = $env:USERNAME; index = $nextIdx; description = $arg }
                Write-GenAIOutput -Text ("`n• Added step " + ($nextIdx + 1) + ": " + $arg + "`n") -Color 'Cyan'
                return
            }
            if ($op -in @('rm', 'skip', 'done', 'reset')) {
                $n = 0
                if ((-not [int]::TryParse($arg, [ref]$n)) -or $n -lt 1) { Write-GenAIOutput -Text ("`n• Usage: /task step " + $op + " <n>  (a step number from 1).`n") -Color 'Yellow'; return }
                $steps = @($script:genAITaskActive.Steps)
                $targetIdx = $n - 1
                $target = @($steps | Where-Object { [int]$_.Index -eq $targetIdx })[0]
                if (-not $target) { Write-GenAIOutput -Text ("`n• No step " + $n + " (task has " + $steps.Count + " step(s)).`n") -Color 'Yellow'; return }
                if ($op -eq 'rm') {
                    $ans = (Read-GenAIPrompt -Prompt ("Remove step " + $n + " ('" + [string]$target.Description + "')? (y/N)")).Trim()
                    if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n• Cancelled.`n" -Color 'DarkGray'; return }
                    $kept = @($steps | Where-Object { [int]$_.Index -ne $targetIdx } | Sort-Object { [int]$_.Index })
                    $renum = @()
                    for ($i = 0; $i -lt $kept.Count; $i++) {
                        $renum += @{ Index = $i; Description = [string]$kept[$i].Description; Status = [string]$kept[$i].Status; Result = [string]$kept[$i].Result }
                    }
                    $snap = Set-GenAITaskState -Task $script:genAITaskActive -Now $now
                    $snap.Steps = @($renum)
                    $script:genAITaskActive = $snap
                    Save-GenAITask -Task $snap
                    Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'step-removed'; user = $env:USERNAME; index = $targetIdx; description = [string]$target.Description }
                    Write-GenAIOutput -Text ("`n• Removed step " + $n + "; " + $renum.Count + " step(s) remain.`n") -Color 'Cyan'
                    return
                }
                $newStepStatus = switch ($op) { 'skip' { 'skipped' } 'done' { 'done' } 'reset' { 'pending' } }
                $steps2 = Set-GenAITaskStepStatus -Steps @($script:genAITaskActive.Steps) -Index $targetIdx -Status $newStepStatus
                $snap = Set-GenAITaskState -Task $script:genAITaskActive -Now $now
                $snap.Steps = @($steps2)
                $script:genAITaskActive = $snap
                Save-GenAITask -Task $snap
                Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'step-edited'; user = $env:USERNAME; index = $targetIdx; status = $newStepStatus }
                Write-GenAIOutput -Text ("`n• Step " + $n + " ('" + [string]$target.Description + "') is now " + $newStepStatus + ".`n") -Color 'Cyan'
                return
            }
            Write-GenAIOutput -Text "`n• Usage: /task step add <description> | rm <n> | skip <n> | done <n> | reset <n>`n" -Color 'Yellow'
            return
        }
        { $_ -in @('pause', 'resume', 'done', 'abandon') } {
            if (-not $script:genAITaskActive -and $sub -eq 'resume') {
                # Cold-start fallback: nothing restores the active task at launch, and the startup nudge
                # points here - so a bare /task resume reattaches the most-recently-used NON-terminal task
                # (the same selection the nudge uses) and then activates it through the normal resume flow
                # below (single-active + auto-pause note apply exactly as usual).
                $mru = Get-GenAIResumeCandidateTask
                if (-not $mru) { Write-GenAIOutput -Text "`n• No task to resume - /task list to see tasks, /task new <name> to start one.`n" -Color 'Yellow'; return }
                $script:genAITaskActive = Import-GenAITask -Name ([string]$mru.Name)
                if (-not $script:genAITaskActive) { Write-GenAIOutput -Text "`n• No task to resume - /task list to see tasks, /task new <name> to start one.`n" -Color 'Yellow'; return }
            }
            if (-not $script:genAITaskActive) { Write-GenAIOutput -Text "`n• No active task.`n" -Color 'Yellow'; return }
            if ($sub -eq 'pause' -and (Test-GenAITaskTerminal -Task $script:genAITaskActive)) {
                Write-GenAIOutput -Text (Format-GenAITaskTerminalRefusal -Task $script:genAITaskActive) -Color 'Yellow'
                return
            }
            $newStatus = switch ($sub) { 'pause' { 'paused' } 'resume' { 'active' } 'done' { 'done' } 'abandon' { 'abandoned' } }
            $now = (Get-Date).ToString('o')
            $autoPaused = @()
            if ($sub -eq 'resume') { $autoPaused = @(Suspend-GenAIOtherActiveTask -ExceptName ([string]$script:genAITaskActive.Name) -Now $now) }
            $snap = Set-GenAITaskState -Task $script:genAITaskActive -Status $newStatus -Now $now
            $script:genAITaskActive = $snap
            Save-GenAITask -Task $snap
            Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = $sub; user = $env:USERNAME; status = $newStatus }
            Write-GenAIOutput -Text ("`n• Task '" + [string]$snap.Name + "' is now " + $newStatus + "." + (Format-GenAITaskAutoPauseNote -Names $autoPaused) + "`n") -Color 'Cyan'
            return
        }
        'rm' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-GenAIOutput -Text "`n• Usage: /task rm <name>`n" -Color 'Yellow'; return }
            $rec = Import-GenAITask -Name $name
            if (-not $rec) { Write-GenAIOutput -Text ("`n• No task named '" + $name + "'.`n") -Color 'Yellow'; return }
            $ans = (Read-GenAIPrompt -Prompt ("Remove task '" + $name + "'? (y/N)")).Trim()
            if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n• Cancelled.`n" -Color 'DarkGray'; return }
            # The directory Import-GenAITask just read the record from, legacy spelling included -
            # otherwise /task rm would report success and leave the task and its audit log on disk.
            $dir = Resolve-GenAISafeNamePath -Root (Get-GenAITaskPath) -Name $name -Kind task
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
            if ($activeName -eq [string]$rec.Name) { $script:genAITaskActive = $null }
            if ($script:genAIVerifyConfirmedTasks) { $script:genAIVerifyConfirmedTasks.Remove([string]$rec.Name) }
            Write-GenAIOutput -Text ("`n• Removed task '" + $name + "'.`n") -Color 'Cyan'
            return
        }
        'plan' { Invoke-GenAITaskPlan; return }
        'run' {
            if (Test-GenAITaskTerminal -Task $script:genAITaskActive) {
                Write-GenAIOutput -Text (Format-GenAITaskTerminalRefusal -Task $script:genAITaskActive) -Color 'Yellow'
                return
            }
            $rarg = ($rest.Trim()).ToLower()
            if ($rarg -eq 'all') { Invoke-GenAITaskRunAll -Max 0; return }
            if ($rarg -match '^\d+$') {
                $rn = 0
                if ((-not [int]::TryParse($rarg, [ref]$rn)) -or $rn -lt 1) { Write-GenAIOutput -Text "`n• Give a step count between 1 and 2147483647, or 'all'.`n" -Color 'Yellow'; return }
                Invoke-GenAITaskRunAll -Max $rn; return
            }
            if (-not [string]::IsNullOrWhiteSpace($rarg)) { Write-GenAIOutput -Text ("`n• Unknown /task run argument '" + $rarg + "'. Usage: /task run [all|<n>] - the next step, all remaining, or up to <n> steps.`n") -Color 'Yellow'; return }
            [void](Invoke-GenAITaskStep); return
        }
        'verify' {
            $arg = ($rest.Trim()).ToLower()
            if ($arg -in @('enable', 'disable')) {
                if (-not $script:genAITaskActive) { Write-GenAIOutput -Text "`n• No active task.`n" -Color 'Yellow'; return }
                $now = (Get-Date).ToString('o')
                $val = ($arg -eq 'enable')
                $snap = Set-GenAITaskState -Task $script:genAITaskActive -Now $now
                $snap.VerifyEnabled = $val
                $script:genAITaskActive = $snap
                Save-GenAITask -Task $snap
                Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = $(if ($val) { 'verify-enabled' } else { 'verify-disabled' }); user = $env:USERNAME }
                Write-GenAIOutput -Text ("`n• Verify execution " + $(if ($val) { 'ENABLED' } else { 'disabled' }) + " for task '" + [string]$snap.Name + "'" + $(if ($val) { ' (still needs $env:POWERGENAI_ENABLE_VERIFY + a per-task confirm)' } else { '' }) + ".`n") -Color $(if ($val) { 'Yellow' } else { 'DarkGray' })
                return
            }
            if (-not [string]::IsNullOrWhiteSpace($arg)) { Write-GenAIOutput -Text ("`n• Unknown /task verify argument '" + $arg + "'. Usage: /task verify [enable|disable]  (bare /task verify runs it).`n") -Color 'Yellow'; return }
            [void](Invoke-GenAITaskVerify); return
        }
        default { Write-GenAIOutput -Text ("`n• Unknown /task subcommand '" + $sub + "'. Usage: /task [list|new|plan|run|verify|switch|show|edit|step|pause|resume|done|abandon|rm|panel]`n") -Color 'Yellow'; return }
    }
}

function Test-GenAITaskTerminal {
    <#
    .SYNOPSIS
        True when a task record is in a terminal (done/abandoned) status. Null-safe.
    .DESCRIPTION
        Pure predicate used by the /task action guards: a terminal task is view-only until /task resume,
        so run/plan/pause/verify refuse on it. Returns $false for a $null task.
    .PARAMETER Task
        The task record (or $null).
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Pure; no IO, no execution.
    #>
    [CmdletBinding()]
    param($Task)
    return ($Task -and ([string]$Task.Status -in @('done', 'abandoned')))
}

function Format-GenAITaskTerminalRefusal {
    <#
    .SYNOPSIS
        Formats the "task is terminal - /task resume to reopen" refusal line for a terminal task. Pure.
    .DESCRIPTION
        Returns the exact refusal string the /task action guards emit when the active/target task is
        terminal (done/abandoned): a leading+trailing newline, the task name, its status, and the reopen
        hint. Centralizes the message so every guard stays byte-identical.
    .PARAMETER Task
        The terminal task record (whose Name/Status are surfaced).
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Pure; no IO, no execution.
    #>
    [CmdletBinding()]
    param($Task)
    return ("`n• Task '" + [string]$Task.Name + "' is " + [string]$Task.Status + " - /task resume to reopen it, or /task new.`n")
}

function Format-GenAITaskAutoPauseNote {
    <#
    .SYNOPSIS
        Formats the " (auto-paused '<name>'[, '<name>'])" suffix for an activation message. Pure.
    .DESCRIPTION
        Given the names Suspend-GenAIOtherActiveTask reported, returns a message suffix naming them, or
        '' when nothing was paused. Lets the new/switch/resume activation lines surface what was demoted.
    .PARAMETER Names
        The auto-paused task names (may be empty/$null).
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Pure; no IO, no execution.
    #>
    [CmdletBinding()]
    param($Names)
    $arr = @($Names | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($arr.Count -eq 0) { return '' }
    return (" (auto-paused '" + ($arr -join "', '") + "')")
}

function Switch-GenAITaskTo {
    <#
    .SYNOPSIS
        Selects the given task as the active task ($script:genAITaskActive); enforces single-active.
    .DESCRIPTION
        Single-active semantics. A NON-terminal target (new/paused/active) becomes the sole active task
        and every OTHER task stored as active is demoted to paused (audited 'auto-paused'); a TERMINAL
        target (done/abandoned) is selected for viewing only - its status is kept and the currently
        active task is left undisturbed. Pure-copy via Set-GenAITaskState (never mutates the input).
        Bumps LastUsed; saves. Does NOT change the host cwd or the active session. RETURNS the [string[]]
        names it auto-paused (empty for a terminal target or when nothing was demoted).
    .PARAMETER Task
        The target task record.
    .EXAMPLE
        Switch-GenAITaskTo -Task $rec
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. No code execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets in-memory active-task state and persists task records; no code execution.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $now = (Get-Date).ToString('o')
    $terminal = ([string]$Task.Status -in @('done', 'abandoned'))
    $pausedNames = @()
    if (-not $terminal) {
        $pausedNames = @(Suspend-GenAIOtherActiveTask -ExceptName ([string]$Task.Name) -Now $now)
        $snap = Set-GenAITaskState -Task $Task -Status 'active' -Now $now
    } else {
        $snap = Set-GenAITaskState -Task $Task -Now $now
    }
    $script:genAITaskActive = $snap
    Save-GenAITask -Task $snap
    return $pausedNames
}

function Invoke-GenAITaskPlan {
    <#
    .SYNOPSIS
        Generates, gates, and stores an ordered plan for the active task (the /task plan action).
    .DESCRIPTION
        Reads $script:genAITaskActive's Goal + working-dir file tree, asks the model (via the provider
        choke point Invoke-GenAIBuildCall) for an ordered step list, shows it, and on approval writes the
        steps into the task's Steps (all 'pending'). approve (y) / regenerate-with-feedback (r) / cancel.
        Generates plan TEXT only - it executes nothing.
    .EXAMPLE
        Invoke-GenAITaskPlan
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Model call only; no execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user task record; no code execution.')]
    [CmdletBinding()]
    param()
    $active = $script:genAITaskActive
    if (-not $active) { Write-GenAIOutput -Text "`n• No active task. /task new <name> or /task switch <name> first.`n" -Color 'Yellow'; return }
    if (Test-GenAITaskTerminal -Task $active) {
        Write-GenAIOutput -Text (Format-GenAITaskTerminalRefusal -Task $active) -Color 'Yellow'
        return
    }
    if ([string]::IsNullOrWhiteSpace([string]$active.Goal)) { Write-GenAIOutput -Text "`n• The active task has no goal to plan.`n" -Color 'Yellow'; return }
    if (@($active.Steps).Count -gt 0) {
        $ow = (Read-GenAIPrompt -Prompt ("Task '" + [string]$active.Name + "' already has " + @($active.Steps).Count + " step(s). Replace them? (y/N)")).Trim()
        if ($ow -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n• Keeping the existing plan.`n" -Color 'DarkGray'; return }
    }

    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-GenAIOutput -Text ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -Color 'Yellow'
        return
    }

    $tree = @(Get-GenAIGitWorkingFile -RepoPath ([string]$active.WorkingDir))
    if ($tree.Count -gt 300) { $tree = $tree[0..299] }
    $treeStr = (@($tree) -join "`n")
    $jsonMode = [bool](Test-GenAIJsonModeSupport)
    $model = if ([string]$active.Model) { [string]$active.Model } elseif ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    $feedback = ''

    while ($true) {
        $msgs = Build-GenAITaskPlanMessages -Goal ([string]$active.Goal) -RepoTree $treeStr -JsonMode $jsonMode -Feedback $feedback
        $spinner = $null
        $spinRow = 0
        if ($script:genAITuiState) { $spinRow = Get-GenAITuiStatusRow -State $script:genAITuiState; $spinner = Start-GenAISpinner -Row $spinRow -Col 3 -MaxLen ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))) }
        $text = $null
        try {
            $text = Invoke-GenAIBuildCall -Messages $msgs -Model $model -Temperature 0.2 -MaxTokens 4000
        } catch {
            if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))) }
            Write-GenAIOutput -Text ("`n• Plan generation failed: " + $_.Exception.Message + "`n") -Color 'Red'
            $retry = (Read-GenAIPrompt -Prompt 'Try again? (y/N)').Trim()
            if ($retry -match '^(y|yes)$') { $feedback = ''; continue } else { return }
        }
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))) }

        $steps = @(ConvertFrom-GenAITaskPlanResponse -Text ([string]$text))
        if ($steps.Count -eq 0) {
            Write-GenAIOutput -Text "`n• The model returned no usable steps.`n" -Color 'Yellow'
            $again = (Read-GenAIPrompt -Prompt 'Regenerate? (y/N)').Trim()
            if ($again -match '^(y|yes)$') { $feedback = ''; continue } else { return }
        }

        Write-GenAIOutput -Text ("`nProposed plan (" + $steps.Count + " step(s)):") -Color 'Cyan'
        for ($i = 0; $i -lt $steps.Count; $i++) { Write-GenAIOutput -Text ("  " + ($i + 1).ToString().PadRight(3) + [string]$steps[$i]) -Color 'Gray' }
        $ans = (Read-GenAIPrompt -Prompt 'Approve this plan? (y save / r regenerate / N cancel)').Trim().ToLower()
        if ($ans -in @('y', 'yes')) {
            $stepRecs = @()
            for ($i = 0; $i -lt $steps.Count; $i++) { $stepRecs += @{ Index = $i; Description = [string]$steps[$i]; Status = 'pending'; Result = '' } }
            $now = (Get-Date).ToString('o')
            $snap = Set-GenAITaskState -Task $active -Steps $stepRecs -Now $now
            $script:genAITaskActive = $snap
            Save-GenAITask -Task $snap
            Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'planned'; user = $env:USERNAME; stepCount = $steps.Count }
            Write-GenAIOutput -Text ("`n• Saved a " + $steps.Count + "-step plan to task '" + [string]$snap.Name + "'.`n") -Color 'Cyan'
            return
        } elseif ($ans -eq 'r') {
            $feedback = (Read-GenAIPrompt -Prompt 'What should change?').Trim()
            continue
        } else {
            Write-GenAIOutput -Text "`n• Cancelled; the plan was not saved.`n" -Color 'DarkGray'
            return
        }
    }
}

function Invoke-GenAITaskStep {
    <#
    .SYNOPSIS
        Runs the active task's next actionable step through the gated /apply pipeline; returns an outcome.
    .DESCRIPTION
        Selects the first step whose Status is not done/skipped, composes an instruction from the task Goal +
        already-done steps + this step, asks the model (via Invoke-GenAIBuildCall) for a change-set against
        the task's WorkingDir, shows an advisory critique + a PS-syntax gate + a per-file diff, and on your
        confirm writes the files and marks the step done (y) / skipped (s) / leaves it pending (N). Then, ONLY
        when the approved-execution gates all hold, runs the human-fixed VerifyCommand via Invoke-GenAITaskVerify;
        otherwise nothing is run. AI/model output is only ever written as gated files - never executed.
        RETURNS a [string] outcome: 'applied' / 'skipped' / 'declined' / 'failed' / 'paused' / 'none' (for the run driver).
    .PARAMETER Quiet
        Suppresses the pre-diff step header and the "Next: /task run" hints (used by /task run all).
    .EXAMPLE
        Invoke-GenAITaskStep
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Writes are human-gated; the only thing ever executed is the
        human-fixed VerifyCommand (behind the approved-execution gates), never AI/model output.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user task record + human-gated file changes; the only execution is the flagged/gated human-fixed VerifyCommand (never AI/model output).')]
    [CmdletBinding()]
    param([switch]$Quiet)
    $active = $script:genAITaskActive
    if (-not $active) { Write-GenAIOutput -Text "`n• No active task. /task new <name> or /task switch <name> first.`n" -Color 'Yellow'; return 'none' }
    if (@($active.Steps).Count -eq 0) { Write-GenAIOutput -Text "`n• The active task has no steps yet. Run /task plan first.`n" -Color 'Yellow'; return 'none' }
    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-GenAIOutput -Text ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -Color 'Yellow'
        return 'none'
    }
    $step = Get-GenAINextTaskStep -Task $active
    if (-not $step) { Write-GenAIOutput -Text "`n• All steps are done or skipped - nothing to run.`n" -Color 'Cyan'; return 'none' }

    $stepIdx = [int]$step.Index
    $stepNum = $stepIdx + 1
    $total = @($active.Steps).Count
    $model = if ([string]$active.Model) { [string]$active.Model } elseif ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    $work = [string]$active.WorkingDir

    $done = @($active.Steps | Where-Object { [string]$_.Status -eq 'done' } | Sort-Object { [int]$_.Index })
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('Overall task goal: ' + [string]$active.Goal)
    if ($done.Count -gt 0) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('Already completed steps:')
        foreach ($d in $done) { [void]$sb.AppendLine('- ' + [string]$d.Description) }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Implement THIS step now: ' + [string]$step.Description)
    $instruction = $sb.ToString()

    $spinner = $null; $spinRow = 0
    if ($script:genAITuiState) { $spinRow = Get-GenAITuiStatusRow -State $script:genAITuiState; $spinner = Start-GenAISpinner -Row $spinRow -Col 3 -MaxLen ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))) }
    $changes = $null
    try {
        $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction $instruction
        $messages = Build-GenAIApplyMessages -Instruction $instruction -Context $ctx
        $resp = Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 4000
        $changes = @(ConvertFrom-GenAIApplyResponse -Text ([string]$resp))
    } catch {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))) }
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'failed' -AuditEvent 'step-failed' -AuditExtra @{ error = $_.Exception.Message }
        Write-GenAIOutput -Text ("`n" + [char]0x2717 + " Step " + $stepNum + " generation failed: " + $_.Exception.Message + "  (marked failed; /task run to retry)`n") -Color 'Red'
        return 'failed'
    }
    if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))) }

    if ($changes.Count -eq 0) {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'failed' -AuditEvent 'step-failed' -AuditExtra @{ error = 'no changes produced' }
        Write-GenAIOutput -Text ("`n" + [char]0x2717 + " Step " + $stepNum + ": the model produced no file changes (marked failed; /task run to retry).`n") -Color 'Yellow'
        return 'failed'
    }

    $crit = Get-GenAIApplyCritique -Changes $changes
    if ($crit) { Write-GenAIOutput -Text "`nCritique:" -Color 'Cyan'; Write-GenAIOutput -Text $crit -Color 'Gray' }

    $gateFail = [System.Collections.Generic.List[string]]::new()
    foreach ($c in $changes) {
        $g = Test-GenAIApplyPowerShell -Path $c.Path -Content $c.Content
        if (-not $g.Ok) { $gateFail.Add("$($c.Path): $(@($g.Errors) -join '; ')") }
    }
    if ($gateFail.Count -gt 0) {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'failed' -AuditEvent 'step-failed' -AuditExtra @{ error = 'ps-syntax-gate' }
        Write-GenAIOutput -Text ("`n" + [char]0x2717 + " Aborted - PowerShell syntax errors (step marked failed; /task run to retry):") -Color 'Red'
        foreach ($e in $gateFail) { Write-GenAIOutput -Text ('  ' + $e) -Color 'Red' }
        return 'failed'
    }

    if (-not $Quiet) { Write-GenAIOutput -Text ("`nStep " + $stepNum + ' of ' + $total + ': ' + [string]$step.Description) -Color 'Cyan' }
    foreach ($c in $changes) {
        $abs = Join-Path $work (ConvertTo-GenAINativePath $c.Path)
        $oldLines = if (Test-Path -LiteralPath $abs) { ([System.IO.File]::ReadAllText($abs) -replace "`r`n", "`n") -split "`n" } else { @() }
        $newLines = if ([string]::IsNullOrEmpty([string]$c.Content)) { @() } else { ([string]$c.Content -replace "`r`n", "`n") -split "`n" }
        Write-GenAIOutput -Text ("`n--- " + $c.Path) -Color 'Cyan'
        foreach ($ln in (Format-GenAIGitDiffLine -DiffText ((Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"))) {
            Write-GenAIOutput -Text $ln.Text -Color $ln.Color
        }
    }

    $isRepo = (Test-GenAIGitRepo -RepoPath $work).IsRepo
    if (-not $isRepo) { Write-GenAIOutput -Text "`n• Note: the working dir is not a git repo - applying has no automatic undo." -Color 'DarkYellow' }

    $descShort = [string]$step.Description
    if ($descShort.Length -gt 40) { $descShort = $descShort.Substring(0, 39) + [char]0x2026 }
    $ans = (Read-GenAIPrompt -Prompt ('Apply ' + $changes.Count + ' file change(s) for step ' + $stepNum + " '" + $descShort + "'? (y apply / s skip / N stop)")).Trim().ToLower()
    if ($ans -in @('y', 'yes')) {
        $outcome = 'applied'
        try {
            $existedBefore = @{}
            foreach ($c in @($changes)) { $existedBefore[[string]$c.Path] = (Test-Path -LiteralPath (Join-Path $work (ConvertTo-GenAINativePath [string]$c.Path))) }
            $written = @(Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes)
            foreach ($p in @($written)) {
                $chg = @($changes | Where-Object { [string]$_.Path -eq [string]$p })[0]
                $lineCount = if ($chg) { @(((([string]$chg.Content) -replace "`r`n", "`n")) -split "`n").Count } else { 0 }
                Write-GenAIOutput -Text (Format-GenAIWriteAnnounce -Path ([string]$p) -Existed ([bool]$existedBefore[[string]$p]) -Lines $lineCount) -Color 'Green'
            }
            Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'done' -Result ('applied: ' + (@($written) -join ', ')) -AuditEvent 'step-applied' -AuditExtra @{ paths = @($written) }
            Write-GenAIOutput -Text ("`n" + [char]0x2713 + " Applied step " + $stepNum + ' (' + $written.Count + ' file(s)).') -Color 'Green'
            if ($isRepo) {
                $c2 = (Read-GenAIPrompt -Prompt 'Commit now? (y / N / type a message)').Trim()
                if ($c2 -notmatch '^(n|no|)$') {
                    $msg = if ($c2 -match '^(y|yes)$') { 'task ' + [string]$active.Name + ' step ' + $stepNum + ': ' + [string]$step.Description } else { $c2 }
                    $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
                    [void](Add-GenAIGitFile -RepoPath $work -Path $written)
                    $id = New-GenAIGitCommit -RepoPath $work -Message $msg -Name $name -Email "$name@localhost"
                    Write-GenAIOutput -Text ("`n• Committed " + $id.Substring(0, 7) + ': ' + $msg) -Color 'Green'
                }
            }
            if ((Test-GenAIVerifyGate -Task $script:genAITaskActive).Allowed) {
                switch ([string](Invoke-GenAITaskVerify -Step $step)) {
                    'fail' { $outcome = 'failed' }
                    'declined' { $outcome = 'paused' }
                }
            }
            if (-not $Quiet) { Write-GenAIOutput -Text "`n• Next: /task run  (or /task show to review).`n" -Color 'DarkGray' }
        } catch {
            Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'step-error'; user = $env:USERNAME; step = $stepIdx; error = $_.Exception.Message }
            Write-GenAIOutput -Text ("`n" + [char]0x2717 + " Step " + $stepNum + " errored during apply/commit: " + $_.Exception.Message + "  (/task show to review; /task run to retry)`n") -Color 'Red'
            $outcome = 'failed'
        }
        return $outcome
    } elseif ($ans -eq 's') {
        Set-GenAITaskStepOutcome -Active $active -Index $stepIdx -Status 'skipped' -AuditEvent 'step-skipped'
        Write-GenAIOutput -Text ("`n" + [char]0x2013 + " Skipped step " + $stepNum + "." + $(if (-not $Quiet) { ' Next: /task run.' } else { '' }) + "`n") -Color 'Yellow'
        return 'skipped'
    } else {
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'step-declined'; user = $env:USERNAME; step = $stepIdx }
        Write-GenAIOutput -Text ("`n" + [char]0x25A0 + " Stopped; step " + $stepNum + " left pending. /task run to retry.`n") -Color 'DarkGray'
        return 'declined'
    }
}

function Set-GenAITaskStepOutcome {
    <#
    .SYNOPSIS
        Persists a single step's new status/result on the active task and audits it (helper for /task run).
    .DESCRIPTION
        Applies Set-GenAITaskStepStatus to the active task's Steps, snapshots via Set-GenAITaskState,
        reassigns $script:genAITaskActive, saves, and appends a task audit record. No code execution.
    .PARAMETER Active
        The active task record.
    .PARAMETER Index
        The step Index to update.
    .PARAMETER Status
        The new step status.
    .PARAMETER Result
        Optional step Result.
    .PARAMETER AuditEvent
        The audit event name (e.g. step-applied).
    .PARAMETER AuditExtra
        Optional extra keys merged into the audit record.
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Persists a record + audit line; no execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Persists a per-user task record + audit line; no code execution.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Active,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Result,
        [Parameter(Mandatory = $true)][string]$AuditEvent,
        [hashtable]$AuditExtra
    )
    $now = (Get-Date).ToString('o')
    $steps = if ($PSBoundParameters.ContainsKey('Result')) {
        Set-GenAITaskStepStatus -Steps @($Active.Steps) -Index $Index -Status $Status -Result $Result
    } else {
        Set-GenAITaskStepStatus -Steps @($Active.Steps) -Index $Index -Status $Status
    }
    $snap = Set-GenAITaskState -Task $Active -Steps $steps -Now $now
    $script:genAITaskActive = $snap
    Save-GenAITask -Task $snap
    $record = @{ time = $now; event = $AuditEvent; user = $env:USERNAME; step = $Index }
    if ($AuditExtra) { foreach ($k in $AuditExtra.Keys) { $record[$k] = $AuditExtra[$k] } }
    Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record $record
}

function Invoke-GenAITaskVerify {
    <#
    .SYNOPSIS
        Runs the active task's human-fixed VerifyCommand and, on failure, drives a capped gated fix loop.
    .DESCRIPTION
        The APPROVED-EXECUTION action. Only runs when Test-GenAIVerifyGate allows (env flag + per-task
        VerifyEnabled + non-empty command) AND a per-task typed 'run' confirmation is given. Runs the
        command via Invoke-GenAIVerifyCommand (isolated child pwsh); on PASS audits verify-pass. Returns a
        string result: pass / fail / declined (session confirm declined) / blocked (a gate is off) / noactive.
        On FAIL, up to POWERGENAI_VERIFY_MAX_ROUNDS (default 3) rounds: build a fix instruction from
        the redacted+truncated output -> Invoke-GenAIApplyFromInstruction (gated write) -> re-verify. Stops
        on pass, cap, or a non-applied round; on stop/exhaust marks -Step failed (if given). The AI never
        authors or runs a command; the VerifyCommand is the only thing executed.
    .PARAMETER Step
        The step just applied (from /task run); marked failed on exhaustion/stop. Omitted for standalone /task verify.
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Executes ONLY the human-fixed VerifyCommand.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Runs the human-fixed verify command (flagged/gated/audited) and persists task state; no AI/model output is executed.')]
    [CmdletBinding()]
    param([hashtable]$Step)
    $active = $script:genAITaskActive
    if (-not $active) { Write-GenAIOutput -Text "`n• No active task.`n" -Color 'Yellow'; return 'noactive' }
    if (Test-GenAITaskTerminal -Task $active) {
        Write-GenAIOutput -Text (Format-GenAITaskTerminalRefusal -Task $active) -Color 'Yellow'
        return 'blocked'
    }

    $gate = Test-GenAIVerifyGate -Task $active
    if (-not $gate.Allowed) {
        $why = switch ($gate.Reason) {
            'env'   { 'verify execution is OFF ($env:POWERGENAI_ENABLE_VERIFY is not set)' }
            'task'  { "this task is not verify-enabled (use /task verify enable)" }
            'nocmd' { 'this task has no verify command' }
            default { 'verify is not available' }
        }
        Write-GenAIOutput -Text ("`n• Cannot run verify: " + $why + ".`n") -Color 'Yellow'
        return 'blocked'
    }

    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-GenAIOutput -Text ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -Color 'Yellow'
        return 'blocked'
    }

    if (-not $script:genAIVerifyConfirmedTasks) { $script:genAIVerifyConfirmedTasks = @{} }
    $taskKey = [string]$active.Name
    if (-not $script:genAIVerifyConfirmedTasks[$taskKey]) {
        Write-GenAIOutput -Text ("`n⚠ Execution is enabled for task '" + [string]$active.Name + "'.") -Color 'Yellow'
        Write-GenAIOutput -Text ('  Verify command: ' + [string]$active.VerifyCommand) -Color 'Gray'
        $c = (Read-GenAIPrompt -Prompt ("This RUNS a real command in " + [string]$active.WorkingDir + ". Type 'run' to confirm")).Trim()
        if ($c -ne 'run') { Write-GenAIOutput -Text "`n• Verify not confirmed; nothing was run.`n" -Color 'DarkGray'; return 'declined' }
        $script:genAIVerifyConfirmedTasks[$taskKey] = $true
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-confirmed'; user = $env:USERNAME }
    }

    $max = if ($env:POWERGENAI_VERIFY_MAX_ROUNDS -match '^\d+$') { [int]$env:POWERGENAI_VERIFY_MAX_ROUNDS } else { 3 }
    $model = if ([string]$active.Model) { [string]$active.Model } elseif ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
    $work = [string]$active.WorkingDir

    $res = Invoke-GenAIVerifyCommand -Command ([string]$active.VerifyCommand) -WorkingDir $work
    $redacted = [string](Protect-GenAISensitiveText -Text ([string]$res.Output))
    Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-run'; user = $env:USERNAME; command = [string]$active.VerifyCommand; exitCode = [int]$res.ExitCode; passed = [bool]$res.Passed; timedOut = [bool]$res.TimedOut }
    $tail = ((($redacted -split "`n") | Select-Object -Last 30) -join "`n")
    if ($tail.Trim()) { Write-GenAIOutput -Text "`n--- verify output (tail) ---" -Color 'DarkGray'; Write-GenAIOutput -Text $tail -Color 'Gray' }

    if ($res.Passed) {
        Write-GenAIOutput -Text "`n• Verify PASSED.`n" -Color 'Green'
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-pass'; user = $env:USERNAME }
        return 'pass'
    }
    Write-GenAIOutput -Text ("`n• Verify FAILED (exit " + [int]$res.ExitCode + $(if ($res.TimedOut) { ', timed out' } else { '' }) + ").") -Color 'Red'

    $round = 0
    while ($round -lt $max) {
        $round++
        $out = $redacted
        $lines = $out -split "`n"; if ($lines.Count -gt 200) { $out = (($lines[-200..-1]) -join "`n") }
        if ($out.Length -gt 8000) { $out = $out.Substring($out.Length - 8000) }
        $stepDesc = if ($Step) { [string]$Step.Description } else { 'the most recent change' }
        $instruction = Build-GenAIVerifyFixInstruction -Goal ([string]$active.Goal) -StepDescription $stepDesc -VerifyCommand ([string]$active.VerifyCommand) -VerifyOutput $out
        Write-GenAIOutput -Text ("`n• Drafting a fix (round " + $round + ' of ' + $max + ')...') -Color 'Cyan'
        $r = Invoke-GenAIApplyFromInstruction -Instruction $instruction -WorkingDir $work -Model $model -PromptLabel ('Apply fix (round ' + $round + '/' + $max + ') -')
        if ([string]$r.Outcome -ne 'applied') {
            Write-GenAIOutput -Text ("`n• Fix not applied (" + [string]$r.Outcome + "); stopping the verify loop.`n") -Color 'DarkGray'
            break
        }
        $res = Invoke-GenAIVerifyCommand -Command ([string]$active.VerifyCommand) -WorkingDir $work
        $redacted = [string](Protect-GenAISensitiveText -Text ([string]$res.Output))
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-run'; user = $env:USERNAME; command = [string]$active.VerifyCommand; exitCode = [int]$res.ExitCode; passed = [bool]$res.Passed; timedOut = [bool]$res.TimedOut }
        if ($res.Passed) {
            Write-GenAIOutput -Text "`n• Verify PASSED after the fix.`n" -Color 'Green'
            Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-pass'; user = $env:USERNAME }
            return 'pass'
        }
        Write-GenAIOutput -Text ("`n• Verify still FAILED (exit " + [int]$res.ExitCode + ").") -Color 'Red'
    }

    $resultTail = ((($redacted -split "`n") | Select-Object -Last 30) -join "`n")
    if ($resultTail.Length -gt 2000) { $resultTail = $resultTail.Substring($resultTail.Length - 2000) }
    if ($Step) {
        Set-GenAITaskStepOutcome -Active $script:genAITaskActive -Index ([int]$Step.Index) -Status 'failed' -Result ('verify failing (exit ' + [int]$res.ExitCode + '): ' + $resultTail) -AuditEvent 'verify-exhausted' -AuditExtra @{ exitCode = [int]$res.ExitCode }
    } else {
        Add-GenAITaskAuditRecord -Name ([string]$active.Name) -Record @{ time = (Get-Date).ToString('o'); event = 'verify-exhausted'; user = $env:USERNAME; exitCode = [int]$res.ExitCode }
    }
    Write-GenAIOutput -Text ("`n• Verify did not pass. The step is marked failed - review, then /task run to retry.`n") -Color 'Yellow'
    return 'fail'
}

function Invoke-GenAITaskRunAll {
    <#
    .SYNOPSIS
        Drives the active task's steps to completion (or up to -Max), gating every apply (the /task run all action).
    .DESCRIPTION
        Guided autopilot: loops the existing per-step runner (Invoke-GenAITaskStep -Quiet), advancing on an
        'applied'/'skipped' outcome and STOPPING on 'declined'/'failed'/'none'. -Max 0 = all pending steps;
        -Max n = up to n. Prints per-step progress + a summary. Auto-APPROVES nothing - every apply is still
        your y and verify stays behind its gates; the durable step store means re-running resumes.
    .PARAMETER Max
        0 = run all pending steps; n >= 1 = run up to n steps then stop.
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. No new execution; drives the gated step runner.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Drives the human-gated step runner; auto-approves nothing and adds no execution of its own.')]
    [CmdletBinding()]
    param([int]$Max = 0)
    $active = $script:genAITaskActive
    if (-not $active) { Write-GenAIOutput -Text "`n• No active task. /task new <name> or /task switch <name> first.`n" -Color 'Yellow'; return }
    if (@($active.Steps).Count -eq 0) { Write-GenAIOutput -Text "`n• The active task has no steps yet. Run /task plan first.`n" -Color 'Yellow'; return }
    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-GenAIOutput -Text ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -Color 'Yellow'
        return
    }
    $total = @($active.Steps).Count
    $done = 0; $stopReason = 'complete'; $stopStep = 0
    while ($true) {
        $next = Get-GenAINextTaskStep -Task $script:genAITaskActive
        if (-not $next) { $stopReason = 'complete'; break }
        if ($Max -gt 0 -and $done -ge $Max) { $stopReason = 'max'; break }
        $stopStep = [int]$next.Index + 1
        Write-GenAIOutput -Text ("`n" + (Format-GenAITaskRunProgress -Kind 'step' -StepNumber $stopStep -Total $total -Description ([string]$next.Description))) -Color 'Cyan'
        $outcome = [string](Invoke-GenAITaskStep -Quiet)
        if ($outcome -in @('applied', 'skipped')) { $done++; continue }
        $stopReason = $outcome
        break
    }
    $color = if ($stopReason -eq 'complete') { 'Green' } else { 'Yellow' }
    Write-GenAIOutput -Text ("`n" + (Format-GenAITaskRunProgress -Kind 'summary' -Done $done -StopReason $stopReason -StopStep $stopStep) + "`n") -Color $color
}

Register-GenAISlashCommand -Name 'task' -Description 'Manage orchestrator tasks (/task list|new|plan|run|verify|switch|show|edit|step|pause|resume|done|abandon|rm|panel)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAITask -CommandInput $CommandInput
}
