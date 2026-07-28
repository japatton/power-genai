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

    Context 'worked-example contamination fix (fix for a real defect: a local-validator request reproduced the AI-calling example verbatim)' {
        It 'labels the gateway card as conditional, not standing instruction, in both modes' {
            InModuleScope PowerGenAI {
                foreach ($p in @((Get-GenAIFeatureSystemPrompt), (Get-GenAIFeatureSystemPrompt -JsonMode))) {
                    $p | Should -Match '(?i)reach for this ONLY if'
                }
            }
        }
        It 'the PRIMARY worked example section makes no gateway call, in both modes' {
            InModuleScope PowerGenAI {
                foreach ($p in @((Get-GenAIFeatureSystemPrompt), (Get-GenAIFeatureSystemPrompt -JsonMode))) {
                    $startIdx = $p.IndexOf('Primary worked example')
                    $endIdx   = $p.IndexOf('Secondary worked example')
                    $startIdx | Should -BeGreaterThan 0
                    $endIdx   | Should -BeGreaterThan $startIdx
                    $primarySection = $p.Substring($startIdx, $endIdx - $startIdx)
                    $primarySection | Should -Not -Match 'Invoke-GenAIRestCall'
                    $primarySection | Should -Match 'wordcount'
                }
            }
        }
        It 'the SECONDARY worked example is still present and reachable, labeled conditional, in both modes' {
            InModuleScope PowerGenAI {
                foreach ($p in @((Get-GenAIFeatureSystemPrompt), (Get-GenAIFeatureSystemPrompt -JsonMode))) {
                    $p | Should -Match '(?i)Secondary worked example.*AI-CALLING'
                    $p | Should -Match '(?i)ONLY when the feature request'
                    $p | Should -Match 'Invoke-GenAIRestCall'
                }
            }
        }
        It 'the JSON and fence worked examples stay in step: same two command names, same order' {
            InModuleScope PowerGenAI {
                $fence = Get-GenAIFeatureSystemPrompt
                $json  = Get-GenAIFeatureSystemPrompt -JsonMode
                # Fence variant: COMMAND: wordcount before COMMAND: ask
                ($fence.IndexOf('COMMAND: wordcount')) | Should -BeGreaterThan -1
                ($fence.IndexOf('COMMAND: ask')) | Should -BeGreaterThan ($fence.IndexOf('COMMAND: wordcount'))
                # JSON variant: "command":"wordcount" before "command":"ask"
                ($json.IndexOf('"command":"wordcount"')) | Should -BeGreaterThan -1
                ($json.IndexOf('"command":"ask"')) | Should -BeGreaterThan ($json.IndexOf('"command":"wordcount"'))
            }
        }
        It 'the JSON primary worked example is valid, parseable JSON with a local (non-network) body' {
            InModuleScope PowerGenAI {
                $json = Get-GenAIFeatureSystemPrompt -JsonMode
                $m = [regex]::Match($json, '(?s)\{"command":"wordcount".*?"testHint":"[^"]*"\}')
                $m.Success | Should -BeTrue
                $obj = $m.Value | ConvertFrom-Json
                $obj.command | Should -Be 'wordcount'
                $obj.body | Should -Not -Match 'Invoke-GenAIRestCall'
                $obj.body | Should -Match 'CommandInput'
            }
        }
    }
}
