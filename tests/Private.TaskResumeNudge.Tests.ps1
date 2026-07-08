BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAITaskResumeNudge' {
    It 'renders the exact resume nudge string' {
        InModuleScope PowerGenAI {
            Format-GenAITaskResumeNudge -Name 'add-foo' -Done 2 -Total 5 -Status 'paused' |
                Should -Be "Task 'add-foo' (2/5 done, paused) - /task resume to continue."
        }
    }
    It 'renders 0/0 for a stepless task' {
        InModuleScope PowerGenAI {
            Format-GenAITaskResumeNudge -Name 't' -Done 0 -Total 0 -Status 'new' |
                Should -Be "Task 't' (0/0 done, new) - /task resume to continue."
        }
    }
    It 'is pure (returns a string and touches no state)' {
        InModuleScope PowerGenAI {
            (Format-GenAITaskResumeNudge -Name 'x' -Done 1 -Total 3 -Status 'active') | Should -BeOfType [string]
        }
    }
}
Describe 'Invoke-GenAITuiLoop startup nudge + hotkey hint wiring' {
    It 'reads the task list and prints the resume nudge (no activation)' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Match 'Get-GenAIResumeCandidateTask'
            $body | Should -Match 'Format-GenAITaskResumeNudge'
            # Nudge is informational only: it must NOT reassign the active task.
            $body | Should -Not -Match 'Format-GenAITaskResumeNudge[\s\S]{0,400}genAITaskActive\s*='
        }
    }
    It 'includes the Ctrl+S / Ctrl+T hotkey hint after the /help header line' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Match 'Ctrl\+S session sidebar   Ctrl\+T task panel'
            $body | Should -Match "!<cmd> native'[\s\S]{0,200}Ctrl\+S session sidebar"
        }
    }
    It 'dispatches the cockpit TaskRun/TaskStep effects through the gated /task command layer' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            # Both effects must route through the registered 'task' command's Action (the same gated
            # /task run and /task step a user types) - never a direct Invoke-GenAITask* pipeline call.
            $body | Should -Match "'TaskRun'"
            $body | Should -Match "'TaskStep'"
            $body | Should -Match "GenAISlashCommands\['task'\]\.Action 'run'"
            $body | Should -Match "GenAISlashCommands\['task'\]\.Action \('step ' \+ \`$fx\.Verb \+ ' ' \+ \`$fx\.Num\)"
        }
    }
}
