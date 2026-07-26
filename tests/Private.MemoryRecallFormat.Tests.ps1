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
    It 'renders a body verbatim with no truncation marker when it fits just under the -CapChars boundary' {
        InModuleScope PowerGenAI {
            $name = 'boundaryfact'
            $header = 'RECALLED MEMORY (full text of the facts relevant to this message).'
            $prefix = "`n`n## $name`n"
            $cap = 6000
            $available = $cap - $header.Length - $prefix.Length
            $body = 'z' * ($available - 20)
            $r = @(@{ Name = $name; Type = 'project'; Description = 'd'; Body = $body })
            $txt = Format-GenAIRecalledMemory -Recalled $r -CapChars $cap
            $txt | Should -Match ([regex]::Escape($body))
            $txt | Should -Not -Match 'truncated for length'
            $txt.Length | Should -BeLessOrEqual $cap
        }
    }
    It 'truncates at a word boundary and marks it, never mid-word, when a body overflows the -CapChars boundary' {
        InModuleScope PowerGenAI {
            $name = 'boundaryfact'
            $header = 'RECALLED MEMORY (full text of the facts relevant to this message).'
            $prefix = "`n`n## $name`n"
            $cap = 6000
            $available = $cap - $header.Length - $prefix.Length
            $word = 'sentinelword'
            $tokenCount = [int]([Math]::Ceiling(($available + 500) / ($word.Length + 1))) + 1
            $body = (1..$tokenCount | ForEach-Object { $word }) -join ' '
            $r = @(@{ Name = $name; Type = 'project'; Description = 'd'; Body = $body })
            $txt = Format-GenAIRecalledMemory -Recalled $r -CapChars $cap
            $txt.Length | Should -BeLessOrEqual $cap
            $txt | Should -Match 'truncated for length'
            $match = [regex]::Match($txt, '(\S+) \[\.\.\. truncated for length\]')
            $match.Success | Should -BeTrue
            $match.Groups[1].Value | Should -Be $word
        }
    }
    It 'truncates an oversized forced-style body with a marker instead of dropping the fact' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'huge'; Type = 'project'; Description = 'd'; Body = ('bigword ' * 3000).Trim() })
            $txt = Format-GenAIRecalledMemory -Recalled $r -CapChars 500
            $txt | Should -Match 'huge'
            $txt | Should -Match 'truncated for length'
            $txt.Length | Should -BeLessOrEqual 500
        }
    }
    It 'skips a see-also line for a link whose casing differs from an already-recalled fact name' {
        InModuleScope PowerGenAI {
            $r = @(
                @{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[Bravo]]' }
                @{ Name = 'bravo'; Type = 'project'; Description = 'db'; Body = 'bravo body' }
            )
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $r
            $txt | Should -Not -Match 'See also'
        }
    }
    It 'collapses duplicate links that differ only in casing to one see-also line' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[bravo]] and also [[Bravo]]' })
            $all = $r + @(@{ Name = 'bravo'; Type = 'reference'; Description = 'db'; Body = 'bravo body' })
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $all
            ([regex]::Matches($txt, '- bravo \(reference\): db')).Count | Should -Be 1
        }
    }
    It 'resolves the real link when a body has an unmatched opening bracket pair before it' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[unclosed and more text [[bravo]]' })
            $all = $r + @(@{ Name = 'bravo'; Type = 'reference'; Description = 'db'; Body = 'BRAVO-BODY-TEXT' })
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $all
            $txt | Should -Match '- bravo \(reference\): db'
        }
    }
    It 'never keeps a chopped fragment of a long unspaced run (e.g. a URL) when the truncation budget lands inside it' {
        InModuleScope PowerGenAI {
            $r = @(
                @{ Name = 'firstfact'; Type = 'project'; Description = 'd1'; Body = ('y' * 5500) }
                @{ Name = 'urlfact'; Type = 'project'; Description = 'd2'; Body = ('https://example.com/' + ('a' * 1000) + ' and some trailing prose here') }
            )
            $txt = Format-GenAIRecalledMemory -Recalled $r -CapChars 6000
            $txt.Length | Should -BeLessOrEqual 6000
            $txt | Should -Match 'urlfact'
            $txt | Should -Match 'truncated for length'
            # The unspaced run must never appear chopped - either it is fully absent, or it is
            # nowhere followed directly by the marker with a partial (non-whole) prefix of itself.
            $txt | Should -Not -Match 'example\.com'
        }
    }
    It 'renders the header from the single shared definition so the reservation cannot drift' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'd'; Body = 'body' })
            (Format-GenAIRecalledMemory -Recalled $r).StartsWith((Get-GenAIRecalledMemoryHeader)) | Should -BeTrue
        }
    }
    It 'omits the truncation marker entirely rather than slicing it mid-phrase when the cap leaves no room for it' {
        InModuleScope PowerGenAI {
            $name = 'n'
            $header = 'RECALLED MEMORY (full text of the facts relevant to this message).'
            $prefix = "`n`n## $name`n"
            # Room for the header and the heading, but not for a full "[... truncated for length]" marker.
            $cap = $header.Length + $prefix.Length + 5
            $r = @(@{ Name = $name; Type = 'project'; Description = 'd'; Body = ('word ' * 500) })
            $txt = Format-GenAIRecalledMemory -Recalled $r -CapChars $cap
            $txt.Length | Should -BeLessOrEqual $cap
            $txt | Should -Match $name
            $txt | Should -Not -Match '\[\.\.\.'
        }
    }
}

