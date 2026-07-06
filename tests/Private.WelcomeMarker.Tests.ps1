# tests/Private.WelcomeMarker.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoWelcome = $env:POWERGENAI_NO_WELCOME
}
AfterAll {
    if ($null -eq $script:origNoWelcome) { Remove-Item Env:\POWERGENAI_NO_WELCOME -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_WELCOME = $script:origNoWelcome }
}
Describe 'First-run welcome marker' {
    BeforeEach {
        Remove-Item Env:\POWERGENAI_NO_WELCOME -ErrorAction SilentlyContinue
        $script:tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('pgai-welcome-' + [guid]::NewGuid().ToString('N'))
    }
    AfterEach { Remove-Item -LiteralPath $script:tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It 'is first-run when the marker is absent and the env var is unset' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:tmpRoot } {
            param($Root)
            Test-GenAIFirstRun -Root $Root | Should -BeTrue
        }
    }
    It 'is not first-run after Set-GenAIWelcomeMarker writes the marker' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:tmpRoot } {
            param($Root)
            Set-GenAIWelcomeMarker -Root $Root
            (Test-Path -LiteralPath (Get-GenAIWelcomeMarkerPath -Root $Root)) | Should -BeTrue
            Test-GenAIFirstRun -Root $Root | Should -BeFalse
        }
    }
    It 'is not first-run when POWERGENAI_NO_WELCOME is set (even with no marker)' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:tmpRoot } {
            param($Root)
            $env:POWERGENAI_NO_WELCOME = '1'
            Test-GenAIFirstRun -Root $Root | Should -BeFalse
        }
    }
}
