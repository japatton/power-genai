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
    It 'bare commit with nothing staged reports nothing to commit' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Mock Invoke-GenAIBuildCall { 'should not be called' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            ($captured -join "`n") | Should -Match 'Nothing staged'
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
        }
    }
}

Describe 'Invoke-GenAIGitCommand — bare commit drafts a message' {
    BeforeEach {
        $script:Repo2c = $null
    }
    It 'drafts via the gateway and commits on accept' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIBuildCall { 'feat: add a.txt' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            $log = @(Get-GenAIGitLog -RepoPath $repo)
            $log.Count | Should -Be 1
            $log[0].Message.Trim() | Should -Be 'feat: add a.txt'
            Should -Invoke Invoke-GenAIBuildCall -Times 1 -Exactly
        }
    }
    It 'uses a typed replacement message' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIBuildCall { 'draft message' }
            Mock Read-GenAIPrompt { 'my own message' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            (@(Get-GenAIGitLog -RepoPath $repo)[0].Message.Trim()) | Should -Be 'my own message'
        }
    }
    It 'cancels without committing on n' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIBuildCall { 'draft' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            (@(Get-GenAIGitLog -RepoPath $repo).Count) | Should -Be 0
        }
    }
    It 'redacts the diff before sending it to the gateway' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Protect-GenAISensitiveText { 'REDACTED' }
            Mock Invoke-GenAIBuildCall { 'msg' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            Should -Invoke Protect-GenAISensitiveText -Times 1 -Exactly
        }
    }
}

Describe 'Invoke-GenAIGitCommand — branch + checkout' {
    BeforeEach {
        $script:R = $null
    }
    It 'branch new/list and checkout restores a committed file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "orig`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $commit = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x'

            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'branch new dev'
            $captured.Clear()
            Invoke-GenAIGitCommand -CommandInput 'branch'
            ($captured -join "`n") | Should -Match 'dev'
            ($captured -join "`n") | Should -Match '\* main'

            # clobber the file, then checkout to restore (confirm prompt mocked to 'y')
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'CLOBBER')
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIGitCommand -CommandInput 'checkout main'
            [System.IO.File]::ReadAllText((Join-Path $repo 'a.txt')) | Should -Be "orig`n"
        }
    }
    It 'branch rm deletes a branch' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' | Out-Null
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'branch new tmp'
            Invoke-GenAIGitCommand -CommandInput 'branch rm tmp'
            (@(Get-GenAIGitBranch -RepoPath $repo).Name) | Should -Not -Contain 'tmp'
        }
    }
}

Describe 'Invoke-GenAIGitCommand — engine errors caught into a clean line' {
    It 'branch rm of the current branch prints a clean line and does not throw' {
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
            { Invoke-GenAIGitCommand -CommandInput 'branch rm main' } | Should -Not -Throw
            ($captured -join "`n") | Should -Match '(current branch|git:)'
        }
    }
    It 'checkout of a non-hex unknown ref prints Unknown ref and does not throw' {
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
            { Invoke-GenAIGitCommand -CommandInput 'checkout zzz-no-such-ref' } | Should -Not -Throw
            ($captured -join "`n") | Should -Match 'Unknown ref'
        }
    }
}