Describe 'Get-GenAIRecalledMemoryOverhead' {
    It 'reserves exactly the header plus 6 characters and the name per fact' {
        InModuleScope PowerGenAI {
            $m = @(@{ Name = 'alpha' }, @{ Name = 'be' })
            $expected = (Get-GenAIRecalledMemoryHeader).Length + (6 + 5) + (6 + 2)
            Get-GenAIRecalledMemoryOverhead -Memories $m -K 3 | Should -Be $expected
        }
    }
    It 'reserves the K longest names, the worst case for any K that could be selected' {
        InModuleScope PowerGenAI {
            $m = @(@{ Name = 'a' }, @{ Name = 'bbbbbbbbbb' }, @{ Name = 'cccccccccccccccccccc' })
            $expected = (Get-GenAIRecalledMemoryHeader).Length + (6 + 20) + (6 + 10)
            Get-GenAIRecalledMemoryOverhead -Memories $m -K 2 | Should -Be $expected
        }
    }
    It 'is just the header for an empty store or a non-positive K' {
        InModuleScope PowerGenAI {
            $h = (Get-GenAIRecalledMemoryHeader).Length
            Get-GenAIRecalledMemoryOverhead -Memories @() -K 3 | Should -Be $h
            Get-GenAIRecalledMemoryOverhead -Memories @(@{ Name = 'alpha' }) -K 0 | Should -Be $h
        }
    }
    It 'ignores nameless records rather than counting them' {
        InModuleScope PowerGenAI {
            $expected = (Get-GenAIRecalledMemoryHeader).Length + (6 + 5)
            Get-GenAIRecalledMemoryOverhead -Memories @($null, @{ Name = '  ' }, @{ Name = 'alpha' }) -K 3 |
                Should -Be $expected
        }
    }
    It 'covers the real per-fact structure Format emits (reservation is never short)' {
        # Prove the 6 is not a guess: render one fact under a huge cap and check the block is exactly
        # header + prefix + body long. If Format's heading shape ever changes, this fails here rather
        # than as a mysterious mid-fact truncation in production.
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'd'; Body = 'the body' })
            $txt = Format-GenAIRecalledMemory -Recalled $r -CapChars 100000
            $txt.Length | Should -Be ((Get-GenAIRecalledMemoryOverhead -Memories $r -K 1) + 'the body'.Length)
        }
    }
}
