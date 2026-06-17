BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAITitleToken' {
    It 'lowercases and hyphenates a plain title' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text 'Firewall RDP Investigation' | Should -Be 'firewall-rdp-investigation'
        }
    }
    It 'strips wrapping quotes and a leading markdown marker' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text '## "Login Anomaly Review"' | Should -Be 'login-anomaly-review'
        }
    }
    It 'takes only the first non-blank line' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text "`n  Title Here `nignored second line" | Should -Be 'title-here'
        }
    }
    It 'removes unsafe characters and collapses separators' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text 'rdp / login: 99% !!!' | Should -Be 'rdp-login-99'
        }
    }
    It 'caps very long input' {
        InModuleScope PowerGenAI {
            $t = ConvertTo-GenAITitleToken -Text ('word ' * 40)
            $t.Length | Should -BeLessOrEqual 48
        }
    }
    It 'returns empty for blank or pure-garbage input' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text '' | Should -Be ''
            ConvertTo-GenAITitleToken -Text '!!! @@@ ###' | Should -Be ''
        }
    }
    It 'rejects reserved Windows device names' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAITitleToken -Text 'CON'  | Should -Be ''
            ConvertTo-GenAITitleToken -Text 'nul'  | Should -Be ''
            ConvertTo-GenAITitleToken -Text 'COM1' | Should -Be ''
            ConvertTo-GenAITitleToken -Text 'lpt9' | Should -Be ''
        }
    }
}

Describe 'Get-GenAITitleMessages' {
    It 'returns a system instruction plus a user transcript' {
        InModuleScope PowerGenAI {
            $m = Get-GenAITitleMessages -History @(@{ role = 'user'; content = 'hi there' })
            $m.Count | Should -Be 2
            $m[0].role | Should -Be 'system'
            $m[1].role | Should -Be 'user'
            $m[1].content | Should -Match 'hi there'
        }
    }
    It 'caps the transcript to the first six turns' {
        InModuleScope PowerGenAI {
            $hist = 1..10 | ForEach-Object { @{ role = 'user'; content = "turn$_" } }
            $m = Get-GenAITitleMessages -History $hist
            $m[1].content | Should -Match 'turn6'
            $m[1].content | Should -Not -Match 'turn7'
        }
    }
}

Describe 'Get-GenAIAutoTitle' {
    It 'turns a model title into a token' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'Firewall RDP Investigation' }
            $h = @(@{ role = 'user'; content = 'my firewall blocks rdp' }, @{ role = 'assistant'; content = 'check rule X' })
            Get-GenAIAutoTitle -History $h | Should -Be 'firewall-rdp-investigation'
        }
    }
    It 'returns empty when the call throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'boom' }
            $h = @(@{ role = 'user'; content = 'a' }, @{ role = 'assistant'; content = 'b' })
            Get-GenAIAutoTitle -History $h | Should -Be ''
        }
    }
    It 'does not call the model when history is too short' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'should not run' }
            Get-GenAIAutoTitle -History @(@{ role = 'user'; content = 'hi' }) | Should -Be ''
            Should -Invoke Invoke-GenAIBuildCall -Times 0
        }
    }
}
