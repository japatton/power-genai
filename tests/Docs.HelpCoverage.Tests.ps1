BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
}
Describe '/help categorization stays in sync with the code' {
    # Drift guard: every Public slash command must be in a Get-GenAIHelpCategories category (mirrors
    # Docs.ReadmeCoverage). See the "Keep the README current" note in CLAUDE.md.
    It 'assigns every Public slash command to a help category' {
        $pattern = "Register-GenAISlashCommand\s+-Name\s+['`"]([a-z0-9-]+)['`"]"
        $names = Get-ChildItem (Join-Path $script:repoRoot 'Public') -Filter '*.ps1' |
            ForEach-Object { [regex]::Matches((Get-Content $_.FullName -Raw), $pattern) } |
            ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $names.Count | Should -BeGreaterThan 30
        $categorized = InModuleScope PowerGenAI { @(Get-GenAIHelpCategories | ForEach-Object { $_.Commands }) }
        $missing = @($names | Where-Object { $_ -notin $categorized })
        $missing | Should -BeNullOrEmpty -Because "add these to a Get-GenAIHelpCategories category: $($missing -join ', ')"
    }
}
