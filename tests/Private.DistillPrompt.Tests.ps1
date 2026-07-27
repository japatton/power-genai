BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAIDistillPrompt' {
    It 'returns a system and a user message' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'the build needs Pester 5' }))
            $m.Count | Should -Be 2
            $m[0].role | Should -Be 'system'
            $m[1].role | Should -Be 'user'
        }
    }
    It 'instructs the model to return JSON with the documented fields' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }))
            $m[0].content | Should -Match 'json'
            $m[0].content | Should -Match 'candidates'
            $m[0].content | Should -Match 'name'
            $m[0].content | Should -Match 'type'
            $m[0].content | Should -Match 'body'
        }
    }
    It 'names the four allowed types and never mentions a source field' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }))
            $m[0].content | Should -Match 'user'
            $m[0].content | Should -Match 'project'
            $m[0].content | Should -Match 'feedback'
            $m[0].content | Should -Match 'reference'
            # The model is never invited to set provenance; the store forces it.
            # No 'source' JSON key, and no 'source' named as a field.
            $m[0].content | Should -Not -Match '"source"'
            $m[0].content | Should -Not -Match '(?i)\bsource\b\s*[:=]'
        }
    }
    It 'states the candidate cap' {
        InModuleScope PowerGenAI {
            (@(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }) -MaxCandidates 5))[0].content |
                Should -Match '5'
        }
    }
    It 'includes the transcript with roles' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(
                @{ role = 'user'; content = 'ALPHA-TEXT' }
                @{ role = 'assistant'; content = 'BRAVO-TEXT' }
            ))
            $m[1].content | Should -Match 'ALPHA-TEXT'
            $m[1].content | Should -Match 'BRAVO-TEXT'
        }
    }
    It 'keeps only the last MaxMessages messages' {
        InModuleScope PowerGenAI {
            $hist = 1..30 | ForEach-Object { @{ role = 'user'; content = "msg$_" } }
            $m = @(ConvertTo-GenAIDistillPrompt -History $hist -MaxMessages 5)
            $m[1].content | Should -Match 'msg30'
            $m[1].content | Should -Not -Match 'msg1\b'
        }
    }
    It 'redacts secrets before they reach the model' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'password: hunter2' }))
            $m[1].content | Should -Match 'REDACTED'
            $m[1].content | Should -Not -Match 'hunter2'
        }
    }
    It 'includes the existing index when given, so known facts are not re-proposed' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }) -Index 'KNOWN-INDEX-TEXT')
            $m[1].content | Should -Match 'KNOWN-INDEX-TEXT'
        }
    }
    It 'tolerates an empty history without throwing' {
        InModuleScope PowerGenAI {
            { ConvertTo-GenAIDistillPrompt -History @() } | Should -Not -Throw
            @(ConvertTo-GenAIDistillPrompt -History @()).Count | Should -Be 2
        }
    }
}
