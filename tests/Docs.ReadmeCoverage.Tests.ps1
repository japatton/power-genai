BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
}

Describe 'README stays in sync with the code' {
    # Drift guard: every user-facing slash command registered under Public/ must be mentioned in
    # README.md. Adding a Register-GenAISlashCommand without a README entry fails this test. See the
    # "Keep the README current" note in CLAUDE.md.
    It 'documents every slash command registered under Public/' {
        $readme = Get-Content (Join-Path $script:repoRoot 'README.md') -Raw
        $pattern = "Register-GenAISlashCommand\s+-Name\s+['`"]([a-z0-9-]+)['`"]"
        $names = Get-ChildItem (Join-Path $script:repoRoot 'Public') -Filter '*.ps1' |
            ForEach-Object { [regex]::Matches((Get-Content $_.FullName -Raw), $pattern) } |
            ForEach-Object { $_.Groups[1].Value } |
            Sort-Object -Unique
        $names.Count | Should -BeGreaterThan 30 -Because 'the registration scan must find the command set'
        $missing = @($names | Where-Object { $readme -notmatch ('/' + [regex]::Escape($_) + '\b') })
        $missing | Should -BeNullOrEmpty -Because "add a README entry for these registered commands: $($missing -join ', ')"
    }
}
