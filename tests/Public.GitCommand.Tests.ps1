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

Describe 'Invoke-GenAIGitCommand — log + diff' {
    It 'log shows commit subjects newest-first' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), '1')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'first' -Name 'A' -Email 'a@x' -Date ([System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)) | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), '2')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'second' -Name 'A' -Email 'a@x' -Date ([System.DateTimeOffset]::FromUnixTimeSeconds(1700000100).ToOffset([TimeSpan]::Zero)) | Out-Null
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'log'
            $joined = $captured -join "`n"
            $joined | Should -Match 'second'
            $joined | Should -Match 'first'
            $joined.IndexOf('second') | Should -BeLessThan $joined.IndexOf('first')
        }
    }
    It 'diff shows changes to a modified tracked file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "one`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "two`n")
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'diff a.txt'
            ($captured -join "`n") | Should -Match '\+two'
        }
    }
}

Describe 'Invoke-GenAIGitCommand — add + commit' {
    It 'add . stages working files and commit -m records them' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'add .'
            (@(Read-GenAIGitIndex -RepoPath $repo).Path) | Should -Contain 'a.txt'
            Invoke-GenAIGitCommand -CommandInput 'commit -m "first commit"'
            $log = @(Get-GenAIGitLog -RepoPath $repo)
            $log.Count | Should -Be 1
            $log[0].Message.Trim() | Should -Be 'first commit'
        }
    }
    It 'bare commit asks for -m' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Invoke-GenAIGitCommand -CommandInput 'add .'
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            ($captured -join "`n") | Should -Match '-m'
        }
    }
}
