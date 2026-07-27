BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Add-GenAIMemoryAuditRecord' {
    BeforeEach { $script:auditPath = Join-Path $TestDrive ((([guid]::NewGuid()).ToString('N')) + '\memory-audit.jsonl') }

    It 'appends one JSON line per record' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:auditPath } {
            param($P)
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'accepted'; name = 'a' } -Path $P
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'declined'; name = 'b' } -Path $P
            $lines = @(Get-Content -LiteralPath $P)
            $lines.Count | Should -Be 2
            ($lines[0] | ConvertFrom-Json).decision | Should -Be 'accepted'
            ($lines[1] | ConvertFrom-Json).name | Should -Be 'b'
        }
    }
    It 'creates the directory when it does not exist' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:auditPath } {
            param($P)
            Test-Path -LiteralPath (Split-Path $P -Parent) | Should -BeFalse
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'accepted' } -Path $P
            Test-Path -LiteralPath $P | Should -BeTrue
        }
    }
    It 'writes one line even for a record with nested values' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:auditPath } {
            param($P)
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'error'; detail = @{ code = 5 } } -Path $P
            @(Get-Content -LiteralPath $P).Count | Should -Be 1
        }
    }
    It 'never throws when Add-Content fails (mock terminating error)' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:auditPath } {
            param($P)
            Mock Add-Content { throw 'simulated disk error' }
            # This should not throw even though Add-Content throws.
            { Add-GenAIMemoryAuditRecord -Record @{ decision = 'accepted' } -Path $P } |
                Should -Not -Throw
        }
    }
    It 'does not abort on filesystem access errors' {
        InModuleScope PowerGenAI {
            # A path whose parent is a FILE cannot be created as a directory.
            # This exercises the non-terminating error path (Add-Content emits error but doesn't throw).
            $blocker = Join-Path $TestDrive 'blocker.txt'
            Set-Content -LiteralPath $blocker -Value 'x' -Encoding UTF8
            { Add-GenAIMemoryAuditRecord -Record @{ decision = 'accepted' } -Path (Join-Path $blocker 'a.jsonl') } |
                Should -Not -Throw
        }
    }
}
