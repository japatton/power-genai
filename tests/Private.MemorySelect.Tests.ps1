BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:facts = @(
        @{ Name = 'alpha'; Description = 'about pester'; Triggers = @('pester'); Body = 'aaa'; Type = 'project'; Source = 'human' }
        @{ Name = 'bravo'; Description = 'about linting'; Triggers = @('lint');   Body = 'bbb'; Type = 'project'; Source = 'human' }
        @{ Name = 'charlie'; Description = 'about deploys'; Triggers = @('deploy'); Body = 'ccc'; Type = 'project'; Source = 'human' }
    )
}

Describe 'Select-GenAIRecalledMemory' {
    It 'returns an empty array when nothing clears the threshold' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            @(Select-GenAIRecalledMemory -Memories $F -UserText 'kubernetes helm charts' -AssistantText '').Count | Should -Be 0
        }
    }
    It 'selects the fact whose trigger the user mentioned' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'why does pester fail' -AssistantText '')
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'alpha'
        }
    }
    It 'accepts a PSCustomObject record without crashing on the hashtable cast' {
        InModuleScope PowerGenAI {
            $rec = [pscustomobject]@{ Name = 'delta'; Description = 'about pester'; Triggers = @('pester'); Body = 'ddd'; Type = 'project'; Source = 'human' }
            $sel = @(Select-GenAIRecalledMemory -Memories @($rec) -UserText 'why does pester fail' -AssistantText '')
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'delta'
        }
    }
    It 'does not select on an assistant-only trigger mention (below threshold)' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            # trigger from assistant alone scores 3, below the default threshold of 6
            @(Select-GenAIRecalledMemory -Memories $F -UserText 'unrelated words' -AssistantText 'pester').Count | Should -Be 0
        }
    }
    It 'caps the result at K, highest score first' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'pester lint deploy' -AssistantText '' -K 2)
            $sel.Count | Should -Be 2
        }
    }
    It 'breaks ties by name ascending so the prompt is reproducible' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'pester lint deploy' -AssistantText '' -K 3)
            @($sel | ForEach-Object { $_.Name }) -join ',' | Should -Be 'alpha,bravo,charlie'
        }
    }
    It 'drops whole facts to fit the cap and never truncates a body' {
        InModuleScope PowerGenAI {
            $big = @(
                @{ Name = 'one'; Description = 'pester'; Triggers = @('pester'); Body = ('x' * 400); Type = 'project'; Source = 'human' }
                @{ Name = 'two'; Description = 'pester'; Triggers = @('pester'); Body = ('y' * 400); Type = 'project'; Source = 'human' }
            )
            $sel = @(Select-GenAIRecalledMemory -Memories $big -UserText 'pester' -AssistantText '' -K 5 -CapChars 500)
            $sel.Count | Should -Be 1
            $sel[0].Body.Length | Should -Be 400
        }
    }
    It 'skips an oversized higher-scoring fact and selects a smaller lower-scoring one instead' {
        InModuleScope PowerGenAI {
            $facts = @(
                @{ Name = 'bigscore'; Description = 'about pester deploy'; Triggers = @('pester', 'deploy'); Body = ('x' * 700); Type = 'project'; Source = 'human' }
                @{ Name = 'smallscore'; Description = 'about pester'; Triggers = @('pester'); Body = ('y' * 100); Type = 'project'; Source = 'human' }
            )
            $sel = @(Select-GenAIRecalledMemory -Memories $facts -UserText 'pester deploy' -AssistantText '' -K 5 -CapChars 500)
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'smallscore'
        }
    }
    It 'includes a Force-named fact even when it scores zero' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'nothing relevant' -AssistantText '' -Force @('charlie'))
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'charlie'
        }
    }
    It 'does not duplicate a Force-named fact that also scored' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'pester' -AssistantText '' -Force @('alpha'))
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'alpha'
        }
    }
    It 'returns a Force-named fact whole even when its body alone exceeds CapChars' {
        InModuleScope PowerGenAI {
            $big = @(
                @{ Name = 'huge'; Description = 'anything'; Triggers = @(); Body = ('z' * 900); Type = 'project'; Source = 'human' }
            )
            $sel = @(Select-GenAIRecalledMemory -Memories $big -UserText 'nothing relevant' -AssistantText '' -Force @('huge') -CapChars 500)
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'huge'
            $sel[0].Body.Length | Should -Be 900
        }
    }
    It 'matches a Force name case-insensitively (safe by construction, not by caller discipline)' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'nothing relevant' -AssistantText '' -Force @('Charlie'))
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'charlie'
        }
    }
    It 'tolerates an empty memory set and empty turn text' {
        InModuleScope PowerGenAI {
            @(Select-GenAIRecalledMemory -Memories @() -UserText 'anything' -AssistantText '').Count | Should -Be 0
            @(Select-GenAIRecalledMemory -Memories @() -UserText '' -AssistantText '').Count | Should -Be 0
        }
    }
}
