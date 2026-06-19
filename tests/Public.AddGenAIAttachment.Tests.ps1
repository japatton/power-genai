BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Add-GenAIAttachment (/attach)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIPendingAttachment = $null } }
    AfterEach { InModuleScope PowerGenAI { $script:genAIPendingAttachment = $null } }
    It 'is registered as /attach' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('attach') | Should -BeTrue }
    }
    It 'stages a file for the next turn' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $f = Join-Path $TD 'log.txt'
            Set-Content -Path $f -Value "line one`nline two"
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput $f
            $script:genAIPendingAttachment.Path | Should -Be $f
            $script:genAIPendingAttachment.Content | Should -Match 'line two'
        }
    }
    It 'refuses files over 200KB' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $f = Join-Path $TD 'big.bin'
            Set-Content -Path $f -Value ('x' * 250000) -NoNewline
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput $f
            $null -eq $script:genAIPendingAttachment | Should -BeTrue
            Should -Invoke Write-Host -ParameterFilter { $Object -match '200KB' }
        }
    }
    It 'reports a missing file without staging' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput 'C:\nope\missing.txt'
            $null -eq $script:genAIPendingAttachment | Should -BeTrue
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'not found' }
        }
    }
    It 'bare shows pending; clear drops it' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $f = Join-Path $TD 'a.txt'; Set-Content -Path $f -Value 'x'
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput $f
            Add-GenAIAttachment -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'a\.txt' }
            Add-GenAIAttachment -CommandInput 'clear'
            $null -eq $script:genAIPendingAttachment | Should -BeTrue
        }
    }
}

Describe 'Add-GenAIAttachment resolves relative paths against the session dir' {
    It 'stages a file given relative to the session working dir' {
        InModuleScope PowerGenAI {
            $dir = (Get-Item $TestDrive).FullName
            Set-Content -LiteralPath (Join-Path $dir 'note.txt') -Value 'hello'
            $script:genAISessionWorkingDir = $dir
            $script:genAIPendingAttachment = $null
            Mock Write-Host { }
            Add-GenAIAttachment -CommandInput 'note.txt'
            $script:genAIPendingAttachment | Should -Not -BeNullOrEmpty
            $script:genAIPendingAttachment.Content | Should -Match 'hello'
        }
    }
}
