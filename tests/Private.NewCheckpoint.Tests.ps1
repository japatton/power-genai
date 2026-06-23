BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'New-GenAICheckpoint' {
    It 'snapshots the working dir and records the conversation' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $root = Join-Path $TD 'reg'
            $work = Join-Path $TD 'work'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), 'A')
            [System.IO.File]::WriteAllText((Join-Path $work 'b.txt'), 'B')
            $rec = New-GenAICheckpoint -SessionName 'sess' -WorkingDir $work -Label 'wip' -Messages @(@{ role = 'user'; content = 'hi' }) -Root $root
            $rec.Id | Should -Be 1
            $rec.Label | Should -Be 'wip'
            $rec.FileCount | Should -Be 2
            $rec.Commit | Should -Match '^[0-9a-f]{40}$'
            @($rec.Messages).Count | Should -Be 1
            # second checkpoint increments the id and persists in the index
            $rec2 = New-GenAICheckpoint -SessionName 'sess' -WorkingDir $work -Label '' -Messages @() -Root $root
            $rec2.Id | Should -Be 2
            $cpDir = Get-GenAICheckpointPath -SessionName 'sess' -Root $root
            @(Get-GenAICheckpointList -CheckpointDir $cpDir).Count | Should -Be 2
        }
    }
}

Describe 'Format-GenAICheckpointList' {
    It 'renders newest-first with id, files, label' {
        InModuleScope PowerGenAI {
            $cps = @(
                [pscustomobject]@{ Id = 1; Created = '2026-06-22T00:00:00'; FileCount = 2; Label = 'first' }
                [pscustomobject]@{ Id = 2; Created = '2026-06-22T00:01:00'; FileCount = 3; Label = 'second' }
            )
            $rows = @(Format-GenAICheckpointList -Checkpoints $cps)
            $joined = ($rows | ForEach-Object Text) -join "`n"
            $joined | Should -Match '#2'
            $joined | Should -Match 'second'
            $joined | Should -Match 'files=3'
            $joined.IndexOf('#2') | Should -BeLessThan $joined.IndexOf('#1')
        }
    }
    It 'reports an empty list' {
        InModuleScope PowerGenAI {
            (@(Format-GenAICheckpointList -Checkpoints @())[0].Text) | Should -Match 'no checkpoints'
        }
    }
}

Describe 'New-GenAICheckpoint single working-tree walk' {
    It 'invokes Get-GenAIGitWorkingFile exactly once' {
        InModuleScope PowerGenAI {
            $work = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $work 'x.txt') -Value 'X' -NoNewline
            $cpRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAIGitWorkingFile { @('x.txt') }
            New-GenAICheckpoint -SessionName 's' -WorkingDir $work -Label 'l' -Root $cpRoot | Out-Null
            Should -Invoke Get-GenAIGitWorkingFile -Times 1 -Exactly
        }
    }
}
