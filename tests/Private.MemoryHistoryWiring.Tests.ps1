BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'memory mutations are committed' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
    }

    It 'a write with a history note produces a commit naming it' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'pester-pin'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: pester-pin (workspace, human)' | Out-Null
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            $log.Count | Should -Be 1
            $log[0].Message | Should -Match 'remember: pester-pin \(workspace, human\)'
        }
    }
    It 'a write with NO history note still commits, with a generic subject' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'nameless-op'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R | Out-Null
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            $log.Count | Should -Be 1
            $log[0].Message | Should -Match 'update: nameless-op'
        }
    }
    It 'a distilled write is labelled distilled in the log' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'wd'
            $script:GenAIMemory = @(); $script:GenAIMemoryIndex = ''
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'x' })
            Mock Write-GenAIOutput { }; Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"build-rule","description":"d","type":"project","body":"B"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $R -AuditPath (Join-Path $R 'a.jsonl') | Out-Null
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            ($log | Where-Object { $_.Message -match 'distill: build-rule' }).Count | Should -BeGreaterThan 0
            $log[0].Message | Should -Match 'distilled'
        }
    }
    It 'a removal is committed' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Read-GenAIPrompt { 'y' }
            $m = @{ Name = 'doomed'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: doomed (workspace, human)' | Out-Null
            $script:genAISessionWorkingDir = 'wd'
            Set-GenAIMemory -CommandInput 'rm doomed' -Root $R
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            $log[0].Message | Should -Match 'rm: doomed'
        }
    }
    It 'a scope move is ONE commit, not two' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $m = @{ Name = 'movable'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: movable (workspace, human)' | Out-Null
            $script:genAISessionWorkingDir = 'wd'
            $before = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R)).Count
            Set-GenAIMemory -CommandInput 'promote movable' -Root $R
            $after = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            ($after.Count - $before) | Should -Be 1
            $after[0].Message | Should -Match 'promote: movable \(workspace -> global\)'
        }
    }
}
