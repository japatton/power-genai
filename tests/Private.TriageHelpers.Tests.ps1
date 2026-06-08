BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Protect-GenAISensitiveText' {
    It 'redacts password=value' {
        InModuleScope PowerGenAI {
            Protect-GenAISensitiveText -Text 'connect --password=hunter2 --host x' |
                Should -Be 'connect --password=[REDACTED] --host x'
        }
    }
    It 'redacts token with a colon separator' {
        InModuleScope PowerGenAI {
            Protect-GenAISensitiveText -Text 'token: abc123def' | Should -Be 'token: [REDACTED]'
        }
    }
    It 'redacts a Bearer token' {
        InModuleScope PowerGenAI {
            Protect-GenAISensitiveText -Text 'Authorization: Bearer xyz.987' |
                Should -Be 'Authorization: Bearer [REDACTED]'
        }
    }
    It 'redacts client_secret and apikey' {
        InModuleScope PowerGenAI {
            Protect-GenAISensitiveText -Text 'client_secret=foo apikey=bar' |
                Should -Be 'client_secret=[REDACTED] apikey=[REDACTED]'
        }
    }
    It 'leaves ordinary text untouched' {
        InModuleScope PowerGenAI {
            Protect-GenAISensitiveText -Text 'Get-Process -Name notepad' |
                Should -Be 'Get-Process -Name notepad'
        }
    }
}

Describe 'ConvertTo-GenAITriagePrompt' {
    It 'includes the title, instruction, and row data' {
        InModuleScope PowerGenAI {
            $rows = @([pscustomobject]@{ Name = 'notepad'; Path = 'C:\Windows\notepad.exe' })
            $p = ConvertTo-GenAITriagePrompt -Title 'Procs' -Instruction 'Flag anomalies.' -Rows $rows
            $p | Should -Match 'Flag anomalies\.'
            $p | Should -Match 'Procs'
            $p | Should -Match 'notepad'
        }
    }
    It 'redacts secrets in the row data' {
        InModuleScope PowerGenAI {
            $rows = @([pscustomobject]@{ Cmd = 'app --password=hunter2' })
            $p = ConvertTo-GenAITriagePrompt -Title 'X' -Instruction 'go' -Rows $rows
            $p | Should -Match '\[REDACTED\]'
            $p | Should -Not -Match 'hunter2'
        }
    }
    It 'truncates when over MaxChars and notes it' {
        InModuleScope PowerGenAI {
            $rows = @(1..50 | ForEach-Object { [pscustomobject]@{ N = $_; Pad = ('x' * 50) } })
            $p = ConvertTo-GenAITriagePrompt -Title 'Big' -Instruction 'go' -Rows $rows -MaxChars 200
            $p | Should -Match 'truncated'
        }
    }
    It 'handles no rows' {
        InModuleScope PowerGenAI {
            $p = ConvertTo-GenAITriagePrompt -Title 'Empty' -Instruction 'go' -Rows @()
            $p | Should -Match 'no items found'
        }
    }
}
