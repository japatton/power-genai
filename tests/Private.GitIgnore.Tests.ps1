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

Describe 'Test-GenAIGitIgnored on a repo with no .gitignore' {
    BeforeAll {
        $script:NoIgnRepo = Join-Path $TestDrive 'noign'
        New-Item -ItemType Directory -Path (Join-Path $script:NoIgnRepo '.git') -Force | Out-Null
    }
    It 'returns an empty array (never $null) from Get-GenAIGitIgnoreRule' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:NoIgnRepo } {
            param($Repo)
            $rules = Get-GenAIGitIgnoreRule -RepoPath $Repo
            $null -eq $rules | Should -BeFalse -Because 'an empty rule set must be an array, not $null'
            ,$rules | Should -BeOfType [System.Array]
            $rules.Count | Should -Be 0
        }
    }
    It 'returns $false and does not throw for a file path' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:NoIgnRepo } {
            param($Repo)
            $result = $null
            { $result = Test-GenAIGitIgnored -RepoPath $Repo -RelPath 'anything/here.txt' } | Should -Not -Throw
            $result | Should -BeFalse
        }
    }
    It 'returns $false and does not throw for a directory path' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:NoIgnRepo } {
            param($Repo)
            $result = $null
            { $result = Test-GenAIGitIgnored -RepoPath $Repo -RelPath 'anything/here' -IsDir } | Should -Not -Throw
            $result | Should -BeFalse
        }
    }
}

Describe 'Test-GenAIGitIgnored case-insensitivity (regression)' {
    It 'matches ignore patterns case-insensitively' {
        InModuleScope PowerGenAI {
            $repo = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $repo '.gitignore') -Value 'FOO' -NoNewline
            Test-GenAIGitIgnored -RepoPath $repo -RelPath 'foo' | Should -BeTrue
            Test-GenAIGitIgnored -RepoPath $repo -RelPath 'FOO' | Should -BeTrue
        }
    }
}
