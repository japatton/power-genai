BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Write-GenAIApplyChangeSet' {
    It 'writes files and creates directories' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            $changes = @(
                [pscustomobject]@{ Path = 'a.txt'; Content = 'AAA' }
                [pscustomobject]@{ Path = 'sub/b.txt'; Content = 'BBB' }
            )
            $written = @(Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes)
            $written.Count | Should -Be 2
            [System.IO.File]::ReadAllText((Join-Path $work 'a.txt')) | Should -Be 'AAA'
            [System.IO.File]::ReadAllText((Join-Path $work 'sub\b.txt')) | Should -Be 'BBB'
        }
    }
    It 'refuses to write outside the working dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w2'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            { Write-GenAIApplyChangeSet -WorkingDir $work -Changes @([pscustomobject]@{ Path = '..\evil.txt'; Content = 'x' }) } | Should -Throw '*outside*'
            (Test-Path -LiteralPath (Join-Path $TD 'evil.txt')) | Should -BeFalse
        }
    }
}

Describe 'Add-GenAIApplyAuditRecord' {
    It 'appends one JSONL line per call' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $log = Join-Path $TD 'audit\apply.jsonl'
            Add-GenAIApplyAuditRecord -Record @{ instruction = 'do x'; decision = 'applied' } -Path $log
            Add-GenAIApplyAuditRecord -Record @{ instruction = 'do y'; decision = 'declined' } -Path $log
            $lines = @(Get-Content -LiteralPath $log)
            $lines.Count | Should -Be 2
            ($lines[0] | ConvertFrom-Json).decision | Should -Be 'applied'
        }
    }
    It 'never throws on a bad path' {
        InModuleScope PowerGenAI {
            { Add-GenAIApplyAuditRecord -Record @{ a = 1 } -Path 'Z:\no\such\drive\x.jsonl' } | Should -Not -Throw
        }
    }
}
