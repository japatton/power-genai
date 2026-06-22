BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Test-GenAIGitIgnored matches git check-ignore' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'ign'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        # root .gitignore covering the common feature matrix
        @(
            '*.log'
            'build/'
            '!build/keep.me'
            '/root-only.txt'
            'doc/*.tmp'
            '!keep.log'
            'temp?'
            '**/cache'
            'a/**/z'
        ) | Set-Content (Join-Path $repo '.gitignore')
        # nested .gitignore (deeper precedence)
        New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
        @('!important.log', '*.bak') | Set-Content (Join-Path $repo 'sub\.gitignore')
        $script:Repo = $repo
        $script:Paths = @(
            'x.log','keep.log','sub/important.log','sub/y.bak','build/out.o','build','root-only.txt',
            'a/root-only.txt','doc/note.tmp','doc/note.txt','temps','tempXY','deep/dir/cache','cache',
            'a/m/n/z','a/z','plain.txt','sub/keep.log',
            'build/keep.me','build/sub/deep.txt'
        )
    }
    It 'agrees with git check-ignore for every path in the matrix' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Paths = $script:Paths } {
            param($Repo, $Paths)
            foreach ($p in $Paths) {
                git -C $Repo check-ignore -q -- $p
                $gitIgnored = ($LASTEXITCODE -eq 0)
                $isDir = Test-Path -LiteralPath (Join-Path $Repo ($p -replace '/', '\')) -PathType Container
                $mine = Test-GenAIGitIgnored -RepoPath $Repo -RelPath $p -IsDir:$isDir
                "$p=$mine" | Should -Be "$p=$gitIgnored"
            }
        }
    }
}
