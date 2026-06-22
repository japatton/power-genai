BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Resolver/log over a fully packed repo' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'integ'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
        foreach ($i in 1..3) {
            Set-Content (Join-Path $repo 'f.txt') ("v$i`n" * 20)
            git -C $repo add -A
            $env:GIT_COMMITTER_DATE = "2020-01-0$i 00:00:00 +0000"
            $env:GIT_AUTHOR_DATE = "2020-01-0$i 00:00:00 +0000"
            git -C $repo commit -qm "c$i"
        }
        Remove-Item Env:GIT_COMMITTER_DATE, Env:GIT_AUTHOR_DATE -ErrorAction SilentlyContinue
        git -C $repo repack -adq
        git -C $repo prune-packed -q       # remove loose objects now in the pack
        $script:Repo = $repo
        $script:Head = (git -C $repo rev-parse HEAD).Trim()
        $script:LogIds = @(git -C $repo log --format='%H')   # newest-first
    }
    It 'Get-GenAIGitObject reads a packed commit via the pack fallback' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            $o = Get-GenAIGitObject -RepoPath $Repo -Id $Head
            $o.Type | Should -Be 'commit'
            (Get-GenAIGitObjectId -Type $o.Type -Content $o.Content) | Should -Be $Head
        }
    }
    It 'resolves an abbreviated packed id' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            Resolve-GenAIGitId -RepoPath $Repo -Id $Head.Substring(0, 10) | Should -Be $Head
        }
    }
    It 'Get-GenAIGitLog over a packed repo matches git log order' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; LogIds = $script:LogIds } {
            param($Repo, $LogIds)
            @(Get-GenAIGitLog -RepoPath $Repo | ForEach-Object Id) | Should -Be $LogIds
        }
    }
}
