BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Resolve-GenAITuiMode' {
    BeforeAll {
        $base = @{ NoColor = $false; Redirected = $false; HasRawUI = $true; NativeOk = $true; ForceTui = $false; PSVersion = [version]'7.6.0' }
    }

    It 'returns Unsupported when NOCOLOR is set' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NoColor $true) | Should -Be 'Unsupported' }
    }
    It 'returns Unsupported when output is redirected' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -Redirected $true) | Should -Be 'Unsupported' }
    }
    It 'returns Unsupported when RawUI is absent' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -HasRawUI $false) | Should -Be 'Unsupported' }
    }
    It 'returns Unsupported when the native type fails to compile' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -NativeOk $false) | Should -Be 'Unsupported' }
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
    It 'hard Unsupported conditions beat FORCE_TUI' {
        InModuleScope PowerGenAI -Parameters @{ a = $base } { param($a)
            (Resolve-GenAITuiMode @a -ForceTui $true -Redirected $true) | Should -Be 'Unsupported' }
    }
}

Describe 'Test-GenAITuiSupported shim' {
    It 'is false exactly when the mode is Unsupported' {
        InModuleScope PowerGenAI {
            Mock Get-GenAITuiMode { 'Unsupported' }; Test-GenAITuiSupported | Should -BeFalse
            Mock Get-GenAITuiMode { 'Safe' };        Test-GenAITuiSupported | Should -BeTrue
            Mock Get-GenAITuiMode { 'Full' };        Test-GenAITuiSupported | Should -BeTrue
        }
    }
}
