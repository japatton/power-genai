BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAISessionSwitchNotice' {
    It 'line 1 is the switched confirmation with the model/provider/role delta (Cyan)' {
        InModuleScope PowerGenAI {
            $bullet = [char]0x2022
            $p = (Get-Item $TestDrive).FullName
            $rec = @{ Name = 'proj'; WorkingDir = $p; Model = 'gpt-x'; Provider = 'ollama'; Role = 'ops-analyst' }
            $notice = @(Format-GenAISessionSwitchNotice -Session $rec)
            $notice.Count | Should -Be 1
            $notice[0].Text  | Should -Be ($bullet + " Switched to session 'proj' (" + $p + ") - model gpt-x, provider ollama, role ops-analyst")
            $notice[0].Color | Should -Be 'Cyan'
        }
    }
    It 'omits the role clause when the session stored no role' {
        InModuleScope PowerGenAI {
            $bullet = [char]0x2022
            $p = (Get-Item $TestDrive).FullName
            $rec = @{ Name = 'norole'; WorkingDir = $p; Model = 'gpt-x'; Provider = 'ollama'; Role = '' }
            $notice = @(Format-GenAISessionSwitchNotice -Session $rec)
            $notice[0].Text | Should -Be ($bullet + " Switched to session 'norole' (" + $p + ") - model gpt-x, provider ollama")
            $notice[0].Text | Should -Not -Match ', role '
        }
    }
    It 'renders an empty provider as the stark fallback' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            $rec = @{ Name = 'noprov'; WorkingDir = $p; Model = 'gpt-x'; Provider = ''; Role = '' }
            $notice = @(Format-GenAISessionSwitchNotice -Session $rec)
            $notice[0].Text | Should -Match ', provider stark$'
        }
    }
    It 'appends a Yellow missing-dir warning line when WorkingDir does not exist' {
        InModuleScope PowerGenAI {
            $bullet = [char]0x2022
            $missing = Join-Path $TestDrive 'no-such-dir-xyz'
            $rec = @{ Name = 'gone'; WorkingDir = $missing; Model = 'm'; Provider = ''; Role = '' }
            $notice = @(Format-GenAISessionSwitchNotice -Session $rec)
            $notice.Count | Should -Be 2
            $notice[1].Text  | Should -Be ($bullet + " Working dir '" + $missing + "' is missing - ! and /run and /apply will fail there.")
            $notice[1].Color | Should -Be 'Yellow'
        }
    }
    It 'omits the warning line when WorkingDir exists' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            $rec = @{ Name = 'here'; WorkingDir = $p; Model = 'm'; Provider = ''; Role = '' }
            $notice = @(Format-GenAISessionSwitchNotice -Session $rec)
            $notice.Count | Should -Be 1
        }
    }
}
Describe 'Invoke-GenAITuiLoop SwitchSession effect parity wiring' {
    It 'renders the shared switch-notice pairs via Format-GenAISessionSwitchNotice + Add-GenAITuiLine' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Match 'foreach \(\$n in @\(Format-GenAISessionSwitchNotice -Session \$target\)\)'
            $body | Should -Match 'Add-GenAITuiLine -State \$state -Text \$n\.Text -Color \$n\.Color'
        }
    }
}
