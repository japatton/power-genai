# tests/Private.TuiSessionItems.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITuiSessionItems' {
    It 'maps the registry list and flags the active session' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISessionList {
                @(
                    @{ Name = 'work'; WorkingDir = 'C:\work'; Pinned = $true },
                    @{ Name = 'play'; WorkingDir = 'C:\play'; Pinned = $false }
                )
            }
            $script:genAIActiveSession = @{ Name = 'play' }
            $items = @(Get-GenAITuiSessionItems)
            $items.Count | Should -Be 2
            $items[0].Name | Should -Be 'work'
            $items[0].Pinned | Should -BeTrue
            $items[0].Active | Should -BeFalse
            $items[1].Active | Should -BeTrue
        }
    }
    It 'flags nothing active when there is no active session' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISessionList { @(@{ Name = 'solo'; WorkingDir = 'C:\s'; Pinned = $false }) }
            $script:genAIActiveSession = $null
            $items = @(Get-GenAITuiSessionItems)
            ($items | Where-Object { $_.Active }).Count | Should -Be 0
        }
    }
    It 'returns an empty array when there are no sessions' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISessionList { @() }
            $script:genAIActiveSession = $null
            @(Get-GenAITuiSessionItems).Count | Should -Be 0
        }
    }
}
