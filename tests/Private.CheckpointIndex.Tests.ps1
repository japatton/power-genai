BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAICheckpointPath' {
    It 'builds <root>\<safe>\checkpoints' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'reg'
            $p = Get-GenAICheckpointPath -SessionName 'My Proj' -Root $root
            $p | Should -Be (Join-Path (Join-Path $root (ConvertTo-GenAISessionSafeName -Name 'My Proj')) 'checkpoints')
        }
    }
}

Describe 'Checkpoint index store' {
    It 'adds records with monotonic ids and lists them' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $cp = Join-Path $TD 'cp'
            New-Item -ItemType Directory -Path $cp -Force | Out-Null
            $r1 = Add-GenAICheckpointRecord -CheckpointDir $cp -Label 'one' -Commit ('a' * 40) -FileCount 2 -Messages @(@{ role = 'user'; content = 'hi' }) -Now '2026-06-22T00:00:00'
            $r2 = Add-GenAICheckpointRecord -CheckpointDir $cp -Label 'two' -Commit ('b' * 40) -FileCount 3 -Messages @() -Now '2026-06-22T00:01:00'
            $r1.Id | Should -Be 1
            $r2.Id | Should -Be 2
            $list = @(Get-GenAICheckpointList -CheckpointDir $cp)
            $list.Count | Should -Be 2
            $list[0].Label | Should -Be 'one'
            (Get-GenAICheckpointRecord -CheckpointDir $cp -Id 2).Commit | Should -Be ('b' * 40)
            @((Get-GenAICheckpointRecord -CheckpointDir $cp -Id 1).Messages).Count | Should -Be 1
        }
    }
    It 'removes a record by id' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $cp = Join-Path $TD 'cp2'
            New-Item -ItemType Directory -Path $cp -Force | Out-Null
            Add-GenAICheckpointRecord -CheckpointDir $cp -Label 'x' -Commit ('c' * 40) -FileCount 0 -Messages @() -Now 'n' | Out-Null
            (Remove-GenAICheckpointRecord -CheckpointDir $cp -Id 1) | Should -BeTrue
            @(Get-GenAICheckpointList -CheckpointDir $cp).Count | Should -Be 0
            (Remove-GenAICheckpointRecord -CheckpointDir $cp -Id 99) | Should -BeFalse
        }
    }
    It 'returns @() for a missing index' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            @(Get-GenAICheckpointList -CheckpointDir (Join-Path $TD 'nope')).Count | Should -Be 0
        }
    }
}
