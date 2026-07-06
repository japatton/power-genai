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
Describe 'Format-GenAIHelpText' {
    It 'groups registry commands under category headings, skips Deprecated, tags AI vs cmd, and buckets unknowns into Other' {
        InModuleScope PowerGenAI {
            $cats = @(
                @{ Title = 'GROUP A'; Blurb = 'a'; Commands = @('alpha','gone') }
                @{ Title = 'GROUP B'; Blurb = 'b'; Commands = @('beta') }
            )
            $reg = @{
                alpha = @{ Description = 'the alpha'; Type = 'Action'; Deprecated = $false }
                beta  = @{ Description = 'the beta';  Type = 'Prompt'; Deprecated = $false }
                gone  = @{ Description = 'x';          Type = 'Action'; Deprecated = $true }
                stray = @{ Description = 'uncategorized'; Type = 'Action'; Deprecated = $false }
            }
            $rows = @(Format-GenAIHelpText -Categories $cats -Registry $reg)
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match 'GROUP A'
            $joined | Should -Match '/alpha .* the alpha .*\[cmd\]'
            $joined | Should -Match '/beta .* the beta .*\[AI\]'
            $joined | Should -Not -Match '/gone'            # Deprecated skipped
            $joined | Should -Match 'OTHER'                  # stray bucketed
            $joined | Should -Match '/stray .* uncategorized'
            ($rows | Where-Object { $_.Text -match 'GROUP A' }).Color | Should -Be 'header-title'
        }
    }
}
Describe 'Format-GenAIWelcomeText' {
    It 'emits a welcome header, one line per category (Title + Blurb), and a try-this footer (no per-command dump)' {
        InModuleScope PowerGenAI {
            $cats = @(
                @{ Title = 'CHAT & REPLIES'; Blurb = 'stream, retry'; Commands = @('stream','retry') }
                @{ Title = 'TASKS';          Blurb = 'plan run verify'; Commands = @('task') }
            )
            $rows = @(Format-GenAIWelcomeText -Categories $cats)
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match 'Welcome to PowerGenAI'
            $joined | Should -Match 'CHAT & REPLIES .* stream, retry'
            $joined | Should -Match 'TASKS .* plan run verify'
            $joined | Should -Match '/help for the full list'      # try-this footer
            $joined | Should -Not -Match '/stream'                  # not a per-command dump
        }
    }
}
