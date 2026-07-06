BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIHelpCategories' {
    It 'returns ordered categories each with Title, Blurb, and Commands' {
        InModuleScope PowerGenAI {
            $cats = @(Get-GenAIHelpCategories)
            $cats.Count | Should -BeGreaterThan 5
            foreach ($c in $cats) {
                [string]$c.Title | Should -Not -BeNullOrEmpty
                [string]$c.Blurb | Should -Not -BeNullOrEmpty
                @($c.Commands).Count | Should -BeGreaterThan 0
            }
            # ordered + representative membership
            $cats[0].Title | Should -Be 'CHAT & REPLIES'
            (@($cats | Where-Object { $_.Commands -contains 'task' })).Count | Should -Be 1
            (@($cats | Where-Object { $_.Commands -contains 'welcome' })).Count | Should -Be 1
        }
    }
}
