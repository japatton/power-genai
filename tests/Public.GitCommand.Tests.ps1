BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIGitCommand — init + dispatch' {
    It 'is registered as /git' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('git') | Should -BeTrue }
    }
    It 'init creates a repo in the session working dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'init'
            (Test-Path (Join-Path $repo '.git\HEAD')) | Should -BeTrue
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'Initialized' }
        }
    }
    It 'reports not-a-repo for status before init' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'status'
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'Not a git repository' }
        }
    }
}
