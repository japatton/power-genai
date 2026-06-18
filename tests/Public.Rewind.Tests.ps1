BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIRewindMessages (pure helper)' {
    It 'removes 1 exchange from a 4-message history, leaving 2' {
        InModuleScope PowerGenAI {
            $h = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
                @{ role = 'user'; content = 'q2' }
                @{ role = 'assistant'; content = 'a2' }
            )
            $result = @(Invoke-GenAIRewindMessages -Messages $h -Count 1)
            $result.Count | Should -Be 2
            $result[0].content | Should -Be 'q1'
            $result[1].content | Should -Be 'a1'
        }
    }

    It 'removes 2 exchanges from a 4-message history, leaving 0' {
        InModuleScope PowerGenAI {
            $h = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
                @{ role = 'user'; content = 'q2' }
                @{ role = 'assistant'; content = 'a2' }
            )
            $result = @(Invoke-GenAIRewindMessages -Messages $h -Count 2)
            $result.Count | Should -Be 0
        }
    }

    It 'returns empty for a null history' {
        InModuleScope PowerGenAI {
            $result = @(Invoke-GenAIRewindMessages -Messages $null -Count 1)
            $result.Count | Should -Be 0
        }
    }

    It 'returns unchanged for a system-only history' {
        InModuleScope PowerGenAI {
            $h = @(
                @{ role = 'system'; content = 's1' }
                @{ role = 'system'; content = 's2' }
            )
            $result = @(Invoke-GenAIRewindMessages -Messages $h -Count 3)
            $result.Count | Should -Be 2
            $result[0].content | Should -Be 's1'
            $result[1].content | Should -Be 's2'
        }
    }

    It 'preserves a leading system turn ([system,user,assistant] rewind 1 -> [system])' {
        InModuleScope PowerGenAI {
            $h = @(
                @{ role = 'system'; content = 'sys' }
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
            )
            $result = @(Invoke-GenAIRewindMessages -Messages $h -Count 1)
            $result.Count | Should -Be 1
            $result[0].role | Should -Be 'system'
        }
    }

    It 'does not mutate the input array' {
        InModuleScope PowerGenAI {
            $h = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
            )
            $null = Invoke-GenAIRewindMessages -Messages $h -Count 1
            $h.Count | Should -Be 2
        }
    }

    It 'treats Count less than 1 as no change' {
        InModuleScope PowerGenAI {
            $h = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
            )
            $result = @(Invoke-GenAIRewindMessages -Messages $h -Count 0)
            $result.Count | Should -Be 2
        }
    }
}

Describe 'Invoke-GenAIRewind (command)' {
    It 'registers the /rewind slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.Keys | Should -Contain 'rewind'
        }
    }

    It 'mutates $script:genAIChatHistory by removing the last exchange' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
                @{ role = 'user'; content = 'q2' }
                @{ role = 'assistant'; content = 'a2' }
            )
            Invoke-GenAIRewind -CommandInput ''
            @($script:genAIChatHistory).Count | Should -Be 2
            $script:genAIChatHistory[0].content | Should -Be 'q1'
        }
    }

    It 'clears $script:genAILastUsage after a rewind' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAILastUsage = @{ total_tokens = 99 }
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
            )
            Invoke-GenAIRewind -CommandInput ''
            $script:genAILastUsage | Should -BeNullOrEmpty
        }
    }

    It 'prints a Cyan summary via Write-Host on success' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
            )
            Invoke-GenAIRewind -CommandInput '1'
            Should -Invoke Write-Host -ParameterFilter {
                $ForegroundColor -eq 'Cyan' -and $Object -match 'Rewound 1 exchange'
            } -Times 1
        }
    }

    It 'pluralizes exchanges for N greater than 1' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
                @{ role = 'user'; content = 'q2' }
                @{ role = 'assistant'; content = 'a2' }
            )
            Invoke-GenAIRewind -CommandInput '2'
            Should -Invoke Write-Host -ParameterFilter {
                $Object -match 'Rewound 2 exchanges'
            } -Times 1
        }
    }

    It 'warns and leaves history intact on an invalid arg' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'q1' }
                @{ role = 'assistant'; content = 'a1' }
            )
            Invoke-GenAIRewind -CommandInput 'abc'
            @($script:genAIChatHistory).Count | Should -Be 2
            Should -Invoke Write-Host -ParameterFilter { $ForegroundColor -eq 'Yellow' } -Times 1
        }
    }

    It 'warns when there is nothing to rewind' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIChatHistory = @()
            Invoke-GenAIRewind -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter {
                $ForegroundColor -eq 'Yellow' -and $Object -match 'Nothing to rewind'
            } -Times 1
        }
    }
}
