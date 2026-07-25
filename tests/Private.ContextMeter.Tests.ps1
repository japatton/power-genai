BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIContextMeter standing-prompt accounting' {
    It 'keeps the existing history-only keys unchanged' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @(@{ content = ('x' * 400) }) -Budget 1000
            $m.Messages | Should -Be 1
            $m.Tokens   | Should -Be 104
            $m.Budget   | Should -Be 1000
            $m.Percent  | Should -Be 10
        }
    }
    It 'reports standing-prompt tokens separately from history tokens' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @(@{ content = ('x' * 400) }) -Budget 1000 -StandingPrompt ('y' * 800)
            $m.Tokens         | Should -Be 104
            $m.StandingTokens | Should -Be 200
            $m.TotalTokens    | Should -Be 304
        }
    }
    It 'reports zero standing tokens when no standing prompt is passed' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @() -Budget 1000
            $m.StandingTokens | Should -Be 0
            $m.TotalTokens    | Should -Be 0
        }
    }
    It 'counts the memory index in the standing figure via Get-GenAISystemPrompt' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = ''
            $script:genAIActiveRole = $null
            $script:GenAIMemoryIndex = ('m' * 4000)
            $m = Get-GenAIContextMeter -Messages @() -Budget 12000 -StandingPrompt (Get-GenAISystemPrompt)
            $m.StandingTokens | Should -BeGreaterThan 900
        }
    }
}
