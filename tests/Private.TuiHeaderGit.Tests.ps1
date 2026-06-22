BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAITuiHeader git span' {
    It 'sets GitText/GitRole from a probe of the active session repo' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Percent = 50; Charging = $false; Present = $true } }
            $script:genAISessionWorkingDir = 'C:\repo'
            $script:genAIGitProbe = $null
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Branch = 'main'; Staged = @(); Unstaged = @(@{Path='a';State='modified'}); Untracked = @() } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state
            $state.Header.GitText | Should -Be ('git main ' + [char]0x25CF + '1')
            $state.Header.GitRole | Should -Be 'notice-warn'
        }
    }
    It 'reuses the cache within 30s (no second probe)' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Percent = 50; Charging = $false; Present = $true } }
            $script:genAISessionWorkingDir = 'C:\repo'
            $script:genAIGitProbe = $null
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Branch = 'main'; Staged = @(); Unstaged = @(); Untracked = @() } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state
            Update-GenAITuiHeader -State $state
            Should -Invoke Get-GenAIGitStatus -Times 1 -Exactly
        }
    }
    It 'empty span when the session dir is not a repo' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Percent = 50; Charging = $false; Present = $true } }
            $script:genAISessionWorkingDir = 'C:\notrepo'
            $script:genAIGitProbe = $null
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state
            $state.Header.GitText | Should -Be ''
        }
    }
}

Describe 'Format-GenAITuiHeaderPanel renders the git span' {
    It 'shows GitText on a content row' {
        InModuleScope PowerGenAI {
            $h = @{ Version = '2.0.0'; Model = 'm'; StreamOn = $true; JsonMode = 'on'; Turns = 0; Clock = '10:00'; GitText = ('git main ' + [char]0x2713); GitRole = 'glyph-ok' }
            $rows = Format-GenAITuiHeaderPanel -Header $h -Width 80 -ColorMap @{} -LogoCols 13
            ($rows -join "`n") | Should -Match 'git main'
        }
    }
}
