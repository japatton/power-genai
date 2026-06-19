BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAISession list/pin' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'alpha' -WorkingDir 'C:\a' -Model 'm' -Now '2026-06-01T00:00:00')
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'beta'  -WorkingDir 'C:\b' -Model 'm' -Now '2026-06-02T00:00:00')
            $script:genAIActiveSession = $null
        }
    }
    It 'registers the session command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.Keys | Should -Contain 'session' }
    }
    It 'lists sessions' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'list'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'alpha' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'beta' } -Times 1
        }
    }
    It 'pins a session' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'pin alpha'
            (Import-GenAISession -Name 'alpha').Pinned | Should -BeTrue
        }
    }
    It 'unpins a session' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'pin alpha'
            Set-GenAISession -CommandInput 'unpin alpha'
            (Import-GenAISession -Name 'alpha').Pinned | Should -BeFalse
        }
    }
    It 'warns on an unknown subcommand' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'frobnicate'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Unknown|usage|Usage' } -Times 1
        }
    }
}
