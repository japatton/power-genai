BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertFrom-GenAIStreamChunk' {
    It 'extracts the delta content from a data line' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIStreamChunk -Line 'data: {"choices":[{"delta":{"content":"Hi"}}]}'
            $r.Done | Should -BeFalse
            $r.Text | Should -Be 'Hi'
        }
    }

    It 'reports Done on the [DONE] sentinel' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIStreamChunk -Line 'data: [DONE]'
            $r.Done | Should -BeTrue
            $r.Text | Should -Be ''
        }
    }

    It 'returns empty for a blank line' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIStreamChunk -Line ''
            $r.Done | Should -BeFalse
            $r.Text | Should -Be ''
        }
    }

    It 'ignores keep-alive / comment lines' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIStreamChunk -Line ': keep-alive'
            $r.Done | Should -BeFalse
            $r.Text | Should -Be ''
        }
    }

    It 'does not throw on malformed JSON' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIStreamChunk -Line 'data: {not valid json'
            $r.Done | Should -BeFalse
            $r.Text | Should -Be ''
        }
    }

    It 'returns empty text for a delta without content (e.g. role chunk)' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIStreamChunk -Line 'data: {"choices":[{"delta":{"role":"assistant"}}]}'
            $r.Done | Should -BeFalse
            $r.Text | Should -Be ''
        }
    }
}
