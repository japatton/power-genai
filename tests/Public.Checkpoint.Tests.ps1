BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAICheckpoint (/checkpoint)' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:CpRoot = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            $work = Join-Path $script:CpRoot 'work'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.txt'), 'orig')
            $script:genAISessionWorkingDir = $work
            $script:genAIActiveSession = @{ Name = 'sess' }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'first' })
            # redirect checkpoint storage to TestDrive + never persist the real session
            Mock Get-GenAICheckpointPath { Join-Path $script:CpRoot 'cp' }
            Mock Save-GenAIActiveSession { }
            Mock Write-GenAIOutput { }
        }
    }
    It 'is registered as /checkpoint' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('checkpoint') | Should -BeTrue }
    }
    It 'save creates a checkpoint then list shows it' {
        InModuleScope PowerGenAI {
            Invoke-Expression 'Set-GenAICheckpoint -CommandInput "save my work"'
            $cpDir = Join-Path $script:CpRoot 'cp'
            @(Get-GenAICheckpointList -CheckpointDir $cpDir).Count | Should -Be 1
            (Get-GenAICheckpointList -CheckpointDir $cpDir)[0].Label | Should -Be 'my work'
        }
    }
    It 'restore brings back files and conversation (confirmed)' {
        InModuleScope PowerGenAI {
            Set-GenAICheckpoint -CommandInput 'save snap'
            # change file + conversation after the checkpoint
            [System.IO.File]::WriteAllText((Join-Path $script:genAISessionWorkingDir 'a.txt'), 'CHANGED')
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'later' })
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAICheckpoint -CommandInput 'restore 1'
            [System.IO.File]::ReadAllText((Join-Path $script:genAISessionWorkingDir 'a.txt')) | Should -Be 'orig'
            @($script:genAIChatHistory)[0].content | Should -Be 'first'
        }
    }
    It 'restore -Chat leaves files untouched' {
        InModuleScope PowerGenAI {
            Set-GenAICheckpoint -CommandInput 'save snap'
            [System.IO.File]::WriteAllText((Join-Path $script:genAISessionWorkingDir 'a.txt'), 'CHANGED')
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'later' })
            Set-GenAICheckpoint -CommandInput 'restore 1 -Chat'
            [System.IO.File]::ReadAllText((Join-Path $script:genAISessionWorkingDir 'a.txt')) | Should -Be 'CHANGED'
            @($script:genAIChatHistory)[0].content | Should -Be 'first'
        }
    }
    It 'rm removes a checkpoint (confirmed)' {
        InModuleScope PowerGenAI {
            Set-GenAICheckpoint -CommandInput 'save snap'
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAICheckpoint -CommandInput 'rm 1'
            $cpDir = Join-Path $script:CpRoot 'cp'
            @(Get-GenAICheckpointList -CheckpointDir $cpDir).Count | Should -Be 0
        }
    }
}
