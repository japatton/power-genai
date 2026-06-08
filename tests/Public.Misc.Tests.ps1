BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAINativeCommand' {
    It 'evaluates a human-typed expression and returns its result' {
        InModuleScope PowerGenAI { Invoke-GenAINativeCommand -CommandLine '1+1' | Should -Be 2 }
    }
    It 'shows usage on empty input' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAINativeCommand -CommandLine ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Usage' } -Times 1
        }
    }
}

Describe 'Set-GenAIContext' {
    It 'appends a system turn to the conversation history' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            Mock Write-Host { }
            Set-GenAIContext -ContextDescription 'I am a dev'
            $script:genAIChatHistory[-1].role | Should -Be 'system'
            $script:genAIChatHistory[-1].content | Should -Match 'I am a dev'
        }
    }
}

Describe 'Get-GenAICodeReview' {
    It 'builds a review prompt containing the file content' {
        InModuleScope PowerGenAI {
            $file = Join-Path ([System.IO.Path]::GetTempPath()) ('rev_' + [guid]::NewGuid().ToString('N') + '.txt')
            Set-Content -Path $file -Value 'SECRET_MARKER_123'
            try {
                $p = Get-GenAICodeReview -FilePath $file
                $p | Should -Match 'SECRET_MARKER_123'
                $p | Should -Match 'review'
            } finally { Remove-Item $file -Force }
        }
    }
    It 'throws on a missing file' {
        InModuleScope PowerGenAI { { Get-GenAICodeReview -FilePath 'Z:\nope\missing.txt' } | Should -Throw }
    }
}

Describe 'Invoke-GenAIWebResearch' {
    It 'builds a research prompt for the topic' {
        InModuleScope PowerGenAI { Invoke-GenAIWebResearch -Topic 'PowerShell' | Should -Match 'PowerShell' }
    }
}

Describe 'Invoke-GenAIQuery' {
    It 'calls the gateway with the default model and formats the reply' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'the answer' }
            Mock Format-AIResponse { }
            Invoke-GenAIQuery -Prompt 'a question'
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            Should -Invoke Format-AIResponse -ParameterFilter { $Text -eq 'the answer' } -Times 1
        }
    }
}

Describe 'Get-GenAIModels' {
    It 'requests the models endpoint and prints rows without throwing' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { [pscustomobject]@{ data = @([pscustomobject]@{ id = 'm1'; object = 'model'; owned_by = 'x' }) } }
            Mock Write-Host { }
            { Get-GenAIModels } | Should -Not -Throw
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
        }
    }
}
