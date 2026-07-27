BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIMemoryDistill' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:dRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:dAudit = Join-Path $script:dRoot 'memory-audit.jsonl'
            $script:genAISessionWorkingDir = 'C:\w'
            $script:GenAIMemory = @()
            $script:GenAIMemoryIndex = ''
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'the suite needs pester 5' })
            Mock Write-GenAIOutput { }
            Mock Write-Host { }
        }
    }

    It 'writes an accepted candidate with source distilled, never the model-supplied source' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"bootstrap pulls 6","source":"human"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            $n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit
            $n | Should -Be 1
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Source | Should -Be 'distilled'
        }
    }
    It 'writes nothing when the user declines' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'audits a decline' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            @($rec | Where-Object { $_.decision -eq 'declined' }).Count | Should -Be 1
        }
    }
    It 'audits an error and writes nothing when the model reply is unparseable' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'I suggest you remember the build thing' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w').Count | Should -Be 0
            @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.decision -eq 'error' }).Count | Should -Be 1
        }
    }
    It 'audits an error and does not throw when the model call itself throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'gateway exploded' }
            Mock Read-GenAIPrompt { 'y' }
            { Invoke-GenAIMemoryDistill -Trigger 'close' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.decision -eq 'error' }).Count | Should -Be 1
        }
    }
    It 'never presents a candidate that duplicates a human fact' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'human'
                Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"the suite needs pester five not six","type":"project","body":"bootstrap installs pester six and discovery breaks badly","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
        }
    }
    It 'refreshes the cache so an accepted fact reaches the prompt immediately' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"cache-check","description":"desc","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $script:GenAIMemoryIndex | Should -Match 'cache-check'
        }
    }
    It 'uses the fast model, through the build choke point' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[]}' }
            Mock Get-GenAIFastModel { 'fast-model-x' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            Should -Invoke Invoke-GenAIBuildCall -ParameterFilter { $Model -eq 'fast-model-x' } -Times 1
        }
    }
    It 'says so and audits nothing when there are no candidates' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Test-Path -LiteralPath $script:dAudit | Should -BeFalse
        }
    }
}
