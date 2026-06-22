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
