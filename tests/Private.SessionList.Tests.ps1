# tests/Private.SessionList.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAISessionList' {
    It 'returns empty when there are no sessions' {
        InModuleScope PowerGenAI { @(Get-GenAISessionList -Root (Join-Path $TestDrive 'none')).Count | Should -Be 0 }
    }
    It 'sorts pinned first, then by LastUsed descending' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'S'
            Save-GenAISession -Root $root -Session (New-GenAISessionRecord -Name 'old'    -WorkingDir 'C:\a' -Model 'm' -Now '2026-06-01T00:00:00')
            $mid = New-GenAISessionRecord -Name 'mid' -WorkingDir 'C:\b' -Model 'm' -Now '2026-06-10T00:00:00'
            Save-GenAISession -Root $root -Session $mid
            $pin = New-GenAISessionRecord -Name 'pinnedone' -WorkingDir 'C:\c' -Model 'm' -Now '2026-06-05T00:00:00'; $pin.Pinned = $true
            Save-GenAISession -Root $root -Session $pin
            $list = @(Get-GenAISessionList -Root $root)
            $list[0].Name | Should -Be 'pinnedone'   # pinned first
            $list[1].Name | Should -Be 'mid'         # then most-recent unpinned
            $list[2].Name | Should -Be 'old'
        }
    }
    It 'sorts a record with a missing/garbage LastUsed to the bottom without throwing' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'H'
            Save-GenAISession -Root $root -Session (New-GenAISessionRecord -Name 'recent' -WorkingDir 'C:\a' -Model 'm' -Now '2026-06-15T00:00:00')
            $bad = New-GenAISessionRecord -Name 'broken' -WorkingDir 'C:\b' -Model 'm' -Now '2026-06-10T00:00:00'
            $bad.LastUsed = 'not-a-date'
            Save-GenAISession -Root $root -Session $bad
            $list = @(Get-GenAISessionList -Root $root)
            $list.Count | Should -Be 2
            $list[0].Name | Should -Be 'recent'    # valid date sorts above the garbage one
            $list[1].Name | Should -Be 'broken'
        }
    }
}
