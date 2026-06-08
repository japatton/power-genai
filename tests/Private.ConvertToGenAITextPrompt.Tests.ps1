BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAITextPrompt' {
    It 'prepends the instruction and includes the body' {
        InModuleScope PowerGenAI {
            $p = ConvertTo-GenAITextPrompt -Instruction 'Explain this.' -Body 'some error text'
            $p | Should -Match 'Explain this\.'
            $p | Should -Match 'some error text'
        }
    }
    It 'redacts secrets in the body' {
        InModuleScope PowerGenAI {
            $p = ConvertTo-GenAITextPrompt -Instruction 'go' -Body 'login token=abc123'
            $p | Should -Match '\[REDACTED\]'
            $p | Should -Not -Match 'abc123'
        }
    }
    It 'keeps the head when truncating by default' {
        InModuleScope PowerGenAI {
            $body = ('HEAD ' + ('x' * 500) + ' TAIL')
            $p = ConvertTo-GenAITextPrompt -Instruction 'go' -Body $body -MaxChars 100
            $p | Should -Match 'HEAD'
            $p | Should -Match 'truncated'
            $p | Should -Not -Match 'TAIL'
        }
    }
    It 'keeps the tail with -KeepTail (for logs)' {
        InModuleScope PowerGenAI {
            $body = ('HEAD ' + ('x' * 500) + ' TAIL')
            $p = ConvertTo-GenAITextPrompt -Instruction 'go' -Body $body -MaxChars 100 -KeepTail
            $p | Should -Match 'TAIL'
            $p | Should -Not -Match 'HEAD'
        }
    }
}
