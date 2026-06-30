function Set-GenAITask {
    <#
    .SYNOPSIS
        Creates and manages orchestrator tasks (the /task command).
    .DESCRIPTION
        Subcommands: (none)/list, new <name>, show [name], switch <name>, pause, resume, done, abandon,
        rm <name>. Tasks persist under %APPDATA%\PowerGenAI\Tasks and bind a goal + working dir + verify
        command. The active task is $script:genAITaskActive. No AI and no execution here - the verify
        command is stored only.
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
            Write-Host "  /task new <name> | switch <name> | show [name] | pause | resume | done | abandon | rm <name>`n" -ForegroundColor DarkGray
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
            $rec.Status = 'active'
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
        default { Write-Host ("`n• Unknown /task subcommand '" + $sub + "'. Usage: /task [list|new|switch|show|pause|resume|done|abandon|rm]`n") -ForegroundColor Yellow; return }
    }
}

function Switch-GenAITaskTo {
    <#
    .SYNOPSIS
        Makes the given task record the active task ($script:genAITaskActive); bumps LastUsed; saves.
    .PARAMETER Task
        The target task record.
    .EXAMPLE
        Switch-GenAITaskTo -Task $rec
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. Does NOT change the host cwd or the active session.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets in-memory active-task state.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $now = (Get-Date).ToString('o')
    $snap = Set-GenAITaskState -Task $Task -Now $now
    $script:genAITaskActive = $snap
    Save-GenAITask -Task $snap
}

Register-GenAISlashCommand -Name 'task' -Description 'Manage orchestrator tasks (/task list|new|switch|show|pause|resume|done|abandon|rm)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAITask -CommandInput $CommandInput
}
