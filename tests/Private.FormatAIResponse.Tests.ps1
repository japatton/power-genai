BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-AIResponse coloring' {
    It 'colors headings yellow' {
        InModuleScope PowerGenAI {
            $script:fg = @()
            Mock Write-Host { if ($ForegroundColor) { $script:fg += $ForegroundColor } }
            Format-AIResponse -Text '# Heading'
            $script:fg | Should -Contain 'Yellow'
        }
    }

    It 'colors fenced code blocks (fence dark-gray, body cyan)' {
        InModuleScope PowerGenAI {
            $fence = [string]([char]96) * 3
            $script:fg = @()
            Mock Write-Host { if ($ForegroundColor) { $script:fg += $ForegroundColor } }
            Format-AIResponse -Text ("{0}`ncode line`n{0}" -f $fence)
            $script:fg | Should -Contain 'DarkGray'
            $script:fg | Should -Contain 'Cyan'
        }
    }

    It 'colors plain text gray' {
        InModuleScope PowerGenAI {
            $script:fg = @()
            Mock Write-Host { if ($ForegroundColor) { $script:fg += $ForegroundColor } }
            Format-AIResponse -Text 'just some text'
            $script:fg | Should -Contain 'Gray'
        }
    }
}
