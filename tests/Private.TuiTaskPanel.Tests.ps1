BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiTaskSnapshot' {
    AfterEach { InModuleScope PowerGenAI { $script:genAITaskActive = $null } }

    It 'returns $null when no task is active' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = $null
            Get-GenAITuiTaskSnapshot | Should -BeNullOrEmpty
        }
    }
    It 'projects name/status/progress and 1-based step numbers' {
        InModuleScope PowerGenAI {
            $script:genAITaskActive = @{
                Name = 'refactor-auth'; Status = 'active'
                Steps = @(
                    @{ Index = 0; Description = 'add tests';   Status = 'done' }
                    @{ Index = 1; Description = 'wire config'; Status = 'active' }
                    @{ Index = 2; Description = 'update docs'; Status = 'pending' }
                    @{ Index = 3; Description = 'verify';      Status = 'skipped' }
                )
            }
            $snap = Get-GenAITuiTaskSnapshot
            $snap.Name | Should -Be 'refactor-auth'
            $snap.Status | Should -Be 'active'
            $snap.Total | Should -Be 4
            $snap.Done | Should -Be 2            # done + skipped
            $snap.Steps[0].Num | Should -Be 1
            $snap.Steps[1].Num | Should -Be 2
            $snap.Steps[1].Desc | Should -Be 'wire config'
            $snap.Steps[1].Status | Should -Be 'active'
        }
    }
}

Describe 'Format-GenAITaskSidebar' {
    It 'emits exactly -Height rows and a TASK title' {
        InModuleScope PowerGenAI {
            $rows = Format-GenAITaskSidebar -Task $null -Width 20 -Height 8
            @($rows).Count | Should -Be 8
            $rows[0].Text.Trim() | Should -Be 'TASK'
            $rows[0].Color | Should -Be 'header-title'
        }
    }
    It 'shows the no-active-task hint when Task is $null' {
        InModuleScope PowerGenAI {
            $rows = Format-GenAITaskSidebar -Task $null -Width 24 -Height 6
            ($rows.Text -join '|') | Should -Match 'no active task'
        }
    }
    It 'renders name, progress, and per-step glyphs (1-based)' {
        InModuleScope PowerGenAI {
            $task = @{
                Name = 'refactor'; Status = 'active'; Done = 1; Total = 3
                Steps = @(
                    @{ Num = 1; Desc = 'add tests';  Status = 'done' }
                    @{ Num = 2; Desc = 'wire cfg';   Status = 'active' }
                    @{ Num = 3; Desc = 'docs';       Status = 'pending' }
                )
            }
            $rows = Format-GenAITaskSidebar -Task $task -Width 24 -Height 10
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match 'refactor'
            $joined | Should -Match 'active . 1/3 done'      # ' · ' is [char]0x00B7
            $joined | Should -Match ([char]0x2713 + ' 1 add tests')   # done
            $joined | Should -Match ([char]0x25B8 + ' 2 wire cfg')    # active
            $joined | Should -Match ([char]0x2022 + ' 3 docs')       # pending
            # done step is colored glyph-ok
            ($rows | Where-Object { $_.Text -match 'add tests' }).Color | Should -Be 'glyph-ok'
        }
    }
    It 'centers the window on the active step and reports +N more when steps overflow' {
        InModuleScope PowerGenAI {
            $steps = 1..10 | ForEach-Object { @{ Num = $_; Desc = "s$_"; Status = ($(if ($_ -eq 7) { 'active' } else { 'pending' })) } }
            $task = @{ Name = 't'; Status = 'active'; Done = 0; Total = 10; Steps = @($steps) }
            $rows = Format-GenAITaskSidebar -Task $task -Width 20 -Height 8   # 4 header rows -> 4 step rows region
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match ([char]0x25B8 + ' 7 s7')   # active step 7 is visible
            $joined | Should -Match '\+\d+ more'
            @($rows).Count | Should -Be 8
        }
    }
}
