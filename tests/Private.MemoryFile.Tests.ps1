BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:good = @'
---
name: pester-5-pinned
description: The suite needs Pester 5, not 6
type: project
triggers: pester, Test, bootstrap
source: human
created: 2026-07-25T10:30:00
updated: 2026-07-25T11:00:00
---

Bootstrap installs Pester 6; the suite is Pester 5.

See also [[winci-runner]].
'@
}

Describe 'ConvertFrom-GenAIMemoryFile' {
    It 'parses every frontmatter field and the body' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:good } {
            param($C)
            $m = ConvertFrom-GenAIMemoryFile -Content $C
            $m.IsValid     | Should -BeTrue
            $m.Name        | Should -Be 'pester-5-pinned'
            $m.Description | Should -Be 'The suite needs Pester 5, not 6'
            $m.Type        | Should -Be 'project'
            $m.Source      | Should -Be 'human'
            $m.Created     | Should -Be '2026-07-25T10:30:00'
            $m.Updated     | Should -Be '2026-07-25T11:00:00'
            $m.Body        | Should -Match 'Bootstrap installs Pester 6'
            $m.Body        | Should -Match '\[\[winci-runner\]\]'
        }
    }
    It 'splits triggers into a lowercased array' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:good } {
            param($C)
            $m = ConvertFrom-GenAIMemoryFile -Content $C
            @($m.Triggers).Count | Should -Be 3
            $m.Triggers | Should -Contain 'pester'
            $m.Triggers | Should -Contain 'test'
            $m.Triggers | Should -Contain 'bootstrap'
        }
    }
    It 'defaults type to project and source to human when omitted' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n`n---`nbody"
            $m.IsValid | Should -BeTrue
            $m.Type    | Should -Be 'project'
            $m.Source  | Should -Be 'human'
            @($m.Triggers).Count | Should -Be 0
        }
    }
    It 'fails without frontmatter' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content 'just a body'
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'frontmatter'
        }
    }
    It 'fails when the frontmatter fence is never closed' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n"
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'unterminated'
        }
    }
    It 'fails without a name' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`ndescription: d`n---`nbody"
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'name'
        }
    }
    It 'rejects an unknown type' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n`ntype: episodic`n---`nb"
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'type'
        }
    }
    It 'rejects an unknown source (provenance must be trustworthy)' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n`nsource: fabricated`n---`nb"
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'source'
        }
    }
    It 'accepts source distilled' {
        InModuleScope PowerGenAI {
            (ConvertFrom-GenAIMemoryFile -Content "---`nname: n`nsource: distilled`n---`nb").Source | Should -Be 'distilled'
        }
    }
    It 'treats a --- line inside the body as literal text, not a re-opened fence' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n`n---`nbody line`n---`nmore body"
            $m.IsValid | Should -BeTrue
            $m.Body    | Should -Match '---'
        }
    }
    It 'tolerates CRLF line endings' {
        InModuleScope PowerGenAI {
            (ConvertFrom-GenAIMemoryFile -Content "---`r`nname: n`r`n---`r`nbody").Name | Should -Be 'n'
        }
    }
    It 'tolerates an empty string without throwing' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIMemoryFile -Content '' } | Should -Not -Throw
        }
    }
}

Describe 'ConvertTo-GenAIMemoryFile' {
    It 'renders frontmatter then body' {
        InModuleScope PowerGenAI {
            $txt = ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'n'; Description = 'd'; Type = 'user'; Triggers = @('a', 'b')
                Source = 'human'; Created = 'c1'; Updated = 'u1'; Body = 'the fact'
            }
            $txt | Should -Match '(?m)^---$'
            $txt | Should -Match '(?m)^name: n$'
            $txt | Should -Match '(?m)^type: user$'
            $txt | Should -Match '(?m)^triggers: a, b$'
            $txt | Should -Match '(?m)^source: human$'
            $txt | Should -Match 'the fact'
        }
    }
    It 'never emits a carriage return, so output is LF-terminated on every platform' {
        InModuleScope PowerGenAI {
            $txt = ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'n'; Description = 'd'; Type = 'user'; Triggers = @('a', 'b')
                Source = 'human'; Created = 'c1'; Updated = 'u1'; Body = 'the fact'
            }
            $txt.IndexOf([char]13) | Should -Be -1
        }
    }
    It 'round-trips through the parser without loss' {
        InModuleScope PowerGenAI {
            $orig = @{
                Name = 'round-trip'; Description = 'desc here'; Type = 'feedback'
                Triggers = @('x', 'y', 'z'); Source = 'distilled'
                Created = '2026-07-25T00:00:00'; Updated = '2026-07-25T01:00:00'
                Body = "line one`n`nline two"
            }
            $back = ConvertFrom-GenAIMemoryFile -Content (ConvertTo-GenAIMemoryFile -Memory $orig)
            $back.IsValid     | Should -BeTrue
            $back.Name        | Should -Be $orig.Name
            $back.Description | Should -Be $orig.Description
            $back.Type        | Should -Be $orig.Type
            $back.Source      | Should -Be $orig.Source
            $back.Created     | Should -Be $orig.Created
            $back.Updated     | Should -Be $orig.Updated
            ($back.Triggers -join ',') | Should -Be ($orig.Triggers -join ',')
            $back.Body        | Should -Be $orig.Body
        }
    }
    It 'renders an empty triggers list as an empty value that parses back to zero triggers' {
        InModuleScope PowerGenAI {
            $txt = ConvertTo-GenAIMemoryFile -Memory @{ Name = 'n'; Triggers = @(); Type = 'project'; Source = 'human' }
            @((ConvertFrom-GenAIMemoryFile -Content $txt).Triggers).Count | Should -Be 0
        }
    }
    It 'flattens newlines in the scalar frontmatter fields so a value cannot forge a sibling key' {
        InModuleScope PowerGenAI {
            # A multi-line description would otherwise break out of its own field and be re-parsed
            # as frontmatter. 'source' is emitted after 'description' today, so provenance survives
            # only by emission order - flattening removes the dependence on that accident.
            $txt = ConvertTo-GenAIMemoryFile -Memory @{
                Name = "na`nme"; Description = "line one`nsource: distilled"; Type = 'project'
                Triggers = @("tr`nig", 'plain'); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'b'
            }
            $back = ConvertFrom-GenAIMemoryFile -Content $txt
            $back.IsValid     | Should -BeTrue
            $back.Source      | Should -Be 'human'
            $back.Name        | Should -Be 'na me'
            $back.Description | Should -Be 'line one source: distilled'
            ($back.Triggers -join ',') | Should -Be 'tr ig,plain'
        }
    }
    It 'keeps a multi-line body intact while flattening the frontmatter' {
        InModuleScope PowerGenAI {
            $txt = ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'n'; Description = 'd'; Type = 'project'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = "first`nsecond"
            }
            (ConvertFrom-GenAIMemoryFile -Content $txt).Body | Should -Be "first`nsecond"
        }
    }
}
