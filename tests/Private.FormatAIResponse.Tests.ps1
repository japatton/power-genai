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

Describe 'Format-AIResponse segments' {
    It 'writes inline code in its own color (segment-by-segment)' {
        InModuleScope PowerGenAI {
            $script:calls = @()
            Mock Write-Host { $script:calls += @{ Object = $Object; Color = $ForegroundColor } }
            Format-AIResponse -Text 'use `Get-Date` now'
            ($script:calls | Where-Object { $_.Color -eq 'Cyan' -and $_.Object -eq 'Get-Date' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'renders a markdown table with borders' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIColorSupported { $true }
            $script:txt = ''
            Mock Write-Host { $script:txt += [string]$Object }
            Format-AIResponse -Text "| A | B |`n| --- | --- |`n| 1 | 2 |"
            $script:txt | Should -Match '┌'   # top-left border drawn
        }
    }
}
