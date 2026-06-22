BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Packfile object reading' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'packrepo'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
        Set-Content (Join-Path $repo 'big.txt') (1..200 | ForEach-Object { "line $_" })
        git -C $repo add -A ; git -C $repo commit -qm first
        Add-Content (Join-Path $repo 'big.txt') (1..60 | ForEach-Object { "extra $_" })
        git -C $repo add -A ; git -C $repo commit -qm second
        git -C $repo repack -adfq --window=250 --depth=250
        $script:Repo = $repo
        $script:Idx = (Get-ChildItem (Join-Path $repo '.git\objects\pack') -Filter '*.idx')[0].FullName
        $script:Ids = @(git -C $repo cat-file --batch-all-objects --batch-check='%(objectname)')
        $script:VP = @(git verify-pack -v $script:Idx)
    }
    It 'round-trips every packed object (content hashes back to its id)' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Ids = $script:Ids } {
            param($Repo, $Ids)
            $Ids.Count | Should -BeGreaterThan 0
            foreach ($id in $Ids) {
                $o = Get-GenAIGitPackObject -RepoPath $Repo -Id $id
                $o | Should -Not -BeNullOrEmpty
                (Get-GenAIGitObjectId -Type $o.Type -Content $o.Content) | Should -Be $id
            }
        }
    }
    It 'the fixture actually contains a delta object (so the delta path is exercised)' {
        ($script:VP | Where-Object {
            $_ -match '^[0-9a-f]{40}\s+\w+\s+\d+\s+\d+\s+\d+\s+\d+\s+[0-9a-f]{40}'
        }).Count | Should -BeGreaterThan 0
    }
    It 'returns $null for an id absent from all packs' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            Get-GenAIGitPackObject -RepoPath $Repo -Id ('f' * 40) | Should -BeNullOrEmpty
        }
    }
}
