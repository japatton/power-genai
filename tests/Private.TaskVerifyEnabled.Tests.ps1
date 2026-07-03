BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'VerifyEnabled field' {
    It 'New-GenAITaskRecord defaults VerifyEnabled to $false' {
        InModuleScope PowerGenAI {
            (New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-07-02T00:00:00').VerifyEnabled | Should -BeFalse
        }
    }
    It 'New-GenAITaskRecord honors -VerifyEnabled' {
        InModuleScope PowerGenAI {
            (New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -VerifyEnabled $true -Now '2026-07-02T00:00:00').VerifyEnabled | Should -BeTrue
        }
    }
    It 'round-trips VerifyEnabled through Save/Import' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            $rec = New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -VerifyEnabled $true -Now '2026-07-02T00:00:00'
            Save-GenAITask -Root $root -Task $rec
            (Import-GenAITask -Name 'v' -Root $root).VerifyEnabled | Should -BeTrue
        }
    }
    It 'Set-GenAITaskState preserves VerifyEnabled' {
        InModuleScope PowerGenAI {
            $rec = New-GenAITaskRecord -Name 'v' -Goal 'g' -WorkingDir 'C:\w' -VerifyEnabled $true -Now '2026-07-02T00:00:00'
            (Set-GenAITaskState -Task $rec -Status 'active' -Now '2026-07-02T01:00:00').VerifyEnabled | Should -BeTrue
        }
    }
}
