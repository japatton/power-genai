BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIDoctor' {
    It 'registers the /doctor slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.Keys | Should -Contain 'doctor'
        }
    }

    It 'runs without throwing and writes to the console' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-GenAISessionList { @() }
            { Get-GenAIDoctor } | Should -Not -Throw
            Should -Invoke Write-Host -Times 1 -Scope It
        }
    }

    It 'reports WARN when neither GENAI_API_KEY nor GEMINI_API_KEY is set' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-GenAISessionList { @() }
            $savedGenai = $env:GENAI_API_KEY
            $savedGemini = $env:GEMINI_API_KEY
            $script:genAIProvider = $null
            try {
                $env:GENAI_API_KEY = $null
                $env:GEMINI_API_KEY = $null
                Get-GenAIDoctor
                Should -Invoke Write-Host -ParameterFilter {
                    $Object -match 'WARN' -and $Object -match 'API key'
                } -Times 1
            } finally {
                $env:GENAI_API_KEY = $savedGenai
                $env:GEMINI_API_KEY = $savedGemini
            }
        }
    }

    It 'reports OK when an API key is set' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-GenAISessionList { @() }
            $savedGenai = $env:GENAI_API_KEY
            try {
                $env:GENAI_API_KEY = 'dummy-not-real'
                Get-GenAIDoctor
                Should -Invoke Write-Host -ParameterFilter {
                    $Object -match 'OK' -and $Object -match 'API key'
                } -Times 1
            } finally {
                $env:GENAI_API_KEY = $savedGenai
            }
        }
    }

    It 'reports the active model' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-GenAISessionList { @() }
            $script:genAIActiveModel = 'doctor-test-model'
            Get-GenAIDoctor
            Should -Invoke Write-Host -ParameterFilter {
                $Object -match 'Active model' -and $Object -match 'doctor-test-model'
            } -Times 1
        }
    }

    It 'falls back to the default model when none is set' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-GenAISessionList { @() }
            $script:genAIActiveModel = $null
            $expected = Get-GenAIDefaultModel
            Get-GenAIDoctor
            Should -Invoke Write-Host -ParameterFilter {
                $Object -match 'Active model' -and $Object -match [regex]::Escape($expected)
            } -Times 1
        }
    }

    It 'reports the session count' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-GenAISessionList { @(@{ Name = 'a' }, @{ Name = 'b' }) }
            Get-GenAIDoctor
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Sessions: 2' } -Times 1
        }
    }
}
