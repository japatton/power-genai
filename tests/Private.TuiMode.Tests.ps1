BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Resolve-GenAITuiMode' {
    BeforeAll {
        $base = @{ NoColor = $false; Redirected = $false; HasRawUI = $true; NativeOk = $true; ForceTui = $false; PSVersion = [version]'7.6.0' }
    }

    It 'returns Classic when NOCOLOR is set' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NoColor $true) | Should -Be 'Classic' }
    }
    It 'returns Classic when output is redirected' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -Redirected $true) | Should -Be 'Classic' }
    }
    It 'returns Classic when RawUI is absent' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -HasRawUI $false) | Should -Be 'Classic' }
    }
    It 'returns Classic when the native type fails to compile' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NativeOk $false) | Should -Be 'Classic' }
    }
    It 'returns Safe on pwsh 7.6.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a) | Should -Be 'Safe' }
    }
    It 'returns Full on pwsh 7.5.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -PSVersion ([version]'7.5.0')) | Should -Be 'Full' }
    }
    It 'returns Full on pwsh 7.7.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -PSVersion ([version]'7.7.0')) | Should -Be 'Full' }
    }
    It 'FORCE_TUI returns Full even on 7.6.x' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -ForceTui $true) | Should -Be 'Full' }
    }
    It 'hard Classic conditions beat FORCE_TUI' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -ForceTui $true -Redirected $true) | Should -Be 'Classic' }
    }
}

Describe 'Test-GenAITuiSupported shim' {
    It 'is false exactly when the mode is Classic' {
        InModuleScope PowerGenAI {
            Mock Get-GenAITuiMode { 'Classic' }; Test-GenAITuiSupported | Should -BeFalse
            Mock Get-GenAITuiMode { 'Safe' };    Test-GenAITuiSupported | Should -BeTrue
            Mock Get-GenAITuiMode { 'Full' };    Test-GenAITuiSupported | Should -BeTrue
        }
    }
}
