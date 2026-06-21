# tests/Private.GradientText.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIGradientText' {
    It 'ramps from -From to -To with no highlight by default (static)' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $g = Get-GenAIGradientText -Text 'AB' -From @(10,20,30) -To @(40,50,60)
            $g | Should -Match ([regex]::Escape("$e[38;2;10;20;30m") + 'A')
            $g | Should -Match ([regex]::Escape("$e[38;2;40;50;60m") + 'B')
        }
    }
    It 'defaults to the cyan->magenta endpoints' {
        InModuleScope PowerGenAI {
            $e = [char]27
            (Get-GenAIGradientText -Text 'X') | Should -Match ([regex]::Escape("$e[38;2;59;194;212m") + 'X')
        }
    }
    It 'still injects a white highlight when -Phase is given (back-compat)' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $g = Get-GenAIGradientText -Text '12345' -From @(0,0,0) -To @(0,0,0) -Phase 0.5
            $g | Should -Match ([regex]::Escape("$e[38;2;255;255;255m"))
        }
    }
}
