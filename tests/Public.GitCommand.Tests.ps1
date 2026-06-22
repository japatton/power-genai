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

Describe 'Invoke-GenAIGitCommand — status' {
    It 'shows branch, staged, untracked' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            [System.IO.File]::WriteAllText((Join-Path $repo 'b.txt'), 'B')   # untracked
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'status'
            ($captured -join "`n") | Should -Match 'main'
            ($captured -join "`n") | Should -Match 'a\.txt'
            ($captured -join "`n") | Should -Match 'b\.txt'
        }
    }
    It 'reports a clean tree' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' | Out-Null
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'status'
            ($captured -join "`n") | Should -Match 'clean'
        }
    }
}
