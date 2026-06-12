BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'TUI state shadowing regression (live bug 2026-06-12)' {
    It 'Invoke-GenAIChatTurn defines no local named state (would shadow the TUI callback)' {
        $src = Get-Content -Path (Join-Path $PSScriptRoot '..\Private\Invoke-GenAIChatTurn.ps1') -Raw
        $src | Should -Not -Match '\$state\s*='
    }
    It 'the TUI appendLine callback reads the un-shadowable script-scope state' {
        $src = Get-Content -Path (Join-Path $PSScriptRoot '..\Private\Invoke-GenAITuiLoop.ps1') -Raw
        $src -match '(?s)\$appendLine\s*=\s*\{(.*?)\n    \}' | Should -BeTrue
        $body = $Matches[1]
        $body | Should -Match 'genAITuiState'
        $body | Should -Not -Match '\$state\.'
        $body | Should -Not -Match '-State \$state\b'
    }
    It 'the OnLine callback receives the TUI state even when the caller has a colliding local' {
        InModuleScope PowerGenAI {
            # Simulate the exact failure: invoke a state-referencing callback from a scope
            # that defines its own $state, the way Invoke-GenAIChatTurn's branches did.
            $script:genAITuiState = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0; NewWhileScrolled = 0; Width = 40
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
            }
            try {
                $callback = { param($Text, $Color) Add-GenAITuiLine -State $script:genAITuiState -Text $Text -Color $Color }
                function script:Invoke-WithCollidingLocal {
                    param([scriptblock]$OnLine)
                    $state = @{ Buf = ''; InCode = $false }   # the shadow
                    & $OnLine 'hello' 'Gray'
                    $state.Buf   # keep the local alive
                }
                { Invoke-WithCollidingLocal -OnLine $callback } | Should -Not -Throw
                $script:genAITuiState.Lines.Count | Should -Be 1
                $script:genAITuiState.Lines[0].Text | Should -Be 'hello'
            } finally { $script:genAITuiState = $null }
        }
    }
}
