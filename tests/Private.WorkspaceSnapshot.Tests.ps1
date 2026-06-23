BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Save-GenAIWorkspaceSnapshot' {
    It 'snapshots working-dir files into the store as a commit' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'work'; $store = Join-Path $TD 'store'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $work 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), "A`n")
            [System.IO.File]::WriteAllText((Join-Path $work 'sub\b.txt'), "B`n")
            $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -Message 'snap 1'
            $commit | Should -Match '^[0-9a-f]{40}$'
            # the store holds the commit, and its tree lists both files
            $obj = Get-GenAIGitObject -RepoPath $store -Id $commit
            $obj.Type | Should -Be 'commit'
            $tree = (ConvertFrom-GenAIGitCommit -Content $obj.Content).Tree
            (@(Expand-GenAIGitTree -RepoPath $store -TreeId $tree).Path | Sort-Object) | Should -Be @('a.txt', 'sub/b.txt')
        }
    }
}

Describe 'Restore-GenAIWorkspaceSnapshot' {
    It 'restores files from a snapshot (round-trip), overwriting changes' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'rwork'; $store = Join-Path $TD 'rstore'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $work 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), "orig-a`n")
            [System.IO.File]::WriteAllText((Join-Path $work 'sub\b.txt'), "orig-b`n")
            $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -Message 'snap'
            # clobber a.txt after the snapshot
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), 'CLOBBERED')
            Restore-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -CommitId $commit
            [System.IO.File]::ReadAllText((Join-Path $work 'a.txt')) | Should -Be "orig-a`n"
            [System.IO.File]::ReadAllText((Join-Path $work 'sub\b.txt')) | Should -Be "orig-b`n"
        }
    }
}

Describe 'Restore-GenAIWorkspaceSnapshot path-traversal guard' {
    It 'does not write a file outside the working dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $store = Join-Path $TD 'gstore'
            $work = Join-Path $TD 'gwork'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $store '.git\objects') -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $store
            $blob = Write-GenAIGitObject -RepoPath $store -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes('evil'))
            # a tree entry whose name escapes the working dir (engine never produces this)
            $tree = ConvertTo-GenAIGitTree -RepoPath $store -Entries @([pscustomobject]@{ Path = '..\evil.txt'; Mode = '100644'; Id = $blob })
            $commitText = "tree $tree`nauthor A <a> 0 +0000`ncommitter A <a> 0 +0000`n`nx`n"
            $commit = Write-GenAIGitObject -RepoPath $store -Type 'commit' -Content ([System.Text.Encoding]::UTF8.GetBytes($commitText))
            Restore-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -CommitId $commit
            (Test-Path -LiteralPath (Join-Path $TD 'evil.txt')) | Should -BeFalse
        }
    }
}

Describe 'Save-GenAIWorkspaceSnapshot -Files (no working-tree walk)' {
    It 'snapshots the supplied file list and never calls Get-GenAIGitWorkingFile' {
        InModuleScope PowerGenAI {
            $work = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            $store = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $work 'a.txt') -Value 'A' -NoNewline
            Set-Content -LiteralPath (Join-Path $work 'b.txt') -Value 'B' -NoNewline
            Mock Get-GenAIGitWorkingFile { throw 'must not walk when -Files is supplied' }
            $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $work -StorePath $store -Files @('a.txt', 'b.txt')
            $commit | Should -Match '^[0-9a-f]{40}$'
            Should -Invoke Get-GenAIGitWorkingFile -Times 0 -Exactly
        }
    }
}
