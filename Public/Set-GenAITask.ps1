function Set-GenAITask {
    <#
    .SYNOPSIS
        Creates and manages orchestrator tasks (the /task command).
    .DESCRIPTION
        Subcommands: (none)/list, new <name>, plan, show [name], switch <name>, pause, resume, done,
        abandon, rm <name>. Tasks persist under %APPDATA%\PowerGenAI\Tasks and bind a goal + working dir +
        verify command. The active task is $script:genAITaskActive. Only /task plan calls the model (to
        propose steps); nothing here executes code - the verify command is stored only.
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
            if ($list.Count -eq 0) { Write-Host "`n• No tasks yet. /task new <name> creates one.`n" -ForegroundColor Yellow; return }
            Write-Host "`nTasks:" -ForegroundColor Cyan
            foreach ($t in $list) {
                $mark = if ([string]$t.Name -eq $activeName) { '* ' } else { '  ' }
                $goal = [string]$t.Goal; if ($goal.Length -gt 50) { $goal = $goal.Substring(0, 47) + '...' }
                Write-Host ("  " + $mark + ('[' + [string]$t.Status + '] ').PadRight(12) + [string]$t.Name + "   " + $goal) -ForegroundColor Gray
            }
            Write-Host "  /task new <name> | plan | switch <name> | show [name] | pause | resume | done | abandon | rm <name>`n" -ForegroundColor DarkGray
            return
        }
        'new' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /task new <name>`n" -ForegroundColor Yellow; return }
            if (Import-GenAITask -Name $name) { Write-Host ("`n• A task named '" + $name + "' already exists. Use /task switch " + $name + ".`n") -ForegroundColor Yellow; return }
            $goal = (Read-GenAIPrompt -Prompt 'Goal for this task').Trim()
            if ([string]::IsNullOrWhiteSpace($goal)) { Write-Host "`n• Cancelled: a goal is required.`n" -ForegroundColor Yellow; return }
            $dirDefault = if ($script:genAISessionWorkingDir) { [string]$script:genAISessionWorkingDir } else { (Get-Location).Path }
            $dirIn = (Read-GenAIPrompt -Prompt ('Working dir [' + $dirDefault + ']')).Trim().Trim('"')
            $dir = if ([string]::IsNullOrWhiteSpace($dirIn)) { $dirDefault } else { $dirIn }
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Write-Host ("`n• Not a directory: " + $dir + "`n") -ForegroundColor Yellow; return }
            $verify = (Read-GenAIPrompt -Prompt 'Verify command (optional, blank to skip)').Trim()
            $now = (Get-Date).ToString('o')
            $model = if ($script:genAIActiveModel) { [string]$script:genAIActiveModel } else { (Get-GenAIDefaultModel) }
            $role = [string]$(if ($script:genAIActiveRole) { $script:genAIActiveRole.Name })
            $prov = [string]$(if ($script:genAIProvider) { $script:genAIProvider.Name })
            $rec = New-GenAITaskRecord -Name $name -Goal $goal -WorkingDir ((Resolve-Path -LiteralPath $dir).Path) -VerifyCommand $verify -Model $model -Provider $prov -Role $role -Now $now
            Switch-GenAITaskTo -Task $rec
            Add-GenAITaskAuditRecord -Name $name -Record @{ time = $now; event = 'created'; user = $env:USERNAME; goal = $goal; workingDir = $rec.WorkingDir; verify = $verify }
            Write-Host ("`n• Created and selected task '" + $name + "' (" + $rec.WorkingDir + ").`n") -ForegroundColor Cyan
            return
        }
        'switch' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /task switch <name>`n" -ForegroundColor Yellow; return }
            $target = Import-GenAITask -Name $name
            if (-not $target) { Write-Host ("`n• No task named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            Switch-GenAITaskTo -Task $target
            Write-Host ("`n• Selected task '" + $target.Name + "'.`n") -ForegroundColor Cyan
            return
        }
        'show' {
            $name = if ([string]::IsNullOrWhiteSpace($rest)) { $activeName } else { $rest.Trim('"') }
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• No active task. /task show <name> or /task new <name>.`n" -ForegroundColor Yellow; return }
            $t = Import-GenAITask -Name $name
            if (-not $t) { Write-Host ("`n• No task named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            Write-Host ("`nTask: " + [string]$t.Name + "   [" + [string]$t.Status + "]") -ForegroundColor Cyan
            Write-Host ("  Goal:    " + [string]$t.Goal) -ForegroundColor Gray
            Write-Host ("  Dir:     " + [string]$t.WorkingDir) -ForegroundColor Gray
            Write-Host ("  Verify:  " + $(if ([string]$t.VerifyCommand) { [string]$t.VerifyCommand } else { '(none)' })) -ForegroundColor Gray
            if (@($t.Steps).Count -eq 0) { Write-Host "  Steps:   (none yet)" -ForegroundColor DarkGray }
            else {
                Write-Host "  Steps:" -ForegroundColor Gray
                foreach ($s in @($t.Steps)) { Write-Host ("    " + ([string]$s.Index).PadRight(3) + "[" + [string]$s.Status + "] " + [string]$s.Description) -ForegroundColor Gray }
            }
            Write-Host ''
            return
        }
        { $_ -in @('pause', 'resume', 'done', 'abandon') } {
            if (-not $script:genAITaskActive) { Write-Host "`n• No active task.`n" -ForegroundColor Yellow; return }
            $newStatus = switch ($sub) { 'pause' { 'paused' } 'resume' { 'active' } 'done' { 'done' } 'abandon' { 'abandoned' } }
            $now = (Get-Date).ToString('o')
            $snap = Set-GenAITaskState -Task $script:genAITaskActive -Status $newStatus -Now $now
            $script:genAITaskActive = $snap
            Save-GenAITask -Task $snap
            Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = $sub; user = $env:USERNAME; status = $newStatus }
            Write-Host ("`n• Task '" + [string]$snap.Name + "' is now " + $newStatus + ".`n") -ForegroundColor Cyan
            return
        }
        'rm' {
            $name = $rest.Trim('"')
            if ([string]::IsNullOrWhiteSpace($name)) { Write-Host "`n• Usage: /task rm <name>`n" -ForegroundColor Yellow; return }
            $rec = Import-GenAITask -Name $name
            if (-not $rec) { Write-Host ("`n• No task named '" + $name + "'.`n") -ForegroundColor Yellow; return }
            $ans = (Read-GenAIPrompt -Prompt ("Remove task '" + $name + "'? (y/N)")).Trim()
            if ($ans -notmatch '^(y|yes)$') { Write-Host "`n• Cancelled.`n" -ForegroundColor DarkGray; return }
            $dir = Join-Path (Get-GenAITaskPath) (ConvertTo-GenAITaskSafeName -Name $name)
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
            if ($activeName -eq [string]$rec.Name) { $script:genAITaskActive = $null }
            Write-Host ("`n• Removed task '" + $name + "'.`n") -ForegroundColor Cyan
            return
        }
        'plan' { Invoke-GenAITaskPlan; return }
        default { Write-Host ("`n• Unknown /task subcommand '" + $sub + "'. Usage: /task [list|new|plan|switch|show|pause|resume|done|abandon|rm]`n") -ForegroundColor Yellow; return }
    }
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
        Bumps LastUsed; saves. Does NOT change the host cwd or the active session.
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
    if (-not $terminal) {
        foreach ($t in @(Get-GenAITaskList)) {
            if (([string]$t.Status -eq 'active') -and ([string]$t.Name -ne [string]$Task.Name)) {
                $paused = Set-GenAITaskState -Task $t -Status 'paused' -Now $now
                Save-GenAITask -Task $paused
                Add-GenAITaskAuditRecord -Name ([string]$paused.Name) -Record @{ time = $now; event = 'auto-paused'; user = $env:USERNAME; reason = 'another task activated' }
            }
        }
        $snap = Set-GenAITaskState -Task $Task -Status 'active' -Now $now
    } else {
        $snap = Set-GenAITaskState -Task $Task -Now $now
    }
    $script:genAITaskActive = $snap
    Save-GenAITask -Task $snap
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
    if (-not $active) { Write-Host "`n• No active task. /task new <name> or /task switch <name> first.`n" -ForegroundColor Yellow; return }
    if ([string]::IsNullOrWhiteSpace([string]$active.Goal)) { Write-Host "`n• The active task has no goal to plan.`n" -ForegroundColor Yellow; return }
    if (@($active.Steps).Count -gt 0) {
        $ow = (Read-GenAIPrompt -Prompt ("Task '" + [string]$active.Name + "' already has " + @($active.Steps).Count + " step(s). Replace them? (y/N)")).Trim()
        if ($ow -notmatch '^(y|yes)$') { Write-Host "`n• Keeping the existing plan.`n" -ForegroundColor DarkGray; return }
    }

    if (-not (Test-Path -LiteralPath ([string]$active.WorkingDir) -PathType Container)) {
        Write-Host ("`n• The task's working dir no longer exists: " + [string]$active.WorkingDir + "`n") -ForegroundColor Yellow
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
        if ($script:genAITuiState) { $spinRow = [int]$script:genAITuiState.Height - 1; $spinner = Start-GenAISpinner -Row $spinRow -Col 3 }
        $text = $null
        try {
            $text = Invoke-GenAIBuildCall -Messages $msgs -Model $model -Temperature 0.2 -MaxTokens 4000
        } catch {
            if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }
            Write-Host ("`n• Plan generation failed: " + $_.Exception.Message + "`n") -ForegroundColor Red
            $retry = (Read-GenAIPrompt -Prompt 'Try again? (y/N)').Trim()
            if ($retry -match '^(y|yes)$') { $feedback = ''; continue } else { return }
        }
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row $spinRow -Col 3 }

        $steps = @(ConvertFrom-GenAITaskPlanResponse -Text ([string]$text))
        if ($steps.Count -eq 0) {
            Write-Host "`n• The model returned no usable steps.`n" -ForegroundColor Yellow
            $again = (Read-GenAIPrompt -Prompt 'Regenerate? (y/N)').Trim()
            if ($again -match '^(y|yes)$') { $feedback = ''; continue } else { return }
        }

        Write-Host ("`nProposed plan (" + $steps.Count + " step(s)):") -ForegroundColor Cyan
        for ($i = 0; $i -lt $steps.Count; $i++) { Write-Host ("  " + ($i + 1).ToString().PadRight(3) + [string]$steps[$i]) -ForegroundColor Gray }
        $ans = (Read-GenAIPrompt -Prompt 'Approve this plan? (y save / r regenerate / N cancel)').Trim().ToLower()
        if ($ans -in @('y', 'yes')) {
            $stepRecs = @()
            for ($i = 0; $i -lt $steps.Count; $i++) { $stepRecs += @{ Index = $i; Description = [string]$steps[$i]; Status = 'pending'; Result = '' } }
            $now = (Get-Date).ToString('o')
            $snap = Set-GenAITaskState -Task $active -Steps $stepRecs -Now $now
            $script:genAITaskActive = $snap
            Save-GenAITask -Task $snap
            Add-GenAITaskAuditRecord -Name ([string]$snap.Name) -Record @{ time = $now; event = 'planned'; user = $env:USERNAME; stepCount = $steps.Count }
            Write-Host ("`n• Saved a " + $steps.Count + "-step plan to task '" + [string]$snap.Name + "'.`n") -ForegroundColor Cyan
            return
        } elseif ($ans -eq 'r') {
            $feedback = (Read-GenAIPrompt -Prompt 'What should change?').Trim()
            continue
        } else {
            Write-Host "`n• Cancelled; the plan was not saved.`n" -ForegroundColor DarkGray
            return
        }
    }
}

Register-GenAISlashCommand -Name 'task' -Description 'Manage orchestrator tasks (/task list|new|plan|switch|show|pause|resume|done|abandon|rm)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAITask -CommandInput $CommandInput
}
