BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIFeatureSystemPrompt' {
    It 'is pure: the same inputs return the exact same string on repeat calls' {
        InModuleScope PowerGenAI {
            $a = Get-GenAIFeatureSystemPrompt -JsonMode
            $b = Get-GenAIFeatureSystemPrompt -JsonMode
            $a | Should -BeExactly $b
        }
    }
    It 'fence mode (no -JsonMode) contains the fenced format contract' {
        InModuleScope PowerGenAI {
            $prompt = Get-GenAIFeatureSystemPrompt
            $prompt | Should -Match 'COMMAND: <one lowercase word'
            $prompt | Should -Match '```powershell'
        }
    }
    It 'JSON mode contains the JSON envelope format contract' {
        InModuleScope PowerGenAI {
            $prompt = Get-GenAIFeatureSystemPrompt -JsonMode
            $prompt | Should -Match '"commandType": "Action" or "Prompt"'
            $prompt | Should -Not -Match 'COMMAND: <one lowercase word'
        }
    }
    It 'appends a Reference implementation block when -ExampleSource is supplied' {
        InModuleScope PowerGenAI {
            $prompt = Get-GenAIFeatureSystemPrompt -ExampleSource 'function Foo {}'
            $prompt | Should -Match 'Reference implementation'
            $prompt | Should -Match 'function Foo \{\}'
        }
    }
    It 'omits the Reference implementation block when -ExampleSource is blank' {
        InModuleScope PowerGenAI {
            $prompt = Get-GenAIFeatureSystemPrompt -ExampleSource ''
            $prompt | Should -Not -Match 'Reference implementation'
        }
    }
    It 'omits the Reference implementation block when -ExampleSource is whitespace-only' {
        InModuleScope PowerGenAI {
            $prompt = Get-GenAIFeatureSystemPrompt -ExampleSource "   `n  "
            $prompt | Should -Not -Match 'Reference implementation'
        }
    }
    It 'always includes the shared contract core regardless of mode' {
        InModuleScope PowerGenAI {
            $fence = Get-GenAIFeatureSystemPrompt
            $json  = Get-GenAIFeatureSystemPrompt -JsonMode
            foreach ($p in @($fence, $json)) {
                $p | Should -Match 'You are a PowerShell 7 \(pwsh\) engineer writing ONE feature'
                $p | Should -Match 'Do NOT write comment-based help'
            }
        }
    }
    It 'always includes the STARK gateway card regardless of mode' {
        InModuleScope PowerGenAI {
            $fence = Get-GenAIFeatureSystemPrompt
            $json  = Get-GenAIFeatureSystemPrompt -JsonMode
            foreach ($p in @($fence, $json)) {
                $p | Should -Match 'STARK API'
                $p | Should -Match 'Invoke-GenAIRestCall'
            }
        }
    }
}
