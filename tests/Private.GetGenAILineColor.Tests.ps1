BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAILineColor' {
    It 'colors a heading yellow' {
        InModuleScope PowerGenAI {
            (Get-GenAILineColor -Line '# Title' -InCodeBlock $false).Color | Should -Be 'Yellow'
        }
    }

    It 'colors a code fence dark-gray and enters the code block' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $r = Get-GenAILineColor -Line $f -InCodeBlock $false
            $r.Color | Should -Be 'DarkGray'
            $r.InCodeBlock | Should -BeTrue
        }
    }

    It 'colors in-code lines cyan and stays in the block' {
        InModuleScope PowerGenAI {
            $r = Get-GenAILineColor -Line 'Write-Host hi' -InCodeBlock $true
            $r.Color | Should -Be 'Cyan'
            $r.InCodeBlock | Should -BeTrue
        }
    }

    It 'exits the code block on the closing fence' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            (Get-GenAILineColor -Line $f -InCodeBlock $true).InCodeBlock | Should -BeFalse
        }
    }

    It 'colors a bold line white' {
        InModuleScope PowerGenAI {
            (Get-GenAILineColor -Line 'this is **bold** here' -InCodeBlock $false).Color | Should -Be 'White'
        }
    }

    It 'colors plain text gray' {
        InModuleScope PowerGenAI {
            (Get-GenAILineColor -Line 'just some text' -InCodeBlock $false).Color | Should -Be 'Gray'
        }
    }
}
