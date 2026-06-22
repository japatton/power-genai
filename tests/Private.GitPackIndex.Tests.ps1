BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Pack idx offset lookup' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'idxrepo'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
        Set-Content (Join-Path $repo 'a.txt') 'hello world'
        git -C $repo add -A ; git -C $repo commit -qm first
        git -C $repo repack -adq
        $script:Repo = $repo
        $script:Idx = (Get-ChildItem (Join-Path $repo '.git\objects\pack') -Filter '*.idx')[0].FullName
        $script:Ids = @(git -C $repo cat-file --batch-all-objects --batch-check='%(objectname)')
    }
    It 'finds a non-null offset for every packed object id' {
        InModuleScope PowerGenAI -Parameters @{ Idx = $script:Idx; Ids = $script:Ids } {
            param($Idx, $Ids)
            $Ids.Count | Should -BeGreaterThan 0
            foreach ($id in $Ids) {
                Find-GenAIGitPackOffset -IdxPath $Idx -Id $id | Should -Not -BeNullOrEmpty
            }
        }
    }
    It 'returns $null for an absent id' {
        InModuleScope PowerGenAI -Parameters @{ Idx = $script:Idx } {
            param($Idx)
            Find-GenAIGitPackOffset -IdxPath $Idx -Id ('f' * 40) | Should -BeNullOrEmpty
        }
    }
    It 'resolves an abbreviated packed id to its full id' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Ids = $script:Ids } {
            param($Repo, $Ids)
            $full = $Ids[0]
            @(Resolve-GenAIGitPackId -RepoPath $Repo -Prefix $full.Substring(0, 10)) | Should -Contain $full
        }
    }
}
