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
    It 'states that bodies are available on request so the model does not invent them' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'n'; Description = 'd'; Type = 'user'; Scope = 'global' })
            $txt | Should -Match 'index'
        }
    }
    It 'caps the output and says how many were omitted' {
        InModuleScope PowerGenAI {
            $many = 1..400 | ForEach-Object {
                @{ Name = "fact-$_"; Description = ('x' * 60); Type = 'project'; Scope = 'workspace' }
            }
            $txt = Format-GenAIMemoryIndex -Memories $many -MaxChars 1000
            $txt.Length | Should -BeLessOrEqual 1200
            $txt | Should -Match 'more not shown'
        }
    }
    It 'falls back to the name when a description is missing' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'bare'; Description = ''; Type = 'user'; Scope = 'global' })
            $txt | Should -Match '(?m)^- bare \(user\)$'
        }
    }
}
