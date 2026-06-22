BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Set-GenAIGitRef + branch ops' -Skip:(-not $HasGit) {
    BeforeEach {
        $script:Repo = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Repo -Force | Out-Null
        git -C $script:Repo init -q
        git -C $script:Repo config user.email 'a@x' ; git -C $script:Repo config user.name 'A'
        Set-Content (Join-Path $script:Repo 'a.txt') 'x'
        git -C $script:Repo add -A ; git -C $script:Repo commit -qm first
        $script:Head = (git -C $script:Repo rev-parse HEAD).Trim()
    }
    It 'Set-GenAIGitRef writes a ref git can resolve' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            Set-GenAIGitRef -RepoPath $Repo -Name 'refs/heads/feature' -Id $Head
            (git -C $Repo rev-parse feature).Trim() | Should -Be $Head
        }
    }
    It 'New/Get/Remove branch round-trip and match git' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            New-GenAIGitBranch -RepoPath $Repo -Name 'dev'
            $names = @(Get-GenAIGitBranch -RepoPath $Repo | ForEach-Object Name)
            $names | Should -Contain 'dev'
            $gitNames = @(git -C $Repo for-each-ref --format='%(refname:short)' refs/heads)
            ($names | Sort-Object) | Should -Be ($gitNames | Sort-Object)
            $cur = (Get-GenAIGitBranch -RepoPath $Repo | Where-Object IsCurrent).Name
            $cur | Should -Be (git -C $Repo rev-parse --abbrev-ref HEAD).Trim()
            Remove-GenAIGitBranch -RepoPath $Repo -Name 'dev'
            (@(Get-GenAIGitBranch -RepoPath $Repo | ForEach-Object Name)) | Should -Not -Contain 'dev'
        }
    }
    It 'refuses to delete the current branch' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            $cur = (git -C $Repo rev-parse --abbrev-ref HEAD).Trim()
            { Remove-GenAIGitBranch -RepoPath $Repo -Name $cur } | Should -Throw '*current branch*'
        }
    }
}
