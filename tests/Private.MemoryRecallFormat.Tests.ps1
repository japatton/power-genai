BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAIRecalledMemory' {
    It 'returns an empty string when nothing was recalled' {
        InModuleScope PowerGenAI {
            Format-GenAIRecalledMemory -Recalled @() | Should -Be ''
        }
    }
    It 'renders a header and each recalled body' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'd'; Body = 'the alpha fact' })
            $txt = Format-GenAIRecalledMemory -Recalled $r
            $txt | Should -Match 'RECALLED'
            $txt | Should -Match 'alpha'
            $txt | Should -Match 'the alpha fact'
        }
    }
    It 'adds a see-also index line for a wikilink, not the linked body' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[bravo]] for more' })
            $all = $r + @(@{ Name = 'bravo'; Type = 'reference'; Description = 'db'; Body = 'BRAVO-BODY-TEXT' })
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $all
            $txt | Should -Match 'bravo'
            $txt | Should -Match 'db'
            $txt | Should -Not -Match 'BRAVO-BODY-TEXT'
        }
    }
    It 'skips a link to a fact already recalled in full' {
        InModuleScope PowerGenAI {
            $r = @(
                @{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[bravo]]' }
                @{ Name = 'bravo'; Type = 'project'; Description = 'db'; Body = 'bravo body' }
            )
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $r
            # 'bravo' appears as a recalled fact heading, but there must be no see-also section for it
            $txt | Should -Not -Match 'See also'
        }
    }
    It 'silently ignores a dangling wikilink' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[ghost]]' })
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $r
            { Format-GenAIRecalledMemory -Recalled $r -AllMemories $r } | Should -Not -Throw
            $txt | Should -Not -Match 'See also'
        }
    }
    It 'does not recurse: a hop line does not pull in the linked fact of a linked fact' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[bravo]]' })
            $all = $r + @(
                @{ Name = 'bravo'; Type = 'project'; Description = 'db'; Body = 'see [[charlie]]' }
                @{ Name = 'charlie'; Type = 'project'; Description = 'CHARLIE-DESC'; Body = 'c' }
            )
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $all
            $txt | Should -Match 'bravo'
            $txt | Should -Not -Match 'CHARLIE-DESC'
        }
    }
    It 'never exceeds the cap' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'big'; Type = 'project'; Description = 'd'; Body = ('x' * 5000) })
            (Format-GenAIRecalledMemory -Recalled $r -CapChars 500).Length | Should -BeLessOrEqual 500
        }
    }
}
