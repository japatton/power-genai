BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'recall statistics' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI { $script:GenAIRecallStats = $null }
    }

    It 'counts a recall in memory and persists it on flush' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            Save-GenAIMemoryRecallStat -Root $R
            $script:GenAIRecallStats = $null
            $reloaded = Get-GenAIMemoryRecallStat -Root $R
            $reloaded['pester-pin'].RecallCount | Should -Be 2
            $reloaded['pester-pin'].LastRecalled | Should -Not -BeNullOrEmpty
        }
    }
    It 'writes NO file until flushed' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            $side = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.recall-stats.json'
            Test-Path -LiteralPath $side | Should -BeFalse
            Save-GenAIMemoryRecallStat -Root $R
            Test-Path -LiteralPath $side | Should -BeTrue
        }
    }
    It 'returns an empty table and does not throw on a corrupt sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            'not json {{{' | Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
            { Get-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
            (Get-GenAIMemoryRecallStat -Root $R).Keys.Count | Should -Be 0
        }
    }
    It 'never throws when the flush fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('x')
            Mock Set-Content { throw 'read-only volume' }
            { Save-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
        }
    }
}

Describe 'THE INVARIANT: recall never writes to a memory file and never commits' {
    It 'a recall changes no memory file and produces no commit' {
        InModuleScope PowerGenAI {
            $R = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'pester-pin'; Description = 'the suite needs pester five'; Type = 'project'
                    Triggers = @('pester', 'suite'); Source = 'human'
                    Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: pester-pin (workspace, human)'
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R

            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            $before = @(Get-GenAIGitLog -RepoPath $repo).Count
            $hashBefore = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
            $mtimeBefore = (Get-Item -LiteralPath $p).LastWriteTimeUtc

            Update-GenAIRecallBlock -UserText 'what about pester and the suite?' -AssistantText ''

            (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash | Should -Be $hashBefore
            (Get-Item -LiteralPath $p).LastWriteTimeUtc | Should -Be $mtimeBefore
            @(Get-GenAIGitLog -RepoPath $repo).Count | Should -Be $before
        }
    }
}
