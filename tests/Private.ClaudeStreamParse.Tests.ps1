BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertFrom-GenAIClaudeStreamLine' {
    It 'extracts a text delta from a content_block_delta stream_event' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'stream_event'; event = @{ type = 'content_block_delta'; delta = @{ type = 'text_delta'; text = 'Hello' } } } | ConvertTo-Json -Depth 6 -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Text | Should -Be 'Hello'
            $p.Done | Should -BeFalse
        }
    }
    It 'parses the result event: Done, SessionId, OpenAI-mapped Usage, IsError' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'result'; is_error = $false; result = 'full'; session_id = 'sess-9'; usage = @{ input_tokens = 100; output_tokens = 20 } } | ConvertTo-Json -Depth 6 -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Done | Should -BeTrue
            $p.SessionId | Should -Be 'sess-9'
            $p.Usage.prompt_tokens | Should -Be 100
            $p.Usage.completion_tokens | Should -Be 20
            $p.Usage.total_tokens | Should -Be 120
            $p.IsError | Should -BeFalse
        }
    }
    It 'flags an error result' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'result'; is_error = $true; result = 'overloaded'; session_id = 's' } | ConvertTo-Json -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Done | Should -BeTrue
            $p.IsError | Should -BeTrue
        }
    }
    It 'returns defaults for a non-text event (system/init)' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'system'; subtype = 'init'; session_id = 's'; tools = @() } | ConvertTo-Json -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Text | Should -Be ''
            $p.Done | Should -BeFalse
        }
    }
    It 'never throws on malformed JSON or blank lines' {
        InModuleScope PowerGenAI {
            (ConvertFrom-GenAIClaudeStreamLine -Line '').Text | Should -Be ''
            (ConvertFrom-GenAIClaudeStreamLine -Line '   ').Done | Should -BeFalse
            (ConvertFrom-GenAIClaudeStreamLine -Line '{not json').Text | Should -Be ''
        }
    }
}
