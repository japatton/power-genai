BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAIVimMode (/vimode)' {
    It 'toggles when given no argument' {
        InModuleScope PowerGenAI {
            $script:genAIVimEnabled = $false
            Set-GenAIVimMode -CommandInput ''
            $script:genAIVimEnabled | Should -BeTrue
            Set-GenAIVimMode -CommandInput ''
            $script:genAIVimEnabled | Should -BeFalse
        }
    }
    It 'sets explicitly with on/off' {
        InModuleScope PowerGenAI {
            $script:genAIVimEnabled = $false
            Set-GenAIVimMode -CommandInput 'on'
            $script:genAIVimEnabled | Should -BeTrue
            Set-GenAIVimMode -CommandInput 'off'
            $script:genAIVimEnabled | Should -BeFalse
        }
    }
    It 'registers /vimode' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('vimode') | Should -BeTrue
        }
    }
}
