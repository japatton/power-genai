# tests/Private.RelativeTime.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIRelativeTime' {
    BeforeEach {
        InModuleScope PowerGenAI { $script:now = [datetime]::Parse('2026-06-19T18:00:00', [System.Globalization.CultureInfo]::InvariantCulture) }
    }
    It 'renders "just now" for spans under a minute' {
        InModuleScope PowerGenAI {
            Get-GenAIRelativeTime -Iso '2026-06-19T17:59:30' -Now $script:now | Should -Be 'just now'
        }
    }
    It 'renders minutes for spans under an hour' {
        InModuleScope PowerGenAI {
            Get-GenAIRelativeTime -Iso '2026-06-19T17:35:00' -Now $script:now | Should -Be '25m ago'
        }
    }
    It 'renders hours for spans under a day' {
        InModuleScope PowerGenAI {
            Get-GenAIRelativeTime -Iso '2026-06-19T16:00:00' -Now $script:now | Should -Be '2h ago'
        }
    }
    It 'renders days for spans of a day or more' {
        InModuleScope PowerGenAI {
            Get-GenAIRelativeTime -Iso '2026-06-16T18:00:00' -Now $script:now | Should -Be '3d ago'
        }
    }
    It 'returns empty for an unparseable timestamp' {
        InModuleScope PowerGenAI {
            Get-GenAIRelativeTime -Iso 'not-a-date' -Now $script:now | Should -Be ''
        }
    }
}
