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

Describe 'Update-GenAITuiHeader -Busy defers a due probe to an idle frame' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAISessionWorkingDir = 'C:\repo'
            $script:genAITuiProbeDeferred = $false
        }
    }
    It 'reuses a stale git probe while busy, flags it, and runs it on the next idle frame' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Percent = 50; Charging = $false; Present = $true } }
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Branch = 'fresh'; Staged = @(); Unstaged = @(); Untracked = @() } }
            $script:genAIBatteryProbe = @{ At = (Get-Date); Status = @{ Present = $true; Percent = 50; Charging = $false } }
            $script:genAIGitProbe = @{ At = (Get-Date).AddSeconds(-90); RepoPath = 'C:\repo'; Span = @{ Text = 'git stale'; Role = 'header-meta' } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state -Busy
            Should -Invoke Get-GenAIGitStatus -Times 0 -Exactly
            $state.Header.GitText | Should -Be 'git stale'
            $script:genAITuiProbeDeferred | Should -BeTrue

            Update-GenAITuiHeader -State $state
            Should -Invoke Get-GenAIGitStatus -Times 1 -Exactly
            $state.Header.GitText | Should -Match 'git fresh'
            $script:genAITuiProbeDeferred | Should -BeFalse
        }
    }
    It 'runs the probe even while busy when there is no cached value to reuse' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Percent = 50; Charging = $false; Present = $true } }
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Branch = 'main'; Staged = @(); Unstaged = @(); Untracked = @() } }
            $script:genAIBatteryProbe = $null
            $script:genAIGitProbe = $null
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state -Busy
            Should -Invoke Get-GenAIGitStatus -Times 1 -Exactly
            Should -Invoke Get-GenAIBatteryStatus -Times 1 -Exactly
            $script:genAITuiProbeDeferred | Should -BeFalse
        }
    }
    It 'runs the probe while busy when the session moved to another repo' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Percent = 50; Charging = $false; Present = $true } }
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Branch = 'other'; Staged = @(); Unstaged = @(); Untracked = @() } }
            $script:genAIBatteryProbe = @{ At = (Get-Date); Status = @{ Present = $true; Percent = 50; Charging = $false } }
            $script:genAIGitProbe = @{ At = (Get-Date); RepoPath = 'C:\elsewhere'; Span = @{ Text = 'git elsewhere'; Role = 'header-meta' } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state -Busy
            $state.Header.GitText | Should -Match 'git other'
        }
    }
    It 'defers a stale battery probe while busy' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIBatteryStatus { @{ Percent = 99; Charging = $true; Present = $true } }
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            $script:genAIBatteryProbe = @{ At = (Get-Date).AddSeconds(-60); Status = @{ Present = $true; Percent = 50; Charging = $false } }
            $script:genAIGitProbe = @{ At = (Get-Date); RepoPath = 'C:\repo'; Span = @{ Text = ''; Role = 'header-meta' } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state -Busy
            Should -Invoke Get-GenAIBatteryStatus -Times 0 -Exactly
            $script:genAITuiProbeDeferred | Should -BeTrue
        }
    }
}
