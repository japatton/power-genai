BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAILineColor (roles)' {
    It 'a code fence toggles the block and is the fence role' {
        InModuleScope PowerGenAI {
            $tick = [string]([char]96) * 3
            $r = Get-GenAILineColor -Line $tick -InCodeBlock $false
            $r.Color | Should -Be 'fence'; $r.InCodeBlock | Should -BeTrue
        }
    }
    It 'lines inside a code block are the code role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line 'x=1' -InCodeBlock $true).Color | Should -Be 'code' }
    }
    It 'headings are the heading role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line '# H' -InCodeBlock $false).Color | Should -Be 'heading' }
    }
    It 'bold lines are the bold role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line 'a **b** c' -InCodeBlock $false).Color | Should -Be 'bold' }
    }
    It 'plain lines are the text role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line 'plain' -InCodeBlock $false).Color | Should -Be 'text' }
    }
}
