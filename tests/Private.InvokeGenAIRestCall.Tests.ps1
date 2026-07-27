BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origGenai = $env:GENAI_API_KEY
    $script:origGemini = $env:GEMINI_API_KEY
}

AfterAll {
    # Restore the caller's env so the test run never clobbers a real GENAI_API_KEY.
    $env:GENAI_API_KEY = $script:origGenai
    $env:GEMINI_API_KEY = $script:origGemini
}

Describe 'Invoke-GenAIRestCall' {
    It 'throws when no API key is set' {
        InModuleScope PowerGenAI {
            $savedNew = $env:GENAI_API_KEY; $savedOld = $env:GEMINI_API_KEY
            $env:GENAI_API_KEY = $null; $env:GEMINI_API_KEY = $null
            try {
                { Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get' } |
                    Should -Throw -ExpectedMessage '*GENAI_API_KEY*'
            } finally {
                $env:GENAI_API_KEY = $savedNew; $env:GEMINI_API_KEY = $savedOld
            }
        }
    }

    It 'serializes the hashtable body to JSON on POST' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = 'test-key'
            Mock Invoke-RestMethod { @{ ok = $true } }
            $body = @{ model = 'm'; messages = @(@{ role = 'user'; content = 'hi' }) }
            Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'Post' -and ($Body | ConvertFrom-Json).model -eq 'm'
            }
        }
    }

    It 'sends the GENAI_API_KEY as a Bearer token' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = 'primary-key'
            Mock Invoke-RestMethod { @{} }
            Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Headers.Authorization -eq 'Bearer primary-key'
            }
        }
    }

    It 'falls back to GEMINI_API_KEY when GENAI_API_KEY is absent' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = $null
            $env:GEMINI_API_KEY = 'legacy-key'
            Mock Invoke-RestMethod { @{} }
            try {
                Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get'
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Headers.Authorization -eq 'Bearer legacy-key'
                }
            } finally { $env:GEMINI_API_KEY = $null }
        }
    }

    # -- Opt-in timeout: the shared default must stay unbounded for every existing caller. --

    It 'omits TimeoutSec entirely when no caller asks for one' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = 'test-key'
            Mock Invoke-RestMethod { @{ ok = $true } }
            Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body @{ model = 'm' }
            # $null -eq $TimeoutSec, NOT $PSBoundParameters.ContainsKey('TimeoutSec'): Pester does
            # not populate $PSBoundParameters inside a -ParameterFilter, so the ContainsKey form is
            # always $true and asserts nothing (it passed even with the implementation mutated to
            # always splat). An unbound mock parameter is $null, so this form fails under that
            # mutation - which is the whole point of this guard, since a regression here would send
            # -TimeoutSec 0 on every /buildfeature, /apply, /compact and /task call.
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $null -eq $TimeoutSec
            }
        }
    }
    It 'forwards an explicit TimeoutSec to Invoke-RestMethod' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = 'test-key'
            Mock Invoke-RestMethod { @{ ok = $true } }
            Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body @{ model = 'm' } -TimeoutSec 42
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $TimeoutSec -eq 42 }
        }
    }
}
