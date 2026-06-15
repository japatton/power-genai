BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAICompactionMessages' {
    It 'builds a system compress instruction + a user transcript' {
        InModuleScope PowerGenAI {
            $hist = @(
                @{ role = 'user'; content = 'how do I list services' },
                @{ role = 'assistant'; content = 'Get-Service' }
            )
            $m = @(Get-GenAICompactionMessages -History $hist)
            $m[0].role | Should -Be 'system'
            $m[0].content | Should -Match 'summary'
            $m[1].role | Should -Be 'user'
            $m[1].content | Should -Match 'list services'
            $m[1].content | Should -Match 'Get-Service'
        }
    }
    It 'appends a focus hint when given' {
        InModuleScope PowerGenAI {
            $m = @(Get-GenAICompactionMessages -History @(@{ role='user'; content='x' }) -Focus 'the firewall decisions')
            $m[0].content | Should -Match 'firewall decisions'
        }
    }
    It 'omits the focus line when not given' {
        InModuleScope PowerGenAI {
            $m = @(Get-GenAICompactionMessages -History @(@{ role='user'; content='x' }))
            $m[0].content | Should -Not -Match 'Focus on'
        }
    }
}

Describe 'Get-GenAICompactedHistory' {
    It 'prepends the summary and keeps the last KeepRecent original messages' {
        InModuleScope PowerGenAI {
            $hist = @(
                @{ role='user'; content='m1' }, @{ role='assistant'; content='m2' },
                @{ role='user'; content='m3' }, @{ role='assistant'; content='m4' },
                @{ role='user'; content='m5' }, @{ role='assistant'; content='m6' }
            )
            $new = @(Get-GenAICompactedHistory -History $hist -Summary 'SUM' -KeepRecent 4)
            $new.Count | Should -Be 5
            $new[0].role | Should -Be 'system'
            $new[0].content | Should -Match 'SUM'
            $new[0].content | Should -Match 'Earlier conversation summary'
            $new[1].content | Should -Be 'm3'
            $new[4].content | Should -Be 'm6'
        }
    }
    It 'keeps all originals when history is shorter than KeepRecent' {
        InModuleScope PowerGenAI {
            $hist = @(@{ role='user'; content='only' })
            $new = @(Get-GenAICompactedHistory -History $hist -Summary 'S' -KeepRecent 4)
            $new.Count | Should -Be 2
            $new[1].content | Should -Be 'only'
        }
    }
}
