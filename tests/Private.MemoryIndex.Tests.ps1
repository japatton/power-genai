BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAIMemoryIndex' {
    It 'returns an empty string when there are no memories' {
        InModuleScope PowerGenAI {
            Format-GenAIMemoryIndex -Memories @() | Should -Be ''
        }
    }
    It 'renders a header and one line per memory with type and description' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(
                @{ Name = 'a-fact'; Description = 'about a'; Type = 'user';    Scope = 'global' }
                @{ Name = 'b-fact'; Description = 'about b'; Type = 'project'; Scope = 'workspace' }
            )
            $txt | Should -Match 'KNOWN FACTS'
            $txt | Should -Match '(?m)^- a-fact \(user\): about a$'
            $txt | Should -Match '(?m)^- b-fact \(project\): about b$'
        }
    }
    It 'tells the model to ask when it needs a facts detail' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'n'; Description = 'd'; Type = 'user'; Scope = 'global' })
            $txt | Should -Match "if you need a fact's detail, say which one you need"
        }
    }
    It 'caps the output and says how many were omitted' {
        InModuleScope PowerGenAI {
            $many = 1..400 | ForEach-Object {
                @{ Name = "fact-$_"; Description = ('x' * 60); Type = 'project'; Scope = 'workspace' }
            }
            $txt = Format-GenAIMemoryIndex -Memories $many -MaxChars 1000
            $txt.Length | Should -BeLessOrEqual 1000
            $txt | Should -Match 'more not shown'
        }
    }
    It 'falls back to the name when a description is missing' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'bare'; Description = ''; Type = 'user'; Scope = 'global' })
            $txt | Should -Match '(?m)^- bare \(user\)$'
        }
    }
    It 'returns an empty string when MaxChars is zero' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'n'; Description = 'd'; Type = 'user'; Scope = 'global' }) -MaxChars 0
            $txt | Should -Be ''
        }
    }
    It 'returns an empty string when MaxChars is negative' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'n'; Description = 'd'; Type = 'user'; Scope = 'global' }) -MaxChars -5
            $txt | Should -Be ''
        }
    }
    It 'never exceeds MaxChars even when a single record line alone is longer than the cap' {
        InModuleScope PowerGenAI {
            $cap = 200
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'huge'; Description = ('y' * 250); Type = 'user'; Scope = 'global' }) -MaxChars $cap
            $txt.Length | Should -BeLessOrEqual $cap
        }
    }
    It 'never emits a partial omitted-count notice for a cap too small to fit the full phrase' {
        InModuleScope PowerGenAI {
            $many = 1..400 | ForEach-Object {
                @{ Name = "fact-$_"; Description = ('x' * 60); Type = 'project'; Scope = 'workspace' }
            }
            $txt = Format-GenAIMemoryIndex -Memories $many -MaxChars 160
            $txt.Length | Should -BeLessOrEqual 160
            $hasPartialNotice = ($txt -match '- \.\.\.') -and ($txt -notmatch 'more not shown')
            $hasPartialNotice | Should -Be $false
        }
    }
}
